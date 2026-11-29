import AppKit
import NaturalLanguage
import SwiftData
import SwiftUI

struct ReviewHubView: View {
  @Environment(AppState.self) private var appState
  @Environment(SettingsStore.self) private var settingsStore
  @Query(sort: \MemoryItem.updatedAt, order: .reverse) private var items: [MemoryItem]

  @State private var showingTagFilter = false
  @Namespace private var modeMarker
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  /// Bound straight to shared state rather than mirrored into local `@State`. A local
  /// copy synced only in `onAppear` silently dropped ⌘⇧R and the command palette's mode
  /// commands whenever the 复习 tab was already open, and then wrote the stale value
  /// back over the requested one.
  private var selectedMode: ExerciseMode { appState.preferredExerciseMode }

  private var modeSelection: Binding<ExerciseMode> {
    Binding(
      get: { appState.preferredExerciseMode },
      set: { appState.preferredExerciseMode = $0 }
    )
  }

  private var allTags: [String] {
    Array(Set(items.flatMap(\.normalizedTags))).sorted()
  }

  private var filteredItems: [MemoryItem] {
    items.filter(appState.reviewScopeFilter())
  }

  var body: some View {
    let scopedItems = filteredItems
    // The query-owning parent observes every field used by the exact revision.
    // Child-only invalidations (typing, revealing an answer) reuse this instance.
    let revision = ReviewLibraryRevision(snapshots: scopedItems.lazy.map(\.snapshot))
    let summary = ReviewWorkspacePresenter.makeSummary(
      items: scopedItems, reviewCount: \.reviewCount, dueAt: \.dueAt,
      selectedTagPaths: appState.selectedTagPaths,
      matchMode: appState.tagMatchMode,
      mode: selectedMode
    )

    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        controlStrip(summary)

        switch selectedMode {
        case .flashcard:
          FlashcardSessionView(
            items: scopedItems,
            revision: revision,
            summary: summary,
            onAdjustFilter: { showingTagFilter = true },
            onCapture: captureContent,
            onOpenLibrary: openLibrary
          )
        default:
          ExercisesHubView(
            items: scopedItems,
            revision: revision,
            mode: selectedMode,
            settingsStore: settingsStore,
            summary: summary,
            onClearFilter: { appState.clearFilters() },
            onCapture: captureContent,
            onOpenLibrary: openLibrary
          )
        }
      }
      .padding(.horizontal, 32).padding(.vertical, 22)
      .frame(maxWidth: 1080, alignment: .leading)
      .frame(maxWidth: .infinity)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(VaultPageBackground())
    .navigationTitle(UI("复习"))
    .sheet(isPresented: $showingTagFilter) {
      NavigationStack {
        TagFilterSheet(allTags: allTags)
      }
    }
  }

  private func captureContent() {
    appState.selectedTab = .inbox
    appState.isInboxCapturePresented = true
  }

  private func openLibrary() {
    appState.selectedTab = .library
    appState.isLibraryEditorPresented = true
  }

  private func controlStrip(_ summary: ReviewWorkspaceSummary) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .center) {
        FolioHeading(title: UI("复习台"), detail: UI("练习方式 · \(ExerciseMode.allCases.count) 种"))
        Spacer()
        Button { showingTagFilter = true } label: {
          Label(summary.selectedTagCount == 0 ? UI("全部卡片") : UI("\(summary.selectedTagCount) 个标签 · \(appState.tagMatchMode == .any ? UI("任一匹配") : UI("全部匹配"))"), systemImage: "line.3.horizontal.decrease")
            .lineLimit(1)
        }
        .buttonStyle(VaultGlassButtonStyle())
        .help(UI("调整复习范围"))
      }
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 3) {
          ForEach(ExerciseMode.allCases, id: \.self) { mode in
            Button { modeSelection.wrappedValue = mode } label: {
              Text(L10n.key(mode.displayName))
                .font(.system(size: 13, weight: selectedMode == mode ? .semibold : .regular))
                .padding(.horizontal, 14).padding(.vertical, 7)
                .foregroundStyle(selectedMode == mode ? VaultPaper.onInk : VaultPaper.ink)
                .background {
                  if selectedMode == mode {
                    Capsule().fill(VaultPaper.ink)
                      .matchedGeometryEffect(id: "mode", in: modeMarker)
                  }
                }
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .help(selectedMode == mode ? L10n.key(summary.modeSubtitle) : UI("切换到") + L10n.key(mode.displayName))
            .accessibilityAddTraits(selectedMode == mode ? .isSelected : [])
          }
        }
        .padding(3).background(Folio.wash.opacity(0.72), in: Capsule()).fixedSize()
        .animation(reduceMotion ? nil : Folio.motion, value: selectedMode)
        Picker(UI("练习模式"), selection: modeSelection) {
          ForEach(ExerciseMode.allCases, id: \.self) { mode in Text(L10n.key(mode.displayName)).tag(mode) }
        }.pickerStyle(.menu)
      }
      
      if selectedMode != .flashcard {
        Text(UI("\(summary.dueCount) 张待复习 · \(summary.newCount) 张新卡 · 共 \(summary.totalCount) 张"))
          .font(LingoVaultType.metadata.monospacedDigit())
          .foregroundStyle(.secondary)
      }

      if !appState.selectedTagPaths.isEmpty {
        FlowTagList(tags: appState.selectedTagPaths) { tag in
          appState.selectedTagPaths.removeAll { $0 == tag }
        }
      }

      Divider()
    }
  }
}

/// An order-independent, exact revision of the cards currently in Review's scope.
///
/// Count plus `max(updatedAt)` is not a revision: two equal-sized tag filters can share
/// the same newest card while every other card differs, and an import can change content
/// while preserving timestamps. Keeping the full value snapshots makes membership,
/// prompt, tag and scheduling changes observable without relying on timestamp discipline.
/// These helpers are internal so AppTests can lock down the cross-window edge cases.
struct ReviewItemFingerprint: Hashable, Sendable {
  let id: UUID
  let frontText: String
  let backText: String
  let cardKind: CardKind
  let contentDomain: ContentDomain
  let frontLanguageCode: String?
  let backLanguageCode: String?
  let contextText: String?
  let notes: String?
  let phonetic: String?
  let tagPaths: [String]
  let source: String
  let isFavorite: Bool
  let createdAt: Date
  let updatedAt: Date
  let dueAt: Date?
  let stabilityBits: UInt64?
  let difficultyBits: UInt64?
  let scheduledDays: Int
  let elapsedDays: Int
  let reviewCount: Int
  let lapseCount: Int
  let lastReviewedAt: Date?

