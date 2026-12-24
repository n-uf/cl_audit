// audit_ui · Capacity across accounts, the Dashboard's card: the plain values its views draw (docs/design/capacity-widget-sketch.html,
// "The Dashboard" and "Where it shows on the Dashboard"). Everything here is a value: the app works the numbers out (Capacity.model, then
// Sources/CapacityCard.swift turns that into these, off the views) and the views only draw them. No view here reads a file, a setting or
// an address by itself: a name comes with the app's word on whether it is an address (`hides`), and is drawn through the kit's
// BlurredAddress, or said as "hidden address" in a sentence, a label or the chart.
import Foundation

/// A point of the timeline: a moment, and what is left then, in percent of the compared plan's week.
public struct CapacityPoint: Equatable, Codable, Sendable {
    public var at: Date
    public var value: Double
    public init(at: Date, value: Double) { self.at = at; self.value = value }
}

/// A piece of a sentence. Names are runs of their own so that an address among them is never put in as plain text.
public struct CapacityRun: Equatable {
    public enum Kind: Equatable {
        case plain, strong, good, caution, muted
        /// A profile's name; `hides`: the app says it is an address (or an account id), so it is blurred or said as "hidden address".
        case name(hides: Bool)
    }
    public var text: String
    public var kind: Kind
    public init(_ text: String, _ kind: Kind = .plain) { self.text = text; self.kind = kind }
}

/// What a reset or an end does on the timeline.
public struct CapacityTick: Equatable, Codable, Sendable {
    public enum Kind: String, Equatable, Codable, Sendable {
        /// A weekly reset that brings capacity back ("Work +95%").
        case back
        /// A reset of an account that is full: nothing comes back ("Lab full").
        case full
        /// A cancelled plan's end: what it takes with it ("Side ends −50%").
        case end
    }
    public var at: Date
    public var kind: Kind
    public var name: String
    public var nameHides: Bool
    /// "+95%", "−50%", "full" (the words after the name).
    public var amount: String
    public init(at: Date, kind: Kind, name: String, nameHides: Bool, amount: String) {
        self.at = at; self.kind = kind; self.name = name; self.nameHides = nameHides; self.amount = amount
    }
}

/// A label under the timeline's axis: a day's start ("Sat") or a payment ("$20 Test").
public struct CapacityMark: Equatable, Codable, Sendable {
    public var at: Date
    public var text: String
    /// For a payment: the name that follows the text, and whether it is an address.
    public var name: String?
    public var nameHides: Bool
    /// For a payment: what it costs, so payments on one day can be added ("Work, Main $400"); nil: no price.
    public var amount: Double?
    public init(at: Date, text: String, name: String? = nil, nameHides: Bool = false, amount: Double? = nil) {
        self.at = at; self.text = text; self.name = name; self.nameHides = nameHides; self.amount = amount
    }
    /// What the payment costs: its amount, else the one its text says ("$20", as a file written before amounts had them).
    var cost: Double? { amount ?? (text.hasPrefix("$") ? Double(text.dropFirst()) : nil) }
}

/// The timeline: the last two days as they were, "now", and the days ahead at your pace, with every known reset.
public struct CapacityChart: Equatable, Codable, Sendable {
    public var from: Date
    public var to: Date
    public var now: Date
    public var past: [CapacityPoint]
    public var future: [CapacityPoint]
    /// What there'd be when every counted account is full.
    public var ceiling: [CapacityPoint]
    public var ticks: [CapacityTick]
    public var days: [CapacityMark]
    public var renewals: [CapacityMark]
    /// "100% · 1 Ultra"; "310% all full".
    public var unitLabel: String
    public var ceilingLabel: String
    /// What the picture says, for VoiceOver: no names.
    public var summary: String
    /// The next payment when it is beyond the window and none is inside it: the row under the axis points to it at the right edge.
    public var nextPay: CapacityNextPay?

    public init(from: Date, to: Date, now: Date, past: [CapacityPoint], future: [CapacityPoint], ceiling: [CapacityPoint], ticks: [CapacityTick],
                days: [CapacityMark], renewals: [CapacityMark], unitLabel: String, ceilingLabel: String, summary: String, nextPay: CapacityNextPay? = nil) {
        self.from = from; self.to = to; self.now = now; self.past = past; self.future = future; self.ceiling = ceiling; self.ticks = ticks
        self.days = days; self.renewals = renewals; self.unitLabel = unitLabel; self.ceilingLabel = ceilingLabel; self.summary = summary
        self.nextPay = nextPay
    }

    /// The row of payments under the axis has something to say: a payment inside the window, or a pointer to the next one.
    public var hasPayRow: Bool { !renewals.isEmpty || nextPay != nil }
}

