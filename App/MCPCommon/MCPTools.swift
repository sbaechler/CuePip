import Foundation
import CoreFoundation

struct MCPFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// The same definitions advertise and enforce the tool contract. No paths, shell
/// commands, service credentials or model-generated code are accepted here.
indirect enum MCPField: Sendable {
    case text(Int), choice([String]), integer(Int,Int), boolean
    case object([String:MCPField], [String]), array(MCPField, Int)
    var schema: [String:Any] {
        switch self {
        case .text(let max): ["type":"string","minLength":1,"maxLength":max]
        case .choice(let values): ["type":"string","enum":values]
        case .integer(let lo,let hi): ["type":"integer","minimum":lo,"maximum":hi]
        case .boolean: ["type":"boolean"]
        case .object(let fields,let required): ["type":"object","properties":fields.mapValues(\.schema),"additionalProperties":false,"required":required]
        case .array(let item,let count): ["type":"array","items":item.schema,"minItems":1,"maxItems":count]
        }
    }
    func validate(_ value: Any, at path: String = "arguments") throws {
        switch self {
        case .text(let max):
            if let s = value as? String, !s.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty, s.unicodeScalars.count <= max { return }
        case .choice(let allowed): if let s = value as? String, allowed.contains(s) { return }
        case .integer(let lo, let hi):
            if let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue == Double(n.intValue), (lo...hi).contains(n.intValue) { return }
        case .boolean: if let n = value as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() { return }
        case .object(let fields, let required):
            if let dict = value as? [String:Any] {
                for key in required where dict[key] == nil { throw MCPFailure("Missing \(path).\(key)") }
                for (key,v) in dict {
                    guard let f = fields[key] else { throw MCPFailure("Unexpected field: \(path).\(key)") }
                    try f.validate(v, at: path+"."+key)
                }
                return
            }
        case .array(let item, let count):
            if let arr = value as? [Any], (1...count).contains(arr.count) {
                for (i,v) in arr.enumerated() { try item.validate(v, at: "\(path)[\(i)]") }; return
            }
        }
        throw MCPFailure("Invalid value for \(path); see the tool input schema.")
    }
}

struct MCPTool: Sendable {
    let name: String, summary: String, input: MCPField, readOnly: Bool
    init(_ name: String, _ summary: String, _ fields: [String:MCPField] = [:], _ required: [String] = [], readOnly: Bool = true) {
        self.name = name; self.summary = summary; self.input = .object(fields,required); self.readOnly = readOnly
    }
    var definition: [String:Any] {
        ["name":name,"description":summary,"inputSchema":input.schema,
         "annotations":["readOnlyHint":readOnly,"destructiveHint":false,"openWorldHint":false]]
    }
    static let track = MCPField.choice(["all","english","japanese","everyday"])
    static let kind = MCPField.choice(["all","vocabulary","grammar"])
    static let card = MCPField.object(["front":.text(4000),"back":.text(8000),"track":.choice(["english","japanese","everyday"]),
                                       "kind":kind,"topic":.text(120),"source":.text(300)], ["front","back","track"])
    static let all: [MCPTool] = [
        .init("get_status","Return card, due, new and pending inbox counts and the current study page. Does not return card text."),
        .init("list_collections","List built-in collections and locally saved views with their IDs, tracks, kinds and tags."),
        .init("search_cards","Page through matching cards (newest first). query searches fronts/backs; tag includes descendants. Filters intersect; omitted filters search the whole library.",
              ["query":.text(500),"tag":.text(120),"track":track,"kind":kind,"view_id":.text(36),"offset":.integer(0,10000000),"limit":.integer(1,50)]),
        .init("get_card","Read one card by its UUID, including the answer, notes, context, tags and schedule.",["id":.text(36)],["id"]),
        .init("list_inbox","List inbox note previews, newest first. Defaults to pending items.",["status":.choice(["pending","converted","ignored","all"]),"limit":.integer(1,50),"offset":.integer(0,10000000)]),
        .init("capture_note","Save text as a pending inbox note. Optional source is a title. Does not invoke AI.",["text":.text(32000),"source":.text(300)],["text"],readOnly:false),
        .init("add_cards","Validate and preview up to 50 cards. Set commit=true only when the user wants them saved. Duplicate fronts in the same track are skipped, never overwritten. kind defaults to vocabulary for languages; everyday uses all. Optional view_id applies its tag and requires matching track/kind.",
              ["cards":.array(card,50),"commit":.boolean,"view_id":.text(36)],["cards"],readOnly:false),
        .init("create_collection","Create and select a named local view. With just a name, it collects cards with that tag; otherwise the rules are intersected. Existing views are not replaced.",
              ["name":.text(80),"track":track,"kind":kind,"tag":.text(120)],["name"],readOnly:false),
        .init("open_view","Show a page in the Mac app. Optional view_id selects a saved view; alternatively specify track and kind. Does not score or advance reviews.",
              ["page":.choice(["dashboard","inbox","library","review","stats"]),"track":track,"kind":kind,"view_id":.text(36)],["page"],readOnly:false),
        .init("open_studio","Open Card Studio with optional source text for human review. Does not send text to a model or save cards.",["text":.text(64000)],readOnly:false)
    ]
    static func named(_ name: String) throws -> MCPTool {
        guard let t = all.first(where: { $0.name == name }) else { throw MCPFailure("Unknown tool: \(name)") }; return t
    }
}
