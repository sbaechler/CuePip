import SwiftUI

/// Weeks follow the presenter's calendar, including its local first weekday.
/// Pointer inspection is only an enhancement; each date retains a label and tooltip.
struct ActivityHeatmap: View {
    let days: [ReviewActivityDay]
    @Environment(\.locale) private var locale
    @State private var inspectedDate: Date?
    private let size: CGFloat = 17
    private let calendar = Calendar.current
    private var weeks: [[ReviewActivityDay]] {
        stride(from: 0, to: days.count, by: 7).map { Array(days[$0..<min($0 + 7, days.count)]) }
    }

    var body: some View {
        let columns = weeks
        let today = calendar.startOfDay(for: .now)
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 4) {
                    VStack(spacing: 4) {
                        Color.clear.frame(width: size, height: 13)
                        ForEach(Array(days.prefix(7).enumerated()), id: \.offset) { row, day in
                            Text(row.isMultiple(of: 2) ? day.date.formatted(.dateTime.weekday(.narrow).locale(locale)) : "")
                                .font(.system(size: 10)).foregroundStyle(.secondary)
                                .frame(width: size, height: size)
                        }
                    }.accessibilityHidden(true)
                    ForEach(columns.indices, id: \.self) { index in
                        let week = columns[index]
                        let month = calendar.component(.month, from: week[0].date)
                        let firstInMonth = index == 0 || month != calendar.component(.month, from: columns[index-1][0].date)
                        VStack(spacing: 4) {
                            Color.clear.frame(width: size, height: 13)
                                .overlay(alignment: .leading) {
                                    if firstInMonth {
                                        Text(week[0].date.formatted(.dateTime.month(.abbreviated).locale(locale))).font(.system(size: 10)).fixedSize()
                                            .foregroundStyle(.secondary)
                                    }
                                }.accessibilityHidden(true)
                            ForEach(week) { day in cell(day, today: today) }
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel(UI("\(week[0].date.formatted(.dateTime.month().day().locale(locale))) 起的一周，练习 \(week.reduce(0) { $0 + $1.count }) 次"))
                    }
                }.padding(.vertical, 2).padding(.trailing, 6)
            }
            .scrollIndicators(.hidden).accessibilityLabel(UI("最近 12 周练习日历"))

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { readout; Spacer(minLength: 4); legend }
                VStack(alignment: .leading, spacing: 6) { readout; legend }
            }
        }
    }

    private var readout: some View {
        let target = days.first { $0.date == inspectedDate }
        return Text(target.map { UI("\($0.date.formatted(.dateTime.month().day().locale(locale))) · \($0.count) 次练习，\($0.correctCount) 次正确") } ?? summaryText)
            .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: true, vertical: true)
    }

    private func cell(_ day: ReviewActivityDay, today: Date) -> some View {
        let future = day.date > today
        let outlined = day.date == inspectedDate || calendar.isDate(day.date, inSameDayAs: today)
        return RoundedRectangle(cornerRadius: 3)
            .fill(future ? .clear : fill(level(for: day.count)))
            .frame(width: size, height: size)
            .overlay {
                RoundedRectangle(cornerRadius: 3).strokeBorder(
                    outlined ? Folio.accent : VaultPaper.rule.opacity(0.55),
                    lineWidth: future ? 0 : (outlined ? 1.6 : 0.5))
            }
            .contentShape(.rect)
            .onHover { inside in
                if inside && !future { inspectedDate = day.date }
                else if inspectedDate == day.date { inspectedDate = nil }
            }
            .help(UI("\(day.date.formatted(.dateTime.year().month(.abbreviated).day().locale(locale)))：\(day.count) 次练习，\(day.correctCount) 次正确"))
            .accessibilityHidden(future)
            .accessibilityLabel(UI("\(day.date.formatted(.dateTime.year().month(.wide).day().locale(locale)))，练习 \(day.count) 次，正确 \(day.correctCount) 次"))
    }

    private var legend: some View {
        HStack(spacing: 4) {
            Text(UI("少"))
            ForEach(0..<5) { i in RoundedRectangle(cornerRadius: 2).fill(fill(i)).frame(width: 9, height: 9) }
            Text(UI("多"))
        }
        .font(.system(size: 10)).foregroundStyle(.secondary).fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(UI("图例：0、1 至 2、3 至 5、6 至 9、10 次以上，共五档"))
    }

    private var summaryText: String {
        let total = days.reduce(0) { $0 + $1.count }
        return total == 0 ? UI("近 12 周暂无练习") : UI("近 12 周练习 \(total) 次 · \(days.lazy.filter { $0.count > 0 }.count) 天")
    }

    private func level(for count: Int) -> Int {
        switch count { case 0: 0; case 1...2: 1; case 3...5: 2; case 6...9: 3; default: 4 }
    }
    private func fill(_ level: Int) -> Color {
        level == 0 ? Folio.wash.opacity(0.7) : Folio.accent.opacity([0, 0.3, 0.52, 0.75, 1][level])
    }
}
