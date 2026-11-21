import AppKit

// A menu's rows of words (the Dock icon's menu, the Dock tile's own, the menu bar icon's): a menu is as wide as its widest
// row, so a notice's full sentence made the whole menu wide. In a menu every row is short: an address as its short name
// (AccountNames.short: the part before the @, or its first letter when emails are hidden), a two-line short form on one
// line, and at most `maxCharacters`, the middle cut. The full sentence is the row's tooltip, and the windows and panels say
// it in full.

enum MenuRows {
    /// The longest row, in characters.
    static let maxCharacters = 48

    /// `words` as a menu row says them; `shown`: the "Show emails" setting (a check hands its own in).
    static func text(_ words: String, max: Int = maxCharacters, shown: Bool = Privacy.shared.show) -> String {
        var t = words.replacingOccurrences(of: "\n", with: " · ")
        let range = NSRange(t.startIndex..., in: t)
        for m in address.matches(in: t, range: range).reversed() {
            guard let r = Range(m.range, in: t) else { continue }
            t.replaceSubrange(r, with: AccountNames.shortName(String(t[r]), shown: shown))
        }
        guard t.count > max, max > 3 else { return t }
        let head = (max - 1) / 2, tail = max - 1 - head
        return String(t.prefix(head)) + "…" + String(t.suffix(tail))
    }

    /// A row of words only (not clickable): its title `text(words)`, the full words its tooltip when they differ.
    static func info(_ words: String, max: Int = maxCharacters) -> NSMenuItem {
        let i = NSMenuItem(title: text(words, max: max), action: nil, keyEquivalent: "")
        i.isEnabled = false
        if i.title != words { i.toolTip = words }
        return i
    }

    /// A clickable row: the same short title, the full words its tooltip.
    static func action(_ words: String, _ action: Selector?, target: AnyObject?, max: Int = maxCharacters) -> NSMenuItem {
        let i = NSMenuItem(title: text(words, max: max), action: action, keyEquivalent: "")
        i.target = target
        if i.title != words { i.toolTip = words }
        return i
    }

    /// An address, shown (ann@example.com) or masked (a•••@example.com).
    private static let address = try! NSRegularExpression(pattern: #"[A-Za-z0-9._%+\-•]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#)
}
