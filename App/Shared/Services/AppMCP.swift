import AppKit
import SwiftData
import SwiftUI

enum MCPAccess: String, CaseIterable {
    case off, read, write
    var title:String {
        switch self { case .off:UI("关闭"); case .read:UI("仅读取"); case .write:UI("读取与操作") }
    }
}

@MainActor @Observable final class AppMCP {
    static let shared = AppMCP()
    private(set) var access=MCPAccess(rawValue:UserDefaults.standard.string(forKey:"mcp.access") ?? "") ?? .off
    private(set) var problem: String?
    private(set) var lastTool: String?
    private var listener:MCPListener?
    private var router:AppTools?
    func attach(_ router:AppTools) {
        self.router=router; configure(access)
    }
    func configure(_ value:MCPAccess) {
        access=value; UserDefaults.standard.set(value.rawValue,forKey:"mcp.access"); problem=nil
        if value == .off { stop(); return }
        guard listener == nil, let router else { return }
        do {
            listener = try MCPListener(directory:LocalWire.directory) { [weak self] data in
                await router.reply(data, access: self?.access ?? .off, stillReadable: { self?.access != nil && self?.access != .off }) {
                    self?.lastTool = $0
                }
            }
        } catch { problem=error.localizedDescription }
    }
    func stop() { listener?.stop(); listener=nil }
}

@MainActor struct AppTools {
    typealias Obj = [String:Any]
    let context: ModelContext
    let state: AppState
    var presentMain: () throws -> Void
    var presentStudio: (StudioSeed) -> Bool

    private(set) var reader = MCPCardSearchWorker()