  init(_ snapshot: MemoryItemSnapshot) {
    id = snapshot.id
    frontText = snapshot.frontText
    backText = snapshot.backText
    cardKind = snapshot.cardKind
    contentDomain = snapshot.contentDomain
    frontLanguageCode = snapshot.frontLanguageCode
    backLanguageCode = snapshot.backLanguageCode
    contextText = snapshot.contextText
    notes = snapshot.notes
    phonetic = snapshot.phonetic
    tagPaths = snapshot.tagPaths
    source = snapshot.source
    isFavorite = snapshot.isFavorite
    createdAt = snapshot.createdAt
    updatedAt = snapshot.updatedAt
    dueAt = snapshot.dueAt
    // Compare floating-point state by representation. `Double.nan != Double.nan`, which
    // would otherwise make an imported NaN look like a fresh edit on every render.
    stabilityBits = snapshot.stability?.bitPattern
    difficultyBits = snapshot.difficulty?.bitPattern
    scheduledDays = snapshot.scheduledDays
    elapsedDays = snapshot.elapsedDays
    reviewCount = snapshot.reviewCount
    lapseCount = snapshot.lapseCount
    lastReviewedAt = snapshot.lastReviewedAt
  }
}

final class ReviewLibraryRevision: Equatable, Sendable {
  static func == (lhs: ReviewLibraryRevision, rhs: ReviewLibraryRevision) -> Bool {
    lhs === rhs || lhs.itemOccurrences == rhs.itemOccurrences
  }

  let itemOccurrences: [ReviewItemFingerprint: Int]

  init<S: Sequence>(snapshots: S) where S.Element == MemoryItemSnapshot {
    itemOccurrences = snapshots.reduce(into: [:]) { result, snapshot in
      result[ReviewItemFingerprint(snapshot), default: 0] += 1
    }
  }

}

enum ReviewAsyncResultGate {
  /// Async work may publish only while the exact card it was requested for is still in
  /// the active Review scope. Identity alone is insufficient because import-overwrite
  /// deliberately preserves the card UUID while replacing its authored content.
  static func accepts(
    requested: MemoryItemSnapshot,
    live: MemoryItemSnapshot?
  ) -> Bool {
    guard let live else { return false }
    return ReviewItemFingerprint(live) == ReviewItemFingerprint(requested)
  }
}

enum ReviewQuestionUpdatePolicy {
  /// A changed/removed current card invalidates its answer and feedback. Any in-flight
  /// work is also restarted when the scoped library changes, so a filter transition can
  /// never let a task from the previous queue publish into the new one.
  static func shouldRestartQuestion(
    requested: MemoryItemSnapshot?,
    live: MemoryItemSnapshot?,
    hasOutstandingWork: Bool
  ) -> Bool {
    hasOutstandingWork
      || requested.map { !ReviewAsyncResultGate.accepts(requested: $0, live: live) } == true
  }
}

