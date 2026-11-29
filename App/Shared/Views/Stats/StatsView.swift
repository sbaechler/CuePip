import Charts
import SwiftData
import SwiftUI

struct StatsView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppState.self) private var appState
    @Query private var items: [MemoryItem]
    @Query private var events: [ReviewEvent]

    init(now: Date = .now) {
        let cutoff = Calendar.current.date(byAdding: .year, value: -1, to: now) ?? now
        _events = Query(
            filter: #Predicate<ReviewEvent> { $0.createdAt >= cutoff },
            sort: \ReviewEvent.createdAt,
            order: .forward
        )
    }

    /// `uniquingKeysWith` rather than `uniqueKeysWithValues`: duplicate ids are a
    /// recoverable condition elsewhere in the app, and trapping here would take the user's
    /// only route to the export screen with it.
    private var itemIndex: [UUID: MemoryItem] {
        Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    var body: some View {
        // Bound once. As computed properties these ran on every reference — roughly a
        // dozen times per body pass — each snapshotting every card and every event.
        let summary = StatsDashboardPresenter.makeSummary(
            items: items.map(\.snapshot),
            events: events.map(\.snapshot)
        )
        let index = itemIndex

        return ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                FolioHeading(title: UI("学习轨迹"), detail: UI("近 12 个月"))
                header(summary)
                if items.isEmpty, events.isEmpty {
                    ContentUnavailableView {
                        Label(UI("还没有学习数据"), systemImage: "chart.bar")
                    } description: {
                        Text(UI("添加内容并完成复习后，这里会显示活动、质量和易错项。"))
                    } actions: {
                        Button(UI("开始复习")) { appState.openPage(.review, reduceMotion: reduceMotion) }
                    }
                    .frame(maxWidth: .infinity, minHeight: 260)
                } else {
                    activitySection(summary)
                    intakeSection(summary)
                    // Two panels side by side would squeeze below ~900 pt of content
                    // width, which the 1024 pt minimum window reaches once the sidebar
                    // is open.
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 24) {
                            reviewQuality(summary)
                            difficultItems(summary, index)
                        }
                        VStack(spacing: 24) {
                            reviewQuality(summary)
                            difficultItems(summary, index)
                        }
                    }
                    libraryBreakdown(summary)
                }
            }
            .padding(LingoVaultSpacing.pageInset)
            .frame(maxWidth: 1080, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(VaultPageBackground())
        .navigationTitle(UI("统计"))
    }

    /// `.navigationTitle("统计")` names the page; repeating it here was a second title.
    private func header(_ summary: StatsDashboardSummary) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 24) {
                StatValue(title: UI("近一年练习"), value: summary.totalReviews.formatted())
                Divider().frame(height: 32)
                StatValue(title: UI("正确率"), value: summary.accuracy.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? UI("暂无"))
                Divider().frame(height: 32)
                StatValue(title: UI("当前连续"), value: UI("\(summary.currentStreak) 天"))
                Divider().frame(height: 32)
                StatValue(title: UI("最长连续"), value: UI("\(summary.longestStreak) 天"))
                Spacer()
            }
        }
    }

    /// `weeklyNewItems` was computed by the presenter on every render and then discarded.
    /// Capture rate is the other half of the picture next to review activity: it shows
    /// whether the queue is growing faster than it is being worked down.
    private func intakeSection(_ summary: StatsDashboardSummary) -> some View {
        StatsSection(title: UI("最近 7 天新增"), subtitle: UI("每天新建或导入的卡片数量。")) {
            let days = summary.weeklyNewItems
            let total = days.reduce(0) { $0 + $1.count }
            if total == 0 {
                Text(UI("最近 7 天没有新增卡片。"))
                    .font(LingoVaultType.body)
                    .foregroundStyle(.secondary)
            } else {
                Chart(days, id: \.date) { day in
                    BarMark(
                        x: .value(UI("日期"), day.date, unit: .day),
                        y: .value(UI("新增"), day.count)
                    )
                    .foregroundStyle(Folio.accent)
                }
                .chartYAxis { AxisMarks(position: .leading) }
                .chartXAxis { AxisMarks(values: .stride(by: .day, count: 1)) }
                .frame(height: 120)
                .accessibilityLabel(UI("最近 7 天新增卡片图表，共 \(total) 张"))
                Text(UI("共新增 \(total) 张，日均 \(total / 7) 张。"))
                    .font(LingoVaultType.metadata)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func activitySection(_ summary: StatsDashboardSummary) -> some View {
        StatsSection(title: UI("学习活动"), subtitle: UI("每个方格代表一天，颜色越深表示练习越多。")) {
            ActivityHeatmap(days: summary.reviewActivity)
            if summary.reviewActivity.suffix(28).contains(where: { $0.count > 0 }) {
                Chart(summary.reviewActivity.suffix(28)) { day in
                    BarMark(
                        x: .value(UI("日期"), day.date, unit: .day),
                        y: .value(UI("练习"), day.count)
                    )
                    .foregroundStyle(Folio.accent)
                }
                .chartYAxis { AxisMarks(position: .leading) }
                .chartXAxis { AxisMarks(values: .stride(by: .day, count: 7)) }
                .frame(height: 150)
                .accessibilityLabel(UI("最近 28 天练习次数图表"))
            }
        }
    }

    private func reviewQuality(_ summary: StatsDashboardSummary) -> some View {
        StatsSection(title: UI("练习质量"), subtitle: UI("近一年各练习方式的使用次数。")) {
            if summary.exerciseModeBreakdown.isEmpty {
                ContentUnavailableView(UI("暂无复习记录"), systemImage: "rectangle.on.rectangle")
                    .frame(minHeight: 120)
            } else {
                VStack(spacing: 10) {
                    ForEach(summary.exerciseModeBreakdown, id: \.key) { entry in
                        HStack {
                            Text(L10n.key(entry.key.displayName))
                            Spacer()
                            Text(entry.count.formatted())
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func difficultItems(
        _ summary: StatsDashboardSummary,
        _ index: [UUID: MemoryItem]
    ) -> some View {
        StatsSection(title: UI("易错项"), subtitle: UI("按回答错误次数排序。")) {
            // Lazy + prefix: the panel shows six rows, so resolving every difficult id
            // against the index was wasted work proportional to the whole history.
            let rows = Array(summary.difficultItems.lazy.compactMap { entry in
                index[entry.key].map { ($0, entry.count) }
            }.prefix(6))
            if rows.isEmpty {
                ContentUnavailableView(UI("暂无易错项"), systemImage: "checkmark.circle")
                    .frame(minHeight: 120)
            } else {
                VStack(spacing: 10) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        HStack {
                            Text(row.0.frontText)
                                .lineLimit(1)
                            Spacer()
                            Text(UI("\(row.1) 次"))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func libraryBreakdown(_ summary: StatsDashboardSummary) -> some View {
        StatsSection(title: UI("词库结构"), subtitle: UI("用于发现内容是否过度集中在某一种形式。")) {
            HStack(alignment: .top, spacing: 32) {
                breakdownColumn(
                    title: UI("卡片类型"),
                    rows: summary.cardKindBreakdown.map { (L10n.key($0.key.displayName), $0.count) }
                )
                Divider()
                breakdownColumn(
                    title: UI("记忆状态"),
                    rows: summary.memoryStateBreakdown.map { (L10n.key($0.state.displayName), $0.count) }
                )
                Divider()
                breakdownColumn(
                    title: UI("主要来源"),
                    rows: summary.sourceBreakdown.prefix(6).map { ($0.key, $0.count) }
                )
            }
        }
    }

    private func breakdownColumn(title: String, rows: [(String, Int)]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(LingoVaultType.bodyEmphasized)
            if rows.isEmpty {
                Text(UI("暂无"))
                    .font(LingoVaultType.body)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack {
                        Text(row.0).lineLimit(1)
                        Spacer()
                        Text(row.1.formatted()).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .font(LingoVaultType.body)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct StatValue: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value)
                .font(.system(size: 27, weight: .medium, design: .serif))
                .foregroundStyle(Folio.accent).monospacedDigit()
            Text(title)
                .font(LingoVaultType.metadata)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title) \(value)")
    }
}

private struct StatsSection<Content: View>: View {
    let title: String
    let subtitle: String
    let content: Content

    init(title: String, subtitle: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Rectangle().fill(VaultPaper.rule).frame(height: 1)
            VaultSectionHeader(title, subtitle: subtitle).padding(.top, 4)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
