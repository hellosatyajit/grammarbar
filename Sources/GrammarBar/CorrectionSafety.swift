import Foundation

/// Conservative invariants for text that the model must not rewrite.
enum CorrectionSafety {
    static func protectedSpans(_ text: String) -> [String] {
        let pattern = #"(?s)```.*?```|`[^`\n]+`|https?://[^\s<>]+|[\w.+-]+@[\w.-]+\.[A-Za-z]{2,}|\b[A-Za-z0-9_-]+:\d+(?:\.\d+)*[A-Za-z0-9._-]*|\b\d+(?:[,.]\d+)*\b"#
        let regex = try! NSRegularExpression(pattern: pattern)
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            guard let range = Range($0.range, in: text) else { return nil }
            let span = String(text[range])
            guard span.hasPrefix("http") else { return span }
            var url = span
            let brackets: [Character: Character] = [")": "(", "]": "[", "}": "{"]
            while let last = url.last {
                if ".,;:!?".contains(last) { url.removeLast(); continue }
                if let opening = brackets[last], url.filter({ $0 == last }).count > url.filter({ $0 == opening }).count {
                    url.removeLast()
                    continue
                }
                break
            }
            return url
        }
    }

    static func preserves(_ original: String, in output: String) -> Bool {
        guard protectedSpans(original) == protectedSpans(output) else { return false }
        let originalLines = original.components(separatedBy: "\n")
        let outputLines = output.components(separatedBy: "\n")
        guard originalLines.count == outputLines.count else { return false }
        for (index, pair) in zip(originalLines, outputLines).enumerated() {
            let (before, after) = pair
            let beforeBody = before.hasSuffix("\r") ? String(before.dropLast()) : before
            let afterBody = after.hasSuffix("\r") ? String(after.dropLast()) : after
            if index < originalLines.count - 1 && beforeBody.hasSuffix("  ") && !afterBody.hasSuffix("  ") { return false }
            if before.trimmingCharacters(in: .whitespaces).isEmpty && before != after { return false }
            if before.trimmingCharacters(in: .whitespaces) == "---" && before != after { return false }
            for marker in ["`", "**"] {
                if before.components(separatedBy: marker).count != after.components(separatedBy: marker).count { return false }
            }
            let pattern = #"^\s*(?:[-*+] |\d+\. |#{1,6} |> )"#
            if let range = before.range(of: pattern, options: .regularExpression), !after.hasPrefix(String(before[range])) { return false }
        }
        return true
    }
}
