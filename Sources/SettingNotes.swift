// "What this does now": after a change to a setting that has no picture of its own, a short plain-language
// note says what the new value does: which note, in which words. (The note floating over the page is audit_ui's: SettingNote.swift.)

import audit_ui
import Foundation

enum SettingNotes {
    /// The note when a profile's Claude window is switched off.
    static func windowOffText(_ p: String, kept: Bool) -> String {
        kept ? "No Claude window for \(p): nothing opens one. Its sign-in is kept, so turning it back on needs no new sign-in."
             : "No Claude window for \(p): nothing opens one. It has no folder and no sign-in yet; turned on, it gets its own folder and asks for a sign-in on its first start."
    }

    /// The note on switching the window on; `kept` is taken before the switch makes the window's folder (never had one: no "again").
    static func windowOnText(_ p: String, kept: Bool) -> String {
        kept ? "\(p) has a Claude window again, signed in to its account; open it from the dashboard or the Dock icon."
             : "\(p) has a Claude window now: it gets its own folder and asks for a sign-in on its first start; open it from the dashboard or the Dock icon."
    }

    /// The note for the first setting that differs between two versions of one profile, or nil when the
    /// change is visual (icon, colours, panel design, open dot, Opening and closing) or typing (name, label).
    static func note(from a: AccountEntry, to b: AccountEntry) -> SettingNote? {
        guard a.id == b.id else { return nil }
        let p = b.name.trimmingCharacters(in: .whitespaces).isEmpty ? "this profile" : b.name
        if a.enabled != b.enabled {
            return SettingNote(title: "\(b.enabled ? "Enabled" : "Disabled") · \(p)", text: b.enabled
                ? "cl_audit reads \(p)'s usage again and shows it everywhere, with its icons and alerts as they were set."
                : "cl_audit no longer reads or shows \(p), and sends no alerts for it. Its folder, sign-in, history, backups and settings are kept; turn it on here again at any time.")
        }
        if a.autoRenew != b.autoRenew {
            return SettingNote(title: "Renew sign-in · \(b.autoRenew ? "on" : "off")", text: b.autoRenew
                ? "When \(p)'s access key runs out, cl_audit runs Claude Code once with a tiny prompt so it fetches a fresh one (a sliver of usage)."
                : "When \(p)'s access key runs out, the usage waits until you next use Claude Code.")
        }
        if a.configDir != b.configDir {
            return SettingNote(title: "Folder · \(b.configDir)", text: "\(p) now reads its sign-in and usage from this Claude Code folder.")
        }
        if a.pollMinutes != b.pollMinutes {
            return SettingNote(title: "Refresh every · \(b.pollMinutes) min",
                               text: "Asks Anthropic for \(p)'s usage every \(b.pollMinutes) min. It doesn't use any of your limits.")
        }
        if a.notify != b.notify || a.notifyPercent != b.notifyPercent {
            return SettingNote(title: "Notify at · \(b.notify ? "\(b.notifyPercent)%" : "off")", text: b.notify
                ? "A macOS notification when \(p)'s 5-hour or weekly limit reaches \(b.notifyPercent)%."
                : "No usage notifications for \(p).")
        }
        if a.menuBar != b.menuBar {
            return SettingNote(title: "In the menu bar · \(b.menuBar ? "on" : "off")", text: b.menuBar
                ? "\(p) has its own icon in the menu bar, with its own menu. ⌘-drag it to move it."
                : "No menu bar icon for \(p). Its usage is read either way.")
        }
        if a.notifyBack != b.notifyBack {
            return SettingNote(title: "Notify when back · \(b.notifyBack ? "on" : "off")", text: b.notifyBack
                ? "A macOS notification when \(p)'s full 5-hour or weekly limit resets."
                : "No notification when \(p)'s full limit resets.")
        }
        if a.dockOpensClaude != b.dockOpensClaude {
            return SettingNote(title: "Open Claude · \(b.dockOpensClaude ? b.openClaudeOnWords : "usage only")", text: b.dockOpensClaude
                ? "A click on \(p)'s Dock icon " + (b.dockClickOpensAtOnce ? "opens its Claude window at once" : "shows the usage, then opens its Claude window") + ". Starting the Dock icon opens the window and quitting it quits the window (not at login; Claude can ask about unsent work)."
                : "A click on \(p)'s Dock icon shows the usage only. The dashboard and the menus open the Claude window.")
        }
        if a.peekShown != b.peekShown {
            let t = PeekDuration.text(b.peekShown)
            return SettingNote(title: "Usage shows for · \(t)", text: b.dockClickOpensAtOnce ? "A click opens the Claude window at once, with no usage first."
                : "After a click the usage stays up for \(t)" + (b.dockClickOpensWindow ? ", then the Claude window comes forward." : "."))
        }
        if a.longPressDetails != b.longPressDetails {
            return SettingNote(title: "Press and hold · \(b.longPressDetails ? "on" : "off")", text: b.longPressDetails
                ? "Press and hold the Dock icon for the details panel next to a short menu."
                : "Press and hold shows only the Dock menu.")
        }
        if a.iconHidden != b.iconHidden {
            return SettingNote(title: "Usage in the Dock · \(b.iconHidden ? "off" : "on")", text: b.iconHidden
                ? "No Dock icon for \(p): its app is removed and the Dock restarts once to take it out. Its usage still shows on the dashboard, in the launcher and in alerts; turn it back on and the icon returns to its place."
                : "A Dock icon shows \(p)'s usage again, back in its place. The Dock restarts once to put it in.")
        }
        if a.claudeWindow != b.claudeWindow {
            return SettingNote(title: "Claude window · \(b.claudeWindow ? "on" : "off")", text: b.claudeWindow
                ? windowOnText(p, kept: DesktopMode.hasKept(a.desktop, dataDir: a.desktopDataDir))
                : windowOffText(p, kept: DesktopMode.hasKept(b.desktop, dataDir: b.desktopDataDir)))
        }
        if a.dockRuns != b.dockRuns {
            let text: String
            switch b.dockRuns {
            case .atLogin: text = "\(p)'s Dock icon app starts when you sign in to your Mac and stays until you quit it."
            case .withWindow: text = b.claudeWindow ? "\(p)'s Dock icon app runs while its Claude is open and quits 10 s after Claude closes."
                                                    : "\(p) has no Claude window, so its Dock icon app runs only when you start it."
            case .whenStarted: text = "\(p)'s Dock icon app runs only when you start it. Its usage is read either way."
            }
            return SettingNote(title: "Dock app runs · \(b.dockRuns.title)", text: text)
        }
        return nil
    }

    static func emails(_ on: Bool) -> SettingNote {
        SettingNote(title: "Show emails · \(on ? "on" : "off")", text: on
            ? "Email addresses show everywhere in cl_audit."
            : "Email addresses are left out of the launcher, dashboard, panels and Dock menus. In Settings and the Switch menus each one is a blurred stand-in, and sentences say “hidden address”, for screen sharing.")
    }
}

