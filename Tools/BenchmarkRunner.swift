import Foundation
import CryptoKit

private struct Dataset: Decodable {
    struct Case: Codable { let id: String; let input: String; let references: [String] }
    let schemaVersion: Int
    let name: String
    let split: String
    let license: String
    let revision: String
    let cases: [Case]
}

@main
enum BenchmarkRunner {
    static func main() async throws {
        var options: [String: String] = [:]
        var arguments = Array(CommandLine.arguments.dropFirst())
        if arguments == ["--help"] {
            print("--dataset FILE --output FILE --provider ollama|lmStudio|openRouter --model ID [--endpoint URL] [--thinking true|false] [--timeout SECONDS] [--max-output-tokens N] [--warmup N]")
            return
        }
        while !arguments.isEmpty {
            guard arguments.count >= 2, arguments[0].hasPrefix("--"), options[arguments[0]] == nil else { throw failure("Expected unique --option value pairs; use --help.") }
            options[arguments.removeFirst()] = arguments.removeFirst()
        }
        let known: Set<String> = ["--dataset", "--output", "--provider", "--model", "--endpoint", "--thinking", "--timeout", "--max-output-tokens", "--warmup"]
        guard Set(options.keys).isSubset(of: known), let datasetPath = options["--dataset"], let outputPath = options["--output"],
              let model = options["--model"], !model.isEmpty else { throw failure("Provide --dataset, --output, --provider, and --model; use --help.") }
        let provider: ProviderKind
        switch options["--provider"] {
        case "ollama": provider = .ollama
        case "lmStudio": provider = .lmStudio
        case "openRouter": provider = .openRouter
        default: throw failure("Provider must be ollama, lmStudio, or openRouter.")
        }
        guard let timeout = Double(options["--timeout"] ?? "45"), timeout > 0, timeout.isFinite,
              let limit = Int(options["--max-output-tokens"] ?? "4096"), limit > 0,
              let warmup = Int(options["--warmup"] ?? "0"), (0...10).contains(warmup),
              ["true", "false"].contains(options["--thinking"] ?? "false") else { throw failure("Invalid timeout, token limit, warmup, or thinking option.") }
        let data = try Data(contentsOf: URL(fileURLWithPath: datasetPath))
        let dataset = try JSONDecoder().decode(Dataset.self, from: data)
        guard dataset.schemaVersion == 1, !dataset.cases.isEmpty,
              Set(dataset.cases.map(\.id)).count == dataset.cases.count else { throw failure("Invalid or empty dataset manifest.") }
        let key = ProcessInfo.processInfo.environment["OPENROUTER_API_KEY"] ?? ""
        if provider == .openRouter && key.isEmpty { throw GrammarError.missingAPIKey }
        let config = GrammarConfiguration(provider: provider, model: model, apiKey: key,
            ollamaURL: options["--endpoint"] ?? "http://127.0.0.1:11434",
            lmStudioURL: options["--endpoint"] ?? "http://127.0.0.1:1234",
            thinking: options["--thinking"] == "true", timeout: timeout, maxOutputTokens: limit)
        // Never silently overwrite a previous run or its dataset.
        guard !FileManager.default.fileExists(atPath: outputPath),
              FileManager.default.createFile(atPath: outputPath, contents: nil) else { throw failure("Output already exists or cannot be created.") }
        let file = try FileHandle(forWritingTo: URL(fileURLWithPath: outputPath))
        defer { try? file.close() }
        func write(_ value: [String: Any]) throws {
            var line = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
            line.append(10)
            try file.write(contentsOf: line)
        }
        try write(["type": "run", "schemaVersion": 1, "dataset": dataset.name, "split": dataset.split,
                   "license": dataset.license, "revision": dataset.revision,
                   "datasetSHA256": SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(),
                   "provider": provider.rawValue, "model": model, "thinking": config.thinking,
                   "timeoutSeconds": timeout, "maxOutputTokens": limit, "warmupRequests": warmup,
                   "promptVersion": GrammarClient.promptVersion, "caseCount": dataset.cases.count,
                   "startedAt": ISO8601DateFormatter().string(from: Date())])
        let client = GrammarClient()
        for _ in 0..<warmup { _ = try await client.complete("This sentence is already correct.", using: config) }
        for (index, test) in dataset.cases.enumerated() {
            let start = ProcessInfo.processInfo.systemUptime
            var result: [String: Any] = ["type": "case", "id": test.id, "input": test.input]
            do {
                let completion = try await client.complete(test.input, using: config)
                result["output"] = completion.text
                result["inputTokens"] = completion.inputTokens
                result["outputTokens"] = completion.outputTokens
                result["tokensEstimated"] = completion.tokensEstimated
            } catch {
                result["output"] = test.input // No edit on failure, matching app behavior.
                result["error"] = error.localizedDescription
            }
            result["latencySeconds"] = ProcessInfo.processInfo.systemUptime - start
            try write(result)
            FileHandle.standardError.write(Data("\(index + 1)/\(dataset.cases.count)\n".utf8))
        }
        try write(["type": "complete", "caseCount": dataset.cases.count])
    }

    private static func failure(_ message: String) -> NSError { NSError(domain: "BenchmarkRunner", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
}
