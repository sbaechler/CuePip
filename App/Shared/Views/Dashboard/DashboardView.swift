import SwiftData
import SwiftUI

struct DashboardView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppState.self) private var appState
    @Query(sort: \MemoryItem.updatedAt, order: .reverse) private var allItems: [MemoryItem]
    @Query(filter: #Predicate<InboxItem> { $0.statusRaw != "converted" && $0.statusRaw != "ignored" }) private var pendingNotes: [InboxItem]
    /// Unfiltered on purpose: streaks must be computed over the whole history. Deriving
    /// them from the 90-day heatmap window silently capped 连续 at 90 days and made 今天
    /// disagree with 统计 for exactly the users who had been most consistent.
    @Query private var reviewEvents: [ReviewEvent]
    @AppStorage("settings.review.dailyGoal") private var dailyGoal = 20

    /// Re-derives at midnight. Nothing else changes at 00:00, so an app left open
    /// overnight kept showing yesterday's goal progress and streak.
    @State private var dayToken = Calendar.current.startOfDay(for: .now)

    private var summary: ReviewTimeline {
        StatsDashboardPresenter.makeTimeline(events: reviewEvents, date: \.createdAt, correct: \.isCorrect, now: max(dayToken, .now))
    }

    /// All Today labels and actions read the same single scoped pass. The query's
    /// updatedAt order remains the tie-breaker for the specimen on the cover.
    private struct Desk {
        var total = 0, due = 0, fresh = 0, inbox = 0
        var scoped = false
        var queueCount: Int { due + fresh }
        var first: MemoryItem?, firstDue: MemoryItem?, firstNew: MemoryItem?
        var preview: MemoryItem? { firstDue ?? firstNew ?? first }
    }

    private var desk: Desk {
        var desk = Desk()
        desk.inbox = pendingNotes.count
        desk.scoped = appState.track != .all || appState.currentView != nil
        let includes = appState.reviewScopeFilter()
        for item in allItems where includes(item) {
            desk.total += 1
            if desk.first == nil { desk.first = item }
            if item.isNewCard { desk.fresh += 1; if desk.firstNew == nil { desk.firstNew = item } }
            else if item.isDue { desk.due += 1; if desk.firstDue == nil { desk.firstDue = item } }
        }
        return desk
    }

    /// Move the user to the next useful step. An empty queue used to always open
    /// Review, which made a new install look broken and hid pending Inbox work.
    private func primaryActionTitle(_ desk: Desk) -> String {
        if desk.queueCount > 0 { return UI("开始复习") }
        if desk.total == 0 && !appState.selectedTagPaths.isEmpty { return UI("调整复习范围") }
        if desk.inbox > 0 { return UI("整理收件箱") }
        if desk.total == 0 { return desk.scoped ? UI("新建卡片") : UI("记录第一条内容") }
        return UI("浏览词库")
    }

    private func primaryActionHeadline(_ desk: Desk) -> String {
        if desk.queueCount > 0 { return UI("复习这 \(desk.queueCount) 张卡片") }
        if desk.total == 0 && !appState.selectedTagPaths.isEmpty { return UI("当前标签没有匹配卡片") }
        if desk.inbox > 0 { return UI("收件箱有待整理内容") }
        if desk.total == 0 { return desk.scoped ? UI("这个视图还没有卡片") : UI("从第一条内容开始") }
        return UI("今日队列已清空")
    }

    private func primaryActionDescription(_ desk: Desk) -> String {
        if desk.queueCount > 0 {
            return UI("\(desk.due) 张到期卡 · \(desk.fresh) 张新卡")
        }
        if desk.total == 0 && !appState.selectedTagPaths.isEmpty {
            return UI("当前标签：\(appState.selectedTagPaths.joined(separator: "、"))")
        }
        if desk.inbox > 0 {
            return UI("\(desk.inbox) 条内容等待加入词库")
        }
        if desk.total == 0 {
            return desk.scoped ? UI("新卡将采用当前分类。") : UI("词库还没有内容")
        }
        return UI("词库中已积累 \(desk.total) 张卡片")
    }

    private func performPrimaryAction(_ desk: Desk) {
        if desk.queueCount > 0 {
            appState.openPage(.review, reduceMotion: reduceMotion)
            appState.preferredExerciseMode = .flashcard
        } else if desk.total == 0 && !appState.selectedTagPaths.isEmpty {
            appState.openPage(.review, reduceMotion: reduceMotion)
        } else if desk.inbox > 0 {
            appState.openPage(.inbox, reduceMotion: reduceMotion)
        } else if desk.total == 0 && desk.scoped {
            appState.selectedTab = .library; appState.isLibraryEditorPresented = true
        } else if desk.total == 0 {
            appState.selectedTab = .inbox
            appState.isInboxCapturePresented = true
        } else {
            appState.openPage(.library, reduceMotion: reduceMotion)
        }
    }

    var body: some View {
        let summary = self.summary
        let desk = self.desk
        return ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .center) {
                    FolioHeading(title: UI("今日手记"), detail: dayToken.formatted(
                        .dateTime.month(.wide).day().weekday(.wide).locale(L10n.current.locale)))
                    Spacer()
                    Label(UI("连续 \(summary.currentStreak) 天"), systemImage: "flame")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(Folio.accent)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Folio.wash, in: Capsule())
                }

                DailyFolioCover(headline: primaryActionHeadline(desk), caption: primaryActionDescription(desk),
                                actionTitle: primaryActionTitle(desk), sample: desk.preview?.frontText,
                                action: { performPrimaryAction(desk) })

                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 32) {
                        activity(summary).frame(minWidth: 295, maxWidth: .infinity, alignment: .leading)
                        Rectangle().fill(VaultPaper.rule).frame(width: 1, height: 198)
                        ledger(summary, desk).frame(minWidth: 220, maxWidth: 315, alignment: .leading)
                    }
                    VStack(alignment: .leading, spacing: 24) {
                        ledger(summary, desk)
                        Divider()
                        activity(summary)
                    }
                }
            }
            .padding(.horizontal, 32).padding(.vertical, 22)
            .frame(maxWidth: 1080)
            .frame(maxWidth: .infinity)
        }
        .background(VaultPageBackground())
        .navigationTitle("CuePip")
        .task {
            for await _ in NotificationCenter.default.notifications(named: .NSCalendarDayChanged) {
                dayToken = Calendar.current.startOfDay(for: .now)
            }
        }
    }

    private func activity(_ summary: ReviewTimeline) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(UI("学习足迹")).font(.system(size: 18, weight: .semibold))
                Spacer()
                Button { appState.openPage(.stats, reduceMotion: reduceMotion) } label: {
                    Label(UI("查看统计"), systemImage: "arrow.up.right").labelStyle(.titleAndIcon)
                }
                .buttonStyle(.plain).font(LingoVaultType.metadata).foregroundStyle(Folio.accent)
            }
            ActivityHeatmap(days: summary.reviewActivity)
            Text(UI("最长连续学习 \(summary.longestStreak) 天"))
                .font(LingoVaultType.caption).foregroundStyle(.secondary)
        }
    }

    private func ledger(_ summary: ReviewTimeline, _ desk: Desk) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(UI("学习概况")).font(.system(size: 18, weight: .semibold))
            FolioLedgerLine(title: UI("今日目标"), value: "\(summary.todayReviews) / \(dailyGoal)")
            ProgressView(value: min(1, Double(summary.todayReviews) / Double(max(1, dailyGoal))))
                .progressViewStyle(.linear).tint(Folio.accent)
                .accessibilityLabel(UI("今日目标进度"))
            FolioLedgerLine(title: UI("累计正确率"), value: summary.accuracy.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? UI("暂无"))
            FolioLedgerLine(title: appState.selectedTagPaths.isEmpty ? UI("词库卡片") : UI("当前范围卡片"), value: UI("\(desk.total) 张"))
            Divider()
            Button { appState.openPage(.inbox, reduceMotion: reduceMotion) } label: {
                HStack {
                    Label(UI("收件箱"), systemImage: "tray")
                    Spacer()
                    Text(UI("\(desk.inbox) 条待整理"))
                    Image(systemName: "chevron.right").font(.caption2)
                }.contentShape(.rect)
            }
            .font(LingoVaultType.metadata).foregroundStyle(Folio.accent).buttonStyle(.plain)
        }
    }
}