private struct FlashcardSessionView: View {
  @Environment(AppState.self) private var appState
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.modelContext) private var modelContext

  let items: [MemoryItem]
  let revision: ReviewLibraryRevision
  let summary: ReviewWorkspaceSummary
  let onAdjustFilter: () -> Void
  let onCapture: () -> Void
  let onOpenLibrary: () -> Void

  @State private var queueIDs: [UUID] = []
  @State private var itemIndex: [UUID: MemoryItem] = [:]
  @State private var currentIndex = 0
  @State private var showingAnswer = false
  @State private var completedItemIDs: Set<UUID> = []
  @State private var savingItemID: UUID?
  /// Baseline for the card currently being recalled. Import-overwrite keeps UUIDs, so
  /// identity alone cannot decide whether a revealed answer is still safe to show.
  @State private var displayedItemSnapshot: MemoryItemSnapshot?
  @State private var visibleError: ReviewFailure?

  private var currentItem: MemoryItem? {
    guard queueIDs.indices.contains(currentIndex) else { return nil }
    return itemIndex[queueIDs[currentIndex]]
  }

  private var sessionTotal: Int {
    completedItemIDs.count + queueIDs.count
  }

  private var progressLabel: String {
    guard sessionTotal > 0 else { return "0 / 0" }
    let position = queueIDs.isEmpty ? completedItemIDs.count : completedItemIDs.count + 1
    return "\(position) / \(sessionTotal)"
  }

  private var progressValue: Double {
    guard sessionTotal > 0 else { return 0 }
    return Double(completedItemIDs.count) / Double(sessionTotal)
  }

  var body: some View {
    Group {
      if let item = currentItem {
        VStack(alignment: .leading, spacing: 22) {
          ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 26) {
              studyCard(item).frame(minWidth: 440, maxWidth: .infinity)
              journal.frame(width: 186)
            }
            VStack(alignment: .leading, spacing: 22) { studyCard(item); journal }
          }

          if showingAnswer {
            if let context = item.contextText, !context.isEmpty, context != item.backText {
              ReviewInfoBlock(title: UI("上下文"), text: context)
            }
            if let notes = item.notes, !notes.isEmpty { ReviewInfoBlock(title: UI("笔记"), text: notes) }
          }
        }
      } else if !completedItemIDs.isEmpty {
        VStack(spacing: 16) {
          FolioSeal()
          Text(UI("本轮复习完成")).font(.system(size: 28, weight: .semibold))
          Text(UI("已记录 \(completedItemIDs.count) 张卡片的评分。"))
            .font(LingoVaultType.body).foregroundStyle(.secondary)
          HStack(spacing: 10) {
            Button(UI("回到今天")) { appState.openPage(.dashboard, reduceMotion: reduceMotion) }
              .buttonStyle(VaultGlassButtonStyle(prominent: true))
            if summary.newCount + summary.dueCount > 0 {
              Button(UI("再练一轮")) { completedItemIDs.removeAll(); rebuildQueue() }
                .buttonStyle(VaultGlassButtonStyle())
            }
          }
        }
        .frame(maxWidth: .infinity, minHeight: 305)
        .vaultStudySheet()
      } else {
        ContentUnavailableView {
          Label(
            UI("当前没有可复习卡片"),
            systemImage: "checkmark.circle"
          )
        } description: {
          Text(UI("系统会先展示到期卡，再补新卡。调整标签筛选可切换训练范围。"))
        } actions: {
          if summary.selectedTagCount == 0 {
            HStack(spacing: 8) {
              Button(UI("记录内容"), action: onCapture)
                .buttonStyle(.borderedProminent)
              Button(UI("新建卡片"), action: onOpenLibrary)
            }
          } else {
            Button(UI("调整筛选范围")) { onAdjustFilter() }
          }
        }
        .frame(maxWidth: .infinity, minHeight: 320)
      }
    }
    .onAppear(perform: rebuildQueue)
    .onChange(of: revision) { _, _ in
      rebuildQueue()
    }
    .alert(item: $visibleError) { failure in
      Alert(
        title: Text(failure.title),
        message: Text(failure.message),
        dismissButton: .default(Text(UI("好")))
      )
    }
  }

  private var journal: some View {
    VStack(alignment: .leading, spacing: 12) {
      Label(UI("本轮记录"), systemImage: "list.bullet.rectangle")
        .font(LingoVaultType.bodyEmphasized).foregroundStyle(Folio.accent)
      HStack(alignment: .lastTextBaseline, spacing: 5) {
        Text(completedItemIDs.count.formatted())
          .font(.system(size: 41, weight: .medium, design: .serif))
          .contentTransition(.numericText()).monospacedDigit()
        Text(UI("/ \(sessionTotal) 张已完成")).font(LingoVaultType.metadata).foregroundStyle(.secondary)
      }
      .accessibilityElement(children: .combine)
      ReviewProgressBar(progress: progressValue)
      Divider().padding(.vertical, 4)
      FolioLedgerLine(title: UI("到期"), value: summary.dueCount.formatted())
      FolioLedgerLine(title: UI("新卡"), value: summary.newCount.formatted())
      FolioLedgerLine(title: UI("范围内卡片"), value: summary.totalCount.formatted())
    }
    .foregroundStyle(VaultPaper.ink)
    .animation(reduceMotion ? nil : Folio.motion, value: completedItemIDs.count)
    .padding(.top, 12)
  }

  private func studyCard(_ item: MemoryItem) -> some View {
    VStack(spacing: 0) {
      HStack(spacing: 10) {
        Image(systemName: item.isFavorite ? "bookmark.fill" : "rectangle.portrait")
          .accessibilityLabel(item.isFavorite ? UI("已收藏") : UI("索引卡"))
        Text(progressLabel).font(Folio.smallCaps).accessibilityLabel(UI("本轮进度 \(progressLabel)"))
        Spacer()
        if showingAnswer {
          Button { showingAnswer = false } label: { Label(UI("隐藏答案"), systemImage: "arrow.uturn.backward") }
            .buttonStyle(.plain).keyboardShortcut(.space, modifiers: [])
        } else {
          Text(L10n.key(item.cardKind.displayName))
          Circle().fill(Folio.accent.opacity(0.6)).frame(width: 3, height: 3)
          Text(item.reviewCount == 0 ? UI("新卡") : UI("到期卡"))
        }
      }
      .font(LingoVaultType.metadata).foregroundStyle(Folio.accent)
      .padding(.horizontal, 24).padding(.vertical, 15)
      Rectangle().fill(VaultPaper.rule).frame(height: 1)
      FlashcardStage(item: item, showingAnswer: showingAnswer)
        .contentShape(Rectangle())
        .onTapGesture { showingAnswer.toggle() }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: showingAnswer ? UI("隐藏答案") : UI("显示答案")) { showingAnswer.toggle() }

      Rectangle().fill(VaultPaper.rule).frame(height: 1)
      Group {
        if !showingAnswer {
          HStack {
            Label(UI("主动回忆"), systemImage: "lightbulb")
              .font(LingoVaultType.metadata).foregroundStyle(.secondary)
            Spacer()
            Button { showingAnswer = true } label: {
              HStack(spacing: 11) { Text(UI("显示答案")); Text("␣").accessibilityHidden(true) }
            }
            .keyboardShortcut(.space, modifiers: [])
            .buttonStyle(VaultGlassButtonStyle(prominent: true)).controlSize(.large)
            .help(UI("翻转卡片（空格）"))
          }
        } else {
          HStack(spacing: 6) {
            ForEach(FlashcardRating.allCases, id: \.self) { rating in
              let interval = intervalLabel(for: item, rating: rating)
              Button { apply(rating: rating, to: item) } label: {
                HStack(spacing: 5) {
                  Image(systemName: ratingSymbol(for: rating))
                  Text(L10n.key(rating.displayName))
                  Text(interval).font(Folio.smallCaps)
                    .foregroundStyle(.secondary).accessibilityHidden(true)
                }.frame(maxWidth: .infinity)
              }
              .buttonStyle(VaultGlassButtonStyle()).controlSize(.regular)
              .keyboardShortcut(ratingShortcut(for: rating), modifiers: [])
              .disabled(savingItemID != nil)
              .help(UI("下次复习：\(interval) · 快捷键 \(ratingShortcutLabel(for: rating))"))
              .accessibilityHint(UI("下次复习：\(interval) · 快捷键 \(ratingShortcutLabel(for: rating))"))
            }
          }
        }
      }
      .frame(minHeight: 32).padding(.horizontal, 18).padding(.vertical, 12)
    }
    .vaultStudySheet()
    .background {
      // A still paper edge denotes another card, not a second interactive surface.
      if queueIDs.count > 1 {
        RoundedRectangle(cornerRadius: 14).fill(Folio.wash)
          .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(VaultPaper.rule) }
          .padding(.horizontal, 6).offset(y: 5).accessibilityHidden(true)
      }
    }
    .padding(.bottom, 5)
  }

  private func rebuildQueue() {
    let previousID = currentItem?.id
    let previousSnapshot = displayedItemSnapshot
    itemIndex = items.reduce(into: [:]) { index, item in
      index[item.id] = item
    }
    completedItemIDs.formIntersection(Set(itemIndex.keys))
    queueIDs = FlashcardQueueBuilder.makeQueue(
      from: items.map(\.snapshot),
      selectedTagPaths: [],
      matchMode: .any
    )
    .map(\.id)
    .filter { !completedItemIDs.contains($0) }

    if let previousID, let newIndex = queueIDs.firstIndex(of: previousID) {
      currentIndex = newIndex
    } else if currentIndex >= queueIDs.count {
      currentIndex = max(0, queueIDs.count - 1)
    }

    // Changing the filter can swap in a different card at the same index. Carrying
    // `showingAnswer` across would reveal an unattempted card's answer and expose the
    // rating buttons, letting the user grade a card they never recalled.
    let displayedID = queueIDs.indices.contains(currentIndex) ? queueIDs[currentIndex] : nil
    let displayedSnapshot = displayedID.flatMap { itemIndex[$0]?.snapshot }
    let displayedCardChanged = previousSnapshot.map {
      !ReviewAsyncResultGate.accepts(requested: $0, live: displayedSnapshot)
    } ?? (displayedSnapshot != nil)
    if savingItemID == nil, displayedID != previousID || displayedCardChanged {
      showingAnswer = false
    }
    displayedItemSnapshot = displayedSnapshot
  }

  private func apply(rating: FlashcardRating, to item: MemoryItem) {
    guard
      savingItemID == nil,
      currentItem?.id == item.id,
      !completedItemIDs.contains(item.id)
    else {
      return
    }

    savingItemID = item.id
    defer { savingItemID = nil }

    do {
      try ReviewPersistence.saveReview(
        item: item,
        mode: .flashcard,
        rating: rating,
        isCorrect: rating != .again,
        responseText: nil,
        responseTime: nil,
        feedbackSummary: nil,
        context: modelContext
      )
      completedItemIDs.insert(item.id)
      queueIDs.removeAll { $0 == item.id }
      currentIndex = min(currentIndex, max(0, queueIDs.count - 1))
      showingAnswer = false
      displayedItemSnapshot = currentItem?.snapshot
    } catch {
      visibleError = ReviewFailure.persistence(error)
    }
  }

  private func intervalLabel(for item: MemoryItem, rating: FlashcardRating) -> String {
    let now = Date.now
    let next = ReviewTuning.schedule(item.snapshot, rating, now: now)
    guard let due = next.dueAt else { return "" }
    if next.scheduledDays == 0 {
      return UI("\(Int((due.timeIntervalSince(now) / 60).rounded())) 分钟")
    }
    let calendar = Calendar.current
    let days = max(0, calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                              to: calendar.startOfDay(for: due)).day ?? next.scheduledDays)
    return days == 0 ? UI("今天") : UI("\(days) 天")
  }

  private func ratingShortcut(for rating: FlashcardRating) -> KeyEquivalent {
    switch rating {
    case .again: "1"
    case .hard: "2"
    case .good: "3"
    case .easy: "4"
    }
  }

  private func ratingShortcutLabel(for rating: FlashcardRating) -> String {
    switch rating {
    case .again: "1"
    case .hard: "2"
    case .good: "3"
    case .easy: "4"
    }
  }

  private func ratingSymbol(for rating: FlashcardRating) -> String {
    switch rating {
    case .again: "arrow.counterclockwise"
    case .hard: "exclamationmark"
    case .good: "checkmark"
    case .easy: "sparkles"
    }
  }
}

