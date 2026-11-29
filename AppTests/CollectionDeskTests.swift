import SwiftUI
import XCTest
@testable import LingoVault

@MainActor final class CollectionDeskTests: XCTestCase {
    func testSavedViewRestorationRenameDeletionAndChildTags() throws {
        let name = "test.view." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let state = AppState(defaults: defaults)
        var lens = StudyLens(name: " N2 ", track: .japanese, kind: .grammar, tag: "JLPT / N2")
        state.saveView(lens)
        let card = MemoryItem(tagPaths: ["Study/japanese/grammar","JLPT/N2/lesson1"])
        XCTAssertTrue(state.includes(card)); XCTAssertFalse(state.includes(MemoryItem(tagPaths: ["Study/japanese/vocabulary","JLPT/N2"])))
        XCTAssertFalse(state.includes(MemoryItem(tagPaths: ["Study/japanese/grammar","JLPT/N20"])))
        let restored = AppState(defaults: defaults); XCTAssertEqual(restored.currentView, lens)
        lens.name = "本周"; restored.saveView(lens); XCTAssertEqual(restored.views.count, 1)
        restored.removeView(lens.id); XCTAssertTrue(restored.includes(card))
        XCTAssertEqual(card.tagPaths, ["Study/japanese/grammar","JLPT/N2/lesson1"])
        XCTAssertNil(AppState(defaults: defaults).currentView)
    }
    func testScopedCaptureAndDirectTabs() throws {
        let name = "test.view." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name)); defer { defaults.removePersistentDomain(forName: name) }
        let state = AppState(defaults: defaults)
        state.saveView(StudyLens(name: "N2", track: .japanese, kind: .grammar, tag: "JLPT/N2"))
        let card = MemoryItem(); state.classifyNewCard(card); XCTAssertTrue(state.includes(card))
        state.select(.english); XCTAssertNil(state.currentView); XCTAssertEqual(state.kind, .all); XCTAssertFalse(state.includes(card))
        state.select(.all); XCTAssertTrue(state.includes(card))
    }
    func testNativeFlagsAndNoOverridesByDefault() {
        let pref = AIModelPreference(model: "my-model", effort: .high)
        XCTAssertEqual(pref.arguments(for: .codex), ["--model","my-model","-c","model_reasoning_effort=\"high\""])
        for p in [AIProvider.claude,.agy] { XCTAssertEqual(pref.arguments(for:p),["--model","my-model","--effort","high"]) }
        for p in AIProvider.allCases { XCTAssertTrue(AIModelPreference().arguments(for:p).isEmpty) }
        XCTAssertEqual(ModelCatalog.levels(for:.codex, option:ModelOption(id:"any",levels:[.high])), [.automatic,.high])
    }
    func testProviderProfilesRoundTripIndependently() throws {
        let name = "test.profile." + UUID().uuidString, defaults = try XCTUnwrap(UserDefaults(suiteName:name))
        defer { defaults.removePersistentDomain(forName:name) }
        let store = SettingsStore(defaults:defaults); store.provider = .claude
        store.modelProfiles = ["claude": .init(model:"opus", effort:.high), "codex": .init(model:"code", effort:.low)]
        try store.saveThrowing(defaults:defaults)
        let reloaded = SettingsStore(defaults:defaults)
        XCTAssertEqual(reloaded.provider,.claude); XCTAssertEqual(reloaded.modelProfiles,store.modelProfiles)
    }
    func testModelDiscoveryEndpointAndHeaders() throws {
        XCTAssertThrowsError(try ModelCatalog.apiRequest(base:"http://fcloud.example",key:"x",headers:""))
        let req = try ModelCatalog.apiRequest(base:"https://fixture.invalid/prefix/v1",key:"x",headers:"X-Tenant: desk")
        XCTAssertEqual(req.url?.absoluteString,"https://fixture.invalid/prefix/v1/models")
        XCTAssertEqual(req.value(forHTTPHeaderField:"Authorization"), "Bearer x")
        XCTAssertEqual(req.value(forHTTPHeaderField:"X-Tenant"), "desk")
    }
    func testBothInkEditionsPassContrastChecks() throws {
        let old = InkDesk.shared.edition; defer { InkDesk.shared.edition = old }
        for e in InkEdition.allCases {
            InkDesk.shared.edition = e
            for scheme in [ColorScheme.light, .dark] {
                var env = EnvironmentValues(); env.colorScheme = scheme
                func l(_ c: Color) -> Double { let x = c.resolve(in:env); return Double(0.2126*x.linearRed + 0.7152*x.linearGreen + 0.0722*x.linearBlue) }
                for (a,b) in [(Folio.accent,Folio.wash),(VaultPaper.ink,VaultPaper.canvas),(Folio.letter,Folio.cover),(Folio.coverInk,Folio.letter)] {
                    let x = l(a), y = l(b); XCTAssertGreaterThanOrEqual((max(x,y)+0.05)/(min(x,y)+0.05),4.5)
                }
            }
        }
    }
}
