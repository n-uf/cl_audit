// audit_ui · the top of a profile's menu in the menu bar: its name, its limits with bars and when they reset, credits while they're spent.
// What it says is the app's (Sources/MenuBar.swift), worked out from the profile's one value.
import AppKit
import CLUI
import ProfileCore
import SwiftUI

/// What the row says. Everything is as it is when the menu opens.
public struct MenuBarRowValue {
    /// Old numbers' amber line, or the muted "Last refresh failed: …"; `claude`: Claude reports a problem, so the line leads to its page.
    public struct Numbers: Equatable {
        public let text: String, old: Bool, claude: ClaudeStatusTone?
        public init(text: String, old: Bool, claude: ClaudeStatusTone?) { self.text = text; self.old = old; self.claude = claude }
    }
    public struct Claude: Equatable {
        public let text: String, tone: ClaudeStatusTone
        public init(text: String, tone: ClaudeStatusTone) { self.text = text; self.tone = tone }
    }
    public var name = ""
    /// The profile's own light; nil: none.
    public var light: NSColor?
    /// A full limit ("Week · in 1h 42m"), old numbers' age ("43 min old"), and when fresh ones were read.
    public var full: String?, oldAge: String?, readAt: String?
    /// The active account and its lamp, and the one line of state.
    public var account: String?, lit = false
    public var line: String?
    /// Why there are no numbers: Terminal's sign-in (in amber), or anything else.
    public var signIn: String?, noNumbers: String?
    public var limits: [Limit] = []
    /// When each limit resets, by its id.
    public var resets: [String: String] = [:]
    /// The credits, while they are on; the line while they are spent.
    public var credits: CreditsBar?, creditsOld = false
    public var creditsInUse: Credits?
    public var numbers: Numbers?
    public var claude: Claude?
    /// The amber line of the Claude app and Terminal on different accounts, a link.
    public var link: String?
    public init() {}
}

public struct MenuBarRow: View {
    let v: MenuBarRowValue
    /// Opens Claude's status page (and closes the menu the row sits in).
    let openStatus: () -> Void
    let openLink: () -> Void
    @Environment(\.face) private var face
    @Environment(\.colorScheme) private var scheme

    public init(value: MenuBarRowValue, openStatus: @escaping () -> Void, openLink: @escaping () -> Void) {
        v = value; self.openStatus = openStatus; self.openLink = openLink
    }