private struct FlashcardStage: View {
  let item: MemoryItem
  let showingAnswer: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var leaf: AnyTransition {
    reduceMotion ? .identity : .asymmetric(
      insertion: .modifier(active: FolioLeafPose(angle: -9, lift: 7, alpha: 0),
                           identity: FolioLeafPose(angle: 0, lift: 0, alpha: 1)),
      removal: .opacity)
  }

  var body: some View {
    VStack(spacing: 14) {
      Text(item.frontText)
        .font(.system(size: item.frontText.count > 40 ? 29 : 48, weight: .medium, design: .serif))
        .foregroundStyle(VaultPaper.ink).textSelection(.enabled)
      if showingAnswer {
        Text(item.backText.isEmpty ? UI("尚未填写背面") : item.backText)
          .font(.system(size: 18, weight: .medium)).foregroundStyle(Folio.accent)
          .textSelection(.enabled).transition(leaf)
      } else if let phonetic = item.phonetic, !phonetic.isEmpty {
        Text(phonetic).font(.system(size: 15)).foregroundStyle(.secondary).transition(leaf)
      }
    }
    .id(item.id)
    .transition(leaf)
    .multilineTextAlignment(.center)
    .padding(22).frame(maxWidth: .infinity, minHeight: 194)
    .animation(reduceMotion ? nil : Folio.motion, value: showingAnswer)
    .animation(reduceMotion ? nil : Folio.motion, value: item.id)
  }
}

private struct FolioLeafPose: ViewModifier {
  var angle: Double
  var lift: CGFloat
  var alpha: Double
  func body(content: Content) -> some View {
    content.rotation3DEffect(.degrees(angle), axis: (x: 1, y: 0, z: 0), anchor: .top)
      .offset(y: lift).opacity(alpha)
  }
}

private struct ExercisesHubView: View {
  @Environment(\.modelContext) private var modelContext

  let items: [MemoryItem]
  let revision: ReviewLibraryRevision
  let mode: ExerciseMode
  let settingsStore: SettingsStore
  let summary: ReviewWorkspaceSummary
  let onClearFilter: () -> Void
  let onCapture: () -> Void
  let onOpenLibrary: () -> Void

  @StateObject private var ttsService = TTSService()
  @FocusState private var answerIsFocused: Bool
  @State private var currentItemID: UUID?
  @State private var itemIndex: [UUID: MemoryItem] = [:]
  @State private var availableItemIDs: [UUID] = []
  /// Cards already graded this round. Without it, 下一题 could re-serve the same card
  /// and each submission multiplied its interval until it pinned at the 100-year cap.
  @State private var completedItemIDs: Set<UUID> = []
  /// Cloze prompts precomputed per refresh — see `refreshItems`.
  @State private var clozePrompts: [UUID: String] = [:]
  @State private var answerText = ""
  @State private var feedbackText = ""
  @State private var feedbackIsCorrect: Bool?
  @State private var generatedSentence: String?
  @State private var startTime = Date()
  @State private var isSubmitting = false
  @State private var isCheckingWithAI = false
  @State private var submittedItemID: UUID?
  @State private var questionToken = UUID()
  /// Exact card value shown when this question began. Async work and user answers are
  /// valid only while the live card still matches it.
  @State private var questionSnapshot: MemoryItemSnapshot?
  @State private var checkTask: Task<Void, Never>?
  @State private var contextGenerationTask: Task<Void, Never>?
  @State private var visibleError: ReviewFailure?

  private let aiService = AIService()

  private var currentItem: MemoryItem? {
    guard let currentItemID else { return nil }
    return itemIndex[currentItemID]
  }