/// One account's row: its own week as a bar, and what it adds.
public struct CapacityRow: Equatable {
    public var id: String
    public var name: String
    public var nameHides: Bool
    /// The other profiles on this account, each with whether it is an address ("Work, Side": `name` is the first). Empty for an account
    /// on one profile.
    public var others: [CapacityRow.Who]
    /// "Ultra", "Max", "Pro", "Team"; empty when the record shows no plan.
    public var plan: String
    /// The account's own week left, 0…1; nil: no bar (not counted, or no reading).
    public var level: Double?
    /// What it adds, against the compared plan ("8%"); "–" when it isn't counted.
    public var adds: String
    /// The line under the name: its reset, or why it isn't counted.
    public var line: [CapacityRun]
    /// A small tag before its payment: "cancelled", "ended".
    public var tag: String?
    /// Its payment: "Renews 22 Dec · $200", or "ends 18 Dec" after the tag.
    public var money: [CapacityRun]
    /// Not counted: drawn dimmed.
    public var dim: Bool
    /// The account's key as Billing knows it (`BillingAccount.key`): the payment's click opens that account's billing fields.
    public var key: String
    /// The account has billing fields to edit (`BillingAccount.hasFields`): false for a team seat, an ended plan with nothing typed and
    /// an account with no plan; its payment is then plain text, with no click.
    public var editable: Bool
    /// A profile's name and the app's word on whether it is an address.
    public struct Who: Equatable {
        public var name: String
        public var hides: Bool
        public init(name: String, hides: Bool) { self.name = name; self.hides = hides }
    }

    public init(id: String, name: String, nameHides: Bool, others: [Who] = [], plan: String, level: Double?, adds: String, line: [CapacityRun],
                tag: String? = nil, money: [CapacityRun], dim: Bool, key: String? = nil, editable: Bool = false) {
        self.id = id; self.name = name; self.nameHides = nameHides; self.others = others; self.plan = plan; self.level = level; self.adds = adds
        self.line = line; self.tag = tag; self.money = money; self.dim = dim; self.key = key ?? id; self.editable = editable
    }
}

/// What the card says in place of the number when there is nothing to add up.
public struct CapacityMessage: Equatable, Codable {
    public var title: String
    public var detail: String
    public init(title: String, detail: String) { self.title = title; self.detail = detail }
}

/// The compact form, the top panel: what it prints, longest parts first; the view drops them from the right as the room shrinks.
public struct CapacityPanel: Equatable {
    /// "188%"; nil: nothing to add up, the message says so.
    public var total: String?
    /// The short words when there is no total ("No account with a plan").
    public var message: String
    /// "+95% Sat 09:00": the next reset that brings capacity back.
    public var next: String?
    /// "3 of 5 full", or how old the numbers are when they are old.
    public var second: String?
    /// The numbers are old: the total and the second line are drawn in the caution colour.
    public var caution: Bool
    /// What VoiceOver says: no names.
    public var spoken: String
    public init(total: String? = nil, message: String = "", next: String? = nil, second: String? = nil, caution: Bool = false, spoken: String = "") {
        self.total = total; self.message = message; self.next = next; self.second = second; self.caution = caution; self.spoken = spoken
    }
}

/// Everything the capacity card (and, compactly, the top panel) shows, at one moment.
public struct CapacityCardValue: Equatable {
    public enum Phase: Equatable {
        /// Not worked out yet.
        case loading
        /// There are no profiles: nothing to say, nothing drawn.
        case nothing
        case ready
    }
    public var phase: Phase
    /// The card's note: "5 accounts · read 2 min ago".
    public var note: String
    /// The big number, "188%"; nil when no account can be added up (then `message` says why).
    public var total: String?
    /// The words beside it, one per line.
    public var totalWords: [String]
    public var message: CapacityMessage?
    public var chart: CapacityChart?
    /// "You use 175% a week · covered to every reset · December $540 plans + $12 credits".
    public var needs: [CapacityRun]
    /// Sentences under it, each its own line (what is old, what isn't counted, what is missing).
    public var notes: [[CapacityRun]]
    public var rows: [CapacityRow]
    /// "what each adds, against Ultra".
    public var rowsHint: String
    public var caption: String
    public var panel: CapacityPanel
    /// What VoiceOver says of the card, with no names.
    public var spoken: String

    public init(phase: Phase = .loading, note: String = "", total: String? = nil, totalWords: [String] = [],
                message: CapacityMessage? = nil, chart: CapacityChart? = nil, needs: [CapacityRun] = [], notes: [[CapacityRun]] = [],
                rows: [CapacityRow] = [], rowsHint: String = "", caption: String = "", panel: CapacityPanel = CapacityPanel(), spoken: String = "") {
        self.phase = phase; self.note = note; self.total = total; self.totalWords = totalWords
        self.message = message; self.chart = chart; self.needs = needs; self.notes = notes; self.rows = rows; self.rowsHint = rowsHint
        self.caption = caption; self.panel = panel; self.spoken = spoken
    }

    /// There is something to draw (a card, a panel).
    public var isShown: Bool { phase != .nothing }
}
