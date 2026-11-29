import AppKit

/// Reads and sets Dock auto-hide through System Events.
/// macOS asks once for permission to control System Events.
@MainActor
enum DockController {
    static func isAutohide() -> Bool? {
        run("tell application \"System Events\" to get autohide of dock preferences")?.booleanValue
    }

    @discardableResult
    static func setAutohide(_ on: Bool) -> Bool {
        run("tell application \"System Events\" to set autohide of dock preferences to \(on)") != nil
    }

    private static func run(_ source: String) -> NSAppleEventDescriptor? {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        return error == nil ? result : nil
    }
}

/// Turns a Focus on or off by running two shortcuts the user creates once in
/// the Shortcuts app ("Hideous On" and "Hideous Off"). This avoids private APIs.
enum FocusController {
    static let onShortcut = "Hideous On"
    static let offShortcut = "Hideous Off"

    /// Runs the shortcut in the background. `completion` gets an issue to show, or nil.
    static func set(_ on: Bool, completion: @escaping @MainActor (String?) -> Void) {
        let name = on ? onShortcut : offShortcut
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            process.arguments = ["run", name]
            process.standardOutput = Pipe()
            process.standardError = Pipe()

            var issue: String?
            do {
                try process.run()
                process.waitUntilExit()
                if process.terminationStatus != 0 {
                    issue = "To silence notifications, add shortcuts named “\(onShortcut)” and “\(offShortcut)” that turn a Focus on and off."
                }
            } catch {
                issue = "Couldn't run Shortcuts: \(error.localizedDescription)"
            }
            Task { @MainActor in completion(issue) }
        }
    }
}
