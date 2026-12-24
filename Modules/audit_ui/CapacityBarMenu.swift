// audit_ui · what the capacity item's menu and the line in a profile's own menu hold (docs/design/capacity-widget-sketch.html, "The menu bar"):
//   - the item's menu: "Capacity" with the total and how many accounts are full; the next reset with its moment and its countdown (the
//     countdown first while the item is lit); who brings it and the one after; the compact timeline (the same picture as the launcher's
//     block); and, when every account is full, the sketch's one sentence. The two rows under it (Open the Dashboard, Capacity settings) are
//     the menu's own, made by the app.
//   - the profile's line: "All accounts 188% · 3 of 5 full" over "Next reset Sat 09:00 · Work +95%", under its limits.
// A name in either is the account that brings a reset back: while Show emails is off an address is a blurred stand-in that a click
// reads (BlurredAddress, as the profiles' own menus do), and the spoken text never has a name. Views draw the value they are given at the
// `now` they are given: the menu is made each time it opens.
import AddressPrivacy
import AppKit
import SwiftUI

/// An account's name in the menu: one line at a fixed height and never wider than the stand-in's room, whatever the name is and whether
/// it is shown or hidden or the setting changes under an open menu. A longer name (a revealed address) is cut in the middle; the
/// stand-in's room is what BlurredAddress reserves, so the pointer stays on what it clicked and no neighbour moves. A name that is an
/// address is a BlurredAddress whatever the item was told (the setting may have changed since): it hides and reveals as the profiles' menus do.
struct CapacityMenuName: View {
    let name: String
    let hides: Bool
    var size: CGFloat = 11

    /// How many characters fit the room (the stand-in's own length).
    nonisolated static let room = AddressText.standIn.count

    /// `s` cut in the middle to at most `n` characters ("verylongname…@example.com").
    nonisolated static func fit(_ s: String, to n: Int = room) -> String {
        guard s.count > n, n > 2 else { return s }
        let keep = n - 1, head = (keep + 1) / 2, tail = keep - head
        return String(s.prefix(head)) + "…" + String(s.suffix(tail))
    }

    var body: some View {
        Group {
            if hides || AddressText.needsHiding(name) {
                BlurredAddress(address: Self.fit(name), size: size, reserve: true)
            } else {
                Text(verbatim: Self.fit(name)).lineLimit(1).fixedSize()
            }
        }
        .frame(height: ceil(size * 1.3), alignment: .leading)
    }
}

/// The words of a line made of plain pieces and names, laid out in lines: a name is drawn as its stand-in while it is a hidden address.
struct CapacityInlineRuns: View {
    let runs: [CapacityRun]
    @ObservedObject var privacy: AddressPrivacy
    var size: CGFloat = 11
    var tone: Color = .secondary

    /// A piece of the line: a word of plain text, or a name.
    private struct Piece: Identifiable {
        let id: Int
        let text: String
        let name: Bool
        let hides: Bool
        let strong: Bool
    }

    private var pieces: [Piece] {
        var out: [Piece] = []
        for r in runs {
            switch r.kind {
            case .name(let hides): out.append(Piece(id: out.count, text: r.text, name: true, hides: hides, strong: false))
            default:
                for w in r.text.split(separator: " ") { out.append(Piece(id: out.count, text: String(w), name: false, hides: false, strong: r.kind == .strong)) }
            }
        }
        return out
    }

