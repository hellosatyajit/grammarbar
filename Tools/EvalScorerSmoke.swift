import Foundation

@main
enum EvalScorerSmoke {
    static func main() {
        let exactCase = GrammarEvalCase("exact", "Test", "She don't go.", "She doesn't go.")
        let exact = GrammarScorer.score(test: exactCase, output: "She doesn't go.", latency: 0.1)
        precondition(exact.score == 100 && exact.exact)

        let protectedCase = GrammarEvalCase("url", "Test", "visit https://example.com it work", "Visit https://example.com; it works.")
        let damaged = GrammarScorer.score(test: protectedCase, output: "Visit https://example.org; it works.", latency: 0.1)
        precondition(!damaged.preservationPassed && damaged.score < 85)

        let artifact = GrammarScorer.score(test: exactCase, output: "---", latency: 0.1)
        precondition(artifact.score == 0)
        let wrongCase = GrammarScorer.score(test: exactCase, output: "she doesn't go.", latency: 0)
        precondition(!wrongCase.exact && wrongCase.score < 100)
        let formatting = GrammarEvalCase("format", "Test", "Hi,\n\nShe don't go.", "Hi,\n\nShe doesn't go.")
        let collapsed = GrammarScorer.score(test: formatting, output: "Hi, She doesn't go.", latency: 0)
        precondition(!collapsed.exact && !collapsed.preservationPassed && collapsed.score <= 40)
        let contradictory = GrammarEvalCase("bad-reference", "Test", "visit https://example.com", "Visit https://example.org")
        precondition(GrammarScorer.score(test: contradictory, output: "Visit https://example.org", latency: 0).score <= 40)
        precondition(!CorrectionSafety.preserves("Use `a` and `a`.", in: "Use `a`."))
        precondition(!CorrectionSafety.preserves("Cost 12 in 3 days.", in: "Cost 13 in 3 days."))
        precondition(CorrectionSafety.preserves("visit https://example.com it work", in: "Visit https://example.com; it works."))
        let balancedURL = "https://en.wikipedia.org/wiki/Function_(mathematics)"
        precondition(!CorrectionSafety.preserves("Visit " + balancedURL, in: "Visit " + String(balancedURL.dropLast())))
        precondition(CorrectionSafety.preserves("Visit (" + balancedURL + ")", in: "Visit " + balancedURL + "."))
        precondition(!CorrectionSafety.preserves("First line  \nSecond line", in: "First line\nSecond line"))
        precondition(CorrectionSafety.preserves("First line  \nSecond line", in: "First line.  \nSecond line."))
        precondition(Set(GrammarEvalSuite.quickCases.map(\.category)).contains("No overcorrection"))
        precondition(Set(GrammarEvalSuite.quickCases.map(\.category)).contains("Formatting"))
        precondition(GrammarEvalSuite.quickCases.count == 12)
        print("Eval scorer smoke test passed")
    }
}
