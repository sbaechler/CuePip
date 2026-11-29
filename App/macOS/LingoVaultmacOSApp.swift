import SwiftUI
import SwiftData

@main
struct LingoVaultmacOSApp: App {
    @NSApplicationDelegateAdaptor(StudyServices.self) private var delegate
    @State private var appState: AppState
    @State private var settingsStore: SettingsStore
    private let modelContainer: ModelContainer
    init() {
        let state = AppState(), settings = SettingsStore(), database = makeSharedModelContainer()
        if !RuntimeEnvironment.isTestHost { state.replayViewRestore(in: database.mainContext) }
        _appState = State(initialValue: state); _settingsStore = State(initialValue: settings); modelContainer = database
        let bridge = StudyServices.shared
        bridge.settings = settings; bridge.state = state; bridge.database = database
    }

    var body: some Scene {
        WindowGroup(id:"workspace") {
            RootView()
                .background(MCPWindowAnchor().frame(width:0,height:0))
                .environment(appState)
                .environment(settingsStore)
                .environment(\.locale, settingsStore.interfaceLanguage.locale)
                .preferredColorScheme(settingsStore.themePreference.colorScheme)
                .task { await settingsStore.loadStoredAPIKeyIfNeeded() }
                .frame(
                    minWidth: CGFloat(AppWindowLayout.macMinimum.width),
                    minHeight: CGFloat(AppWindowLayout.macMinimum.height)
                )
        }
        .windowToolbarStyle(.unified)
        .defaultSize(
            width: CGFloat(AppWindowLayout.macDefault.width),
            height: CGFloat(AppWindowLayout.macDefault.height)
        )
        .modelContainer(modelContainer)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(UI("记录到收件箱")) {
                    appState.selectedTab = .inbox
                    appState.isInboxCapturePresented = true
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])

                Button(UI("新建卡片")) {
                    appState.selectedTab = .library
                    appState.isLibraryEditorPresented = true
                }
                .keyboardShortcut("n", modifiers: .command)
            }

            CommandMenu(UI("操作")) {
                Button(UI("制卡工作室")) { StudyServices.shared.show() }
                    .keyboardShortcut("i", modifiers: [.command, .shift])
                Button(UI("命令面板")) {
                    appState.isCommandPalettePresented = true
                }
                .keyboardShortcut("k", modifiers: .command)

                Divider()

                Button(UI("开始复习")) {
                    appState.selectedTab = .review
                    appState.preferredExerciseMode = .flashcard
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            }
        }

        Settings {
            SettingsView()
                .background {
                    VaultWindowBackdrop()
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                }
                .environment(settingsStore)
                .environment(\.locale, settingsStore.interfaceLanguage.locale)
                // Also required by ImportExportView, which Settings presents as a sheet:
                // a missing @Environment(AppState.self) is a runtime crash, not a warning.
                .environment(appState)
                .task { await settingsStore.loadStoredAPIKeyIfNeeded() }
                .frame(minWidth: 720, minHeight: 520)
                .modelContainer(modelContainer)
        }
    }
}
