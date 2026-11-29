import XCTest
@testable import LingoVaultCore

final class OpenAIRequestBuilderTests: XCTestCase {
    func testBuildChatCompletionsRequestUsesConfiguredBaseURLHeadersAndModel() throws {
        let configuration = OpenAICompatibleConfiguration(
            baseURL: URL(string: "https://api.example.com/v1")!,
            apiKey: "secret-key",
            model: "gpt-4.1-mini",
            customHeaders: [
                "HTTP-Referer": "https://lingovault.app",
                "X-App-Name": "LingoVault",
            ]
        )

        let request = try OpenAIRequestBuilder.makeChatCompletionsRequest(
            configuration: configuration,
            systemPrompt: "You are a tutor.",
            userPrompt: "Explain ubiquitous."
        )

        XCTAssertEqual(request.url?.absoluteString, "https://api.example.com/v1/chat/completions")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer secret-key")
        XCTAssertEqual(request.value(forHTTPHeaderField: "HTTP-Referer"), "https://lingovault.app")
        XCTAssertEqual(request.httpMethod, "POST")

        let body = try XCTUnwrap(request.httpBody)
        let payload = try JSONSerialization.jsonObject(with: body) as? [String: Any]

        XCTAssertEqual(payload?["model"] as? String, "gpt-4.1-mini")
        XCTAssertNil(payload?["response_format"])
        XCTAssertEqual((payload?["messages"] as? [[String: String]])?.count, 2)
    }

    func testBuildChatCompletionsRequestNormalizesRootBaseURLToV1Endpoint() throws {
        let configuration = OpenAICompatibleConfiguration(
            baseURL: URL(string: "https://api.example.com/")!,
            apiKey: "secret-key",
            model: "claude"
        )

        let request = try OpenAIRequestBuilder.makeChatCompletionsRequest(
            configuration: configuration,
            systemPrompt: "Return JSON only.",
            userPrompt: "Ping"
        )

        XCTAssertEqual(request.url?.absoluteString, "https://api.example.com/v1/chat/completions")
    }
}

extension OpenAIRequestBuilderTests {
    func testExplicitReasoningAndProviderDefaultsProduceDifferentRequests() throws {
        var c = OpenAICompatibleConfiguration(baseURL: URL(string: "https://fixture.invalid")!, apiKey: "fixture", model: "picked-model")
        func body() throws -> [String: Any] {
            let req = try OpenAIRequestBuilder.makeChatCompletionsRequest(configuration: c, systemPrompt: "a", userPrompt: "b")
            return try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(req.httpBody)) as? [String: Any])
        }
        XCTAssertNil(try body()["reasoning_effort"]); XCTAssertNil(try body()["temperature"])
        c.reasoningEffort = "high"
        XCTAssertEqual(try body()["reasoning_effort"] as? String, "high")
        XCTAssertEqual(try body()["model"] as? String, "picked-model")
        XCTAssertNil(try body()["temperature"])
    }
}