  var body: some View {
    Group {
      if let item = currentItem {
        VStack(alignment: .leading, spacing: 12) {
          HStack(spacing: 8) {
            Text(L10n.key(summary.modeTitle))
              .font(LingoVaultType.sectionTitle)
              .foregroundStyle(LingoVaultTheme.textPrimary)
            ReviewBadge(
              title: L10n.key(item.cardKind.displayName), tint: VaultPaper.ink.opacity(0.14))
            ReviewBadge(title: L10n.key(item.contentDomain.displayName), tint: LingoVaultTheme.mutedFill)

            Spacer()

            if submittedItemID == item.id, feedbackIsCorrect != nil {
              Label(UI("已记录"), systemImage: "checkmark.circle.fill")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(
                  feedbackIsCorrect == false
                    ? LingoVaultTheme.accentOrange : LingoVaultTheme.accentGreen)
            }
          }

          ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 12) {
              promptPane(for: item)
                .frame(minWidth: 280)
              responsePane(for: item)
                .frame(minWidth: 300)
            }

            VStack(alignment: .leading, spacing: 12) {
              promptPane(for: item)
              responsePane(for: item)
            }
          }
        }
      } else {
        ContentUnavailableView {
          Label(
            completedItemIDs.isEmpty ? UI("没有适合当前模式的卡片") : UI("本轮练习完成"),
            systemImage: completedItemIDs.isEmpty ? "text.badge.xmark" : "checkmark.circle"
          )
        } description: {
          Text(exerciseEmptyDescription)
        } actions: {
          if completedItemIDs.isEmpty {
            if summary.selectedTagCount == 0 {
              HStack(spacing: 8) {
                Button(UI("记录内容"), action: onCapture)
                  .buttonStyle(.borderedProminent)
                Button(UI("新建卡片"), action: onOpenLibrary)
              }
            } else {
              Button(UI("清除筛选")) { onClearFilter() }
            }
          } else {
            Button(UI("再练一轮")) { completedItemIDs = []; refreshItems() }
          }
        }
        .frame(maxWidth: .infinity, minHeight: 320)
      }
    }
    .onAppear { refreshItems() }
    .onChange(of: revision) { _, _ in
      handleLibraryRevisionChange()
    }
    .onChange(of: mode) { _, _ in
      cancelOutstandingTasks()
      currentItemID = nil
      // A new mode is a new round: the same cards are worth practising a different way.
      completedItemIDs = []
      refreshItems()
    }
    .onDisappear {
      cancelOutstandingTasks()
    }
    .alert(item: $visibleError) { failure in
      Alert(
        title: Text(failure.title),
        message: Text(failure.message),
        dismissButton: .default(Text(UI("好")))
      )
    }
  }

  private func promptPane(for item: MemoryItem) -> some View {
    ReviewSurface() {
      VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 8) {
          Text(UI("题面"))
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(LingoVaultTheme.textMuted)

          if mode == .contextFill, contextGenerationTask != nil {
            ProgressView()
              .controlSize(.small)
              .accessibilityLabel(UI("正在生成填空题"))
          }
        }

        prompt(for: item)
          .font(.system(size: 20, weight: .semibold))
          .foregroundStyle(LingoVaultTheme.textPrimary)
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)

        // Only after grading. Context is supposed to be a hint, but a card whose context
        // happens to equal its answer would otherwise hand the answer to the user.
        if let contextText = item.contextText,
          !contextText.isEmpty,
          mode != .contextFill,
          submittedItemID == item.id {
          ReviewInfoBlock(title: UI("上下文"), text: contextText)
            .lineLimit(3)
        }
      }
      .frame(maxWidth: .infinity, minHeight: 205, alignment: .topLeading)
    }
  }

  private func responsePane(for item: MemoryItem) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      ReviewSurface() {
        VStack(alignment: .leading, spacing: 12) {
          Text(UI("你的回答"))
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(LingoVaultTheme.textMuted)

          TextField(UI("输入你的答案"), text: $answerText, axis: .vertical)
            .textFieldStyle(.roundedBorder)
            .font(LingoVaultType.body)
            .lineLimit(4)
            .focused($answerIsFocused)
            .disabled(submittedItemID == item.id || isSubmitting)
            .accessibilityLabel(UI("你的回答"))

          if isBlockedOnAIConfiguration {
            Label(
              UI("自由表达需要 AI 批改。请先配置 AI 服务。"),
              systemImage: "exclamationmark.triangle"
            )
            .font(LingoVaultType.metadata)
            .foregroundStyle(LingoVaultTheme.accentOrange)
          }
        }
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
      }

      HStack(spacing: 8) {
        if mode == .dictation {
          Button {
            if ttsService.isSpeaking {
              ttsService.stop()
            } else {
              ttsService.speak(
                item.frontText,
                languageCode: ReviewLanguageResolver.languageCode(for: item, text: item.frontText),
                rate: Float(settingsStore.ttsRate)
              )
            }
          } label: {
            Label(
              ttsService.isSpeaking ? UI("停止") : UI("播放"),
              systemImage: ttsService.isSpeaking ? "stop.fill" : "speaker.wave.2.fill"
            )
          }
          .buttonStyle(.bordered)
          .help(ttsService.isSpeaking ? UI("停止播放") : UI("播放听写内容"))
        }

        Button {
          submit(item: item)
        } label: {
          if isSubmitting {
            HStack(spacing: 6) {
              ProgressView().controlSize(.small)
              Text(isCheckingWithAI ? UI("批改中") : UI("保存中"))
            }
          } else {
            Label(
              submittedItemID == item.id ? UI("已记录") : L10n.key(summary.primaryActionTitle),
              systemImage: submittedItemID == item.id ? "checkmark.circle.fill" : "checkmark"
            )
          }
        }
        .buttonStyle(.borderedProminent)
        .keyboardShortcut(.return, modifiers: [.command])
        .disabled(!canSubmit(item: item))
        .help(
          isBlockedOnAIConfiguration
            ? UI("自由表达需要先在设置中配置 AI 批改")
            : UI("提交回答（Command-Return）")
        )

        Button {
          selectNextItem()
        } label: {
          Label(UI("下一题"), systemImage: "arrow.right")
        }
        .buttonStyle(.bordered)
        .keyboardShortcut(.rightArrow, modifiers: [.command])
        .disabled(isSubmitting)
        .help(UI("切换下一题（Command-右方向键）"))
      }
      .controlSize(.regular)

      if !feedbackText.isEmpty {
        Divider()
        Label {
          Text(feedbackText)
            .font(LingoVaultType.body)
            .foregroundStyle(LingoVaultTheme.textPrimary)
            .textSelection(.enabled)
        } icon: {
          Image(
            systemName: feedbackIsCorrect == true
              ? "checkmark.circle.fill" : "exclamationmark.circle.fill"
          )
          .foregroundStyle(
            feedbackIsCorrect == true ? LingoVaultTheme.accentGreen : LingoVaultTheme.accentOrange)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
      }
    }
    .frame(maxWidth: .infinity, alignment: .topLeading)
  }

  @ViewBuilder
  private func prompt(for item: MemoryItem) -> some View {
    switch mode {
    case .typedRecall:
      Text(item.frontText)
    case .contextFill:
      Text(generatedSentence ?? contextPrompt(for: item.snapshot))
    case .dictation:
      Text(UI("点击播放，听写你听到的内容。"))
    case .freeResponse:
      Text(item.frontText)
    case .flashcard:
      EmptyView()
    }
  }

  private func contextPrompt(for item: MemoryItemSnapshot) -> String {
    clozePrompts[item.id] ?? clozePrompt(for: item) ?? UI("根据卡片线索补全内容：_____")
  }

  /// The first source that yields a real blank, or `nil` if none can.
  private func clozePrompt(for item: MemoryItemSnapshot) -> String? {
    let answer = contextFillAnswer(for: item)
    let sources = [item.frontText, item.backText, item.contextText ?? ""]
    for source in sources where !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      if let redacted = redact(answer, from: source) {
        return redacted
      }
    }
    return nil
  }

  @MainActor
  private func evaluate(
    itemID: UUID,
    token: UUID,
    requestedItem: MemoryItemSnapshot,
    answer: String,
    expected: String,
    elapsed: TimeInterval,
    modeAtSubmission: ExerciseMode,
    configuration: AIBackend?
  ) async {
    // Every early return below must clear the in-flight flags, otherwise 提交 stays
    // disabled *and* 下一题 stays disabled, leaving the pane permanently stuck.
    guard requestIsCurrent(itemID: itemID, token: token, requestedItem: requestedItem) else {
      discardChangedQuestionIfNeeded(
        itemID: itemID,
        token: token,
        requestedItem: requestedItem,
        wasSubmission: true
      )
      return
    }

    let promptText = requestedItem.frontText
    let expectedBackText = requestedItem.backText
    let strategy = strategyContext(for: requestedItem)
    var aiScore: Int?
    var isCorrect = normalize(answer) == normalize(expected)
    var summary = isCorrect ? UI("回答正确。") : UI("参考答案：\(expected)")

    if modeAtSubmission == .freeResponse, let configuration {
      do {
        let feedback = try await aiService.reviewFreeResponse(
          prompt: promptText,
          answer: answer,
          expectedAnswer: expectedBackText,
          strategy: strategy,
          configuration: configuration
        )
        try Task.checkCancellation()
        guard requestIsCurrent(itemID: itemID, token: token, requestedItem: requestedItem) else {
          discardChangedQuestionIfNeeded(
            itemID: itemID,
            token: token,
            requestedItem: requestedItem,
            wasSubmission: true
          )
          return
        }

        let score = min(max(feedback.score, 0), 10)
        aiScore = score
        isCorrect = score >= 7
        summary = UI("评分 \(score)/10\n\(feedback.feedback)")
        if let improvedAnswer = feedback.improvedAnswer, !improvedAnswer.isEmpty {
          summary += UI("\n改写建议：\(improvedAnswer)")
        }
      } catch is CancellationError {
        return
      } catch {
        guard requestIsCurrent(itemID: itemID, token: token, requestedItem: requestedItem) else {
          discardChangedQuestionIfNeeded(
            itemID: itemID,
            token: token,
            requestedItem: requestedItem,
            wasSubmission: true
          )
          return
        }
        resetSubmissionState()
        visibleError = .ai(error)
        return
      }
    }

    guard
      !Task.isCancelled,
      requestIsCurrent(itemID: itemID, token: token, requestedItem: requestedItem),
      let liveItem = items.first(where: { $0.id == itemID })
    else {
      discardChangedQuestionIfNeeded(
        itemID: itemID,
        token: token,
        requestedItem: requestedItem,
        wasSubmission: true
      )
      return
    }

    let rating = schedulingRating(isCorrect: isCorrect, aiScore: aiScore)
    do {
      try ReviewPersistence.saveReview(
        item: liveItem,
        mode: modeAtSubmission,
        rating: rating,
        isCorrect: isCorrect,
        responseText: answer,
        responseTime: elapsed,
        feedbackSummary: summary,
        context: modelContext
      )
      feedbackText = summary
      feedbackIsCorrect = isCorrect
      completedItemIDs.insert(itemID)
      // ReviewPersistence intentionally changes scheduling fields. Adopt that committed
      // value before SwiftData publishes the library revision so our own save is not
      // mistaken for an external overwrite of the question.
      questionSnapshot = liveItem.snapshot
    } catch {
      submittedItemID = nil
      visibleError = .persistence(error)
    }

    isCheckingWithAI = false
    isSubmitting = false
    checkTask = nil
  }

  private func resetSubmissionState() {
    submittedItemID = nil
    isSubmitting = false
    isCheckingWithAI = false
    checkTask = nil
  }

  private func expectedAnswer(for item: MemoryItemSnapshot) -> String {
    switch mode {
    case .typedRecall:
      return item.backText
    case .contextFill:
      return contextFillAnswer(for: item)
    case .dictation:
      return item.frontText
    case .freeResponse:
      return item.backText
    case .flashcard:
      return item.backText
    }
  }

  private func normalize(_ text: String) -> String {
    text
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .folding(
        options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current
      )
      .components(separatedBy: .whitespacesAndNewlines)
      .filter { !$0.isEmpty }
      .joined(separator: " ")
  }

  private func handleLibraryRevisionChange() {
    let liveSnapshot = currentItemID.flatMap { id in
      items.first(where: { $0.id == id })?.snapshot
    }
    let hadOutstandingWork = isSubmitting || checkTask != nil || contextGenerationTask != nil
    let shouldRestart = ReviewQuestionUpdatePolicy.shouldRestartQuestion(
      requested: questionSnapshot,
      live: liveSnapshot,
      hasOutstandingWork: hadOutstandingWork
    )
    let discardedSubmission = isSubmitting
      && questionSnapshot.map {
        !ReviewAsyncResultGate.accepts(requested: $0, live: liveSnapshot)
      } == true

    if hadOutstandingWork {
      cancelOutstandingTasks()
    }
    if discardedSubmission {
      visibleError = .cardChanged
    }
    refreshItems(restartCurrentQuestion: shouldRestart)
  }

  private func refreshItems(restartCurrentQuestion: Bool = false) {
    itemIndex = items.reduce(into: [:]) { index, item in
      index[item.id] = item
    }
    completedItemIDs.formIntersection(Set(itemIndex.keys))

    // Built once per refresh rather than per availability check plus again for the
    // selected card: each entry costs up to three diacritic-insensitive replacements.
    var prompts: [UUID: String] = [:]
    if mode == .contextFill {
      for item in items {
        if let prompt = clozePrompt(for: item.snapshot) { prompts[item.id] = prompt }
      }
    }
    clozePrompts = prompts

    // Same scheduling policy as FlashcardQueueBuilder: only new cards and cards that
    // have actually come due. Serving any card regardless of due date meant practice
    // rescheduled cards that were not ready, with no indication in the UI.
    availableItemIDs = items.compactMap { item in
      let usable = mode != .contextFill || prompts[item.id] != nil
      return usable && isScheduledForPractice(item) && !completedItemIDs.contains(item.id)
        ? item.id
        : nil
    }

    // Stay on the answered card. Saving a review bumps the item, which re-fires this
    // handler; because a graded card is no longer "available", advancing here tore down
    // the feedback — including paid AI grading — in the same pass that produced it.
    // Moving on is the explicit job of 下一题.
    if let currentItemID,
       let liveItem = itemIndex[currentItemID],
       availableItemIDs.contains(currentItemID)
        || (!restartCurrentQuestion && submittedItemID == currentItemID) {
      if restartCurrentQuestion {
        restartQuestion(with: liveItem)
      } else if questionSnapshot == nil {
        questionSnapshot = liveItem.snapshot
      }
      return
    }
    selectNextItem()
  }

  private func isScheduledForPractice(_ item: MemoryItem) -> Bool {
    guard item.reviewCount > 0 else { return true }
    guard let dueAt = item.dueAt else { return true }
    return dueAt <= .now
  }

  private func selectNextItem() {
    cancelOutstandingTasks()

    let previousID = currentItemID
    let candidates = availableItemIDs.filter { $0 != previousID && !completedItemIDs.contains($0) }
    // With exactly one practisable card left, skipping used to dead-end the pane on
    // "没有适合当前模式的卡片" whose only action wiped the user's tag filter. Re-serving the
    // sole candidate is the honest outcome of "next question".
    currentItemID = candidates.randomElement()
      ?? availableItemIDs.first { !completedItemIDs.contains($0) }
    guard let item = currentItem else {
      questionSnapshot = nil
      questionToken = UUID()
      answerText = ""
      feedbackText = ""
      feedbackIsCorrect = nil
      generatedSentence = nil
      submittedItemID = nil
      return
    }
    configureQuestion(with: item)
  }

  private func restartQuestion(with item: MemoryItem) {
    cancelOutstandingTasks()
    configureQuestion(with: item)
  }

  private func configureQuestion(with item: MemoryItem) {
    let snapshot = item.snapshot
    questionSnapshot = snapshot
    questionToken = UUID()
    answerText = ""
    feedbackText = ""
    feedbackIsCorrect = nil
    generatedSentence = nil
    submittedItemID = nil
    startTime = .now

    if mode == .contextFill {
      startContextGeneration(for: snapshot, token: questionToken)
    }
    answerIsFocused = true
  }

  private func startContextGeneration(for item: MemoryItemSnapshot, token: UUID) {
    let fallback = contextPrompt(for: item)
    generatedSentence = fallback

    guard
      let context = item.contextText?.trimmingCharacters(in: .whitespacesAndNewlines),
      !context.isEmpty,
      let configuration = settingsStore.backend
    else {
      return
    }

    let itemID = item.id
    let answer = contextFillAnswer(for: item)
    let strategy = strategyContext(for: item)
    contextGenerationTask = Task { @MainActor in
      defer {
        if currentItemID == itemID, questionToken == token {
          contextGenerationTask = nil
        }
      }

      do {
        let sentence = try await aiService.generateContextFill(
          frontText: answer,
          contextText: context,
          strategy: strategy,
          configuration: configuration
        )
        try Task.checkCancellation()
        guard contextRequestIsCurrent(itemID: itemID, token: token, requestedItem: item) else {
          discardChangedQuestionIfNeeded(
            itemID: itemID,
            token: token,
            requestedItem: item,
            wasSubmission: false
          )
          return
        }
        generatedSentence = redact(answer, from: sentence)
      } catch is CancellationError {
        return
      } catch {
        guard contextRequestIsCurrent(itemID: itemID, token: token, requestedItem: item) else {
          discardChangedQuestionIfNeeded(
            itemID: itemID,
            token: token,
            requestedItem: item,
            wasSubmission: false
          )
          return
        }
        generatedSentence = fallback
      }
    }
  }

  private func submit(item: MemoryItem) {
    let answer = answerText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard canSubmit(item: item) else { return }

    guard
      let requestedItem = questionSnapshot,
      ReviewAsyncResultGate.accepts(requested: requestedItem, live: item.snapshot)
    else {
      visibleError = .cardChanged
      restartQuestion(with: item)
      return
    }

    checkTask?.cancel()
    contextGenerationTask?.cancel()
    contextGenerationTask = nil
    let token = questionToken
    let itemID = item.id
    let expected = expectedAnswer(for: requestedItem)
    let elapsed = Date().timeIntervalSince(startTime)
    let modeAtSubmission = mode
    let configuration = settingsStore.backend

    submittedItemID = itemID
    isSubmitting = true
    isCheckingWithAI = modeAtSubmission == .freeResponse && configuration != nil
    feedbackText = ""
    feedbackIsCorrect = nil

    checkTask = Task { @MainActor in
      await evaluate(
        itemID: itemID,
        token: token,
        requestedItem: requestedItem,
        answer: answer,
        expected: expected,
        elapsed: elapsed,
        modeAtSubmission: modeAtSubmission,
        configuration: configuration
      )
    }
  }

  private func cancelOutstandingTasks() {
    checkTask?.cancel()
    contextGenerationTask?.cancel()
    checkTask = nil
    contextGenerationTask = nil
    // Dictation speaks the answer. Letting it run on would read the previous card
    // aloud over the next question, or into a mode with no playback UI at all.
    ttsService.stop()
    isSubmitting = false
    isCheckingWithAI = false
    submittedItemID = nil
  }

  /// 自由表达 needs a grader. Without one the only available comparison is exact string
  /// equality against the reference answer, which marks every original sentence wrong
  /// and writes a real lapse — so the mode is blocked rather than silently punitive.
  private var isBlockedOnAIConfiguration: Bool {
    mode == .freeResponse && settingsStore.backend == nil
  }

  private var exerciseEmptyDescription: String {
    if !completedItemIDs.isEmpty {
      return UI("这一轮的到期卡和新卡都练完了。")
    }
    switch mode {
    case .contextFill:
      return UI("填空需要一段能挖空的上下文，或使用带 _____ 的卡片。")
    case .freeResponse:
      return UI("调整标签筛选，或先添加卡片。自由表达还需要在设置中配置 AI 批改。")
    default:
      return UI("只会练习到期卡和新卡。调整标签筛选，或先添加卡片。")
    }
  }

  private func canSubmit(item: MemoryItem) -> Bool {
    !answerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && submittedItemID != item.id
      && !isSubmitting
      && !isBlockedOnAIConfiguration
  }

  private func requestIsCurrent(
    itemID: UUID,
    token: UUID,
    requestedItem: MemoryItemSnapshot
  ) -> Bool {
    currentItemID == itemID
      && questionToken == token
      && submittedItemID == itemID
      && ReviewAsyncResultGate.accepts(
        requested: requestedItem,
        live: items.first(where: { $0.id == itemID })?.snapshot
      )
  }

  private func contextRequestIsCurrent(
    itemID: UUID,
    token: UUID,
    requestedItem: MemoryItemSnapshot
  ) -> Bool {
    currentItemID == itemID
      && questionToken == token
      && ReviewAsyncResultGate.accepts(
        requested: requestedItem,
        live: items.first(where: { $0.id == itemID })?.snapshot
      )
  }

  /// Handles the narrow race where a task resumes before SwiftUI delivers the library
  /// revision callback. A stale task may reset only the question/token it belongs to;
  /// otherwise it could clear a replacement task's loading state.
  private func discardChangedQuestionIfNeeded(
    itemID: UUID,
    token: UUID,
    requestedItem: MemoryItemSnapshot,
    wasSubmission: Bool
  ) {
    guard currentItemID == itemID, questionToken == token else { return }
    let liveItem = items.first(where: { $0.id == itemID })
    guard !ReviewAsyncResultGate.accepts(requested: requestedItem, live: liveItem?.snapshot) else {
      return
    }

    cancelOutstandingTasks()
    if wasSubmission {
      visibleError = .cardChanged
    }
    refreshItems(restartCurrentQuestion: true)
  }

  private func contextFillAnswer(for item: MemoryItemSnapshot) -> String {
    if item.frontText.contains("_____"), !item.backText.contains("_____") {
      return item.backText
    }
    return item.frontText
  }

  /// Returns `nil` when the source cannot be turned into a usable cloze.
  ///
  /// The previous version had two failure modes, both of which silently produced an
  /// unanswerable question that then graded the user wrong: if the answer covered the
  /// whole source the prompt collapsed to a bare `_____`, and if the answer was not a
  /// verbatim substring the source was echoed *with the target still visible* plus a
  /// dangling blank. Reporting failure lets the caller fall back to a generic prompt.
  private func redact(_ answer: String, from source: String) -> String? {
    let trimmedSource = source.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedSource.isEmpty else { return nil }
    if trimmedSource.contains("_____") { return trimmedSource }

    let trimmedAnswer = answer.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedAnswer.isEmpty, trimmedAnswer.count < trimmedSource.count else { return nil }

    let redacted = trimmedSource.replacingOccurrences(
      of: trimmedAnswer,
      with: "_____",
      options: [.caseInsensitive, .diacriticInsensitive]
    )
    guard redacted.contains("_____") else { return nil }
    // A blank that swallowed everything is no better than no blank at all.
    guard redacted.replacingOccurrences(of: "_____", with: "").contains(where: { !$0.isWhitespace })
    else { return nil }
    return redacted
  }

  private func schedulingRating(isCorrect: Bool, aiScore: Int?) -> FlashcardRating {
    guard let aiScore else { return isCorrect ? .good : .again }
    return switch aiScore {
    case 9...: .easy
    case 7...: .good
    case 4...: .hard
    default: .again
    }
  }

  private func strategyContext(for item: MemoryItemSnapshot) -> AICardStrategyContext {
    AICardStrategy.resolve(
      tagPaths: item.tagPaths,
      fallbackDomain: item.contentDomain
    )
  }
}

