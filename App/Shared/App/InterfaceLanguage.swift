import Foundation

enum InterfaceLanguage: String, CaseIterable {
    case system, english = "en", chinese = "zh-Hans", japanese = "ja"
    var title: String { switch self { case .system: L10n.key("跟随系统"); case .english: "English"; case .chinese: "简体中文"; case .japanese: "日本語" } }
    var code: String {
        if self != .system { return rawValue }
        for id in Locale.preferredLanguages {
            if id.hasPrefix("zh") { return "zh-Hans" }; if id.hasPrefix("ja") { return "ja" }; if id.hasPrefix("en") { return "en" }
        }
        return "en"
    }
    var locale: Locale { Locale(identifier: code) }
}
enum L10n {
    static var current: InterfaceLanguage { InterfaceLanguage(rawValue: UserDefaults.standard.string(forKey: "ui.language") ?? "") ?? .system }
    private static let bundles: [String: Bundle] = Dictionary(uniqueKeysWithValues: ["en", "ja"].compactMap { code in
        Bundle.main.path(forResource: code, ofType: "lproj").flatMap(Bundle.init(path:)).map { (code, $0) }
    })
    static func key(_ key: String, language: InterfaceLanguage = current) -> String {
        let code = language.code
        guard code != "zh-Hans", let bundle = bundles[code] else { return key }
        return bundle.localizedString(forKey: key, value: key, table: "Localizable")
    }
}
struct InterfaceTemplate: ExpressibleByStringInterpolation {
    var format: String, arguments: [String]
    init(stringLiteral value: String) { format = value; arguments = [] }
    struct StringInterpolation: StringInterpolationProtocol {
        var format = "", arguments: [String] = []
        init(literalCapacity: Int, interpolationCount: Int) { format.reserveCapacity(literalCapacity) }
        mutating func appendLiteral(_ value: String) { format += value }
        mutating func appendInterpolation<T>(_ value: T) { format += "{\(arguments.count)}"; arguments.append(String(describing: value)) }
    }
    init(stringInterpolation: StringInterpolation) { format = stringInterpolation.format; arguments = stringInterpolation.arguments }
}
func UI(_ template: InterfaceTemplate) -> String {
    let format = L10n.key(template.format)
    guard !template.arguments.isEmpty else { return format }
    // Expand placeholders once. Text typed by the user is never interpreted as another placeholder.
    var text = "", index = format.startIndex
    while index < format.endIndex {
        if format[index] == "{", let end = format[index...].firstIndex(of: "}"),
           let n = Int(format[format.index(after: index)..<end]), template.arguments.indices.contains(n) {
            text += template.arguments[n]; index = format.index(after: end)
        } else { text.append(format[index]); index = format.index(after: index) }
    }
    return text
}
