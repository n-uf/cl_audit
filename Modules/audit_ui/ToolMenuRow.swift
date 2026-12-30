// audit_ui · the top of a Codex or Antigravity profile's menu in the menu bar: its name and light, its limits by group with bars and when
// they reset, credits left, and why there are none. The measures are MenuBarRow's, so the two kinds of menu line up. What it says is the
// app's (Sources/ToolMenuBar.swift).
import AppKit
import CLUI
import SwiftUI

/// What the row says. Everything is as it is when the menu opens.
public struct ToolMenuRowValue: Equatable {
    public struct Line: Equatable, Identifiable {
        public let limit: Limit
        /// When it resets ("in 2h 5m"); empty: not known.
        public let resets: String
        public var id: String { limit.id }
        public init(limit: Limit, resets: String) { self.limit = limit; self.resets = resets }
    }
    /// The limits of one of the program's groups of models; `title` nil: the program has one group.
    public struct Group: Equatable, Identifiable {
        public let id: String
        public let title: String?
        public let lines: [Line]
        public init(id: String, title: String?, lines: [Line]) { self.id = id; self.title = title; self.lines = lines }
    }
    public var title = ""
    /// The profile's own light; nil: none.
    public var light: NSColor?
    /// A full limit ("Week full · in 1d 2h"), old numbers' age ("43 min old"), and when fresh ones were read.
    public var full: String?, oldAge: String?, readAt: String?
    public var groups: [Group] = []
    /// What is left of the program's credits, "12.5 left".
    public var credits: String?
    /// Why there are no limits, and how the last read failed.
    public var note: String?, problem: String?
    public init() {}
}

public struct ToolMenuRow: View {
    let v: ToolMenuRowValue
    @Environment(\.face) private var face
    @Environment(\.colorScheme) private var scheme

    public init(value: ToolMenuRowValue) { v = value }

    /// The row as a menu item's view, at its own size.
    public func menuView() -> NSView {
        let view = NSHostingView(rootView: self)
        view.frame.size = view.fittingSize
        return view
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            // the name stays whole: what is said beside it goes under it when the two don't fit one line
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { name; Spacer(minLength: 8); said }
                VStack(alignment: .leading, spacing: 2) {
                    name
                    if v.full != nil || v.oldAge != nil || v.readAt != nil { HStack(spacing: 6) { Spacer(minLength: 0); said } }
                }
            }
            // (beside a full limit's words, when fresh numbers were read has a line of its own)
            if v.full != nil, v.oldAge == nil, let at = v.readAt { HStack { Spacer(minLength: 0); readTime(at) } }
            ForEach(v.groups) { group in
                if let title = group.title {
                    Text(title).font(.system(size: 10, weight: .semibold)).tracking(0.6).textCase(.uppercase)
                        .foregroundStyle(.secondary).lineLimit(1).padding(.top, 3)
                }
                ForEach(group.lines) { line in row(line) }
            }
            if let credits = v.credits {
                HStack(spacing: 8) {
                    Text(CreditsBar.title).font(.system(size: 11)).frame(width: 46, alignment: .leading).lineLimit(1)
                    Text(credits).font(.system(size: 11, weight: .semibold)).monospacedDigit().lineLimit(1)
                }
            }
            if let note = v.note {
                Text(note).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let problem = v.problem { NumbersLine(text: problem, old: false, size: 10.5) }
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .frame(width: 330, alignment: .leading)
    }

    private func row(_ line: ToolMenuRowValue.Line) -> some View {
        let l = line.limit
        return HStack(spacing: 8) {
            Text(l.name).font(.system(size: 11)).frame(width: 46, alignment: .leading).lineLimit(1).minimumScaleFactor(0.8)
            LevelBar(p: l.p, height: 5, glow: false, stale: l.stale).timeGoneMark(l.markElapsed, barHeight: 5).frame(width: 110)
            Text(LimitWords.percent(l.p)).font(.system(size: 11, weight: .semibold)).monospacedDigit()
                .foregroundStyle(l.stale ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))     // old: dimmed
                .frame(width: 36, alignment: .trailing)
            Text(line.resets).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                .frame(width: 92, alignment: .leading)
        }
    }

    private var name: some View {
        HStack(spacing: 6) {
            ProfileLED(light: v.light)
            Text(v.title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
        }
    }

    /// A full limit's words and old numbers' age, or, with neither, when fresh numbers were read.
    @ViewBuilder private var said: some View {
        if let full = v.full {
            Text(full).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(nsColor: LevelInk.crimson)).lineLimit(1).fixedSize()
        }
        if let old = v.oldAge {
            Text(old).font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .tracking(0.8).textCase(.uppercase).foregroundStyle(OldLook.amber(face, scheme)).lineLimit(1).fixedSize()
        } else if v.full == nil, let at = v.readAt {
            readTime(at)
        }
    }

    private func readTime(_ at: String) -> some View {
        Text(at).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1).fixedSize()
    }
}
