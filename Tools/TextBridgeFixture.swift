import AppKit

@main
enum TextBridgeFixture {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let menu = NSMenu()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let editItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        editItem.submenu = edit
        menu.addItem(editItem)
        app.mainMenu = menu
        let directory = URL(fileURLWithPath: CommandLine.arguments[1])
        try! String(ProcessInfo.processInfo.processIdentifier).write(to: directory.appendingPathComponent("pid"), atomically: true, encoding: .utf8)
        let window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 500, height: 240), styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "GrammarBar text replacement test"
        let fields = [NSTextView(frame: NSRect(x: 20, y: 130, width: 460, height: 90)), NSTextView(frame: NSRect(x: 20, y: 20, width: 460, height: 90))]
        for field in fields { field.isRichText = false; window.contentView?.addSubview(field) }
        window.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
        var lastCommand = Data()
        let timer = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard let data = try? Data(contentsOf: directory.appendingPathComponent("command.json")), data != lastCommand,
                      let command = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
                lastCommand = data
                let field = fields[command["field"] as? Int ?? 0]
                if let text = command["text"] as? String { field.string = text }
                window.makeFirstResponder(field)
                field.setSelectedRange(NSRange(location: command["location"] as? Int ?? 0, length: command["length"] as? Int ?? 0))
                window.makeKeyAndOrderFront(nil)
                app.activate(ignoringOtherApps: true)
                try! data.write(to: directory.appendingPathComponent("ack.json"), options: .atomic)
            }
        }
        withExtendedLifetime(timer) { app.run() }
    }
}
