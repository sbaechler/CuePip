import Observation
import SwiftData
import SwiftUI

enum ThemePreference: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: UI("跟随系统")
        case .light: UI("浅色")
        case .dark: UI("深色")
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// How the 词库 list is ordered. Lives in AppState so it survives tab switches.
enum LibrarySortOrder: String, CaseIterable, Identifiable {
    case recentlyCreated
    case recentlyUpdated
    case dueSoonest
    case alphabetical

    var id: String { rawValue }

    var title: String {
        switch self {
        case .recentlyCreated: UI("最近创建")
        case .recentlyUpdated: UI("最近修改")
        case .dueSoonest: UI("最近到期")
        case .alphabetical: UI("按正面文字")
        }
    }
}

@Observable
final class AppState {
    private let defaults: UserDefaults
    private(set) var views: [StudyLens]
    private(set) var selectedViewID: UUID?
    var currentView: StudyLens? { views.first { $0.id == selectedViewID } }
    private(set) var track: StudyTrack
    var kind: StudyKind { didSet { defaults.set(kind.rawValue, forKey: "study.kind") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.data(forKey: "study.views.v1").flatMap { try? JSONDecoder().decode([StudyLens].self, from: $0) } ?? []
        views = saved
        let current = saved.first { $0.id.uuidString == defaults.string(forKey: "study.view.id") }
        selectedViewID = current?.id
        let category = current?.track ?? StudyTrack(rawValue: defaults.string(forKey: "study.track") ?? "") ?? .all
        track = category
        kind = category.supportsKinds ? (current?.kind ?? StudyKind(rawValue: defaults.string(forKey: "study.kind") ?? "") ?? .all) : .all
    }

    func select(_ category: StudyTrack, view: StudyLens? = nil) {
        selectedViewID = view?.id
        track = view?.track ?? category
        kind = track.supportsKinds ? view?.kind ?? .all : .all
        defaults.set(track.rawValue, forKey: "study.track")
        defaults.set(view?.id.uuidString, forKey: "study.view.id")
        clearFilters()
    }
    func saveView(_ view: StudyLens) {
        if let index = views.firstIndex(where: { $0.id == view.id }) { views[index] = view }
        else { views.append(view) }
        defaults.set(try? JSONEncoder().encode(views), forKey: "study.views.v1")
        select(view.track, view: view)
    }
    /// Replay only after the SwiftData transaction containing these definitions
    /// is durable. Reapplying the same receipt after a crash is idempotent.
    @MainActor func replayViewRestore(in context: ModelContext) {
        guard !context.hasChanges else { return }
        do {
            let entries = try context.fetch(FetchDescriptor<RestoreViewReceipt>(sortBy: [SortDescriptor(\.createdAt)]))
            guard let last = entries.last else { return }
            let decoded = try JSONDecoder().decode([StudyLens].self, from: last.views)
            try WorkspaceCodec.validateViews(decoded)
            if defaults.string(forKey: "study.views.appliedRestore") != last.id.uuidString {
                let previousSelection = currentView
                defaults.set(last.views, forKey: "study.views.v1")
                views = decoded
                if let current = currentView, current != previousSelection { select(current.track, view: current) }
                defaults.set(last.id.uuidString, forKey: "study.views.appliedRestore")
            }
            // Defaults ordinarily flush asynchronously. Retire the durable receipt
            // only after the projection has actually reached the preferences store.
            guard defaults.synchronize() else { return }
            try context.transaction { for entry in entries { context.delete(entry) } }
        } catch { globalErrorMessage = L10n.key(error.localizedDescription) }
    }

    func removeView(_ id: UUID) {
        views.removeAll { $0.id == id }
        defaults.set(try? JSONEncoder().encode(views), forKey: "study.views.v1")
        if selectedViewID == id { select(.all) }
    }
    func classifyNewCard(_ item: MemoryItem) {
        if let tag = currentView?.tag, !tag.isEmpty, !item.tagPaths.contains(tag) { item.tagPaths.append(tag) }
        guard track != .all else { return }
        let inferred = StudyIndex.classify(tags: item.tagPaths, language: item.frontLanguageCode, domain: item.contentDomain).1
        item.tagPaths = StudyIndex.tags(item.tagPaths, track: track, kind: kind == .all ? inferred : kind)
        item.contentDomain = track.supportsKinds ? .language : .knowledge
        if let code = track.language { item.frontLanguageCode = code }
    }
    func includes(_ item: MemoryItem) -> Bool {
        if let view = currentView, !view.tag.isEmpty, !item.tagPaths.contains(where: { TagPath.matches(selected: view.tag, candidate: $0) }) { return false }
        guard track != .all else { return true }
        let classification = StudyIndex.classify(tags: item.tagPaths, language: item.frontLanguageCode, domain: item.contentDomain)
        return classification.0 == track && (!track.supportsKinds || kind == .all || kind == classification.1)
    }
    var selectedTab: AppTab = .dashboard
    var selectedTagPaths: [String] = []
    var tagMatchMode: TagMatchMode = .any
    var preferredExerciseMode: ExerciseMode = .flashcard
    var libraryShelf = LibraryShelf.all
    var librarySearchText: String = ""
    var librarySortOrder: LibrarySortOrder = .recentlyCreated
    var isCommandPalettePresented = false
    var isInboxCapturePresented = false
    var isLibraryEditorPresented = false
    var globalErrorMessage: String?

    func clearFilters() {
        selectedTagPaths = []
        tagMatchMode = .any
    }

    /// Only visible page links opt in: opening an editor, a command or an MCP route
    /// must not inherit a content-transition transaction.
    @MainActor func openPage(_ tab: AppTab, reduceMotion: Bool) {
        guard selectedTab != tab else { return }
        withAnimation(Folio.navigationAnimation(.page, reduced: reduceMotion)) { selectedTab = tab }
    }

    func navigate(to tab: AppTab) {
        selectedTab = tab
        isCommandPalettePresented = false
    }
}

@MainActor
enum RuntimeEnvironment {
    static var isTestHost: Bool {
        let env = ProcessInfo.processInfo.environment
        return env["XCTestConfigurationFilePath"] != nil || env["XCTestBundlePath"] != nil
            || Bundle.allBundles.contains { $0.bundleURL.pathExtension == "xctest" }
    }
}

@MainActor
func makeSharedModelContainer() -> ModelContainer {
    let schema = Schema([
        MemoryItem.self,
        InboxItem.self,
        ReviewEvent.self,
        StudySession.self,
        RestoreViewReceipt.self,
    ])
    let configuration = ModelConfiguration(
        schema: schema,
        isStoredInMemoryOnly: RuntimeEnvironment.isTestHost,
        allowsSave: true,
        groupContainer: .none,
        cloudKitDatabase: .none
    )

    do {
        return try ModelContainer(for: schema, configurations: [configuration])
    } catch {
        fatalError("Failed to create model container: \(error)")
    }
}
