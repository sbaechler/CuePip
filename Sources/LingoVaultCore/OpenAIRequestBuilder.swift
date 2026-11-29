import Foundation

public struct OpenAICompatibleConfiguration: Codable, Equatable, Sendable {
    public var baseURL: URL
    public var apiKey: String
    public var reasoningEffort: String?
    public var model: String
    public var customHeaders: [String: String]

    public init(
        baseURL: URL,
        apiKey: String,
        model: String,
        customHeaders: [String: String] = [:], reasoningEffort: String? = nil
    ) {
        self.baseURL = baseURL
        self.reasoningEffort = reasoningEffort
        self.apiKey = apiKey
        self.model = model
        self.customHeaders = customHeaders
    }
}

public struct OpenAIChatChoice: Decodable, Sendable {
    public struct Message: Decodable, Sendable {
        public var role: String?
        /// Optional: providers return `"content": null` alongside a `content_filter`
        /// finish reason. A non-optional field turned that into a raw decoding error
        /// instead of the intended "no usable content" message.
        public var content: String?
    }

    public var message: Message
}

public struct OpenAIChatCompletionResponse: Decodable, Sendable {
    public var choices: [OpenAIChatChoice]
}

public enum OpenAIRequestBuilder {
    public static func makeChatCompletionsRequest(
        configuration: OpenAICompatibleConfiguration,
        systemPrompt: String,
        userPrompt: String,
        temperature: Double? = nil
    ) throws -> URLRequest {
        let endpoint = normalizedBaseURL(from: configuration.baseURL)
            .appending(path: "chat")
            .appending(path: "completions")
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(configuration.apiKey)", forHTTPHeaderField: "Authorization")
        configuration.customHeaders.forEach { key, value in
            request.setValue(value, forHTTPHeaderField: key)
        }

        var body: [String: Any] = [
            "model": configuration.model,

            "messages": [
                [
                    "role": "system",
                    "content": systemPrompt,
                ],
                [
                    "role": "user",
                    "content": userPrompt,
                ],
            ],
        ]
        if let effort = configuration.reasoningEffort { body["reasoning_effort"] = effort }
        else if let temperature { body["temperature"] = temperature }
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [])
        return request
    }

    private static func normalizedBaseURL(from url: URL) -> URL {
        let trimmedPath = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard trimmedPath.isEmpty else { return url }
        return url.appending(path: "v1")
    }
}
