// audit_ui · the rows of What happens that hold something left out unless asked, for an import and for a restore: "Claude Code setup",
// "MCP settings" and "Scheduled tasks". One look for the three: what comes, a pop-up to leave it out or add it, small notes, and lists
// that open. What each says and when is the app's (Sources/SetupRow.swift, Sources/WindowRows.swift).
import CLUI
import SwiftUI

/// What such a row says, top to bottom.
public struct ComingValue: Equatable {
    /// A list behind its key.
    public struct List: Equatable, Identifiable {
        /// Lines that stand together, with the whole of what they say on pointing at them.
        public struct Group: Equatable {
            public var lines: [String]
            public var help: String?
            /// Of the lines, the ones to look at first, in the caution colour.
            public var caution: Set<Int>
            public init(_ lines: [String], help: String? = nil, caution: Set<Int> = []) { self.lines = lines; self.help = help; self.caution = caution }
        }
        public var id: String
        public var show: String
        public var hide: String
        public var groups: [Group]
        /// How many there are past the ones listed.
        public var more: Int
        /// A line that is too long goes on over more lines (a command the person must read whole before adding it), else it is cut in the middle.
        public var wrap: Bool
        /// Under the open list.
        public var note: String?

        public init(id: String, show: String, hide: String, groups: [Group], more: Int = 0, wrap: Bool = true, note: String? = nil) {
            self.id = id; self.show = show; self.hide = hide; self.groups = groups; self.more = more; self.wrap = wrap; self.note = note
        }
        /// Each line on its own.
        public init(id: String, show: String, hide: String, lines: [String], wrap: Bool = true) {
            self.init(id: id, show: show, hide: hide, groups: lines.map { Group([$0]) }, wrap: wrap)
        }
    }
    public enum Part: Equatable {
        case value(String, caution: Bool = false)
        case small(String, caution: Bool = false)
        /// Leave it out, or add it: the two choices' words and whether it is added now.
        case choice(leave: String, add: String, adding: Bool)
        case list(List)
    }
    public var label: String
    public var info: String?
    public var parts: [Part]

    public init(label: String, info: String? = nil, parts: [Part]) { self.label = label; self.info = info; self.parts = parts }
}

/// One of the rows, following its value; nothing while there is nothing to say.
struct LiveComingRow: View {
    @ObservedObject var live: LiveValue<ComingValue?>
    /// The choice (nil on a page that only shows it).
    let choose: ((Bool) -> Void)?

    var body: some View {
        if let v = live.value { ComingRow(value: v, choose: choose) }
    }
}

struct ComingRow: View {
    let value: ComingValue
    let choose: ((Bool) -> Void)?
    /// A render's seam: the lists open from the start.
    @State private var opened = SetupRow.renderOpen
    @State private var toggled: Set<String> = []
    @Environment(\.face) private var face
    private static let most = 60

    init(value: ComingValue, choose: ((Bool) -> Void)?) { self.value = value; self.choose = choose }

    var body: some View {
        SRow(label: value.label, info: value.info, stacked: true) {
            VStack(alignment: .leading, spacing: 6) { ForEach(value.parts.indices, id: \.self) { part(value.parts[$0]) } }
        }
    }

    @ViewBuilder private func part(_ p: ComingValue.Part) -> some View {
        switch p {
        case .value(let s, let caution): main(s, color: caution ? face.caution : nil)
        case .small(let s, let caution): small(s, color: caution ? face.caution : nil)
        case .choice(let leave, let add, let adding):
            if let choose {
                Menu {
                    Button(leave) { choose(false) }
                    Button(add) { choose(true) }
                } label: { MenuWell(text: adding ? add : leave, fill: true) }
                .faceMenuFill()
            }
        case .list(let l):
            let open = opened != toggled.contains(l.id)
            listKey(open ? l.hide : l.show) { if toggled.contains(l.id) { toggled.remove(l.id) } else { toggled.insert(l.id) } }
            if open {
                lines(l)
                if let note = l.note { small(note) }
            }
        }
    }

    private func main(_ s: String, color: Color? = nil) -> some View {
        Text(s).font(.system(size: 12.5)).foregroundStyle(color ?? face.soft).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func small(_ s: String, color: Color? = nil) -> some View {
        Text(s).font(.system(size: 10.5)).foregroundStyle(color ?? face.muted).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func listKey(_ words: String, _ toggle: @escaping () -> Void) -> some View {
        Button(action: toggle) {
            Text(words).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }.buttonStyle(.plain).font(.system(size: 11.5)).foregroundStyle(face.muted)
    }

    private func lines(_ l: ComingValue.List) -> some View {
        let more = max(0, l.groups.count - Self.most) + l.more
        return VStack(alignment: .leading, spacing: l.groups.contains { $0.help != nil } ? 4 : 3) {
            ForEach(Array(l.groups.prefix(Self.most).enumerated()), id: \.offset) { _, g in
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(g.lines.indices, id: \.self) { i in
                        Text(g.lines[i]).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(g.caution.contains(i) ? face.caution : face.muted)
                            .lineLimit(l.wrap ? nil : 1).truncationMode(.middle)
                            .fixedSize(horizontal: false, vertical: l.wrap)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .help(g.help ?? "")
            }
            if more > 0 { Text("…and \(more) more").font(.system(size: 10.5)).foregroundStyle(face.muted) }
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(face.text.opacity(0.05)))
    }
}

/// The "Claude Code setup" row: what comes of CLAUDE.md, skills, agents, commands, output styles, keybindings, settings.json, the scripts
/// it points to and the plugin list.
public struct SetupRow: View {
    /// A render's seam: the lists open from the start (only a test build has it as a variable).
    #if CL_AUDIT_TESTING
    nonisolated(unsafe) public static var renderOpen = false
    #else
    public static let renderOpen = false
    #endif
    let live: LiveValue<ComingValue?>
    let choose: ((Bool) -> Void)?
    public init(live: LiveValue<ComingValue?>, choose: ((Bool) -> Void)?) { self.live = live; self.choose = choose }
    public var body: some View { LiveComingRow(live: live, choose: choose) }
}

/// The "MCP settings" row.
public struct McpRow: View {
    let live: LiveValue<ComingValue?>
    let choose: ((Bool) -> Void)?
    public init(live: LiveValue<ComingValue?>, choose: ((Bool) -> Void)?) { self.live = live; self.choose = choose }
    public var body: some View { LiveComingRow(live: live, choose: choose) }
}

/// The "Scheduled tasks" row.
public struct TasksRow: View {
    let live: LiveValue<ComingValue?>
    let choose: ((Bool) -> Void)?
    public init(live: LiveValue<ComingValue?>, choose: ((Bool) -> Void)?) { self.live = live; self.choose = choose }
    public var body: some View { LiveComingRow(live: live, choose: choose) }
}
