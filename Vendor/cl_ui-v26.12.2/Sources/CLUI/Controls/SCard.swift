// A settings card and its header.

import AppKit
import SwiftUI

/// A settings card: a raised module with a printed label, an engraved rule after it, and its rows. An empty title
/// leaves the label out (a page whose heading names it already), and its `info` with it; `line`: one plain sentence under
/// the label, in place of an (i). With `top:` set (a band from the card's top edge, the header inside it), `line` is
/// ignored and the header is drawn as given, an empty title too.
public struct SCard<Content: View>: View {
    public let title: String
    public var info: String? = nil
    public var line: String? = nil
    /// An amber band at the top of the card (the split's, Settings ▸ Accounts): it starts at the card's top edge, inside
    /// its rounded corners, edge to edge, and holds the card's header (its hairline tinted amber, the one line) and then
    /// `top`; what it holds keeps the card's own padding.
    public var top: AnyView? = nil
    @ViewBuilder let content: Content
    @Environment(\.face) private var face
    /// The widest label (with its (i)) among the rows below: their label column (SRow).
    @State private var labelNeed: CGFloat = 0

    public init(title: String, info: String? = nil, line: String? = nil, top: AnyView? = nil, @ViewBuilder content: () -> Content) {
        self.title = title; self.info = info; self.line = line; self.top = top; self.content = content()
    }

    /// The rows, sharing one label column.
    private var rows: some View {
        VStack(spacing: 0) { content }
            .environment(\.labelColumnNeed, labelNeed)
            .onPreferenceChange(LabelNeedKey.self) { if $0 != labelNeed { labelNeed = $0 } }
            .transformPreference(LabelNeedKey.self) { $0 = 0 }       // an outer card never sees this card's widest label
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let top {
                VStack(alignment: .leading, spacing: 8) { SectionHeader(title: title, info: info, inBand: true); top }
                    .padding(.horizontal, 14).padding(.top, 13).padding(.bottom, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(TopBandFill(radius: face.moduleRadius))
                rows.padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 10)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    if !title.isEmpty { SectionHeader(title: title, info: info, tight: line != nil) }
                    if let line {
                        Text(line).font(.system(size: 11.5)).foregroundStyle(face.muted)
                            .fixedSize(horizontal: false, vertical: true).padding(.bottom, 6)
                    }
                    rows
                }
                .padding(.horizontal, 14).padding(.top, 13).padding(.bottom, 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RaisedShape(finish: face.module, radius: face.moduleRadius))
    }
}

/// A section's header in a card: the printed title, its (i) and the hairline after it, the section's one line (the row
/// under it starts with no separator of its own: SRow `first`). Inside the split's amber band the title is a light amber
/// and the hairline one amber line, not the engraved pair.
struct SectionHeader: View {
    let title: String
    var info: String? = nil
    var inBand = false
    /// No space under the line: a sentence follows it (SCard `line`).
    var tight = false
    @Environment(\.face) private var face
    private static var font: Font { .system(size: 9.5, weight: .semibold) }
    private static var tracking: CGFloat { 9.5 * 0.16 }

    var body: some View {
        HStack(spacing: 8) {
            // the title takes the room it needs before the line does; too long for the card, it goes on to a second line, whole
            Group {
                if inBand {
                    Text(title).font(Self.font).tracking(Self.tracking).textCase(.uppercase)
                        .foregroundStyle(face.light ? Color.hex(0x8a4b00) : Color.hex(0xffe3b0)).fixedSize(horizontal: false, vertical: true)
                } else {
                    Printed(text: title, wraps: true)
                }
            }
            .cutLabelWatch(title, font: Self.font, tracking: Self.tracking, uppercase: true)
            .accessibilityAddTraits(.isHeader)
            .layoutPriority(1)
            if let info { InfoDot(text: info).environment(\.settingsRowLabel, title.isEmpty ? nil : title) }
            if inBand {
                Rectangle().fill(SplitAmber.base.opacity(face.highContrast ? 1 : face.light ? 0.45 : 0.25)).frame(minWidth: 12).frame(height: 1)
            } else {
                EngravedRule(dark: face.light ? .black(0.28) : nil).frame(minWidth: 12)
            }
        }
        .padding(.bottom, inBand ? 2 : tight ? 0 : 4)
    }
}

/// At most one grey line under a row, the card's width: what the current choice means.
public struct SRowLine: View {
    public let text: String
    public var color: Color? = nil
    @Environment(\.face) private var face

    public init(text: String, color: Color? = nil) {
        self.text = text; self.color = color
    }

    public var body: some View {
        Text(text).font(.system(size: 10.5)).foregroundStyle(color ?? face.muted)
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 4)
    }
}