private struct DailyFolioCover: View {
    let headline: String
    let caption: String
    let actionTitle: String
    let sample: String?
    let action: () -> Void
    @State private var overCover = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 30) {
                entry.frame(minWidth: 260, maxWidth: .infinity, alignment: .leading)
                FolioPaperStack(word: sample, label: sample == nil ? UI("空白索引卡") : UI("词库选页"), active: overCover)
                    .padding(.horizontal, 34)
            }
            entry.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 34).padding(.vertical, 25)
        .frame(maxWidth: .infinity, minHeight: 222)
        .foregroundStyle(Folio.letter)
        .background {
            ZStack {
                Folio.cover
                GeometryReader { box in
                    FolioEngraving()
                        .frame(width: box.size.width * 0.63)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(Folio.rose.opacity(0.25)) }
        .onHover { overCover = $0 }
    }

    private var entry: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(UI("今日队列"), systemImage: "rectangle.stack")
                .font(Folio.smallCaps).foregroundStyle(Folio.rose)
            Text(headline).font(.system(size: 35, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
            Text(caption).font(.system(size: 13)).foregroundStyle(Folio.letter.opacity(0.88))
            Button(action: action) {
                HStack(spacing: 19) {
                    Text(actionTitle)
                    Image(systemName: "arrow.right")
                }
            }
            .buttonStyle(CoverActionStyle())
            .padding(.top, 13)
        }
    }
}

private struct CoverActionStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Folio.coverInk)
            .padding(.horizontal, 18).frame(height: 35)
            .background(Folio.letter.opacity(configuration.isPressed ? 0.86 : 1), in: Capsule())
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