@MainActor
enum ReviewPersistence {
  static func saveReview(
    item: MemoryItem,
    mode: ExerciseMode,
    rating: FlashcardRating,
    isCorrect: Bool,
    responseText: String?,
    responseTime: TimeInterval?,
    feedbackSummary: String?,
    context: ModelContext,
    now: Date = .now
  ) throws {
    let originalItem = item.snapshot
    // One owner for the per-day aggregate — see StudySessionRecorder.
    let stagedSession = try StudySessionRecorder.stage(
      mode: mode,
      isNewItem: originalItem.reviewCount <= 0,
      context: context,
      now: now
    )
    let event = ReviewEvent(
      itemID: item.id,
      exerciseMode: mode,
      rating: rating,
      isCorrect: isCorrect,
      responseText: responseText,
      responseTime: responseTime,
      aiFeedbackSummary: feedbackSummary,
      createdAt: now
    )

    if mode == .flashcard { event.recallDelayRatio = FSRSScheduler.observationRatio(for: originalItem, at: now) }
    item.apply(snapshot: ReviewTuning.schedule(originalItem, rating, now: now))
    context.insert(event)

    do {
      try context.save()
    } catch {
      item.apply(snapshot: originalItem)
      context.delete(event)
      stagedSession.rollback(context: context)
      throw error
    }
  }
}

