import AppKit
import ApplicationServices

struct TextSnapshot: @unchecked Sendable {
    let element: AXUIElement?
    let text: String
    let isSelection: Bool
    let usesClipboard: Bool
    let fullText: String?
    let selectedRange: NSRange?
    let processID: pid_t
}

enum TextBridgeError: LocalizedError {
    case accessibilityRequired
    case noTextField
    case replacementFailed
    case targetChanged

    var errorDescription: String? {
        switch self {
        case .accessibilityRequired: return "Allow GrammarBar in System Settings → Privacy & Security → Accessibility."
        case .noTextField: return "Place the cursor in an editable text field and try again."
        case .targetChanged: return "Not pasted. Use Copy Last Correction."
        case .replacementFailed: return "The app could read this field but could not replace its text."
        }
    }
}

@MainActor
enum TextBridge {
    static func requestAccessibility() -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    static func capture() async throws -> TextSnapshot {
        guard AXIsProcessTrusted() else { throw TextBridgeError.accessibilityRequired }
        let element = focusedElement()

        if let element {
            if let selected = stringAttribute(kAXSelectedTextAttribute, element: element), !selected.isEmpty {
                return snapshot(element: element, text: selected, isSelection: true, usesClipboard: false)
            }
            if let value = stringAttribute(kAXValueAttribute, element: element), !value.isEmpty {
                return snapshot(element: element, text: value, isSelection: false, usesClipboard: false)
            }
        }
        return try await captureUsingClipboard(element: element)
    }

    static func replace(_ snapshot: TextSnapshot, with corrected: String) async throws {
        guard corrected != snapshot.text else { return }
        try Task.checkCancellation()
        guard isCurrent(snapshot) else { throw TextBridgeError.targetChanged }
        // Web contenteditable and Electron fields can report a successful AX write
        // while silently ignoring it. Pasting works consistently across those apps.
        try await pasteUsingClipboard(corrected, snapshot: snapshot)
    }

    private static func stringAttribute(_ attribute: String, element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        if let string = value as? String { return string }
        if let attributed = value as? NSAttributedString { return attributed.string }
        return nil
    }

    private static func captureUsingClipboard(element: AXUIElement?) async throws -> TextSnapshot {
        guard let element, let focused = focusedElement(), CFEqual(element, focused) else { throw TextBridgeError.noTextField }
        let pasteboard = NSPasteboard.general
        let backup = PasteboardBackup(pasteboard)
        defer { backup.restore(to: pasteboard) }
        pasteboard.clearContents()
        postCommandKey(keyCode: 8) // C
        try await Task.sleep(nanoseconds: 140_000_000)

        guard let focused = focusedElement(), CFEqual(element, focused) else { throw TextBridgeError.targetChanged }
        if let selected = pasteboard.string(forType: .string), !selected.isEmpty {
            return snapshot(element: element, text: selected, isSelection: true, usesClipboard: true)
        }

        pasteboard.clearContents()
        postCommandKey(keyCode: 0) // A
        try await Task.sleep(nanoseconds: 50_000_000)
        guard let focused = focusedElement(), CFEqual(element, focused) else { throw TextBridgeError.targetChanged }
        postCommandKey(keyCode: 8) // C
        try await Task.sleep(nanoseconds: 140_000_000)
        guard let focused = focusedElement(), CFEqual(element, focused) else { throw TextBridgeError.targetChanged }
        let wholeText = pasteboard.string(forType: .string)
        guard let wholeText, !wholeText.isEmpty else { throw TextBridgeError.noTextField }
        return snapshot(element: element, text: wholeText, isSelection: false, usesClipboard: true)
    }

    private static func pasteUsingClipboard(_ text: String, snapshot: TextSnapshot) async throws {
        let pasteboard = NSPasteboard.general
        let backup = PasteboardBackup(pasteboard)
        var ownedChange: Int?
        defer {
            if let ownedChange, pasteboard.changeCount == ownedChange { backup.restore(to: pasteboard) }
        }
        if !snapshot.isSelection {
            postCommandKey(keyCode: 0) // A
            try await Task.sleep(nanoseconds: 50_000_000)
            guard isCurrent(snapshot, checkSelection: false) else { throw TextBridgeError.targetChanged }
        }
        try Task.checkCancellation()
        pasteboard.clearContents()
        ownedChange = pasteboard.changeCount
        guard pasteboard.setString(text, forType: .string) else { throw TextBridgeError.replacementFailed }
        ownedChange = pasteboard.changeCount
        postCommandKey(keyCode: 9) // V
        try await Task.sleep(nanoseconds: 160_000_000)
    }

    private static func snapshot(element: AXUIElement?, text: String, isSelection: Bool, usesClipboard: Bool) -> TextSnapshot {
        var processID: pid_t = 0
        if let element { AXUIElementGetPid(element, &processID) }
        return TextSnapshot(element: element, text: text, isSelection: isSelection, usesClipboard: usesClipboard,
                            fullText: element.flatMap { stringAttribute(kAXValueAttribute, element: $0) },
                            selectedRange: element.flatMap { selectionRange($0) }, processID: processID)
    }

    static func isCurrent(_ snapshot: TextSnapshot, checkSelection: Bool = true) -> Bool {
        guard !snapshot.usesClipboard, let original = snapshot.element, let fullText = snapshot.fullText,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == snapshot.processID else { return false }
        guard let focused = focusedElement(), CFEqual(original, focused),
              stringAttribute(kAXValueAttribute, element: original) == fullText else { return false }
        if checkSelection {
            guard let range = snapshot.selectedRange, selectionRange(original) == range else { return false }
        } else {
            // Our select-all must really select the entire original value before pasting.
            guard selectionRange(original) == NSRange(location: 0, length: (fullText as NSString).length) else { return false }
        }
        return true
    }

    private static func focusedElement() -> AXUIElement? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        var focused: CFTypeRef?
        // Query the front application's AX tree directly. Some macOS sessions
        // return cannotComplete for the equivalent system-wide attribute.
        guard AXUIElementCopyAttributeValue(AXUIElementCreateApplication(app.processIdentifier), kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        return (focused as! AXUIElement)
    }

    private static func selectionRange(_ element: AXUIElement) -> NSRange? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range) else { return nil }
        return NSRange(location: range.location, length: range.length)
    }

    private static func postCommandKey(keyCode: CGKeyCode) {
        guard let source = CGEventSource(stateID: .combinedSessionState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else { return }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }
}

private struct PasteboardBackup {
    let items: [[NSPasteboard.PasteboardType: Data]]

    init(_ pasteboard: NSPasteboard) {
        items = (pasteboard.pasteboardItems ?? []).map { item in
            Dictionary(uniqueKeysWithValues: item.types.compactMap { type in
                item.data(forType: type).map { (type, $0) }
            })
        }
    }

    func restore(to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        let restored = items.map { values -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in values { item.setData(data, forType: type) }
            return item
        }
        if !restored.isEmpty { pasteboard.writeObjects(restored) }
    }
}
