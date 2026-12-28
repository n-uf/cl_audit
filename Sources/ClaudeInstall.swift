// ClaudeInstall: the words and the help for when Claude Code isn't on this Mac (ClaudeLocator.swift looks for it).

import AppKit

enum ClaudeInstall {
    /// Claude Code's own installer for macOS (code.claude.com/docs/en/setup).
    static let command = "curl -fsSL https://claude.ai/install.sh | bash"
    static let docs = URL(string: "https://code.claude.com/docs/en/setup")!

    /// The reason shown next to every sign-in key that needs Claude Code when it isn't there.
    static let missing = "Claude Code isn't installed on this Mac"
    static let missingInstall = missing + " · Install…"

    static func copyCommand() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(command, forType: .string)
    }

    /// For places without a window of their own (a Dock icon's menu): says why and offers the command and the docs. From any thread.
    static func showAlert() {
        if Thread.isMainThread { MainActor.assumeIsolated { alert() } } else { DispatchQueue.main.async { alert() } }
    }

    @MainActor private static func alert() {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = missing
        a.informativeText = "Signing in needs it. Paste this in Terminal, then try again:\n\n\(command)"
        a.addButton(withTitle: "Copy the command")
        a.addButton(withTitle: "Open the install page")
        a.addButton(withTitle: "Not now")
        switch a.runModal() {
        case .alertFirstButtonReturn: copyCommand()
        case .alertSecondButtonReturn: NSWorkspace.shared.open(docs)
        default: break
        }
    }
}
