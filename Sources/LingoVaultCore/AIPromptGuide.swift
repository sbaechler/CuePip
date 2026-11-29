import Foundation

public struct AIPromptGuide: Equatable, Sendable {
    public var completionRules: [String]
    public var freeResponseFocus: String
    public var contextFillInstruction: String
    public var tagGuidance: String

    public init(
        completionRules: [String],
        freeResponseFocus: String,
        contextFillInstruction: String,
        tagGuidance: String
    ) {
        self.completionRules = completionRules
        self.freeResponseFocus = freeResponseFocus
        self.contextFillInstruction = contextFillInstruction
        self.tagGuidance = tagGuidance
    }

    public static func make(strategy: AICardStrategyContext) -> AIPromptGuide {
        switch strategy.kind {
        case .language:
            return AIPromptGuide(
                completionRules: [
                    "backText 必须优先给出简洁的中文释义、意译或中文解释。",
                    "contextText 应尽量保留原语言，优先给出自然例句，或保留用户原始上下文。",
                    "notes 应使用中文，突出用法、搭配、语气、易错点或记忆提示。",
                    "phonetic 只在单词、短语等确实需要时填写音标，其余情况可留空。",
                ],
                freeResponseFocus: "表达是否正确、自然、贴合目标语言。",
                contextFillInstruction: "生成一句原语言里的自然练习句，并将目标表达替换为 _____。",
                tagGuidance: "主标签定义大类；二级标签只是弱提示，用来帮助判断语种或场景。如果标签和内容不完全一致，以内容本身为准。"
            )
        case .general:
            return AIPromptGuide(
                completionRules: [
                    "backText 应优先给出简洁的中文定义、答案、解释或关键结论。",
                    "contextText 应保留原文例子、引用、场景句或应用描述，不要强行翻译成词典格式。",
                    "notes 应使用中文，强调概念差异、核心关系、适用边界或记忆提示。",
                    "phonetic should usually be empty unless pronunciation is genuinely helpful; 音标通常留空。",
                ],
                freeResponseFocus: "概念是否准确、完整、清晰。",
                contextFillInstruction: "生成一句面向知识回忆的定义线索、场景句或判断句，并将目标概念替换为 _____。",
                tagGuidance: "主标签定义大类；二级标签只是可选的领域提示。未来新增标签时也沿用这条规则，不要把标签当作硬编码模板。"
            )
        }
    }
}
