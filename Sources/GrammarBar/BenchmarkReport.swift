import Foundation

struct BenchmarkReport: Decodable, Identifiable {
    struct Run: Decodable {
        let datasetSHA256: String
        let promptVersion: String
        let thinking: Bool
        let startedAt: String
    }
    let schemaVersion: Int
    let dataset: String
    let split: String
    let model: String
    let provider: String
    let caseCount: Int
    let metric: String
    let precision: Double
    let recall: Double
    let f05: Double
    let unchangedRate: Double?
    let failureRate: Double
    let p50Latency: Double
    let p95Latency: Double
    let costPerThousand: Double?
    let run: Run
    let categoryOutput: String

    var id: String { run.datasetSHA256 + provider + model + run.startedAt }

    static func load(_ data: Data) throws -> BenchmarkReport {
        guard data.count <= 10_000_000 else { throw invalid }
        let report = try JSONDecoder().decode(Self.self, from: data)
        guard report.schemaVersion == 1, report.caseCount > 0, report.metric == "ERRANT F0.5",
              !report.dataset.isEmpty, !report.model.isEmpty,
              [report.precision, report.recall, report.f05, report.failureRate].allSatisfy({ $0.isFinite && (0...1).contains($0) }),
              report.unchangedRate.map({ $0.isFinite && (0...1).contains($0) }) ?? true,
              report.p50Latency.isFinite, report.p50Latency >= 0,
              report.p95Latency.isFinite, report.p95Latency >= report.p50Latency,
              report.costPerThousand.map({ $0.isFinite && $0 >= 0 }) ?? true else { throw invalid }
        return report
    }

    private static var invalid: NSError {
        NSError(domain: "BenchmarkReport", code: 1, userInfo: [NSLocalizedDescriptionKey: "Choose a valid report produced by Tools/benchmarks/benchmark.py score."])
    }
}
