import XCTest
import SwiftData
import Darwin
@testable import LingoVault

@MainActor final class MCPBridgeTests: XCTestCase {
    typealias Obj = [String:Any]
    private func makeTools() throws -> (ModelContainer,AppTools,String) {
        let schema=Schema([MemoryItem.self,InboxItem.self,StudySession.self,ReviewEvent.self])
        let db=try ModelContainer(for:schema,configurations:[ModelConfiguration(schema:schema,isStoredInMemoryOnly:true)])
        let suite="test.mcp."+UUID().uuidString
        let state=AppState(defaults:UserDefaults(suiteName:suite)!)
        return (db,AppTools(context:db.mainContext,state:state,presentMain:{},presentStudio:{_ in true}),suite)
    }
    private func call(_ tools:AppTools,_ name:String,_ args:Obj=[:],_ access:MCPAccess = .write) async throws -> Obj {
        let data = try JSONSerialization.data(withJSONObject:["name":name,"arguments":args])
        let reply = await tools.reply(data, access: access)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: reply) as? Obj)
    }

    func testReadOnlyAndOffAreEnforcedByTheApp() async throws {
        let (db,tools,suite)=try makeTools(); defer { UserDefaults.standard.removePersistentDomain(forName:suite) }
        let off = try await call(tools,"get_status",[:],.off), read = try await call(tools,"get_status",[:],.read)
        XCTAssertNotNil(off["error"]); XCTAssertNotNil(read["result"])
        for (tool,args) in [("capture_note",["text":"private"] as Obj),("open_view",["page":"review"]),("open_studio",[:]),("create_collection",["name":"example"])] {
            let reply = try await call(tools,tool,args,.read)
            XCTAssertNotNil(reply["error"])
        }
        XCTAssertEqual(try db.mainContext.fetchCount(FetchDescriptor<InboxItem>()),0)
    }

    func testPreviewIsReadOnlyAndMixedInvalidBatchIsAtomic() async throws {
        let (db,tools,suite)=try makeTools(); defer { UserDefaults.standard.removePersistentDomain(forName:suite) }
        let valid=["front":"〜ながら","back":"while doing","track":"japanese","kind":"grammar"]
        let preview=try await call(tools,"add_cards",["cards":[valid,valid]],.read)["result"] as? Obj
        XCTAssertEqual(preview?["would_insert"] as? Int,1); XCTAssertEqual(preview?["duplicates"] as? Int,1)
        let denied = try await call(tools,"add_cards",["cards":[valid],"commit":true],.read)
        XCTAssertNotNil(denied["error"])
        let invalid=["front":"bad","back":"bad","track":"everyday","kind":"grammar"]
        let rejects:[(String, Obj)] = [("add_cards",["cards":[valid,invalid],"commit":true]),("search_cards",["limit":true]),
            ("capture_note",["text":"  "]),("capture_note",["text":"valid","file_path":"/tmp/nothing"]),("add_cards",["cards":[valid],"commit":1])]
        for (tool, args) in rejects {
            let result = try await call(tools, tool, args)
            XCTAssertNotNil(result["error"])
        }
        XCTAssertEqual(try db.mainContext.fetchCount(FetchDescriptor<MemoryItem>()),0)
    }

    func testSavedViewScopedImportSearchAndNavigation() async throws {
        let (db,tools,suite)=try makeTools(); defer { UserDefaults.standard.removePersistentDomain(forName:suite) }
        let create = try await call(tools,"create_collection",["name":"N2","track":"japanese","kind":"grammar","tag":"JLPT/N2"])
        let lens = try XCTUnwrap(create["result"] as? Obj), id=try XCTUnwrap(lens["id"] as? String)
        let cards=[["front":"〜ものの","back":"although","track":"japanese","kind":"grammar"]]
        let args:Obj=["view_id":id,"commit":true,"cards":cards]
        let inserted = try await call(tools,"add_cards",args), duplicates = try await call(tools,"add_cards",args)
        XCTAssertEqual((inserted["result"] as? Obj)?["inserted"] as? Int,1)
        XCTAssertEqual((duplicates["result"] as? Obj)?["duplicates"] as? Int,1)
        let search=try await call(tools,"search_cards",["view_id":id,"query":"although"])["result"] as? Obj
        let first=try XCTUnwrap((search?["items"] as? [Obj])?.first?["id"] as? String)
        let card=try await call(tools,"get_card",["id":first])
        XCTAssertEqual((card["result"] as? Obj)?["back"] as? String,"although")
        XCTAssertTrue(try db.mainContext.fetch(FetchDescriptor<MemoryItem>())[0].tagPaths.contains("JLPT/N2"))
        let open = try await call(tools,"open_view",["page":"review","view_id":id])
        XCTAssertNotNil(open["result"])
        XCTAssertEqual(tools.state.selectedTab,.review); XCTAssertEqual(tools.state.selectedViewID?.uuidString,id)
        let bad = try await call(tools,"open_view",["page":"stats","view_id":id])
        XCTAssertNotNil(bad["error"])
    }

    func testFastStatusAndFilteredInboxPagingMatchTheModels() async throws {
        let (db, tools, suite) = try makeTools()
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let cx = db.mainContext
        for (n, due) in [(-1, Date.distantPast as Date?), (1, nil), (2, .distantFuture), (3, .distantPast)] {
            cx.insert(MemoryItem(frontText: "card", dueAt: due, reviewCount: n))
        }
        for i in 0..<7 {
            let note = InboxItem(rawText: String(i), status: i.isMultiple(of: 2) ? .pending : .ignored)
            note.createdAt = Date(timeIntervalSince1970: Double(i)); cx.insert(note)
        }
        try cx.save()
        let response = try await call(tools, "get_status")
        let status = try XCTUnwrap(response["result"] as? Obj)
        XCTAssertEqual(status["cards"] as? Int, 4); XCTAssertEqual(status["new"] as? Int, 1)
        XCTAssertEqual(status["due"] as? Int, 2)
        func page(_ offset: Int) async throws -> Obj {
            let reply=try await call(tools, "list_inbox", ["limit":2, "offset":offset])
            return try XCTUnwrap(reply["result"] as? Obj)
        }
        let first = try await page(0), second = try await page(2)
        XCTAssertEqual((first["items"] as? [Obj])?.compactMap { $0["text_preview"] as? String }, ["6","4"])
        XCTAssertEqual(first["next_offset"] as? Int, 2)
        XCTAssertEqual((second["items"] as? [Obj])?.compactMap { $0["text_preview"] as? String }, ["2","0"])
        XCTAssertTrue(second["next_offset"] is NSNull)
    }

    func testBatchedSearchPreservesOrderFallbacksOffsetsAndPendingChanges() async throws {
        let (db, tools, suite) = try makeTools()
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let cx = db.mainContext
        for i in 0..<360 {
            cx.insert(MemoryItem(frontText: String(i), backText: "NEEDLE", frontLanguageCode: "ja",
                tagPaths: [i.isMultiple(of: 3) ? " Topic / N2 " : "Other", "文法"],
                createdAt: Date(timeIntervalSinceReferenceDate: Double(i))))
        }
        try cx.save()
        func page(_ args: Obj) async throws -> (fronts: [Int], next: Int?) {
            let reply = try await call(tools, "search_cards", args, .read)
            let page = try XCTUnwrap(reply["result"] as? Obj, "\(reply)")
            let rows = try XCTUnwrap(page["items"] as? [Obj])
            return (rows.compactMap { ($0["front"] as? String).flatMap(Int.init) }, page["next_offset"] as? Int)
        }
        let basic = try await page(["offset":150,"limit":5])
        XCTAssertEqual(basic.fronts,[209,208,207,206,205]); XCTAssertEqual(basic.next,155)
        let filtered = try await page(["offset":87,"limit":3,"track":"japanese","kind":"grammar","tag":"Topic","query":"needle"])
        XCTAssertEqual(filtered.fronts,[96,93,90]); XCTAssertEqual(filtered.next,90)
        let last = try await page(["offset":118,"limit":3,"tag":"Topic"])
        XCTAssertEqual(last.fronts,[3,0]); XCTAssertNil(last.next)
        cx.autosaveEnabled = false
        cx.insert(MemoryItem(frontText:"999", backText:"pending", createdAt:.distantFuture))
        let dirty = try await page(["limit":1,"query":"pending"])
        XCTAssertEqual(dirty.fronts,[999]); XCTAssertTrue(cx.hasChanges)
        cx.rollback()
        let gone = try await page(["query":"pending"]); XCTAssertEqual(gone.fronts, [])
        let firstTwo = try cx.fetch(FetchDescriptor<MemoryItem>(sortBy:[SortDescriptor(\.createdAt, order: .reverse)])).prefix(2)
        let edited = try XCTUnwrap(firstTwo.first), deleted = try XCTUnwrap(firstTwo.last)
        edited.frontText = "777"
        cx.delete(deleted)
        let editedPage = try await page(["limit":3])
        XCTAssertEqual(editedPage.fronts,[777,357,356])
        XCTAssertTrue(cx.hasChanges)
        cx.rollback()
        let req = try JSONSerialization.data(withJSONObject:["name":"search_cards","arguments":["limit":1]])
        let denied = await tools.reply(req, access: .read, stillReadable: { false })
        XCTAssertNotNil((try JSONSerialization.jsonObject(with: denied) as? Obj)?["error"])
    }

    func testSparseTextSearchPreservesFoundationMatchingAndSeesLaterCommits() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let schema = Schema([MemoryItem.self, InboxItem.self, ReviewEvent.self, StudySession.self, RestoreViewReceipt.self])
        let db = try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, url: folder.appendingPathComponent("cards.store"), cloudKitDatabase: .none)])
        let cx = db.mainContext
        let worker = MCPCardSearchWorker()
        let words = [("漢字と Straße", "ひ\u{3099}ょういん"), ("cafe\u{301}", "50%_?*"),
                     ("한글", "Tokyo"), ("👩🏽‍🏫", "中文"), ("び", "other")]
        let sentinel = words.map { MemoryItem(frontText: $0.0, backText: $0.1, createdAt: .distantPast) }
        for card in sentinel { cx.insert(card) }
        // Real disk, more than the scout threshold, and all meaningful matches after the first batch.
        for i in 0..<4100 {
            cx.insert(MemoryItem(frontText: "filler", backText: "answer", createdAt: Date(timeIntervalSince1970: Double(i))))
            if i.isMultiple(of: 512) { try cx.save() }
        }
        try cx.save()
        let storeID = try XCTUnwrap(sentinel.first?.persistentModelID.storeIdentifier)
        func signature(_ query: String, _ limit: Int = 100) -> MCPCardSearchRequest {
            MCPCardSearchRequest(args:["query":query, "limit":limit], lens:nil)
        }
        func page(_ r: MCPCardSearchRequest) async throws -> MCPCardSearchPage {
            try await worker.search(container:db, request:r, pending:MCPCardSearchPending(cx))
        }
        for needle in ["び", "漢", "STRASSE", "café", "%_?", "한", "🏽‍🏫", "中文", "tokyo", "genuinely absent"] {
            let r = signature(needle)
            let expected = sentinel.filter { r.acceptsText(front: $0.frontText, back: $0.backText) }.map(\.id).sorted()
            XCTAssertEqual(try MCPTextMissProbe.provesMiss(container: db, storeID: storeID, request: r), expected.isEmpty, needle)
            let result = try await page(r)
            XCTAssertEqual(result.rows.map(\.id), expected, needle)
            XCTAssertNil(result.next)
        }
        let fresh = signature("newly written")
        XCTAssertTrue(try MCPTextMissProbe.provesMiss(container: db, storeID: storeID, request: fresh))
        XCTAssertFalse(try MCPTextMissProbe.provesMiss(container: db, storeID: "different store", request: fresh))
        let edited = sentinel[0]
        edited.backText = "newly written"
        let dirty = try await page(fresh)
        XCTAssertEqual(dirty.rows.map(\.id), [edited.id])
        try cx.save()
        XCTAssertFalse(try MCPTextMissProbe.provesMiss(container: db, storeID: storeID, request: fresh))
        let saved = try await page(fresh)
        XCTAssertEqual(saved.rows.map(\.id), [edited.id])
        cx.delete(edited); try cx.save()
        let removed = try await page(fresh)
        XCTAssertTrue(removed.rows.isEmpty)
    }

    func testSocketOwnershipAndSingleListener() throws {
        let d=URL(fileURLWithPath:"/tmp/lv-"+UUID().uuidString); defer { try? FileManager.default.removeItem(at:d) }
        let one=try MCPListener(directory:d) { _ in Data() }
        XCTAssertThrowsError(try MCPListener(directory:d) { _ in Data() })
        var st=stat(); XCTAssertEqual(lstat(d.path,&st),0); XCTAssertEqual(st.st_mode & 0o777,0o700)
        XCTAssertEqual(lstat(d.appendingPathComponent("app.sock").path,&st),0); XCTAssertEqual(st.st_mode & 0o777,0o600)
        one.stop()
        let two=try MCPListener(directory:d) { _ in Data() }; two.stop()
        chmod(d.path,0o755); XCTAssertThrowsError(try LocalWire.secure(d,create:false))
    }

    func testActualBundledStdioHelperAgainstIsolatedAppStore() async throws {
        let (db,tools,suite)=try makeTools(); defer { UserDefaults.standard.removePersistentDomain(forName:suite) }
        let d=URL(fileURLWithPath:"/tmp/lv-"+UUID().uuidString)
        let listener=try MCPListener(directory:d) { await tools.reply($0,access:.write) }
        defer { listener.stop(); try? FileManager.default.removeItem(at:d) }
        let helper=Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/lingovault-mcp")
        func rpc(_ id:Int,_ method:String,_ params:Obj=[:])->Obj { ["jsonrpc":"2.0","id":id,"method":method,"params":params] }
        let calls:[Obj]=[
            rpc(0,"tools/list"),rpc(1,"initialize",["protocolVersion":"2025-11-25","capabilities":Obj(),"clientInfo":["name":"fixture","version":"1"]]),
            ["jsonrpc":"2.0","method":"notifications/initialized"],rpc(2,"tools/list"),
            rpc(3,"tools/call",["name":"capture_note","arguments":["text":"fixture note\nsecond line"]]),
            rpc(4,"tools/call",["name":"list_inbox","arguments":Obj()]),
            rpc(5,"tools/call",["name":"capture_note","arguments":["text":12]]),
            rpc(6,"unknown"),rpc(7,"ping")]
        let input=try calls.reduce(into:Data()) { data,obj in data.append(try JSONSerialization.data(withJSONObject:obj)); data.append(10) }
        let data=try await Task.detached { () throws -> Data in
            let p=Process(), stdin=Pipe(), stdout=Pipe()
            p.executableURL=helper; p.arguments=["--connect-only",d.path]; p.standardInput=stdin; p.standardOutput=stdout
            try p.run()
            try stdin.fileHandleForWriting.write(contentsOf:input); try stdin.fileHandleForWriting.close()
            let data=stdout.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
            if p.terminationStatus != 0 { throw MCPFailure("Nonzero helper exit") }; return data
        }.value
        let replies=try data.split(separator:10).map { try XCTUnwrap(JSONSerialization.jsonObject(with:Data($0)) as? Obj) }
        XCTAssertEqual(replies.count,8)
        XCTAssertNotNil(replies[0]["error"]); XCTAssertEqual((replies[1]["result"] as? Obj)?["protocolVersion"] as? String,"2025-11-25")
        XCTAssertEqual(((replies[2]["result"] as? Obj)?["tools"] as? [Obj])?.count,MCPTool.all.count)
        for i in [3,4] { XCTAssertEqual((replies[i]["result"] as? Obj)?["isError"] as? Bool,false) }
        XCTAssertEqual((replies[5]["result"] as? Obj)?["isError"] as? Bool,true)
        XCTAssertEqual((replies[6]["error"] as? Obj)?["code"] as? Int,-32601)
        XCTAssertEqual(try db.mainContext.fetch(FetchDescriptor<InboxItem>()).first?.rawText,"fixture note\nsecond line")
    }
}