private struct ReviewFailure: Identifiable {
  let id = UUID()
  let title: String
  let message: String

  static func persistence(_ error: Error) -> ReviewFailure {
    ReviewFailure(
      title: UI("无法保存复习结果"),
      message: UI("当前题目没有被记录，调度也没有改变。请重试。\n\n\(error.localizedDescription)")
    )
  }

  static func ai(_ error: Error) -> ReviewFailure {
    ReviewFailure(
      title: UI("AI 批改失败"),
      message: UI("当前题目没有被记录或更新调度。请检查 API 设置后重试。\n\n\(error.localizedDescription)")
    )
  }

  static var cardChanged: ReviewFailure {
    ReviewFailure(
      title: UI("卡片已更新"),
      message: UI("卡片内容或复习范围已改变，本次结果未写入。请重新作答。")
    )
  }
}

private enum ReviewLanguageResolver {
  static func languageCode(for item: MemoryItem, text: String) -> String {
    if let explicit = item.frontLanguageCode?.trimmingCharacters(in: .whitespacesAndNewlines),
      !explicit.isEmpty
    {
      return canonicalCode(for: explicit)
    }

    let tags = item.normalizedTags.joined(separator: " ").lowercased()
    if tags.contains("日语") || tags.contains("日文") || tags.contains("japanese") {
      return "ja-JP"
    }
    if tags.contains("韩语") || tags.contains("韩文") || tags.contains("korean") {
      return "ko-KR"
    }
    if tags.contains("中文") || tags.contains("汉语") || tags.contains("chinese") {
      return "zh-CN"
    }

    let scalarValues = text.unicodeScalars.map(\.value)
    if scalarValues.contains(where: { (0x3040...0x30FF).contains($0) }) {
      return "ja-JP"
    }
    if scalarValues.contains(where: { (0xAC00...0xD7AF).contains($0) }) {
      return "ko-KR"
    }
    if scalarValues.contains(where: { (0x0400...0x052F).contains($0) }) {
      return "ru-RU"
    }
    if scalarValues.contains(where: { (0x0600...0x06FF).contains($0) }) {
      return "ar-SA"
    }

    let recognizer = NLLanguageRecognizer()
    recognizer.processString(text)
    if let language = recognizer.dominantLanguage {
      return canonicalCode(for: language.rawValue)
    }
    if scalarValues.contains(where: { (0x3400...0x9FFF).contains($0) }) {
      return "zh-CN"
    }
    return "en-US"
  }

