import AppKit
import ApplicationServices


@main
enum TextBridgeSmoke {
    @MainActor static func main() async throws {
        guard AXIsProcessTrusted() else { throw NSError(domain: "TextBridgeSmoke", code: 1, userInfo: [NSLocalizedDescriptionKey: "Accessibility permission is needed for this runtime test."]) }
        let directory = URL(fileURLWithPath: CommandLine.arguments[1])
        var sequence = 0
        func configure(_ text: String, location: Int = 0, length: Int = 0, field: Int = 0) async throws {
            sequence += 1
            let data = try JSONSerialization.data(withJSONObject: ["text": text, "location": location, "length": length, "field": field, "sequence": sequence], options: [.sortedKeys])
            try data.write(to: directory.appendingPathComponent("command.json"), options: .atomic)
            for _ in 0..<100 {
                if (try? Data(contentsOf: directory.appendingPathComponent("ack.json"))) == data {
                    try await Task.sleep(nanoseconds: 100_000_000)
                    return
                }
                try await Task.sleep(nanoseconds: 30_000_000)
            }
            fatalError("Fixture did not acknowledge command")
        }
        let clipboard = NSPasteboard.general
        let oldItems = (clipboard.pasteboardItems ?? []).map { item in
            Dictionary(uniqueKeysWithValues: item.types.compactMap { type in item.data(forType: type).map { (type, $0) } })
        }
        defer {
            clipboard.clearContents()
            clipboard.writeObjects(oldItems.map { values in
                let item = NSPasteboardItem()
                for (type, data) in values { item.setData(data, forType: type) }
                return item
            })
        }
        clipboard.clearContents(); clipboard.setString("original clipboard", forType: .string)
        try await configure("She have an apple.")
        let whole = try await TextBridge.capture()
        precondition(!whole.isSelection && TextBridge.isCurrent(whole))
        try await TextBridge.replace(whole, with: "She has an apple.")
        let corrected = try await TextBridge.capture()
        precondition(corrected.text == "She has an apple.")
        precondition(clipboard.string(forType: .string) == "original clipboard")
        let unverifiable = TextSnapshot(element: corrected.element, text: corrected.text, isSelection: false, usesClipboard: true,
                                        fullText: corrected.fullText, selectedRange: corrected.selectedRange, processID: corrected.processID)
        precondition(!TextBridge.isCurrent(unverifiable))
        let changeCount = clipboard.changeCount
        try await TextBridge.replace(corrected, with: corrected.text)
        precondition(clipboard.changeCount == changeCount)
        try await configure("She have an apple.", location: 0, length: 3)
        let selected = try await TextBridge.capture()
        precondition(selected.isSelection && selected.text == "She")
        try await TextBridge.replace(selected, with: "They")
        let selectionResult = try await TextBridge.capture()
        precondition(selectionResult.text == "They have an apple.")
        try await configure("She have an apple.")
        let original = try await TextBridge.capture()
        try await configure("She have an apple. More typing.")
        do { try await TextBridge.replace(original, with: "She has an apple."); fatalError("Changed text overwritten") }
        catch TextBridgeError.targetChanged {}
        try await configure("She have an apple.", location: 2)
        do { try await TextBridge.replace(original, with: "She has an apple."); fatalError("Changed selection overwritten") }
        catch TextBridgeError.targetChanged {}
        try await configure("She have an apple.", field: 1)
        do { try await TextBridge.replace(original, with: "She has an apple."); fatalError("Changed field overwritten") }
        catch TextBridgeError.targetChanged {}
        try await configure("She have an apple.")
        let beforeClipboardChange = try await TextBridge.capture()
        let userCopy = Task { @MainActor in
            try await Task.sleep(nanoseconds: 100_000_000)
            clipboard.clearContents(); clipboard.setString("new user clipboard", forType: .string)
        }
        try await TextBridge.replace(beforeClipboardChange, with: "She has an apple.")
        try await userCopy.value
        precondition(clipboard.string(forType: .string) == "new user clipboard")
        print("TextBridge runtime passed: whole field, selection, unchanged, stale text/selection/field, clipboard restoration and ownership")
    }
}