    /// The row as a menu item's view, at its own size.
    public func menuView() -> NSView {
        let view = NSHostingView(rootView: self)
        view.frame.size = view.fittingSize
        return view
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ViewThatFits(in: .horizontal) {
                header(readAt: v.readAt)
                VStack(alignment: .leading, spacing: 2) {
                    header(readAt: nil)
                    if let at = v.readAt { HStack { Spacer(minLength: 0); readTime(at) } }
                }
            }
            // the active account, its lamp (ProfileDisplay's) and the one line of state
            if let account = v.account {
                HStack(spacing: 6) {
                    Circle().fill(Color(nsColor: v.lit ? .systemGreen : .tertiaryLabelColor)).frame(width: 7, height: 7)
                        .shadow(color: Color(nsColor: .systemGreen).opacity(v.lit ? 0.7 : 0), radius: 2.5)
                    Text(account).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            if let n = v.line {
                Text(n).font(.system(size: 10.5)).foregroundStyle(.tertiary).lineLimit(2)
            }
            if let why = v.signIn {
                // (in old numbers' amber, the icon's; the menu's first row under it signs Terminal in, or Refresh now reads it again)
                Text(why).font(.system(size: 11, weight: .semibold)).foregroundStyle(OldLook.amber(face, scheme))
            } else if let none = v.noNumbers {
                Text(none).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            ForEach(v.limits) { l in
                HStack(spacing: 8) {
                    Text(l.name).font(.system(size: 11)).frame(width: 46, alignment: .leading).lineLimit(1)
                    LevelBar(p: l.p, height: 5, glow: false, stale: l.stale).timeGoneMark(l.markElapsed, barHeight: 5).frame(width: 110)
                    Text(LimitWords.percent(l.p)).font(.system(size: 11, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(l.stale ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))     // old: dimmed
                        .frame(width: 36, alignment: .trailing)
                    Text(v.resets[l.id] ?? "").font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                        .frame(width: 92, alignment: .leading)
                }
            }
            // the third row while credits are on, in the limits' own columns: the name, the bar (an empty column without a cap),
            // then the value across the percent and reset columns ("$6.40 of $10 this month", the period dropped when it
            // doesn't fit; "$6.40 this month" or "Cap $10" alone)
            if let bar = v.credits {
                let creditsStale = v.creditsOld
                HStack(spacing: 8) {
                    Text(CreditsBar.title).font(.system(size: 11)).frame(width: 46, alignment: .leading).lineLimit(1)
                    Group {
                        if let p = bar.percent {
                            LevelBar(p: p, height: 5, glow: false, stale: creditsStale, tint: bar.color(stale: creditsStale))
                        } else { Color.clear }
                    }
                    .frame(width: 110, height: 5)
                    ViewThatFits(in: .horizontal) {
                        if let period = bar.period { menuCredits(bar, old: creditsStale, period: period) }
                        menuCredits(bar, old: creditsStale, period: nil)
                    }
                    .frame(width: 36 + 8 + 92, alignment: .leading)
                }
            }
            // right under the bars, in place of the menu's grey status item: old numbers' amber line, or the muted "Last
            // refresh failed: …" while they're recent
            if let l = v.numbers {
                // a failed read while Claude reports a problem: the same line, with the status page behind it
                if let tone = l.claude {
                    ClaudeStatusLine(text: l.text, tone: tone, size: 10.5, open: openStatus)
                } else {
                    NumbersLine(text: l.text, old: l.old, size: 10.5)
                }
            }
            // Claude's own problem, in plain words; a resolved one stays muted for 30 minutes
            if let n = v.claude {
                ClaudeStatusLine(text: n.text, tone: n.tone, size: 10.5, open: openStatus)
            }
            if let c = v.creditsInUse {
                CreditsLine(credits: c)
            }
            // the split by hand: the amber link under the numbers (they are the named Terminal account's)
            if let link = v.link {
                LineLink(text: link, color: .hex(0xf5b54a), size: 11.5, action: openLink)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .frame(width: 330, alignment: .leading)
    }

    /// The header: the profile's light and name, then a full limit's words (crimson), old numbers' amber tag ("43 MIN OLD")
    /// and, given `readAt`, when fresh numbers were read.
    private func header(readAt: String?) -> some View {
        HStack(spacing: 6) {
            ProfileLED(light: v.light)
            Text("Claude \(v.name)").font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 8)
            if let full = v.full {
                Text(full)
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(nsColor: LevelInk.crimson)).lineLimit(1).fixedSize()
            }
            if let old = v.oldAge {
                Text(old).font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .tracking(0.8).textCase(.uppercase).foregroundStyle(OldLook.amber(face, scheme)).lineLimit(1).fixedSize()
            } else if let readAt {
                readTime(readAt)
            }
        }
    }

    /// When fresh numbers were read, muted: "Updated 14:02 · 12 min ago".
    private func readTime(_ at: String) -> some View {
        Text(at).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1).fixedSize()
    }

    /// The Credits row's value: in the percent's weight and the level's colour, the period after it in the reset words' grey.
    private func menuCredits(_ bar: CreditsBar, old: Bool, period: String?) -> some View {
        HStack(spacing: 5) {
            Text(bar.value).font(.system(size: 11, weight: .semibold)).monospacedDigit()
                .foregroundStyle(bar.textColor(face, stale: old))
            if let period { Text(period).font(.system(size: 10.5)).foregroundStyle(.secondary) }
        }
        .lineLimit(1).minimumScaleFactor(0.8).fixedSize(horizontal: period != nil, vertical: false)
    }
}
