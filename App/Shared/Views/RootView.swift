import SwiftUI
import SwiftData

struct RootView: View {
    @Environment(AppState.self) private var appState

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let railWidth: CGFloat = 96

    @State private var adding = false
    @SceneStorage("folio.navigation.visible") private var navigationVisible = true

    var body: some View {
        workspace
            .sheet(isPresented: Binding(
                get: { appState.isCommandPalettePresented },
                set: { appState.isCommandPalettePresented = $0 }
            )) {
                CommandPaletteView()
            }
            .alert(UI("操作失败"), isPresented: Binding(
                get: { appState.globalErrorMessage != nil },
                set: { if !$0 { appState.globalErrorMessage = nil } }
            )) {
                Button(UI("好"), role: .cancel) { appState.globalErrorMessage = nil }
            } message: {
                Text(appState.globalErrorMessage ?? UI("未知错误"))
            }
    }

    private var workspace: some View {
        HStack(spacing: 0) {
            // Keep the rail at its natural width behind a sliding viewport. Reversing
            // mid-animation never recreates its buttons or compresses their labels.
            FolioRail()
                .frame(width: Self.railWidth)
                .overlay(alignment: .trailing) { Rectangle().fill(VaultPaper.rule).frame(width: 1).accessibilityHidden(true) }
                .frame(width: navigationVisible ? Self.railWidth : 0, alignment: .trailing)
                .clipped()
                .disabled(!navigationVisible)
                .allowsHitTesting(navigationVisible)
                .accessibilityHidden(!navigationVisible)
            NavigationStack {
                // Two measured siblings: a native List/inspector must never scroll underneath the index.
                VStack(spacing: 0) {
                    if [.dashboard, .review, .library].contains(appState.selectedTab) {
                        CollectionStrip().fixedSize(horizontal: false, vertical: true)
                    }
                    ZStack {
                        TabContentView(tab: appState.selectedTab)
                            .id(appState.selectedTab)
                            .transition(reduceMotion ? .identity : .asymmetric(
                                insertion: .opacity.combined(with: .offset(y: 4)), removal: .identity))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(VaultPageBackground())
                }
                .toolbar {
                        ToolbarItem(placement: .primaryAction) {
                            Button { adding.toggle() } label: { Label(UI("添加内容"), systemImage: "plus") }
                                .help(UI("添加内容")).popover(isPresented: $adding) {
                                    AddContentPalette { destination in
                                        adding = false
                                        switch destination {
                                        case .note: appState.selectedTab = .inbox; appState.isInboxCapturePresented = true
                                        case .card: appState.selectedTab = .library; appState.isLibraryEditorPresented = true
                                        case .material: StudyServices.shared.show()
                                        }
                                    }
                                }
                        }
                        if #available(macOS 26, *) {
                            ToolbarItem(placement: .navigation) { railSwitch }
                                .sharedBackgroundVisibility(.hidden)
                        } else {
                            ToolbarItem(placement: .navigation) { railSwitch }
                        }
                    }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .tint(Folio.accent)
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty, urls.allSatisfy(\.isFileURL) else { return false }
            return StudyServices.shared.show(.files(urls))
        }
        .background {
            VaultWindowBackdrop()
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    // AppKit positions navigation items relative to the traffic lights, not our
    // custom rail. Reserve an unpainted gutter BEFORE the control, outside its
    // hit region and outside its material, even while the rail is moving.
    private var railSwitch: some View {
        Button {
            withAnimation(Folio.navigationAnimation(.rail, reduced: reduceMotion)) {
                navigationVisible.toggle()
            }
        } label: {
            Image(systemName: "sidebar.left")
                .font(.system(size: 15, weight: .medium))
                .frame(width: 23, height: 23)
        }
        .buttonStyle(.borderless)
        .padding(.leading, 26)
        .accessibilityLabel(navigationVisible ? UI("收起导航") : UI("展开导航"))
        .help(navigationVisible ? UI("收起导航，专注当前页面") : UI("显示导航"))
    }

}

private struct FolioRail: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppState.self) private var appState
    @Query(filter: #Predicate<InboxItem> { $0.statusRaw != "converted" && $0.statusRaw != "ignored" }) private var pendingNotes: [InboxItem]
    @State private var isDropTargeted = false

    private var pendingInboxCount: Int {
        pendingNotes.count
    }

    @Namespace private var marker
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var hover: AppTab?

    var body: some View {
        VStack(spacing: 8) {
            FolioMark().frame(width: 38, height: 38)
                .accessibilityHidden(false).accessibilityLabel("CuePip")
                .padding(.top, 15).padding(.bottom, 16)
            ForEach(AppTab.allCases) { tab in
                if tab == .inbox {
                    destination(tab)
                        .dropDestination(for: String.self) { strings, _ in captureDroppedText(strings) }
                        isTargeted: { isDropTargeted = $0 }
                } else {
                    destination(tab)
                }
            }
            Spacer(minLength: 12)
            Button { appState.isCommandPalettePresented = true } label: {
                Image(systemName: "command").frame(width: 32, height: 26)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(UI("命令面板")).help(UI("命令面板 (⌘K)"))
            .padding(.bottom, 18)
        }
        .frame(maxWidth: .infinity)
        .frame(maxHeight: .infinity)
        .background(reduceTransparency ? AnyShapeStyle(VaultPaper.canvas) : AnyShapeStyle(.regularMaterial))
    }

    private func destination(_ tab: AppTab) -> some View {
        let current = appState.selectedTab == tab
        return Button {
            guard !current else { return }
            appState.openPage(tab, reduceMotion: reduceMotion)
        } label: {
            VStack(spacing: 4) {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 18, weight: current ? .semibold : .regular))
                    .frame(height: 22)
                Text(L10n.key(tab.title))
                    .font(.system(size: 11, weight: current ? .semibold : .regular))
            }
            .foregroundStyle(current ? Folio.accent : VaultPaper.ink)
            .frame(width: 60, height: 53)
            .contentShape(.rect)
            .background {
                if current {
                    // The selection outline travels with the page marker, not the first responder.
                    RoundedRectangle(cornerRadius: 13).fill(Folio.wash)
                        .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(Folio.accent, lineWidth: 1.5) }
                        .matchedGeometryEffect(id: "current", in: marker)
                } else if hover == tab || (isDropTargeted && tab == .inbox) {
                    RoundedRectangle(cornerRadius: 13).fill(Folio.accent.opacity(0.09))
                }
            }
            .overlay(alignment: .topTrailing) {
                if tab == .inbox, pendingInboxCount > 0 {
                    Text(pendingInboxCount > 99 ? "99+" : pendingInboxCount.formatted())
                        .font(.system(size: 9, weight: .bold)).monospacedDigit()
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .foregroundStyle(VaultPaper.onInk)
                        .background(VaultPaper.ink, in: Capsule())
                }
            }
        }
        .buttonStyle(.plain)
        .onHover { isOver in if isOver { hover = tab } else if hover == tab { hover = nil } }
        .accessibilityLabel(L10n.key(tab.title))
        .accessibilityValue(tab == .inbox && pendingInboxCount > 0 ? UI("\(pendingInboxCount) 条待整理") : "")
        .accessibilityAddTraits(current ? .isSelected : [])
        .help(L10n.key(tab.title))
    }

    private func captureDroppedText(_ strings: [String]) -> Bool {
        let values = strings
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !values.isEmpty else { return false }
        for value in values {
            let sourceURL = URL(string: value).flatMap {
                $0.scheme == "http" || $0.scheme == "https" ? $0.absoluteString : nil
            }
            modelContext.insert(InboxItem(rawText: value, sourceURL: sourceURL))
        }
        do {
            try modelContext.save()
            appState.selectedTab = .inbox
            return true
        } catch {
            modelContext.rollback()
            appState.globalErrorMessage = L10n.key(error.localizedDescription)
            return false
        }
    }
}

private struct TabContentView: View {
    let tab: AppTab

    var body: some View {
        switch tab {
        case .dashboard:
            DashboardView()
        case .inbox:
            InboxView()
        case .library:
            LibraryView()
        case .review:
            ReviewHubView()
        case .stats:
            StatsView()
        }
    }
}
