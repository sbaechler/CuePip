import Foundation

public struct AppWindowSize: Equatable, Sendable {
    public var width: Double
    public var height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }
}

public enum AppWindowLayout {
    public static let macDefault = AppWindowSize(width: 1360, height: 860)
    public static let macMinimum = AppWindowSize(width: 1024, height: 720)
    public static let editorIdeal = AppWindowSize(width: 1080, height: 820)
    public static let editorMinimum = AppWindowSize(width: 920, height: 720)
}
