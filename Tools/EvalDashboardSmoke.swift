import AppKit
import SwiftUI

@main
enum EvalDashboardSmoke {
    @MainActor
    static func main() {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        let settings = AppSettings()
        let model = EvalDashboardModel(settings: settings)
        if let reportPath = ProcessInfo.processInfo.environment["GRAMMARBAR_TEST_REPORT"] {
            do {
                let data = try Data(contentsOf: URL(fileURLWithPath: reportPath))
                try model.loadBenchmark(data)
                try model.loadBenchmark(data)
                precondition(model.benchmarkReports.count == 1)
                var invalid = try JSONSerialization.jsonObject(with: data) as! [String: Any]
                invalid["f05"] = 2.0
                let invalidData = try JSONSerialization.data(withJSONObject: invalid)
                precondition((try? BenchmarkReport.load(invalidData)) == nil)
            } catch { fatalError("Report import failed: \(error)") }
        }
        let hostingView = NSHostingView(rootView: EvalDashboardView(model: model))
        hostingView.sizingOptions = []
        hostingView.frame = NSRect(x: 0, y: 0, width: 920, height: 680)
        let window = NSWindow(contentRect: hostingView.frame, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.contentView = hostingView
        window.orderFront(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            if let path = ProcessInfo.processInfo.environment["GRAMMARBAR_TEST_SCREENSHOT"],
               let image = hostingView.bitmapImageRepForCachingDisplay(in: hostingView.bounds) {
                hostingView.cacheDisplay(in: hostingView.bounds, to: image)
                try! image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
            }
            application.terminate(nil)
        }
        application.run()
    }
}
