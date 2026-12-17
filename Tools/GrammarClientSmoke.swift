import Foundation

private final class StubProtocol: URLProtocol {
    static var response = ""
    static var status = 200
    static var requestBody: [String: Any] = [:]
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var body = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                body.append(buffer, count: count)
            }
        }
        Self.requestBody = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.response.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main
enum GrammarClientSmoke {
    static func main() async throws {
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.protocolClasses = [StubProtocol.self]
        let client = GrammarClient(session: URLSession(configuration: sessionConfig))
        var config = GrammarConfiguration(provider: .ollama, model: "test", apiKey: "", ollamaURL: "http://fixture.invalid", lmStudioURL: "http://fixture.invalid")
        func respond(_ text: String, reason: String = "stop") throws {
            StubProtocol.response = String(data: try JSONSerialization.data(withJSONObject: ["message": ["role": "assistant", "content": text], "done_reason": reason, "prompt_eval_count": 12, "eval_count": 5]), encoding: .utf8)!
        }
        try respond("She has an apple.")
        let result = try await client.complete("She have an apple.", using: config)
        precondition(result.text == "She has an apple." && result.inputTokens == 12 && !result.tokensEstimated)
        precondition(StubProtocol.requestBody["think"] as? Bool == false)
        precondition((StubProtocol.requestBody["options"] as? [String: Any])?["num_predict"] as? Int == 4096)
        config.thinking = true
        try respond("<think>reasoning</think>\nShe has an apple.")
        let whitespace = try await client.correct("  She have an apple.\n", using: config)
        precondition(whitespace == "  She has an apple.\n")
        precondition(StubProtocol.requestBody["think"] as? Bool == true)
        try respond("Title\n---\nShe has an apple.")
        let markdown = try await client.correct("Title\n---\nShe have an apple.", using: config)
        precondition(markdown.contains("\n---\n"))
        try respond("Visit https://wrong.example; it works.")
        do { _ = try await client.correct("Visit https://right.example; it work.", using: config); fatalError("Damaged URL accepted") }
        catch GrammarError.preservationFailed {}
        try respond("Partial", reason: "length")
        do { _ = try await client.correct("She have an apple.", using: config); fatalError("Truncation accepted") }
        catch GrammarError.truncatedResponse {}
        // A protected-only input should not call the failing provider.
        let url = try await client.complete("https://right.example", using: config)
        precondition(url.text == "https://right.example" && url.inputTokens == 0)
        StubProtocol.response = "{\"choices\":[{\"finish_reason\":\"length\",\"message\":{\"role\":\"assistant\",\"content\":\"Partial\"}}]}"
        let openAI = GrammarConfiguration(provider: .lmStudio, model: "test", apiKey: "", ollamaURL: "", lmStudioURL: "http://fixture.invalid")
        do { _ = try await client.correct("She have an apple.", using: openAI); fatalError("OpenAI truncation accepted") }
        catch GrammarError.truncatedResponse {}
        StubProtocol.status = 503
        do { _ = try await client.correct("She have an apple.", using: config); fatalError("HTTP failure accepted") }
        catch GrammarError.badResponse {}
        let task = Task { try await Task.sleep(nanoseconds: 100_000_000); return try await client.correct("She have an apple.", using: config) }
        task.cancel()
        do { _ = try await task.value; fatalError("Cancellation ignored") } catch is CancellationError {}
        print("Grammar client smoke passed: requests, thinking, tokens, whitespace, Markdown, protection, truncation, provider errors, cancellation")
    }
}