  private static func canonicalCode(for code: String) -> String {
    let normalized = code.replacingOccurrences(of: "_", with: "-").lowercased()
    if normalized == "jp" || normalized.hasPrefix("ja") { return "ja-JP" }
    if normalized.hasPrefix("ko") { return "ko-KR" }
    if normalized.contains("hant") || normalized == "zh-tw" || normalized == "zh-hk" {
      return "zh-TW"
    }
    if normalized.hasPrefix("zh") { return "zh-CN" }
    if normalized.hasPrefix("en") { return "en-US" }
    if normalized.hasPrefix("fr") { return "fr-FR" }
    if normalized.hasPrefix("de") { return "de-DE" }
    if normalized.hasPrefix("es") { return "es-ES" }
    if normalized.hasPrefix("it") { return "it-IT" }
    if normalized.hasPrefix("pt") { return "pt-BR" }
    if normalized.hasPrefix("ru") { return "ru-RU" }
    if normalized.hasPrefix("ar") { return "ar-SA" }
    if normalized.hasPrefix("vi") { return "vi-VN" }
    if normalized.hasPrefix("th") { return "th-TH" }
    return code
  }
}

private struct ReviewSurface<Content: View>: View {
  @ViewBuilder let content: Content

  var body: some View {
    content
      .padding(16)
      .frame(maxWidth: .infinity, alignment: .leading)
      .vaultStudySheet()
  }
}

private struct ReviewProgressBar: View {
  let progress: Double

  var body: some View {
    GeometryReader { proxy in
      let width = max(0, min(proxy.size.width, proxy.size.width * progress))

      ZStack(alignment: .leading) {
        Capsule(style: .continuous)
          .fill(LingoVaultTheme.mutedFill)

        Capsule(style: .continuous)
          .fill(Folio.accent)
          .frame(width: width)
      }
    }
    .frame(height: 5)
    .accessibilityElement()
    .accessibilityLabel(UI("复习进度"))
    .accessibilityValue(progress.formatted(.percent.precision(.fractionLength(0))))
  }
}

private struct ReviewInfoBlock: View {
  let title: String
  let text: String

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(title)
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(LingoVaultTheme.textMuted)
      Text(text)
        .font(LingoVaultType.body)
        .foregroundStyle(LingoVaultTheme.textSecondary)
    }
  }
}

private struct ReviewBadge: View {
  let title: String
  let tint: Color

  var body: some View {
    Text(title)
      .font(LingoVaultType.caption)
      .foregroundStyle(LingoVaultTheme.textPrimary)
      .padding(.horizontal, 8)
      .padding(.vertical, 4)
      .background(
        RoundedRectangle(cornerRadius: 6, style: .continuous)
          .fill(tint)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 6, style: .continuous)
          .strokeBorder(LingoVaultTheme.panelStroke)
      )
  }
}