    var body: some View {
        WrapLayout(spacing: size * 0.28, lineSpacing: 1, rowHeight: 0) {
            ForEach(pieces) { p in
                if p.name {
                    CapacityMenuName(name: p.text, hides: p.hides, size: size).fontWeight(.medium)
                } else {
                    Text(verbatim: p.text).fontWeight(p.strong ? .semibold : .regular)
                }
            }
        }
        .font(.system(size: size)).foregroundStyle(tone)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The colours of the timeline in a menu: the system's own.
private let menuInk = CapacityInk(text: .primary, soft: .secondary, back: Color(nsColor: .systemGreen), caution: Color(nsColor: .systemOrange),
                                  unit: Color(nsColor: .systemBlue))

struct CapacityBarMenuView: View {
    let value: CapacityBarValue
    @ObservedObject var privacy: AddressPrivacy
    let now: Date

    /// The sketch's menu: wide enough for "Work brings back 95% · then Main +55% Mon 14:00" on one line.
    static let width: CGFloat = 332
    static let chartHeight: CGFloat = 104

    init(value: CapacityBarValue, privacy: AddressPrivacy, now: Date) { self.value = value; self.privacy = privacy; self.now = now }

    private var lit: Bool { value.state == .lit }

    var body: some View {
        let next = value.upcoming(now: now)
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("CAPACITY").font(.system(size: 10.5, weight: .semibold)).tracking(1.2)
                Spacer(minLength: 6)
                Text(verbatim: value.headline).font(.system(size: 11.5)).monospacedDigit().lineLimit(1)
                    .foregroundStyle(lit ? Color(nsColor: .systemRed) : Color.secondary)
            }
            switch value.state {
            case .nothing:
                EmptyView()
            case .allFull:
                Text("Every account is full: no reset brings anything back").font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .quiet, .lit:
                if let r = next.first {
                    nextRow(r, countdownFirst: lit)
                    CapacityInlineRuns(runs: Self.who(next), privacy: privacy)
                } else {
                    Text("No reset is known to bring anything back").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                if let c = value.chart {
                    CapacityChartView(chart: c, blur: privacy.blur, height: Self.chartHeight, ink: menuInk).padding(.top, 2)
                }
            }
            if value.state != .nothing {
                if let at = value.oldestRead {
                    Text("Some numbers are old: the oldest was read \(CapacityWords.ago(at, now: now)).").font(.system(size: 10.5))
                        .foregroundStyle(Color(nsColor: .systemOrange)).fixedSize(horizontal: false, vertical: true)
                }
                if value.missing > 0 {
                    Text("\(value.missing) of \(value.accounts) accounts \(value.missing == 1 ? "isn't" : "aren't") counted.").font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .frame(width: Self.width, alignment: .leading)
        // (one sentence for VoiceOver, with no name in it; the timeline says its own in the same words as the Dashboard's)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(CapacityBarSpoken.menu(value, privacy: privacy, now: now) + (value.chart.map { " " + $0.summary } ?? ""))
    }

    /// "Next reset  Sat 09:00  in 1 d 6 h": the moment first and the countdown after it, or, lit, the countdown first.
    private func nextRow(_ r: CapacityBarReset, countdownFirst: Bool) -> some View {
        let count = "in " + CapacityBarWords.countdown(r.at, now: now)
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("Next reset").font(.system(size: 12)).foregroundStyle(.secondary)
            Text(verbatim: countdownFirst ? count : r.moment).font(.system(size: 12.5, weight: .semibold)).monospacedDigit()
            Spacer(minLength: 6)
            Text(verbatim: countdownFirst ? r.moment : count).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.secondary)
        }
        .lineLimit(1)
    }

    /// "Work brings back 95% · then Main +55% Mon 14:00": who brings the next reset, and the one after it.
    static func who(_ resets: [CapacityBarReset]) -> [CapacityRun] {
        guard let r = resets.first else { return [] }
        var runs = [CapacityRun(r.name, .name(hides: r.nameHides)), CapacityRun(" brings back \(r.back)")]
        if resets.count > 1 {
            let o = resets[1]
            runs += [CapacityRun(" · then "), CapacityRun(o.name, .name(hides: o.nameHides)), CapacityRun(" \(o.amount) \(o.moment)")]
        }
        return runs
    }
}

/// A profile's own menu: its limits, then this (one block), then the rest of the menu.
struct CapacityProfileLineView: View {
    let value: CapacityBarValue
    @ObservedObject var privacy: AddressPrivacy
    let now: Date

    /// The profile's menu row is 330 pt wide with 14 pt at each side.
    static let width: CGFloat = 330

    init(value: CapacityBarValue, privacy: AddressPrivacy, now: Date) { self.value = value; self.privacy = privacy; self.now = now }

    var body: some View {
        let next = value.state == .quiet || value.state == .lit ? value.upcoming(now: now).first : nil
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("All accounts").font(.system(size: 11)).foregroundStyle(.secondary)
                Text(verbatim: value.total).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                Spacer(minLength: 6)
                Text(verbatim: value.fullWords).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
            }
            .lineLimit(1)
            if let r = next {
                // lit: the countdown first, as the item says it
                let when = value.state == .lit ? "in " + CapacityBarWords.countdown(r.at, now: now) : r.moment
                CapacityInlineRuns(runs: [CapacityRun("Next reset \(when) · "), CapacityRun(r.name, .name(hides: r.nameHides)), CapacityRun(" \(r.amount)")],
                                   privacy: privacy, size: 10.5)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 4)
        .frame(width: Self.width, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(CapacityBarSpoken.menu(value, privacy: privacy, now: now))
    }
}

/// What a menu row says to VoiceOver: the bar's sentence, and who brings the reset back. A name is said as its words ("hidden address") while
/// the setting hides addresses, now (the menu may stay open while it changes), and as itself otherwise; the bar's own sentence never names one.
@preconcurrency @MainActor enum CapacityBarSpoken {
    static func menu(_ v: CapacityBarValue, privacy: AddressPrivacy, now: Date) -> String {
        v.menuSpoken(now: now) { r in
            r.nameHides || AddressText.needsHiding(r.name) ? AddressText.sentence(address: r.name, blur: privacy.blur) : r.name
        }
    }
}

/// The views as menu items' views: sized to what they hold, as the profile's own row is.
@preconcurrency @MainActor public enum CapacityBarHost {
    public static func menu(_ v: CapacityBarValue, privacy: AddressPrivacy, now: Date) -> NSView {
        sized(NSHostingView(rootView: CapacityBarMenuView(value: v, privacy: privacy, now: now)))
    }

    public static func line(_ v: CapacityBarValue, privacy: AddressPrivacy, now: Date) -> NSView {
        sized(NSHostingView(rootView: CapacityProfileLineView(value: v, privacy: privacy, now: now)))
    }

    private static func sized<V: View>(_ host: NSHostingView<V>) -> NSView {
        host.frame.size = host.fittingSize
        return host
    }
}