    func reply(_ data: Data, access: MCPAccess, stillReadable: () -> Bool = { true }, record: (String) -> Void = { _ in }) async -> Data {
        do {
            guard access != .off else { throw MCPFailure("MCP access is off in CuePip settings.") }
            guard let r=try JSONSerialization.jsonObject(with:data) as? Obj,
                  let name=r["name"] as? String, let args=r["arguments"] as? Obj else { throw MCPFailure("Malformed app request.") }
            let tool=try MCPTool.named(name)
            try tool.input.validate(args)
            let preview = name=="add_cards" && !(args["commit"] as? Bool ?? false)
            guard access == .write || tool.readOnly || preview else { throw MCPFailure("Read-only access. Enable Read & control in Settings → Data to make changes.") }
            let result: Obj
            if name == "search_cards" {
                let request = MCPCardSearchRequest(args: args, lens: try view(args))
                // Snapshot only unsaved card edits; the background store cannot directly see them.
                var pending = MCPCardSearchPending(context)
                var page: MCPCardSearchPage
                repeat {
                    page = try await reader.search(container: context.container, request: request, pending: pending)
                    guard stillReadable() else { throw MCPFailure("MCP access is off in CuePip settings.") }
                    // If a temporary insertion was saved/rolled back while reading, do not
                    // duplicate or suppress it based on its logical UUID (old stores may
                    // contain equal UUIDs). Reconcile against the current pending identities.
                    guard !pending.replaced.isEmpty else { break }
                    let latest = MCPCardSearchPending(context)
                    guard pending != latest else { break }
                    pending = latest
                } while true
                result = page.object
            } else {
                result = try perform(name,args)
            }
            let encoded=try JSONSerialization.data(withJSONObject:["result":result],options:.withoutEscapingSlashes)
            guard encoded.count <= LocalWire.maxReply else { throw MCPFailure("Result too large; use a smaller page.") }
            record(name); return encoded
        } catch {
            return (try? JSONSerialization.data(withJSONObject:["error":error.localizedDescription])) ?? Data(#"{"error":"Request failed."}"#.utf8)
        }
    }
    private func view(_ a:Obj) throws -> StudyLens? {
        guard let id=a["view_id"] as? String else { return nil }
        guard let uuid=UUID(uuidString:id), let v=state.views.first(where:{$0.id==uuid}) else { throw MCPFailure("Saved view not found.") }
        return v
    }
    private func classify(_ c:MemoryItem)->(StudyTrack,StudyKind) {
        StudyIndex.classify(tags:c.tagPaths,language:c.frontLanguageCode,domain:c.contentDomain)
    }
    private func lensObject(_ v:StudyLens)->Obj {
        ["id":v.id.uuidString,"name":v.name,"track":v.track.rawValue,"kind":v.kind.rawValue,"tag":v.tag]
    }
    private func perform(_ name:String,_ a:Obj) throws -> Obj {
        let t=StudyTrack(rawValue:a["track"] as? String ?? "") ?? .all
        let k=StudyKind(rawValue:a["kind"] as? String ?? "") ?? .all
        let lens=try view(a)
        switch name {
        case "get_status":
            let now = Date.now, past = Date.distantPast
            let total = try context.fetchCount(FetchDescriptor<MemoryItem>())
            let fresh = try context.fetchCount(FetchDescriptor<MemoryItem>(predicate: #Predicate { $0.reviewCount <= 0 }))
            let due = try context.fetchCount(FetchDescriptor<MemoryItem>(predicate: #Predicate {
                $0.reviewCount > 0 && ($0.dueAt ?? past) <= now
            }))
            return ["cards":total,"new":fresh,"due":due,
                    "pending_notes":try context.fetchCount(FetchDescriptor<InboxItem>(predicate:#Predicate { $0.statusRaw == "pending" })),
                    "page":state.selectedTab.rawValue,"track":state.track.rawValue,"kind":state.kind.rawValue,
                    "selected_view_id":state.selectedViewID?.uuidString as Any? ?? NSNull()]
        case "list_collections":
            return ["tracks":StudyTrack.allCases.map(\.rawValue),"views":state.views.map(lensObject)]
        case "get_card":
            guard let uuid=UUID(uuidString:a["id"] as? String ?? "") else { throw MCPFailure("Invalid card UUID.") }
            var descriptor=FetchDescriptor<MemoryItem>(predicate:#Predicate { $0.id==uuid }); descriptor.fetchLimit=1
            guard let c=try context.fetch(descriptor).first else { throw MCPFailure("Card not found.") }
            return ["id":c.id.uuidString,"front":c.frontText,"back":c.backText,"track":classify(c).0.rawValue,"kind":classify(c).1.rawValue,
                    "tags":c.tagPaths,"context":c.contextText ?? "","notes":c.notes ?? "","source":c.source,"favorite":c.isFavorite,
                    "reviews":c.reviewCount,"due_at":c.dueAt?.ISO8601Format() as Any? ?? NSNull()]
        case "list_inbox":
            let status=a["status"] as? String ?? "pending"
            let offset = a["offset"] as? Int ?? 0, limit = a["limit"] as? Int ?? 20
            var descriptor = FetchDescriptor<InboxItem>(sortBy: [SortDescriptor(\.createdAt, order: .reverse), SortDescriptor(\.id)])
            if status != "all" { descriptor.predicate = #Predicate { $0.statusRaw == status } }
            descriptor.fetchOffset = offset
            descriptor.fetchLimit = limit + 1
            let notes = try context.fetch(descriptor)
            let rows = notes.prefix(limit).map { n in
                ["id":n.id.uuidString,"text_preview":String(n.rawText.prefix(800)),"status":n.statusRaw,"source":n.sourceTitle ?? ""]
            }
            return ["items":rows, "next_offset":notes.count > limit ? (offset + limit) as Any : NSNull()]
        case "capture_note":
            guard !context.hasChanges else { throw MCPFailure("Save pending app edits first.") }
            let n=InboxItem(rawText:(a["text"] as! String).trimmingCharacters(in:.whitespacesAndNewlines),sourceTitle:a["source"] as? String ?? "MCP")
            context.insert(n)
            do { try context.save() } catch { context.rollback(); throw error }
            return ["id":n.id.uuidString,"status":n.statusRaw]
        case "add_cards":
            let cards=try (a["cards"] as! [Obj]).map { r -> ProposedCard in
                let track=StudyTrack(rawValue:r["track"] as! String)!
                let kind=StudyKind(rawValue:r["kind"] as? String ?? (track.supportsKinds ? "vocabulary" : "all"))!
                guard track.supportsKinds ? kind != .all : kind == .all else { throw MCPFailure("Invalid card kind for its track.") }
                guard lens.map({ ($0.track == .all || $0.track==track) && ($0.kind == .all || $0.kind==kind) }) ?? true else { throw MCPFailure("Card does not match the specified view.") }
                let topic=TagPath.normalize(r["topic"] as? String ?? "")
                guard !topic.lowercased().hasPrefix("study/") else { throw MCPFailure("Study/ is reserved for classification.") }
                return ProposedCard(front:r["front"] as! String,back:r["back"] as! String,track:track,kind:kind,topic:topic,source:r["source"] as? String ?? "MCP")
            }
            let commit=a["commit"] as? Bool ?? false
            let counts=try StudioCommit.apply(cards,in:context,lens:lens,preview:!commit)
            return ["committed":commit,commit ? "inserted" : "would_insert":counts.inserted,"duplicates":counts.skipped]
        case "create_collection":
            guard t.supportsKinds || k == .all else { throw MCPFailure("This collection does not support a language kind.") }
            let new=StudyLens(name:a["name"] as! String,track:t,kind:k,tag:a["tag"] as? String ?? "")
            guard !new.tag.lowercased().hasPrefix("study/"), !(new.track == .all && new.tag.isEmpty) else { throw MCPFailure("Invalid collection tag.") }
            guard !(state.views.map(\.name)+StudyTrack.allCases.map(\.shortTitle)).contains(where:{$0.localizedCaseInsensitiveCompare(new.name) == .orderedSame}) else { throw MCPFailure("Collection name already exists.") }
            state.saveView(new); return lensObject(new)
        case "open_view":
            let tab=AppTab(rawValue:a["page"] as! String)!
            guard lens == nil || (a["track"]==nil && a["kind"]==nil) else { throw MCPFailure("Use a saved view or track/kind, not both.") }
            let resolvedTrack=a["track"] == nil ? state.track : t
            guard a["kind"] == nil || (resolvedTrack.supportsKinds && (a["track"] != nil || state.currentView == nil)) else { throw MCPFailure("Choose an English or Japanese track for a kind filter.") }
            guard [.library,.dashboard,.review].contains(tab) || (lens==nil && a["track"]==nil && a["kind"]==nil) else { throw MCPFailure("Inbox and Stats are global pages.") }
            try presentMain()
            if let lens { state.select(lens.track,view:lens) }
            else if a["track"] != nil { state.select(t); state.kind=k }
            else if a["kind"] != nil { state.kind=k }
            state.navigate(to:tab); return ["page":tab.rawValue,"track":state.track.rawValue,"kind":state.kind.rawValue]
        case "open_studio":
            guard presentStudio((a["text"] as? String).map(StudioSeed.text) ?? .blank) else { throw MCPFailure("Studio not ready.") }
            return ["opened":true,"sent_to_ai":false]
        default: throw MCPFailure("Unknown tool.")
        }
    }
}

/// Shared with the UI only as plain values. The cursor/ModelContext never crosses actors.
struct MCPCardSearchRequest: Sendable {
    let query: String, tag: String, track: StudyTrack, kind: StudyKind
    let lens: StudyLens?
    private let tagFilter: MCPTagFilter, lensTagFilter: MCPTagFilter
    let offset: Int, limit: Int

    init(args: [String: Any], lens: StudyLens?) {
        self.lens = lens
        query = (args["query"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        tag = args["tag"] as? String ?? ""
        tagFilter = MCPTagFilter(tag)
        lensTagFilter = MCPTagFilter(lens?.tag ?? "")
        track = StudyTrack(rawValue: args["track"] as? String ?? "") ?? .all
        kind = StudyKind(rawValue: args["kind"] as? String ?? "") ?? .all
        offset = args["offset"] as? Int ?? 0
        limit = args["limit"] as? Int ?? 20
    }

    var unrestricted: Bool {
        query.isEmpty && tag.isEmpty && track == .all && kind == .all && lens == nil
    }

    func acceptsText(front: String, back: String) -> Bool {
        query.isEmpty || front.localizedCaseInsensitiveContains(query) || back.localizedCaseInsensitiveContains(query)
    }

    func classificationIfMatched(_ c: some MCPCardFields) -> (StudyTrack, StudyKind)? {
        let tags = c.tagPaths
        let (ct, ck) = StudyIndex.classify(tags: tags, language: c.frontLanguageCode, domain: c.contentDomain)
        guard track == .all || ct == track, kind == .all || ck == kind,
              lens.map({ ($0.track == .all || $0.track == ct) && ($0.kind == .all || $0.kind == ck) }) ?? true,
              tagFilter.accepts(tags), lensTagFilter.accepts(tags) else { return nil }
        return (ct, ck)
    }
}

private struct MCPTagFilter: Sendable {
    let active: Bool
    let path: String, prefix: String
    init(_ raw: String) {
        active = !raw.isEmpty
        path = TagPath.normalize(raw)
        prefix = path + "/"
    }
    func accepts(_ tags: [String]) -> Bool {
        guard active else { return true }
        guard !path.isEmpty else { return false }
        return tags.contains { tag in
            if tag == path || tag.hasPrefix(prefix) { return true }
            let normalized = TagPath.normalize(tag)
            return normalized == path || normalized.hasPrefix(prefix)
        }
    }
}

protocol MCPCardFields {
    var id: UUID { get }
    var frontText: String { get }
    var backText: String { get }
    var tagPaths: [String] { get }
    var frontLanguageCode: String? { get }
    var contentDomain: ContentDomain { get }
}

extension MemoryItem: MCPCardFields {}

struct MCPCardSearchCandidate: MCPCardFields, Equatable, Sendable {
    let id: UUID, createdAt: Date, frontText: String, backText: String, tagPaths: [String], frontLanguageCode: String?, contentDomain: ContentDomain
    init(_ model: MemoryItem) {
        id = model.id; createdAt = model.createdAt; frontText = model.frontText; backText = model.backText
        tagPaths = model.tagPaths; frontLanguageCode = model.frontLanguageCode; contentDomain = model.contentDomain
    }
    func precedes(date: Date, id otherID: UUID) -> Bool {
        createdAt == date ? id < otherID : createdAt > date
    }
}

struct MCPCardSearchPending: Equatable, Sendable {
    var replaced = Set<PersistentIdentifier>()
    var edits: [MCPCardSearchCandidate] = []
    @MainActor init(_ context: ModelContext) {
        guard context.hasChanges else { return }
        // Dead IDs require no access to deleted/faulted model properties.
        replaced.formUnion(context.deletedModelsArray.compactMap { ($0 as? MemoryItem)?.persistentModelID })
        for case let card as MemoryItem in context.insertedModelsArray where replaced.insert(card.persistentModelID).inserted {
            edits.append(.init(card))
        }
        for case let card as MemoryItem in context.changedModelsArray where replaced.insert(card.persistentModelID).inserted {
            edits.append(.init(card))
        }
        edits.sort { $0.precedes(date: $1.createdAt, id: $1.id) }
    }
}

struct MCPCardSearchRow: Sendable {
    let id: UUID, front: String, back: String, track: StudyTrack, kind: StudyKind
    var object: [String: String] {
        ["id": id.uuidString, "front": front, "back_preview": back, "track": track.rawValue, "kind": kind.rawValue]
    }
}

struct MCPCardSearchPage: Sendable {
    let rows: [MCPCardSearchRow]
    let next: Int?
    var object: [String: Any] { ["items": rows.map(\.object), "next_offset": next as Any? ?? NSNull()] }
}

/// SwiftData keeps an ordered fetch result and faults its models in batches. Doing
/// repeated OFFSET fetches instead would rescan prefixes and shift on concurrent inserts.
actor MCPCardSearchWorker {
    func search(container: ModelContainer, request: MCPCardSearchRequest, pending: MCPCardSearchPending) throws -> MCPCardSearchPage {
        let context = ModelContext(container)
        var descriptor = FetchDescriptor<MemoryItem>(sortBy: [SortDescriptor(\.createdAt, order: .reverse), SortDescriptor(\.id)])
        descriptor.includePendingChanges = false // required for SwiftData's batched fetch
        descriptor.propertiesToFetch = [\.id, \.frontText, \.backText, \.tagPaths, \.frontLanguageCode, \.contentDomainRaw, \.createdAt]
        var skip = request.offset, more = false
        var rows: [MCPCardSearchRow] = []
        func receive<C: MCPCardFields>(_ c: C) {
            guard request.query.isEmpty || request.acceptsText(front: c.frontText, back: c.backText) else { return }
            guard let (track, kind) = request.classificationIfMatched(c) else { return }
            if skip > 0 { skip -= 1; return }
            if rows.count == request.limit { more = true; return }
            rows.append(.init(id: c.id, front: String(c.frontText.prefix(240)), back: String(c.backText.prefix(240)), track: track, kind: kind))
        }
        if request.unrestricted && pending.replaced.isEmpty {
            descriptor.fetchOffset = skip; descriptor.fetchLimit = request.limit + 1; skip = 0
            for c in try context.fetch(descriptor) { receive(c) }
        } else {
            let cards = try context.fetch(descriptor, batchSize: 512)
            // Keep the existing fast path for early hits, small libraries, and unsaved
            // edits. Once a full batch has produced no matches, a text-only read can
            // prove a genuine miss without instantiating the rest of the card models.
            let probeAfter = !request.query.isEmpty && pending.replaced.isEmpty && cards.endIndex >= 4096 ? 512 : -1
            var position = 0, edit = 0
            while !more, position < cards.endIndex || edit < pending.edits.count {
                try Task.checkCancellation()
                if position == probeAfter, rows.isEmpty, skip == request.offset,
                   try MCPTextMissProbe.provesMiss(container: container, storeID: cards[position-1].persistentModelID.storeIdentifier, request: request) {
                    return .init(rows: [], next: nil)
                }
                let stored = position < cards.endIndex ? cards[position] : nil
                if !pending.replaced.isEmpty, let c = stored, pending.replaced.contains(c.persistentModelID) {
                    position += 1
                    continue
                }
                if edit < pending.edits.count, stored.map({ pending.edits[edit].precedes(date: $0.createdAt, id: $0.id) }) ?? true {
                    let c = pending.edits[edit]; edit += 1
                    receive(c)
                } else if let c = stored {
                    position += 1
                    receive(c)
                }
            }
        }
        return .init(rows: rows, next: more ? request.offset + rows.count : nil)
    }
}
