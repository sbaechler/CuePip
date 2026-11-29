// Offline synthetic data only. Compile alongside Sources/LingoVaultCore/*.swift with swiftc -O.
import Foundation
let day = 86_400.0, now = Date(timeIntervalSince1970: 1_800_000_000)
var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(secondsFromGMT: 0)!
let ids = (0..<127).map { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", $0))! }
let events = (0..<50_000).map { i in
    ReviewEventSnapshot(itemID: ids[i % ids.count], exerciseMode: i.isMultiple(of: 2) ? .flashcard : .typedRecall,
                        isCorrect: !i.isMultiple(of: 4), createdAt: now.addingTimeInterval(-Double(i % 780) * day))
}
let cards = (0..<10_000).map { i in
    MemoryItemSnapshot(frontText: "Card \(i)", backText: "Answer", tagPaths: ["Language", "Language/Japanese", "Topic/\(i % 3)"])
}
func measure(_ name: String, _ run: () -> Int) {
    var samples: [Double] = [], check = 0
    for pass in 0..<8 {
        let start = DispatchTime.now().uptimeNanoseconds
        let result = run()
        if pass > 0 { samples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6) }
        check += result
    }
    print("\(name): median \(String(format: "%.2f",samples.sorted()[3])) ms; checksum \(check)")
}
measure("stats 50k") {
    let s = StatsDashboardPresenter.makeReviewSummary(events: events, now: now, calendar: calendar)
    return s.totalReviews + s.todayReviews + s.longestStreak + s.currentStreak + s.difficultItems.count
        + s.reviewActivity.reduce(0) { $0 + $1.correctCount } + s.exerciseModeBreakdown.count
}
measure("tag filter 10k") {
    TagFilter.filter(cards, selectedTagPaths: ["Language/Japanese", "Topic/1"], matchMode: .all).count
}
