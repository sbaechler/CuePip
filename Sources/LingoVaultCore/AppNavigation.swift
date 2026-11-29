import Foundation

public enum AppTab: String, CaseIterable, Identifiable, Sendable {
    case dashboard
    case inbox
    case review
    case library
    case stats

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .dashboard: "今天"
        case .inbox: "收件箱"
        case .review: "复习"
        case .library: "词库"
        case .stats: "统计"
        }
    }

    public var systemImage: String {
        switch self {
        case .dashboard: "sun.max"
        case .inbox: "tray"
        case .review: "rectangle.on.rectangle.angled"
        case .library: "books.vertical"
        case .stats: "chart.bar"
        }
    }
}
