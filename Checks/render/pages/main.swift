import AddressPrivacy
import AppKit
import AppLifecycle
@testable import audit_ui
import CLUI
import MenuRows
import ProfileCore
import SwiftUI
@testable import UsageDockChecks
// Stage B1 renders: Settings ▸ a profile ▸ Sessions card, General ▸ Backups; the one-folder model's Switch page in each
// state, the dashboard card with standby accounts and the Accounts card (ONEFOLDER_ONLY=1: those alone); then the later
// stages' pages.
// Sample data only (example.com), a throwaway home, fake profiles, sign-ins, sessions and transcripts.

setbuf(stdout, nil)
// A settings label is never cut (operator, 2026-12-13): every picture below is drawn with cl_ui's cut-label watch on (SRow and the
// labels carrying cutLabelWatch report through CutLabelsKey), and a picture that shows a label cut is a failure. The list is kept
// here, declared first so that every section may use it; the run ends red (exit 1) with the list when it isn't empty.
nonisolated(unsafe) var cutLabelFailures: [String] = []
/// What a picture's cut-label watch last reported (cl_ui's CutLabelsKey).
final class CutBox { var found: [CutLabel] = [] }
/// Every picture that isn't drawn through `snapshot` (the pa-* hosts, the typing pictures, the chip well, the slot rows) is wrapped
/// in `watched`, so the guard reads it too: the last cut labels each reported are read when the run ends.
nonisolated(unsafe) var watchedPictures: [(name: String, box: CutBox)] = []
func watched<V: View>(_ v: V, _ name: String? = nil, line: Int = #line) -> some View {
    let box = CutBox()
    watchedPictures.append((name ?? "main.swift:\(line)", box))
    return v.collectingCutLabels { box.found = $0 }
}
atexit {
    for w in watchedPictures where !w.box.found.isEmpty {
        cutLabelFailures.append("\(w.name): " + w.box.found.map(\.description).joined(separator: "; "))
    }
    guard !cutLabelFailures.isEmpty else { return }
    for f in cutLabelFailures { print("FAIL cut label: \(f)") }
    print("FAIL: \(cutLabelFailures.count) picture(s) show a settings label cut (cl_ui's SRow wraps one; a label drawn another way must not limit its lines or width)")
    _exit(1)
}
BackupPrefs.store = MemoryPrefs()          // never the real ~/Library/Preferences
let out = CommandLine.arguments[1]
// a throwaway home: no running cl_audit or agent is told (a distributed notice isn't home-scoped; a check build stops if unset)
Store.announce = {}; Store.announceStatus = { _ in }
let home = NSHomeDirectory()
guard home.hasSuffix("/Checks/.work/render/pages/home"), expand("~") == home else { print("refusing: home is \(home)"); exit(1) }
AddressPrivacy.shared.apply(blur: false)     // the pictures show the addresses in clear, but for the hidden-address case below (nothing is written)
let fm = FileManager.default
SettingsModel.followsDock = false
RunsMonitor.preview = []

// ==================================================================== the usage history's Overview card (STATS_ONLY=1: this alone)
// The card through the real path: made-up replies → the facts (StatsFactsCompute) → StatsFacts.overview → UsageOverviewCard, in
// Std and Silver: 30 d and All at the window's usual width and a narrow one, the card while the files are still being read, an
// empty history, and an All whose oldest session is 100 days back (the days before it greyed). Pictures stats-overview-*.
MainActor.assumeIsolated {
    let cal = Calendar.current
    let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 15))!
    var seed: UInt64 = 7
    func rnd(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(n)) }
    func replies(daysBack: Int) -> [Reply] {
        var rs: [Reply] = []
        for back in 0..<daysBack {
            if back >= 9 && rnd(10) < 3 { continue }                                  // a streak of nine, gaps before it
            let day = cal.date(byAdding: .day, value: -back, to: cal.startOfDay(for: now))!
            for k in 0..<(1 + rnd(8) * rnd(8)) {
                let model = rnd(10) < 7 ? "Opus 5.5" : rnd(3) == 0 ? "Haiku 5.5" : "Sonnet 5.5"
                let t = cal.date(byAdding: .minute, value: 9 * 60 + (rnd(5) == 0 ? rnd(600) : rnd(120)) + k, to: day)!
                if t > now { continue }
                rs.append(Reply(account: "a", date: t, model: model, project: "p", surface: "Terminal", tokens: 2_000 + rnd(40_000), session: "s\(back)-\(k / 6)"))
            }
        }
        return rs
    }
    let full = StatsFactsCompute.facts(days: ["a": StatsFactsCompute.digest(of: replies(daysBack: 400), calendar: cal)], accounts: ["a"], now: now, calendar: cal, retentionDays: 30)
    seed = 7
    let young = StatsFactsCompute.facts(days: ["a": StatsFactsCompute.digest(of: replies(daysBack: 100), calendar: cal)], accounts: ["a"], now: now, calendar: cal, retentionDays: 30)
    let none = StatsFactsCompute.facts(days: [:], accounts: ["a"], now: now, calendar: cal)
    print("overview 30 d:", full.overview(.month).replies, "replies,", full.overview(.month).sessions, "sessions, streak", full.overview(.month).streak,
          "best", full.overview(.month).bestStreak, "; all:", full.overview(.all).replies, "since", String(describing: full.overview(.all).since))
    for f in [Face.std, .silver] {
        let face = FaceTheme.of(f)
        func framed(_ v: some View, _ w: CGFloat) -> some View {
            v.frame(width: w, alignment: .leading).padding(16).background(face.light ? Color(white: 0.86) : Color(white: 0.1))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .environment(\.face, face).environment(\.colorScheme, face.light ? .light : .dark)
        }
        snapshot(framed(UsageOverviewCard(values: full.overview(.month), who: "All profiles", period: .constant(.month)), 940), "stats-overview-30d-\(f.rawValue)-w940", 972, 430)
        snapshot(framed(UsageOverviewCard(values: full.overview(.all), who: "All profiles", period: .constant(.all)), 940), "stats-overview-all-\(f.rawValue)-w940", 972, 430)
        snapshot(framed(UsageOverviewCard(values: young.overview(.all), who: "Work", period: .constant(.all)), 940), "stats-overview-young-\(f.rawValue)-w940", 972, 430)
        snapshot(framed(UsageOverviewCard(values: full.overview(.week), who: "2 profiles", period: .constant(.week)), 560), "stats-overview-7d-\(f.rawValue)-w560", 592, 520)
        snapshot(framed(UsageOverviewCard(values: nil, who: "All profiles", period: .constant(.month)), 700), "stats-overview-reading-\(f.rawValue)-w700", 732, 430)
        snapshot(framed(UsageOverviewCard(values: none.overview(.month), who: "All profiles", period: .constant(.month)), 700), "stats-overview-empty-\(f.rawValue)-w700", 732, 430)
    }
}
if ProcessInfo.processInfo.environment["STATS_ONLY"] != nil { print("done"); exit(0) }

// ==================================================================== a hidden address (PRIVACY_ONLY=1: this alone)
// With emails hidden an address is drawn as AddressPrivacy's one blurred stand-in, never as itself blurred: addresses of any
// length (shorter and much longer than the stand-in) draw the very same pixels, inside the real container too (the account
// box's title: its chevron stays where it is), and the picture is not blank. Shown, they differ and read as themselves (so
// neither half passes vacuously). The `blur:` override reaches what is drawn and what is spoken, so the first part never
// touches the setting; the container follows the setting, which is applied (nothing is written) and put back.
// Pictures pa-<case>.png. Sample addresses only. VoiceOver: SwiftUI builds its accessibility tree only for an assistive
// client, which a headless run has none of (the walk of an offscreen NSHostingView reads nothing, hidden or shown): the walk
// is asserted when the tree is exposed, and otherwise the words the views declare (BlurredAddress.spoken, what the view
// attaches as its accessibility label) are, with a line saying so.
MainActor.assumeIsolated {
    func host(_ v: some View) -> NSHostingView<AnyView> {
        _ = NSApplication.shared
        let h = NSHostingView(rootView: AnyView(watched(v).padding(16).frame(width: 420, height: 60, alignment: .topLeading).background(Color(white: 0.1))
            .environment(\.colorScheme, .dark)))
        h.frame = NSRect(x: 0, y: 0, width: 420, height: 60)
        let win = NSWindow(contentRect: h.frame, styleMask: .borderless, backing: .buffered, defer: false)
        win.contentView = h
        h.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        return h
    }
    func png(_ h: NSView, _ name: String) -> Data? {
        guard let rep = h.bitmapImageRepForCachingDisplay(in: h.bounds) else { return nil }
        h.cacheDisplay(in: h.bounds, to: rep)
        let d = rep.representation(using: .png, properties: [:])
        try? d?.write(to: URL(fileURLWithPath: out + "/\(name).png"))
        print(name)
        return d
    }
    /// Every label and value VoiceOver could read in the view (empty when SwiftUI builds no tree).
    func spoken(_ o: Any, _ depth: Int = 0) -> [String] {
        guard depth < 40, let a = o as? NSAccessibilityProtocol else { return [] }
        var said = [a.accessibilityLabel(), a.accessibilityValue() as? String, a.accessibilityTitle()].compactMap { $0 }.filter { !$0.isEmpty }
        for c in a.accessibilityChildren() ?? [] { said += spoken(c, depth + 1) }
        return said
    }
    func parts(_ a: String) -> [String] {
        let local = String(a.split(separator: "@")[0]), domain = String(a.split(separator: "@")[1])
        return [local, domain, String(domain.split(separator: ".")[0])]
    }
    let short = "wu@example.com", usual = "zedekiah@example.com"
    let long = "a-much-longer-address-than-the-stand-in@subdomain.example.test"
    var bad: [String] = []
    var treeExposed = false
    func title(_ a: String) -> some View { AccountBoxTitle(text: a) }
    /// The whole title as a Menu's label: how AddressPopUp draws a shown address, and the baseline its hidden form must match.
    func menuTitle(_ a: String) -> some View {
        Menu { Button("Switch to it…") {} } label: { AccountBoxTitle(text: a, clickable: false) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize(horizontal: false, vertical: true)
    }
    /// How many pixels in the address's own region (x from 16 to 96 pt: after the host's padding, before the chevron, which sits
    /// after a stand-in's width) are lit (brighter than the dark background): a title whose address is missing has none, and the
    /// chevron alone can't pass it.
    func lit(inAddressRegion h: NSView) -> Int {
        guard let rep = h.bitmapImageRepForCachingDisplay(in: h.bounds) else { return 0 }
        h.cacheDisplay(in: h.bounds, to: rep)
        let k = CGFloat(rep.pixelsWide) / h.bounds.width
        var n = 0
        for y in 0..<rep.pixelsHigh { for x in Int(16 * k)..<min(rep.pixelsWide, Int(96 * k)) where (rep.colorAt(x: x, y: y)?.brightnessComponent ?? 0) > 0.4 { n += 1 } }
        return n
    }
    func override(_ a: String, _ blur: Bool) -> some View {
        BlurredAddress(address: a, size: 13, blur: blur).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.white).lineLimit(1)
    }
    // the picture of nothing, for "not blank"
    let empty = png(host(Color.clear), "pa-empty")

    // (1) the override: this Mac's setting is "shown" here, and the views are told hidden
    let o1 = host(override(short, true)), o2 = host(override(long, true)), o3 = host(override(usual, true))
    let p1 = png(o1, "pa-override-hidden-short"), p2 = png(o2, "pa-override-hidden-long"), p3 = png(o3, "pa-override-hidden-usual")
    if p1 == nil || p1 != p2 || p1 != p3 { bad.append("override hidden: addresses of different length draw different pixels") }
    if p1 == empty { bad.append("override hidden: the picture is blank") }
    let s1 = host(override(short, false)), s2 = host(override(usual, false))
    let q1 = png(s1, "pa-override-shown-short"), q2 = png(s2, "pa-override-shown-usual")
    if q1 == p1 || q1 == q2 { bad.append("override shown: the addresses draw as the stand-in or alike") }
    for (h, a) in [(o1, short), (o2, long), (o3, usual)] {
        let said = spoken(h)
        treeExposed = treeExposed || !said.isEmpty
        if !said.isEmpty {
            if parts(a).contains(where: { said.joined(separator: " | ").localizedCaseInsensitiveContains($0) }) { bad.append("VoiceOver reads part of a hidden address: \(said)") }
            if !said.contains("hidden address") { bad.append("VoiceOver doesn't read \"hidden address\" (read: \(said))") }
        }
    }
    if treeExposed {
        if !spoken(s1).contains(short) { bad.append("VoiceOver doesn't read a shown address") }
    }
    // the words the view declares (what its accessibility label is): the override reaches them
    if ![short, long, usual].allSatisfy({ BlurredAddress.spoken(address: $0, blur: true) == "hidden address" })
        || BlurredAddress.spoken(address: short, blur: false) != short { bad.append("the views declare the wrong words") }
    if BlurredAddress.drawn(address: long, readable: false, blur: true) != AddressText.standIn
        || BlurredAddress.drawn(address: long, readable: true, blur: true) != long { bad.append("the views draw the wrong text") }

    // (2) the real container: the account box's title with its chevron, the setting applied hidden
    AddressPrivacy.shared.apply(blur: true)
    let t1 = host(title(short)), t2 = host(title(usual)), t3 = host(title(long))
    let r1 = png(t1, "pa-title-hidden-short"), r2 = png(t2, "pa-title-hidden-usual"), r3 = png(t3, "pa-title-hidden-long")
    if r1 == nil || r1 != r2 || r1 != r3 { bad.append("hidden title: a short, a usual and a much longer address draw different pixels (the chevron moved)") }
    if r1 == empty { bad.append("hidden title: the picture is blank") }
    for (h, a) in [(t1, short), (t2, usual), (t3, long)] {
        let said = spoken(h)
        if !said.isEmpty, parts(a).contains(where: { said.joined(separator: " | ").localizedCaseInsensitiveContains($0) }) { bad.append("VoiceOver reads part of a hidden title: \(said)") }
        if !said.isEmpty, !said.contains("hidden address") { bad.append("VoiceOver doesn't read \"hidden address\" in a title (read: \(said))") }
    }
    // the address region alone (the chevron can't pass for it): the stand-in is drawn there, whatever the address
    if lit(inAddressRegion: t1) == 0 || lit(inAddressRegion: t1) != lit(inAddressRegion: t3) { bad.append("hidden title: the address's region is blank, or differs with the address (\(lit(inAddressRegion: t1)) \(lit(inAddressRegion: t3)))") }
    // (2b) the same title inside its real control, a Menu with the plain button look (the pixels are checked here; VoiceOver's
    // walk stays the declared labels, as above: the control's own accessibility tree is built for an assistive client only)
    let mt1 = host(menuTitle(short)), mt2 = host(menuTitle(usual)), mt3 = host(menuTitle(long))
    let ma = png(mt1, "pa-menu-title-hidden-short"), mb = png(mt2, "pa-menu-title-hidden-usual"), mc = png(mt3, "pa-menu-title-hidden-long")
    if ma == nil || ma != mb || ma != mc { bad.append("hidden title in its Menu: a short, a usual and a much longer address draw different pixels") }
    if ma == empty { bad.append("hidden title in its Menu: the picture is blank") }
    if lit(inAddressRegion: mt1) == 0 || lit(inAddressRegion: mt1) != lit(inAddressRegion: mt3) { bad.append("hidden title in its Menu: the address's region is blank, or differs with the address") }

    // (2c) the pop-up as Settings builds it (AddressPopUp: Settings ▸ Accounts' in-use and standby boxes). While the title is a
    // hidden address the address is OUTSIDE the Menu (a click shows it) and only the arrows are the Menu's label; shown, or no
    // address at all, the whole title is the Menu's label as before. Hidden: the stand-in plus an arrows-only menu, two addresses
    // of different length draw identical pictures, and it looks and measures as the title with the whole of it as the label did
    // (the chevron in the same place, the same size, so a row never grows). Shown: the whole title is the menu.
    func popUp(_ a: String) -> some View {
        AddressPopUp(privacy: AddressPrivacy.shared, hides: AddressSettings.hides(a),
                     head: { AccountBoxTitle(text: a, arrows: false) },
                     whole: { AccountBoxTitle(text: a, clickable: false) }) { Button("Switch to it…") {} }
    }
    /// The size a title takes on its own (the row height and width it asks for).
    func asks(_ v: some View) -> CGSize {
        _ = NSApplication.shared
        let h = NSHostingView(rootView: AnyView(watched(v).environment(\.colorScheme, .dark)))
        h.layoutSubtreeIfNeeded()
        return h.fittingSize
    }
    /// The box (in points, from the host's top left) of the lit pixels (brighter than the dark background) from x = `from`: the
    /// chevron when `from` is past the stand-in's start. nil when nothing is lit there.
    func litBox(_ h: NSView, from: CGFloat = 0) -> CGRect? {
        guard let rep = h.bitmapImageRepForCachingDisplay(in: h.bounds) else { return nil }
        h.cacheDisplay(in: h.bounds, to: rep)
        let k = CGFloat(rep.pixelsWide) / h.bounds.width
        var minX = Int.max, maxX = -1, minY = Int.max, maxY = -1
        for y in 0..<rep.pixelsHigh { for x in Int(from * k)..<rep.pixelsWide where (rep.colorAt(x: x, y: y)?.brightnessComponent ?? 0) > 0.4 {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        } }
        return maxX < 0 ? nil : CGRect(x: CGFloat(minX) / k, y: CGFloat(minY) / k, width: CGFloat(maxX - minX + 1) / k, height: CGFloat(maxY - minY + 1) / k)
    }
    func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    /// A view in a real window (borderless, far off screen, nearly transparent) that takes real mouse events.
    func stage(_ v: some View, width: CGFloat = 420) -> (NSWindow, NSHostingView<AnyView>) {
        _ = NSApplication.shared
        let h = NSHostingView(rootView: AnyView(watched(v).padding(16).frame(width: width, alignment: .topLeading).background(Color(white: 0.1))
            .environment(\.colorScheme, .dark)))
        let w = NSWindow(contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: h.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)
        w.contentView = h; w.alphaValue = 0.01; w.orderFrontRegardless()
        spin(0.4)
        return (w, h)
    }
    /// A click at `p` (points from the content's top left).
    func click(_ w: NSWindow, _ p: CGPoint) {
        let at = NSPoint(x: p.x, y: (w.contentView?.bounds.height ?? 0) - p.y)
        func ev(_ t: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: t, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                               context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        w.sendEvent(ev(.leftMouseDown)); spin(0.05); w.sendEvent(ev(.leftMouseUp)); spin(0.25)
    }
    func picture(_ h: NSView) -> Data? {
        guard let rep = h.bitmapImageRepForCachingDisplay(in: h.bounds) else { return nil }
        h.cacheDisplay(in: h.bounds, to: rep)
        return rep.tiffRepresentation
    }
    AddressPrivacy.shared.apply(blur: true)
    let pp1 = host(popUp(short)), pp2 = host(popUp(usual)), pp3 = host(popUp(long))
    let pa = png(pp1, "pa-popup-hidden-short"), pb = png(pp2, "pa-popup-hidden-usual"), pc = png(pp3, "pa-popup-hidden-long")
    if pa == nil || pa != pb || pa != pc { bad.append("hidden pop-up: a short, a usual and a much longer address draw different pixels") }
    if pa == empty { bad.append("hidden pop-up: the picture is blank") }
    if lit(inAddressRegion: pp1) == 0 || lit(inAddressRegion: pp1) != lit(inAddressRegion: pp3) { bad.append("hidden pop-up: the address's region is blank, or differs with the address") }
    // what the pop-up asks for is what the old one asked for: the title's height and width, address hidden, whatever its length
    let askOld = asks(menuTitle(short)), askNew = asks(popUp(short))
    if askNew != askOld || askNew != asks(popUp(long)) || askNew.height <= 0 { bad.append("hidden pop-up: it asks for \(askNew), the title with the whole of it as the Menu's label asked for \(askOld)") }
    // the title's lit box (the chevron is its right edge): the same as the old title's, and the same wherever the address is
    // long or short
    let chOld = litBox(mt1), chNew = litBox(pp1)
    if chOld == nil || chNew == nil || chOld!.maxX != chNew!.maxX || chOld!.minY != chNew!.minY || chOld!.maxY != chNew!.maxY {
        bad.append("hidden pop-up: the title's lit box \(String(describing: chNew)) is not the old one's \(String(describing: chOld)) (the chevron or the address moved)")
    }
    if litBox(pp2) != chNew || litBox(pp3) != chNew { bad.append("hidden pop-up: a longer address moves the chevron or the address") }
    print("privacy: hidden pop-up pictures identical to the old title: \(pa == ma)")
    // the address is OUTSIDE the Menu: a real click on it shows it (a Menu's label would open the menu instead), a second click
    // hides it; and in a clickable row (a standby box, whose click selects it) the click on the address does not select, a
    // click elsewhere on the row does. (A click on the arrows opens the Menu, which tracks modally: not driven here.)
    if let cb = chNew {
        let (cw, ch) = stage(popUp(short))
        let rest = picture(ch)
        let at = CGPoint(x: 56, y: cb.midY)                       // inside the stand-in, on the title's line
        click(cw, at)
        if rest == nil || picture(ch) == rest { bad.append("hidden pop-up: a click on the address does not show it (it opened nothing, or the click is the Menu's)") }
        click(cw, at)
        if picture(ch) != rest { bad.append("hidden pop-up: a second click on the address does not hide it again") }
        cw.orderOut(nil)
        var taps = 0
        let (bw, bh) = stage(AccountBox(lamp: nil, badge: "Standby", detail: nil, tap: { taps += 1 }) { popUp(short) } content: { EmptyView() })
        let boxRest = picture(bh)
        click(bw, CGPoint(x: 100, y: 33))                          // the stand-in, on the title's line
        if taps != 0 { bad.append("standby box: a click on the hidden address selected the row (\(taps))") }
        if picture(bh) == boxRest { bad.append("standby box: a click on the hidden address did not show it") }
        click(bw, CGPoint(x: 100, y: 33))
        click(bw, CGPoint(x: 399, y: 33))                          // the row's own padding, beside everything
        if taps != 1 { bad.append("standby box: a click beside the address did not select the row (\(taps))") }
        bw.orderOut(nil)
    }
    // shown: the whole title is the one menu, as before (the old form's picture), and the addresses read as themselves
    AddressPrivacy.shared.apply(blur: false)
    let ps1 = host(popUp(short)), ps2 = host(popUp(usual)), po1 = host(menuTitle(short))
    let psa = png(ps1, "pa-popup-shown-short"), psb = png(ps2, "pa-popup-shown-usual"), poa = png(po1, "pa-popup-shown-old-short")
    if psa == nil || psa == psb { bad.append("shown pop-up: two addresses draw alike") }
    if psa != poa { bad.append("shown pop-up: it does not draw as the title with the whole of it as the Menu's label") }
    // words, not addresses ("not signed in yet"): the whole title is the menu with the setting hiding too
    AddressPrivacy.shared.apply(blur: true)
    let pw = host(popUp("not signed in yet"))
    let pwOld = host(menuTitle("not signed in yet"))
    if png(pw, "pa-popup-words") != png(pwOld, "pa-popup-words-old") { bad.append("pop-up with words in the title: it does not draw as before") }

    // (3) the dashboard card's Switch account menu (an NSMenu, SwitchAccountMenu): hidden, every account row draws the identical
    // stand-in and a highlighted row shows its address; shown, the rows draw the addresses. Pictures pa-switch-menu-<case>.
    func switchMenu() -> NSMenu {
        SwitchAccountMenu(label: usual, plan: "max",
                          standby: [.init(key: "pa~k2", address: short), .init(key: "pa~k3", address: long)], pick: { _ in }, newAccount: {}).menu()
    }
    func addressRows(_ m: NSMenu) -> [MenuAccountRowView] { m.items.compactMap { $0.view as? MenuAccountRowView } }
    func rowPicture(_ r: MenuAccountRowView, _ name: String) -> Data? {
        guard let rep = r.bitmapImageRepForCachingDisplay(in: r.bounds) else { return nil }
        r.cacheDisplay(in: r.bounds, to: rep)
        let d = rep.representation(using: .png, properties: [:])
        try? d?.write(to: URL(fileURLWithPath: out + "/\(name).png")); print(name)
        return d
    }
    func rowInked(_ r: MenuAccountRowView) -> Bool {
        guard let rep = r.bitmapImageRepForCachingDisplay(in: r.bounds) else { return false }
        r.cacheDisplay(in: r.bounds, to: rep)
        for y in 0..<rep.pixelsHigh { for x in 0..<rep.pixelsWide where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.02 { return true } }
        return false
    }
    AddressPrivacy.shared.apply(blur: true)
    let hm = switchMenu(), hr = addressRows(hm)
    if hr.count != 2 { bad.append("hidden Switch account menu: expected two account rows, got \(hr.count)") }
    else {
        for r in hr { r.frame.size.width = r.naturalWidth }
        let h1 = rowPicture(hr[0], "pa-switch-menu-hidden-short"), h2 = rowPicture(hr[1], "pa-switch-menu-hidden-long")
        if h1 == nil || h1 != h2 { bad.append("hidden Switch account menu: two accounts' rows draw different pixels") }
        if !rowInked(hr[0]) { bad.append("hidden Switch account menu: the row is blank") }
        let said = hm.items.flatMap { [$0.title, ($0.view as? MenuAccountRowView)?.accessibilityLabel() ?? ""] }
        if [short, usual, long].contains(where: { a in parts(a).contains(where: { p in said.joined(separator: " | ").localizedCaseInsensitiveContains(p) }) }) {
            bad.append("hidden Switch account menu: a title or accessibility label holds part of an address: \(said)")
        }
        hr[0].highlighted = true; hr[1].highlighted = true
        let l1 = rowPicture(hr[0], "pa-switch-menu-lit-short"), l2 = rowPicture(hr[1], "pa-switch-menu-lit-long")
        if l1 == nil || l1 == l2 || l1 == h1 || l2 == h2 { bad.append("hidden Switch account menu: a highlighted row doesn't show its own address") }
        if hr[0].drawnAddress != short || hr[1].drawnAddress != long { bad.append("hidden Switch account menu: a highlighted row doesn't draw its address") }
    }
    AddressPrivacy.shared.apply(blur: false)
    let sr = addressRows(switchMenu())
    if sr.count != 2 { bad.append("shown Switch account menu: expected two account rows, got \(sr.count)") }
    else {
        for r in sr { r.frame.size.width = r.naturalWidth }
        let s1 = rowPicture(sr[0], "pa-switch-menu-shown-short"), s2 = rowPicture(sr[1], "pa-switch-menu-shown-long")
        if s1 == nil || s1 == s2 { bad.append("shown Switch account menu: two accounts' rows draw alike") }
        if sr[0].drawnAddress != short || sr[1].drawnAddress != long || sr[0].title != short { bad.append("shown Switch account menu: a row doesn't draw its address") }
    }
    let u1h = host(title(short)), u2h = host(title(long))
    let v1 = png(u1h, "pa-title-shown-short"), v2 = png(u2h, "pa-title-shown-long")
    if v1 == v2 || v1 == r1 { bad.append("shown title: the addresses draw alike, or as the stand-in") }
    if treeExposed, !spoken(u1h).contains(short) { bad.append("VoiceOver doesn't read a shown title") }
    if !treeExposed { print("privacy: (no accessibility tree offscreen: SwiftUI builds one for an assistive client only; the words the views declare were asserted instead)") }
    for b in bad { print("privacy: FAIL \(b)") }
    if !bad.isEmpty { exit(1) }
    print("privacy: hidden addresses of any length draw the one stand-in (the chevron stays), never blank, and read as \"hidden address\"")
}
if ProcessInfo.processInfo.environment["PRIVACY_ONLY"] != nil { print("done"); exit(0) }

func uuid(_ n: Int) -> String { "00000000-0000-4000-8000-" + String(format: "%012d", n) }
func seat(_ n: Int, _ email: String) -> Seat { Seat(account: uuid(n), organization: uuid(n + 100), email: email) }
let u1 = seat(1, "ultra-1@example.com"), u2 = seat(2, "ultra-2@example.com"), u3 = seat(3, "ultra-3@example.com")
func sign(_ dir: String, _ s: Seat) {
    let d = expand(dir); try? fm.createDirectory(atPath: d, withIntermediateDirectories: true)
    let o: [String: Any] = ["accountUuid": s.account, "organizationUuid": s.organization!, "emailAddress": s.email!,
                            "organizationType": "claude_max", "planDisplayName": "Ultra"]
    try! JSONSerialization.data(withJSONObject: ["oauthAccount": o]).write(to: URL(fileURLWithPath: dir == "~/.claude" ? expand("~/.claude.json") : d + "/.claude.json"))
}
sign("~/.claude", u1); sign("~/.claude-ultra-2", u2); sign("~/.claude-ultra-3", u3)

// the usual Claude app's folder: signed in to ultra-1
let wd = expand("~/Library/Application Support/Claude-main")   // the profile's own window data: the real Claude app is not it
let odir = "\(wd)/claude-code-sessions/\(u1.account)/\(u1.organization!)"
let odir2 = "\(wd)/claude-code-sessions/\(u2.account)/\(u2.organization!)"
try! fm.createDirectory(atPath: odir, withIntermediateDirectories: true)
try! fm.createDirectory(atPath: odir2, withIntermediateDirectories: true)
func addEntries(_ from: Int, _ to: Int, archivedBelow: Int) {
    for i in from..<to { fm.createFile(atPath: "\(odir)/local_\(uuid(1000 + i)).json", contents: Data((i < archivedBelow ? #"{"isArchived":true}"# : #"{"isArchived":false}"#).utf8)) }
}
func sparse(_ path: String, _ mb: Int, daysAgo: Int) {
    try? fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    fm.createFile(atPath: path, contents: Data(#"{"type":"user"}"#.utf8))
    let h = FileHandle(forWritingAtPath: path)!; try! h.truncate(atOffset: UInt64(mb) * 1_048_576); try! h.close()
    try! fm.setAttributes([.modificationDate: Date().addingTimeInterval(-Double(daysAgo) * 86400)], ofItemAtPath: path)
}
func addTranscripts(_ from: Int, _ to: Int) {
    for i in from..<to { sparse(expand("~/.claude/projects/-Users-me-proj\(i % 3)/\(uuid(2000 + i)).jsonl"), 2 + (i * 7) % 38, daysAgo: i == 0 ? 84 : 1 + (i * 3) % 40) }
}
let scope = "\(u1.account)/\(u1.organization!)"
func writeWindow(tasks: Int) {
    fm.createFile(atPath: "\(odir)/scheduled-tasks.json", contents: Data(("{\"scheduledTasks\":[" + (0..<tasks).map { "{\"id\":\"t\($0)\"}" }.joined(separator: ",") + "]}").utf8))
    let prefs: [String: Any] = ["preferences": ["epitaxyPrefs": [
        "dframe-code-sections": [scope: ["sections": [["shown": true], ["shown": true]]]],
        "dframe-group-scopes": [scope: ["groups": [["id": "1"], ["id": "2"]]]]]]]
    try! JSONSerialization.data(withJSONObject: prefs).write(to: URL(fileURLWithPath: "\(wd)/claude_desktop_config.json"))
}
try! JSONSerialization.data(withJSONObject: ["lastKnownAccountUuid": u1.account]).write(to: URL(fileURLWithPath: "\(wd)/config.json"))
for i in 0..<4 { fm.createFile(atPath: "\(odir2)/local_\(uuid(1500 + i)).json", contents: Data(#"{"isArchived":false}"#.utf8)) }

try! fm.createDirectory(at: Store.statusFolder, withIntermediateDirectories: true)
func status(_ id: String, _ email: String, week: Double, fable: Double, resetsIn: Double) {
    var st = StatusRecord(state: "ok"); st.loginEmail = email; st.expectedEmail = email; st.updatedAt = Date(); st.plan = "Ultra"
    st.weekly = week; st.weeklyResets = Date().addingTimeInterval(resetsIn); st.noFiveHour = true
    st.scoped = [ScopedLimit(name: "Fable", percent: fable, resets: Date().addingTimeInterval(resetsIn))]
    let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970
    try! e.encode(st).write(to: Store.statusFolder.appendingPathComponent("\(id).json"))
}
status("main", u1.email!, week: 94, fable: 60, resetsIn: 7 * 3600)

func fixPatch(_ m: SessionsBackup.Manifest, seconds: Double) {   // made-up duration, in our own throwaway manifest
    let f = SessionsBackup.folder(profile: m.profile, place: BackupPrefs.placeURL).appendingPathComponent("\(m.id)/backup.json")
    var j = try! JSONSerialization.jsonObject(with: Data(contentsOf: f)) as! [String: Any]
    j["seconds"] = seconds
    try! JSONSerialization.data(withJSONObject: j, options: [.prettyPrinted]).write(to: f)
}

/// An old switch's receipt (26.11.13 and earlier wrote them; cl_audit only reads them now), written here as that version did.
func saveReceipt(_ r: SwitchReceipt) {
    let dir = SwitchLedger.root.appendingPathComponent(r.id)
    try! fm.createDirectory(at: dir, withIntermediateDirectories: true)
    let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    try! enc.encode(r).write(to: dir.appendingPathComponent("receipt.json"))
}

extension DetailsInfo {
    /// A hand-built panel's account line from an account view (the a-renders draw panels from their own records).
    func with(_ v: AccountView) -> DetailsInfo {
        var out = self
        out.active = v.label; out.activeLit = v.lit; out.activeNote = v.line
        return out
    }
}

/// The dashboard card's row of a profile, as the dashboard builds it (LauncherModel.reload): the one value of its saved record.
func cardRow(_ e: AccountEntry, now: Date = Date()) -> AccountRow { AccountRow(entry: e, show: ProfileShow.load(e, now: now)) }

/// The bitmap of the picture `snapshot` made last (nil when it made none: a RENDER_ONLY that leaves it out), for a check that measures it.
nonisolated(unsafe) var lastSnapshot: NSBitmapImageRep?

@MainActor func snapshot(_ v: some View, _ name: String, _ w: CGFloat, _ h: CGFloat = 3600) {
    lastSnapshot = nil
    // RENDER_ONLY=<name prefix>,<name prefix>…: only the pictures whose name starts with one of them (a few pictures of a changed page)
    if let only = ProcessInfo.processInfo.environment["RENDER_ONLY"], !only.split(separator: ",").contains(where: { name.hasPrefix($0) }) { return }
    if ProcessInfo.processInfo.environment["ONEFOLDER_ONLY"] != nil, !name.hasPrefix("o") { return }  // the one-folder renders only
    if ProcessInfo.processInfo.environment["LEFT_ONLY"] != nil, !name.hasPrefix("ol") { return }    // the left-behind line only
    if ProcessInfo.processInfo.environment["B2_ONLY"] != nil, !name.hasPrefix("6") { return }      // stage B2 renders only
    if ProcessInfo.processInfo.environment["E_ONLY"] != nil, !name.hasPrefix("7") { return }       // stage E renders only
    if ProcessInfo.processInfo.environment["E2_ONLY"] != nil, !name.hasPrefix("8") { return }      // stage E2 (the setup row) renders only
    if ProcessInfo.processInfo.environment["E2B_ONLY"] != nil, !name.hasPrefix("9") { return }     // stage E2b (MCP settings, scheduled tasks) renders only
    if ProcessInfo.processInfo.environment["E2C_ONLY"] != nil, !name.hasPrefix("m") { return }     // stage E2c (a move to another Mac) renders only
    if ProcessInfo.processInfo.environment["A_ONLY"] != nil, !["a1-", "a3-", "a4-"].contains(where: name.hasPrefix) { return }   // release A's a1, a3, a4 only
    // the Experimental panel (B6): one case per page that carries it, Std at 460 and 708
    if ProcessInfo.processInfo.environment["EXPERIMENTAL_ONLY"] != nil,
       !(["o1-switch-ready-", "8a-export-setup-zip-", "ma-export-move-", "8c-import-setup-left-out-", "8d-import-setup-added-open-",
          "8e-restore-setup-", "xdp-default-profile-", "xcs-consent-"].contains(where: name.hasPrefix)
         && (name.hasSuffix("-std-w460") || name.hasSuffix("-std-w708") || name.hasPrefix("xdp-") && name.hasSuffix("-std-w340"))) { return }
    _ = NSApplication.shared
    let cut = CutBox()
    let host = NSHostingView(rootView: v.collectingCutLabels { cut.found = $0 })
    host.frame = NSRect(x: 0, y: 0, width: w, height: h)
    let win = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
    win.contentView = host
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(2.5))
    if !cut.found.isEmpty { cutLabelFailures.append("\(name): " + cut.found.map(\.description).joined(separator: "; ")) }
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
    host.cacheDisplay(in: host.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out + "/\(name).png"))
    print(name)
    lastSnapshot = rep
}

// CHIPWELL_ONLY=1: the chips' well check below (chipWellCheck) alone, before every other picture
if ProcessInfo.processInfo.environment["CHIPWELL_ONLY"] != nil { MainActor.assumeIsolated { chipWellCheck() }; print("done"); exit(0) }

// ==================================================================== time gone (RENDER_ONLY=timegone-; TIMEGONE_ONLY=1: this alone)
// docs/design/double-bar-pace-sketch.html: how much of a limit's window has gone, as the Mark (the white tick) or the Bar (a thin
// neutral bar above the usage bar). The cards' Pace and Segmented looks with each, on Std (dark) and Silver (light); the sketch's
// "ahead of pace" week; old numbers (no time bar, no mark, no chip); the Settings row; the widget's Pace and Segmented looks; the
// Dock tile with the tick and with the bar (large, small Dock, old numbers). Sample profile: Work. Files timegone-<what>.png.
@MainActor func timeGoneRenders() {
    let before = DashboardPrefs.shared.cardStyle, beforeTG = DashboardPrefs.shared.timeGone
    defer { DashboardPrefs.shared.cardStyle = before; DashboardPrefs.shared.timeGone = beforeTG }
    func lim(_ id: String, _ p: Double, gone: Double, stale: Bool = false) -> Limit {
        let week = id == "wk", window: TimeInterval = week ? 7 * 86400 : 5 * 3600
        var l = Limit(id: id, title: week ? "Week" : "5-hour session", name: week ? "Week" : "5-hour", p: p,
                      resets: Date().addingTimeInterval(window * (1 - gone / 100)), window: window)
        l.stale = stale
        return l
    }
    let work = [lim("5h", 22, gone: 64), lim("wk", 38, gone: 31)]       // room to spare, on pace
    let ahead = [lim("wk", 71, gone: 48)]                               // ahead of pace
    let old = [lim("5h", 22, gone: 64, stale: true), lim("wk", 38, gone: 31, stale: true)]
    func framed(_ v: some View, _ w: CGFloat, _ f: Face) -> some View {
        let face = FaceTheme.of(f)
        return v.frame(width: w, alignment: .leading).padding(16).background(face.light ? Color(white: 0.86) : Color(white: 0.1))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .environment(\.face, face).environment(\.colorScheme, face.light ? .light : .dark)
    }
    func card(_ limits: [Limit], _ d: PanelDesign, _ tg: TimeGone, _ f: Face, _ name: String) {
        snapshot(framed(CardLimits(limits: limits, design: d, timeGone: tg).frame(width: 330), 330, f), name, 362, limits.count > 1 ? 190 : 110)
    }
    for f in [Face.std, .silver] {
        for d in [PanelDesign.pace, .segments] {
            for tg in TimeGone.allCases { card(work, d, tg, f, "timegone-card-\(d.rawValue)-\(tg.rawValue)-\(f.rawValue)") }
        }
        for tg in TimeGone.allCases { card(ahead, .pace, tg, f, "timegone-ahead-pace-\(tg.rawValue)-\(f.rawValue)") }
    }
    for (d, tg) in [(PanelDesign.pace, TimeGone.bar), (.pace, .mark), (.segments, .bar)] {
        card(old, d, tg, .std, "timegone-old-\(d.rawValue)-\(tg.rawValue)-std")
    }
    // the Settings row: right under the look picker, only for Pace and Segmented
    for (d, tg) in [(PanelDesign.pace, TimeGone.bar), (.segments, .mark), (.glow, .bar)] {
        DashboardPrefs.shared.cardStyle = d; DashboardPrefs.shared.timeGone = tg
        snapshot(framed(DashboardSettings().cardsCard.frame(width: 420), 420, .std), "timegone-settings-\(d.rawValue)-\(tg.rawValue)-std", 452, 330)
    }
    // the widget, medium, two profiles
    for (plate, d, tg) in [(WidgetLook.Plate.std, WidgetLook.Design.pace, WidgetLook.TimeGone.bar), (.std, .pace, .mark), (.silver, .pace, .bar),
                           (.silver, .pace, .mark), (.std, .segments, .bar), (.std, .segments, .mark), (.silver, .segments, .bar)] {
        let look = WidgetLook(plate: plate, design: d, timeGone: tg)
        let w = WidgetContent(profiles: AgentFiles.demo, look: look, size: .medium)
            .padding(14).frame(width: 364, height: 170)
            .background(WidgetPlate(plate: plate)).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .environment(\.colorScheme, plate == .silver ? .light : .dark)
            .padding(16).background(Color(white: plate == .silver ? 0.7 : 0.05))
        snapshot(w, "timegone-widget-\(d.rawValue)-\(tg.rawValue)-\(plate.rawValue)", 396, 202)
    }
    // the Dock tile: the tick (today) and the bar, at the size of a large Dock and a small one; old numbers show neither
    for (name, tg, stale, px) in [("mark", TimeGone.mark, false, 128), ("bar", .bar, false, 128), ("bar-small", .bar, false, 56), ("old-bar", .bar, true, 128), ("old-mark", .mark, true, 128)] {
        let m = TileModel(label: "WORK", fiveHour: 22, weekly: 38, stale: stale, style: .pace, tint: .orange, fiveHourElapsed: 64, weeklyElapsed: 31, timeGone: tg)
        snapshot(Image(nsImage: Painter.image(m, pixels: px * 2)).resizable().frame(width: CGFloat(px), height: CGFloat(px)).padding(12).background(Color(white: 0.3)),
                 "timegone-dock-\(name)", CGFloat(px) + 24, CGFloat(px) + 24)
    }
}
MainActor.assumeIsolated { timeGoneRenders() }

// ==================================================================== the time-gone mark on every limit bar (RENDER_ONLY=timegone-everywhere-)
// The white tick (TimeGoneMark) across every 5-hour, weekly and model-scoped bar, whatever the look: the menu bar menu's popover rows,
// the Dock icon's panel in every look, the dashboard card's Glow, Numbers, Pace and Segments looks, the launcher's account rows, a FULL
// card's other rows and the widget. None for old numbers, a full limit or the window's first percent. Glow's bar carries the pace tick
// (PaceTick) too: both are drawn, to see that they read apart. The marks are also measured: a column of pure white as tall as the mark is
// the tick, so fresh numbers must have some and old numbers none. Sample profile: Work. Files timegone-everywhere-<what>.png.
/// How many columns of `rep` inside `xs` (points, of a picture `width` points wide) hold a run of pure white at least `run` points tall:
/// the time-gone mark is white (at 0.9), 1.5 pt wide and the bar's height plus 4; text and the other marks are not that tall or not that white.
/// `ys` (points from the picture's top) keeps the look to the bars' own rows, out of a title's tall letters.
func markColumns(_ rep: NSBitmapImageRep?, in xs: Range<CGFloat>, width: CGFloat, run: CGFloat, ys: Range<CGFloat>? = nil) -> Int {
    guard let rep else { return -1 }
    let s = CGFloat(rep.pixelsWide) / width
    var n = 0
    // (without `ys`, the whole height: a huge stand-in bound doesn't fit an Int and traps)
    let top = Int((ys?.lowerBound ?? 0) * s), bottom = ys.map { min(Int($0.upperBound * s), rep.pixelsHigh) } ?? rep.pixelsHigh
    for px in Int(xs.lowerBound * s)..<min(Int(xs.upperBound * s), rep.pixelsWide) {
        var best = 0, cur = 0
        for py in top..<bottom {
            if let c = rep.colorAt(x: px, y: py)?.usingColorSpace(.deviceRGB), c.alphaComponent > 0.99,
               c.redComponent > 0.85, c.greenComponent > 0.85, c.blueComponent > 0.85 { cur += 1; best = max(best, cur) } else { cur = 0 }
        }
        if CGFloat(best) >= run * s { n += 1 }
    }
    return n
}

@MainActor func markEverywhereRenders() {
    let mo = Seat(account: uuid(61), organization: uuid(95), email: "mo@example.com")
    var e = AccountEntry(id: "tg", name: "Work", label: "WORK", configDir: "~/.claude-timegone"); e.seat = mo
    sign(e.configDir, mo)
    let before = Store.load(), styleBefore = DashboardPrefs.shared.cardStyle, tgBefore = DashboardPrefs.shared.timeGone
    defer { try? Store.save(before); Store.removeStatus(e.id); DashboardPrefs.shared.cardStyle = styleBefore; DashboardPrefs.shared.timeGone = tgBefore }
    try! Store.save([e])
    let now = Date()
    var bad: [String] = []
    func framed(_ v: some View, _ w: CGFloat, _ f: Face = .std) -> some View {
        let face = FaceTheme.of(f)
        return v.frame(width: w, alignment: .leading).padding(16).background(face.light ? Color(white: 0.84) : Color(white: 0.1))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .environment(\.face, face).environment(\.colorScheme, face.light ? .light : .dark)
    }
    /// The record as the agent writes it: 5-hour 40% with 57% of its window gone, week 38% with 58% gone (2 days 22 hours to go); `age`
    /// seconds since it was read (3 h: old numbers); `week` a full week. The pace marks are the agent's.
    func load(age: TimeInterval = 60, week: Double = 38) -> ProfileShow {
        var rec = StatusRecord(state: "ok"); rec.loginEmail = mo.email; rec.numbersOwner = mo.email; rec.expectedEmail = mo.email
        rec.fiveHour = 40; rec.fiveHourResets = now.addingTimeInterval(2 * 3600 + 10 * 60)
        rec.weekly = week; rec.weeklyResets = now.addingTimeInterval(2 * 86400 + 22 * 3600)
        rec.plan = "Max"; rec.updatedAt = now.addingTimeInterval(-age); rec.source = "Anthropic"
        // a model's own week (Fable), with the same days to go
        rec.scoped = [ScopedLimit(name: "Fable", percent: 22, resets: now.addingTimeInterval(2 * 86400 + 22 * 3600))]
        rec.limitMarks = LimitMarks(at: now.addingTimeInterval(-age), five: PaceMark(projected: 71, resets: rec.fiveHourResets),
                                    week: PaceMark(projected: 64, resets: rec.weeklyResets))
        rec.resolved = AccountResolver.resolve(e, among: [e], app: .unknown, code: mo, loginEmail: mo.email, names: [:], now: now)
        _ = Store.writeStatus(e.id, rec)
        return ProfileShow.load(e, now: now)
    }
    func expect(_ ok: Bool, _ what: String) { if !ok { bad.append(what) } }
    /// (a picture a RENDER_ONLY left out measured -1: nothing to say about it)
    func measured(_ n: Int...) -> Bool { !n.contains(-1) }
    let fresh = load(), old = load(age: 3 * 3600), full = load(week: 100)
    func marks(_ s: ProfileShow) -> [Limit] { AccountRow(entry: e, show: s).limits }
    expect(Limit.markElapsed("wk", in: marks(fresh)) != nil && Limit.markElapsed("wk", in: marks(old)) == nil
           && Limit.markElapsed("wk", in: marks(full)) == nil && Limit.markElapsed("5h", in: marks(full)) != nil,
           "a limit carries the mark with fresh numbers, none with old numbers or a full week")
    expect(marks(fresh).first { $0.name == "Fable" }?.markElapsed != nil && marks(old).first { $0.name == "Fable" }?.markElapsed == nil,
           "a model's own week carries the mark with fresh numbers and none with old")
    // the widget's Fable week too, and none for old numbers (Settings ▸ Accounts' boxes: Limit.card, a record read long ago)
    let demoHome = AgentFiles.demo[0]
    var demoOld = demoHome; demoOld.old = true
    expect(demoHome.fableElapsed(now: now) != nil && demoOld.fableElapsed(now: now) == nil && demoOld.weekElapsed(now: now) == nil,
           "the widget's Fable bar carries the mark with fresh numbers and none with old")
    var boxRec = Store.status(for: e)!
    boxRec.updatedAt = now.addingTimeInterval(-3 * 3600)
    expect(Limit.card(boxRec, entry: e, now: now).allSatisfy { $0.stale && $0.markElapsed == nil } && Limit.card(Store.status(for: e), entry: e, now: now).contains { $0.markElapsed != nil },
           "Settings ▸ Accounts' boxes: a record read 3 hours ago is old (hatched, no mark); a fresh one carries it")

    // ---- the menu bar menu's popover rows (the bar at x 68…178 of the 330 pt row; the mark is 13 pt tall)
    let rowW: CGFloat = 330
    func menu(_ s: ProfileShow, _ f: Face) -> some View {
        MenuBarRow(profile: MenuBarItems.Profile(show: s), now: now).frame(width: rowW).background(Color(white: f == .silver ? 0.95 : 0.19))
            .clipShape(RoundedRectangle(cornerRadius: 9))
    }
    for f in [Face.std, .silver] {
        snapshot(framed(menu(fresh, f), rowW, f), "timegone-everywhere-menubar-\(f.rawValue)", rowW + 32, 230)
        if f == .std {
            let a = markColumns(lastSnapshot, in: 16 + 68..<16 + 178, width: rowW + 32, run: 8, ys: 76..<134)
            snapshot(framed(menu(old, f), rowW, f), "timegone-everywhere-menubar-old-\(f.rawValue)", rowW + 32, 230)
            let b = markColumns(lastSnapshot, in: 16 + 68..<16 + 178, width: rowW + 32, run: 8, ys: 76..<134)
            if measured(a, b) { expect(a >= 2, "the menu bar menu's popover draws the mark on its bars (\(a) white columns)") }
            if measured(a, b) { expect(b == 0, "the popover with old numbers draws none (\(b) white columns)") }
        }
    }

    // ---- the Dock icon's panel, in every look
    for d in PanelDesign.allCases {
        func panel(_ s: ProfileShow) -> some View {
            var info = DetailsInfo.of(s, name: "Work", icon: NSImage(), problem: nil)
            info.design = d
            return DetailsView(info: info, actions: DetailsActions(openClaude: {}, refresh: {}, settings: {}, logIn: {})).fixedSize()
        }
        snapshot(framed(panel(fresh), 360), "timegone-everywhere-dock-\(d.rawValue)-std", 392, 720)
        let a = markColumns(lastSnapshot, in: 16..<376, width: 392, run: 7)
        snapshot(framed(panel(old), 360), "timegone-everywhere-dock-old-\(d.rawValue)-std", 392, 720)
        let b = markColumns(lastSnapshot, in: 16..<376, width: 392, run: 7)
        if d != .rings, measured(a, b) { expect(a > b, "the Dock panel's \(d.rawValue) look draws the mark with fresh numbers and not with old (\(a) vs \(b) white columns)") }
    }

    // ---- the dashboard cards: every look, each setting (Glow and Numbers carry the Mark whatever is set; Rings draw no bar)
    let row = AccountRow(entry: e, show: fresh), oldRow = AccountRow(entry: e, show: old)
    for f in Face.allCases {
        for d in PanelDesign.allCases {
            for tg in TimeGone.allCases where [PanelDesign.pace, .segments].contains(d) || tg == .mark {
                snapshot(framed(CardLimits(limits: row.limits, design: d, timeGone: tg).frame(width: 330), 330, f),
                         "timegone-everywhere-card-\(d.rawValue)-\(tg.rawValue)-\(f.rawValue)", 362, 300)
                if f == .std, d != .rings {
                    let run: CGFloat = d == .numbers ? 7 : 10
                    let a = markColumns(lastSnapshot, in: 16..<346, width: 362, run: run)
                    snapshot(framed(CardLimits(limits: oldRow.limits, design: d, timeGone: tg).frame(width: 330), 330, f), "timegone-everywhere-card-old-\(d.rawValue)-\(tg.rawValue)-std", 362, 300)
                    let b = markColumns(lastSnapshot, in: 16..<346, width: 362, run: run)
                    // (the Bar choice draws a thin bar, no tick; Glow and Numbers have no such choice)
                    if measured(a, b), tg == .mark { expect(a >= 2 && b == 0, "the \(d.rawValue) card draws the mark with fresh numbers (\(a) white columns) and none with old (\(b))") }
                    else if measured(a, b) { expect(a == 0, "the \(d.rawValue) card set to Bar draws a thin bar and no tick (\(a) white columns)") }
                }
            }
        }
    }

    // ---- the launcher's account rows, a FULL card's other rows, and the widget
    func mini(_ r: AccountRow) -> some View {
        VStack(spacing: 6) {
            MiniLimit(tag: "5h", p: r.fiveHour, elapsed: Limit.markElapsed("5h", in: r.limits))
            MiniLimit(tag: "wk", p: r.weekly, elapsed: Limit.markElapsed("wk", in: r.limits))
        }
    }
    snapshot(framed(mini(row), 260), "timegone-everywhere-launcher-std", 292, 90)
    let la = markColumns(lastSnapshot, in: 16 + 22..<16 + 218, width: 292, run: 8)
    snapshot(framed(mini(oldRow), 260), "timegone-everywhere-launcher-old-std", 292, 90)
    let lb = markColumns(lastSnapshot, in: 16 + 22..<16 + 218, width: 292, run: 8)
    if measured(la, lb) { expect(la >= 2 && lb == 0, "the launcher's account bars draw the mark with fresh numbers and none with old (\(la) white columns)") }
    let fullRow = AccountRow(entry: e, show: full)
    for d in [PanelDesign.glow, .segments] {
        snapshot(framed(CardLimits(limits: fullRow.limits, design: d, timeGone: .mark).frame(width: 360), 360), "timegone-everywhere-full-\(d.rawValue)-std", 392, 280)
    }
    let more = AgentFiles.demo + [WidgetProfile(id: "side", name: "Side", accent: "teal", five: 61, fiveResets: now.addingTimeInterval(4000), week: 20,
                                                weekResets: now.addingTimeInterval(300_000), plan: "max", updated: now)]
    // (the widget with old numbers: the same profiles, grey-aged; one profile alone shows its Fable week; Bar keeps its room under old numbers)
    let oldDemo = AgentFiles.demo.map { var p = $0; p.old = true; return p }
    var oldMore = more; for i in oldMore.indices { oldMore[i].old = true }
    for (plate, d, tg) in [(WidgetLook.Plate.std, WidgetLook.Design.glow, WidgetLook.TimeGone.mark), (.std, .segments, .mark), (.silver, .glow, .mark),
                           (.black, .glow, .mark), (.std, .segments, .bar), (.std, .pace, .bar)] {
        for (what, profiles, size) in [("medium", AgentFiles.demo, WidgetSize.medium), ("rows", more, .medium), ("fable", [AgentFiles.demo[0]], .medium),
                                       ("old", oldDemo, .medium), ("old-rows", oldMore, .medium)]
            where tg == .mark || ["medium", "rows", "old", "old-rows", "fable"].contains(what) {
            // labels are never cut: at its natural width (no text asked to shrink or wrap) the widget's content must fit the plate's room
            // (364 pt less 14 pt of padding each side), or a label in a narrow column would be cut ("5-h…") or its number wrapped
            let natural = NSHostingView(rootView: WidgetContent(profiles: profiles, look: WidgetLook(plate: plate, design: d, timeGone: tg, timeGoneChosen: true), size: size)
                .fixedSize(horizontal: true, vertical: false)
                .environment(\.colorScheme, plate == .silver ? .light : .dark)).fittingSize.width
            // (the one-profile medium widget: its three limits side by side are the narrow columns; the other pictures' rows are not that case)
            // (Segments' twelve boxes ask for a width of their own, far more than they need, so its natural width says nothing of the labels)
            if what == "fable", d != .segments { expect(natural <= 364 - 28,"the widget's \(what) picture (\(d.rawValue), \(tg.rawValue), \(plate.rawValue)) keeps every label whole: it needs \(Int(natural)) pt of the \(364 - 28) it has") }
            let w = WidgetContent(profiles: profiles, look: WidgetLook(plate: plate, design: d, timeGone: tg, timeGoneChosen: true), size: size)
                .padding(14).frame(width: 364, height: 170)
                .background(WidgetPlate(plate: plate)).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .environment(\.colorScheme, plate == .silver ? .light : .dark)
                .padding(16).background(Color(white: plate == .silver ? 0.7 : 0.05))
            snapshot(w, "timegone-everywhere-widget-\(what)-\(d.rawValue)\(tg == .bar ? "-bar" : "")-\(plate.rawValue)", 396, 202)
        }
    }
    if !bad.isEmpty { bad.forEach { print("FAIL time-gone mark: \($0)") }; exit(1) }
    print("time-gone mark: drawn on the menu bar menu, the Dock panel, every card look, the launcher and the widget; none for old numbers")
}
if ProcessInfo.processInfo.environment["RENDER_ONLY"] == nil || ProcessInfo.processInfo.environment["RENDER_ONLY"]?.contains("timegone-") == true {
    MainActor.assumeIsolated { markEverywhereRenders() }
}
if ProcessInfo.processInfo.environment["TIMEGONE_ONLY"] != nil { print("done"); exit(0) }

// ==================================================================== settings labels, whole (RENDER_ONLY=labels-; LABELS_ONLY=1: this alone)
// A settings label is never cut (operator, 2026-12-13). Every Settings page and card is drawn at its usual widths and at the
// narrowest each is built for, in Std and Silver; `snapshot` runs cl_ui's cut-label watch on each picture and the run ends red
// (cutLabelFailures, at the top) when one shows a label cut. Sample names only. Pictures labels-<page>-<face>-w<width>.
//   general   Settings ▸ General (every card: Privacy, Backups, Billing, Capacity settings, Widget, Dock...): three columns (1180),
//             two (876, the narrowest window's), one (460 and 340, a column's least)
//   profile   a profile's page (Profile, Claude Code with its Accounts, Claude window, Waiting on you, Alerts, Sessions, Dock icon,
//             Menu bar): the same widths
//   privacy, capacity, billing, menubar   the cards on their own at 460 and 340, for a close look
//   newprofile  New profile at 1180 and 876
@MainActor func labelRenders() {
    RunsMonitor.preview = []
    defer { RunsMonitor.preview = nil }
    var e = AccountEntry(id: "main", name: "Work", label: "WORK", configDir: "~/.claude"); e.seat = u1
    e.desktop = .separate; e.desktopDataDir = "~/Library/Application Support/Claude-main"; e.menuBar = true
    e.standby = [StandbyAccount(email: u2.email!, seat: u2, id: "k2", plan: "Ultra")]
    let model = SettingsModel(); model.accounts = [e]
    func framed(_ v: some View, _ f: Face, _ w: CGFloat) -> some View {
        let face = FaceTheme.of(f)
        return v.environment(\.settingsColumnWidth, w).frame(width: w, alignment: .leading).padding(16)
            .background(face.light ? Color(white: 0.86) : Color(white: 0.1))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .environment(\.face, face).environment(\.colorScheme, face.light ? .light : .dark)
    }
    for f in [Face.std, .silver] {
        for w in [CGFloat(1180), 876, 460, 340] {
            snapshot(framed(DashboardSettings(width: w, model: model), f, w), "labels-general-\(f.rawValue)-w\(Int(w))", w + 32, w < 800 ? 4600 : 1900)
            snapshot(framed(AccountSettings(entry: .constant(e), model: model, width: w), f, w), "labels-profile-\(f.rawValue)-w\(Int(w))", w + 32, w < 800 ? 4600 : 2300)
        }
        for w in [CGFloat(460), 340] {
            let g = DashboardSettings(width: w)
            snapshot(framed(g.emailsCard, f, w), "labels-privacy-\(f.rawValue)-w\(Int(w))", w + 32, 420)
            snapshot(framed(g.usageCard, f, w), "labels-usage-\(f.rawValue)-w\(Int(w))", w + 32, 700)
            snapshot(framed(g.backupsCard, f, w), "labels-backups-\(f.rawValue)-w\(Int(w))", w + 32, 700)
            snapshot(framed(g.faceCard, f, w), "labels-face-\(f.rawValue)-w\(Int(w))", w + 32, 500)
            snapshot(framed(g.appIconCard, f, w), "labels-appicon-\(f.rawValue)-w\(Int(w))", w + 32, 700)
            snapshot(framed(g.aboutCard, f, w), "labels-about-\(f.rawValue)-w\(Int(w))", w + 32, 500)
            let s = AccountSettings(entry: .constant(e), model: model, width: w)
            snapshot(framed(s.accountCard, f, w), "labels-account-\(f.rawValue)-w\(Int(w))", w + 32, 500)
            snapshot(framed(s.codeCard, f, w), "labels-code-\(f.rawValue)-w\(Int(w))", w + 32, 1100)
            snapshot(framed(s.windowCard, f, w), "labels-window-\(f.rawValue)-w\(Int(w))", w + 32, 700)
            snapshot(framed(s.updatesCard, f, w), "labels-alerts-\(f.rawValue)-w\(Int(w))", w + 32, 700)
            snapshot(framed(s.dockIconCard, f, w), "labels-dockicon-\(f.rawValue)-w\(Int(w))", w + 32, 1600)
            snapshot(framed(MenuBarCard(entry: .constant(e)), f, w), "labels-menubar-\(f.rawValue)-w\(Int(w))", w + 32, 1100)
            snapshot(framed(WaitingCard(entry: .constant(e)), f, w), "labels-waiting-\(f.rawValue)-w\(Int(w))", w + 32, 700)
        }
    }
    // About while a newer cl_audit is out (a stand-in answers for GitHub), and with the check off
    let asIs = AppUpdates.shared
    DashboardSettings.versionPreview = ("26.12.10", "12345")
    AppUpdates.shared = AppUpdates(current: "26.12.10", file: nil, isOn: true, gate: LifecycleGate(), ask: { _ in .release(tag: "v26.12.11", page: nil) })
    AppUpdates.shared.start(firstAfter: 0)
    for _ in 0..<100 where AppUpdates.shared.available == nil { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    for state in ["newer", "off"] {
        AppUpdates.shared.isOn = state == "newer"
        for f in [Face.std, .silver] { for w in [CGFloat(460), 340] {
            snapshot(framed(DashboardSettings(width: w).aboutCard, f, w), "labels-about-\(state)-\(f.rawValue)-w\(Int(w))", w + 32, 500)
        } }
    }
    AppUpdates.shared = asIs; DashboardSettings.versionPreview = nil
    // Capacity settings and Billing: the module's cards, fed as the Capacity renders feed them
    let bill = CapacityBilling.shared
    for f in [Face.std, .silver] { for w in [CGFloat(460), 340] {
        snapshot(framed(CapacitySettingsCard(feed: bill.choices, options: CapacityBilling.options, change: bill.setChoices), f, w), "labels-capacity-\(f.rawValue)-w\(Int(w))", w + 32, 700)
        snapshot(framed(BillingCard(source: bill.source), f, w), "labels-billing-\(f.rawValue)-w\(Int(w))", w + 32, 1000)
    } }
    // New profile: the page's own columns, at the window's usual and least width
    var d = NewAccountDraft(); d.color = .teal; d.menuBar = true; d.name = "Work"
    model.draft = d; model.tick += 1
    for f in [Face.std, .silver] { for w in [CGFloat(1180), 876] {
        let face = FaceTheme.of(f)
        snapshot(NewAccountView(draft: .constant(d), model: model).frame(width: w, height: 900)
                    .background(face.light ? Color(white: 0.86) : Color(white: 0.1)).environment(\.face, face).environment(\.colorScheme, face.light ? .light : .dark),
                 "labels-newprofile-\(f.rawValue)-w\(Int(w))", w, 900)
    } }
    model.draft = nil
    // a Codex and an Antigravity profile: their pages, the tiles beside a Claude one's, and ＋ Add profile's pages for them
    model.tools = [ToolProfileEntry(id: "tool-codex", provider: .codex, name: "Codex", label: "CDX", accent: "teal", folder: "/made-up/sam/.codex"),
                   ToolProfileEntry(id: "tool-agy", provider: .antigravity, name: "Antigravity", label: "AGY", accent: "blue", folder: "/made-up/sam",
                                    probeConsent: true),
                   ToolProfileEntry(id: "tool-off", provider: .antigravity, name: "Antigravity side", label: "AGS", accent: "pink", folder: "/made-up/sam/side")]
    for f in [Face.std, .silver] {
        for w in [CGFloat(1180), 876, 460, 340] {
            for t in model.tools {
                snapshot(framed(ToolProfileSettings(tool: t.id, model: model, width: w), f, w), "labels-\(t.id)-\(f.rawValue)-w\(Int(w))", w + 32, w < 800 ? 2200 : 1200)
            }
        }
        snapshot(framed(ProfileTiles(model: model), f, 900), "labels-tooltiles-\(f.rawValue)", 932, 110)
        for w in [CGFloat(1180), 876] {
            let face = FaceTheme.of(f)
            for provider in [ProviderKind.codex, .antigravity] {
                snapshot(NewToolProfileView(model: model, provider: provider).frame(width: w, height: 700)
                            .background(face.light ? Color(white: 0.86) : Color(white: 0.1)).environment(\.face, face).environment(\.colorScheme, face.light ? .light : .dark),
                         "labels-newtool-\(provider.rawValue)-\(f.rawValue)-w\(Int(w))", w, 700)
            }
        }
    }
    model.tools = []
    toolSurfaceRenders()
}
/// The dashboard's Codex and Antigravity cards and the launcher with both kinds, as the app maps them: every state at the narrowest
/// and a wide card, in Std, Black and Silver, with and without High Contrast; a label cut or run past the edge is a failure.
/// Pictures labels-toolcard-*, labels-toolpalette-*.
@MainActor func toolSurfaceRenders() {
    let now = Date(), faceBefore = FacePrefs.shared.face
    func window(_ group: String, _ kind: ToolLimitWindowKind, _ used: Double, _ hours: Double) -> ToolLimitWindow {
        ToolLimitWindow(group: group, kind: kind, usedPercent: used, resetsAt: now.addingTimeInterval(hours * 3600))
    }
    func tool(_ id: String, _ provider: ProviderKind, _ name: String, _ folder: String, allowed: Bool = false, _ limits: [ToolLimitWindow] = [],
              credits: Double? = nil) -> ToolRow {
        let e = ToolProfileEntry(id: id, provider: provider, name: name, label: String(name.prefix(3)).uppercased(), accent: "teal", folder: folder,
                                 probeConsent: allowed)
        return ToolRow(entry: e, status: limits.isEmpty ? nil : ToolStatusRecord(profileID: id, provider: provider, state: "ok",
                                                                                updatedAt: now.addingTimeInterval(-3 * 86400), limits: limits, creditsRemaining: credits))
    }
    let states = [
        tool("tool-codex", .codex, "Codex", home + "/.codex", [window("all", .fiveHour, 100, 2), window("all", .weekly, 86, 90)], credits: 1234.5),
        tool("tool-fresh", .codex, "Codex side", home + "/codex-side"),
        tool("tool-agy", .antigravity, "Antigravity", home, allowed: true, [window("group:gemini", .fiveHour, 5, 2), window("group:gemini", .weekly, 100, 90),
                                                                            window("group:claude-gpt", .fiveHour, 97, 3), window("group:claude-gpt", .weekly, 40, 120)]),
        tool("tool-asks", .antigravity, "Antigravity side", home + "/side"),
        tool("tool-later", .unsupported("future-ai"), "Later", "")]
    let launcher = LauncherModel()
    let claude = [AccountEntry(id: "work", name: "Work", label: "WORK", configDir: "~/.claude-work"), AccountEntry(id: "lab", name: "Lab", label: "LAB", configDir: "~/.claude-lab")]
    launcher.rows = claude.map { cardRow($0, now: now) }
    launcher.tools = states
    launcher.providers = 3
    launcher.order = ["work", states[0].id, "lab"] + states.dropFirst().map(\.id)
    let acts = LauncherActions(open: { _ in }, terminal: { _ in }, logIn: { _ in }, mainScreen: {}, settings: {})
    func shot(_ v: some View, _ name: String, _ w: CGFloat, _ h: CGFloat) {
        let box = CutBox()
        watchedPictures.append((name, box))
        snapshot(v.collectingCutLabels(edges: true) { box.found = $0 }, name, w, h)
    }
    for f in [Face.std, .black, .silver] {
        for contrast in [false, true] {
            let face = FaceTheme.of(f), tag = f.rawValue + (contrast ? "-hc" : ""), bg = face.light ? Color(white: 0.86) : Color(white: 0.1)
            for w in [CGFloat(320), 460] {
                shot(VStack(alignment: .leading, spacing: 12) {
                    ForEach(states) { ToolProfileCard(row: $0, actions: acts, providers: 3).fixedSize(horizontal: false, vertical: true) }
                }.frame(width: w).padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(bg)
                    .face(f, highContrast: contrast).environment(\.colorScheme, face.light ? .light : .dark),
                     "labels-toolcard-\(tag)-w\(Int(w))", w + 32, 1900)
            }
            FacePrefs.shared.face = f
            shot(PaletteView(model: launcher, week: WeekSummary(), actions: acts).padding(20).background(bg)
                    .face(f, highContrast: contrast).environment(\.colorScheme, face.light ? .light : .dark),
                 "labels-toolpalette-\(tag)", 480, 900)
        }
    }
    FacePrefs.shared.face = faceBefore
    // the Dashboard's own grid with both kinds side by side, three and two cards a row: their heads and first bars stand level
    let seats = [u1, u2]
    var signed = claude
    for (i, seat) in seats.enumerated() {
        signed[i].seat = seat
        var record = StatusRecord(state: "ok"); record.loginEmail = seat.email; record.numbersOwner = seat.email; record.expectedEmail = seat.email
        record.fiveHour = Double(24 + 40 * i); record.fiveHourResets = now.addingTimeInterval(2 * 3600)
        record.weekly = Double(71 - 30 * i); record.weeklyResets = now.addingTimeInterval(90 * 3600)
        record.plan = "Max"; record.updatedAt = now.addingTimeInterval(-60); record.source = "Anthropic"
        record.resolved = AccountResolver.resolve(signed[i], among: [signed[i]], app: .unknown, code: seat, loginEmail: seat.email, names: [:], now: now)
        _ = Store.writeStatus(signed[i].id, record)
    }
    defer { signed.forEach { Store.removeStatus($0.id) } }
    let grid = LauncherModel()
    grid.rows = signed.map { cardRow($0, now: now) }
    let codex = tool("tool-codex", .codex, "Codex", home + "/.codex", [window("all", .fiveHour, 38, 2), window("all", .weekly, 86, 90)], credits: 12.5)
    grid.tools = [codex, states[2], states[3]]
    grid.providers = 3
    grid.order = ["work", codex.id, "lab", states[2].id, states[3].id]
    for f in [Face.std, .silver] {
        let face = FaceTheme.of(f)
        for w in [CGFloat(1148), 724] {
            shot(ProfileCards(model: grid, actions: acts).frame(width: w, alignment: .topLeading).padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(face.light ? Color(white: 0.86) : Color(white: 0.1))
                    .face(f).environment(\.colorScheme, face.light ? .light : .dark),
                 "labels-tooldash-\(f.rawValue)-w\(Int(w))", w + 32, w > 900 ? 1100 : 1400)
        }
    }
}
MainActor.assumeIsolated { labelRenders() }
if ProcessInfo.processInfo.environment["LABELS_ONLY"] != nil { print("done"); exit(0) }

// ==================================================================== capacity settings (RENDER_ONLY=capacity-; CAPACITY_ONLY=1: this alone)
// docs/design/capacity-widget-sketch.html, "Settings · display only" and "Billing": the Capacity card, the Billing card (the sketch's
// five accounts, a team seat, an ended plan) and the account page's billing line, on Std and Silver, in a 420 pt and a 340 pt column.
// Sample accounts only (Work, Main, Lab, Side, Test, Org, Old). Files capacity-<what>-<face>-w<width>.png.
/// The wide capacity card's two columns end together (the picture `snapshot` made last, measured: nothing in the card is asked). The card's
/// bottom edge is found down the gap between the columns, where nothing is drawn; from there up, the last row with ink in each column is
/// where it ends. `leftEdge` and `rightEdge`: the columns' outer edges in points of the picture, the right column `rightWidth` wide.
/// Failures go to `typingBad` (printed at the end of the capacity- pictures, which then fail).
@MainActor func checkWideColumns(_ name: String, pictureWidth: CGFloat, leftEdge: CGFloat, rightEdge: CGFloat, rightWidth: CGFloat = 340, gap: CGFloat = 18,
                                 tolerance: CGFloat = 6) {
    guard let rep = lastSnapshot else { return }
    let s = CGFloat(rep.pixelsWide) / pictureWidth
    let gapX = Int((rightEdge - rightWidth - gap / 2) * s)
    func at(_ x: Int, _ y: Int) -> NSColor? { rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) }
    func differs(_ a: NSColor, _ b: NSColor) -> Bool {
        abs(a.redComponent - b.redComponent) + abs(a.greenComponent - b.greenComponent) + abs(a.blueComponent - b.blueComponent) > 0.15
    }
    let top = Int(70 * s)
    // (the picture's own ground is flat: up from the foot, down the gap, to where the card's edge begins)
    guard let ground = at(gapX, rep.pixelsHigh - 1) else { typingBad.append("\(name): no picture to measure"); return }
    var bottom = rep.pixelsHigh - 1
    while bottom > top, let c = at(gapX, bottom), !differs(c, ground) { bottom -= 1 }
    let limit = bottom
    // (each row is compared with the gap's pixel in that row, so the card's ruled or shaded ground, and its edge, are not ink)
    func end(_ x0: CGFloat, _ x1: CGFloat) -> CGFloat? {
        var y = limit
        while y > top {
            guard let bg = at(gapX, y) else { return nil }
            for x in Int(x0 * s)..<Int(x1 * s) { if let c = at(x, y), differs(c, bg) { return CGFloat(y + 1) / s } }
            y -= 1
        }
        return nil
    }
    guard let l = end(leftEdge, rightEdge - rightWidth - gap), let r = end(rightEdge - rightWidth, rightEdge) else {
        typingBad.append("\(name): a column has nothing drawn"); return
    }
    print("  \(name): the columns end at \(Int(l)) and \(Int(r)) (the card's edge at \(Int(CGFloat(bottom) / s)))")
    if abs(l - r) > tolerance { typingBad.append("\(name): the columns end \(Int(abs(l - r))) pt apart (left \(Int(l)), right \(Int(r)); \(Int(tolerance)) allowed)") }
}

/// The accounts' list in the picture `snapshot` made last, measured: every row's bar (the one long, 6 pt high shape of a row) starts at the
/// same x, no name reaches its bar (the 4 pt before each bar start are empty: a name is cut at its column), there are `rows` bars, and
/// with `rowLimit` the first row's stripe (the odd rows' lighter ground) is no taller than that. The list's right edge is `rightEdge`,
/// `width` wide. Each row of pixels is compared with the list's pixel at its right edge in that row, so a row's own ground is not ink.
/// Failures go to `typingBad`.
@MainActor func checkListBars(_ name: String, pictureWidth: CGFloat, rightEdge: CGFloat, rows: Int, rowLimit: CGFloat? = nil, width: CGFloat = 340) {
    guard let rep = lastSnapshot else { return }
    let s = CGFloat(rep.pixelsWide) / pictureWidth
    let x0 = Int((rightEdge - width + 6) * s), x1 = Int((rightEdge - 6) * s), refX = Int((rightEdge - 3) * s)
    func at(_ x: Int, _ y: Int) -> NSColor? { rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) }
    func differs(_ a: NSColor, _ b: NSColor, _ t: CGFloat) -> Bool {
        abs(a.redComponent - b.redComponent) + abs(a.greenComponent - b.greenComponent) + abs(a.blueComponent - b.blueComponent) > t
    }
    // each pixel row's longest run of ink, as (start, length) in pixels; a bar is a run of 60 pt or more
    var bands: [(top: Int, bottom: Int, start: Int)] = []
    var open: (top: Int, starts: [Int])? = nil
    for y in 0..<rep.pixelsHigh {
        var best = (start: 0, length: 0), cur = (start: 0, length: 0)
        if let ref = at(refX, y) {
            for x in x0..<x1 {
                if let c = at(x, y), differs(c, ref, 0.015) { if cur.length == 0 { cur.start = x }; cur.length += 1; if cur.length > best.length { best = cur } } else { cur.length = 0 }
            }
        }
        if CGFloat(best.length) >= 60 * s { open = open.map { ($0.top, $0.starts + [best.start]) } ?? (y, [best.start]) }
        else if let o = open { bands.append((o.top, y - 1, o.starts[o.starts.count / 2])); open = nil }
    }
    // (a bar is 6 pt high: the odd rows' stripe edges and the list's own edge are long and thin, and are left out)
    bands = bands.filter { (5 * s)...(8 * s) ~= CGFloat($0.bottom - $0.top + 1) }
    guard bands.count == rows else { typingBad.append("\(name): \(bands.count) bars found, \(rows) expected"); return }
    let starts = bands.map { CGFloat($0.start) / s }
    print("  \(name): bars start at \(starts.map { String(format: "%.1f", $0) }.joined(separator: ", "))")
    if let lo = starts.min(), let hi = starts.max(), hi - lo > 2 { typingBad.append("\(name): the bars don't start at one x (\(lo) to \(hi))") }
    for b in bands {
        for y in b.top...b.bottom where y % 2 == 0 {
            for x in max(b.start - Int(4 * s), x0)..<b.start {
                if let c = at(x, y), let ref = at(refX, y), differs(c, ref, 0.2) { typingBad.append("\(name): a name reaches its bar (ink \(Int(CGFloat(b.start - x) / s)) pt before it, at y \(Int(CGFloat(y) / s)))"); return }
            }
        }
    }
    if let limit = rowLimit, let first = bands.first {
        let mid = (first.top + first.bottom) / 2
        guard let ground = at(refX, mid - Int(25 * s)) else { return }
        var top = mid, bottom = mid
        while top > 0, let c = at(refX, top - 1), differs(c, ground, 0.04) { top -= 1 }
        while bottom < rep.pixelsHigh - 1, let c = at(refX, bottom + 1), differs(c, ground, 0.04) { bottom += 1 }
        let h = CGFloat(bottom - top + 1) / s
        print("  \(name): the first row is \(Int(h)) pt tall")
        if h > limit { typingBad.append("\(name): the first row is \(Int(h)) pt tall, more than the \(Int(limit)) it may grow to") }
    }
}

@MainActor func capacityRenders() {
    var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
    let now = utc.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 3))!
    func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date { utc.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }
    func acct(_ n: Int) -> String { String(format: "00000000-0000-4000-8000-%012d", n) }
    func plan(_ name: String, _ tier: String, type: String = "claude_max", billing: String = "stripe_subscription", start: Date?) -> Capacity.PlanFacts {
        Capacity.PlanFacts(name: name, organizationType: type, organizationTier: tier, billingType: billing, startedAt: start)
    }
    func input(_ id: String, _ name: String, _ n: Int, _ p: Capacity.PlanFacts?, credits: Double? = nil, weekly: Double = 20, days: Double = 3) -> Capacity.ProfileInput {
        var s = StatusRecord(state: "ok"); s.weekly = weekly; s.weeklyResets = now.addingTimeInterval(86400 * days); s.updatedAt = now.addingTimeInterval(-120)
        if let credits { s.credits = Credits(enabled: true, used: credits, cap: nil, currency: "USD", out: false) }
        return Capacity.ProfileInput(id: id, name: name, seat: Seat(account: acct(n), organization: nil), plan: p, status: s)
    }
    let inputs = [input("p-work", "Work", 1, plan("Ultra", "default_claude_max_20x", start: day(2026, 11, 22))),
                  input("p-main", "Main", 2, plan("Ultra", "default_claude_max_20x", start: day(2026, 6, 3, 10))),
                  input("p-lab", "Lab", 3, plan("Max", "default_claude_max_5x", start: day(2026, 8, 21, 9)), credits: 12),
                  input("p-side", "Side", 4, plan("Max", "default_claude_max_5x", start: day(2026, 7, 18, 9))),
                  input("p-test", "Test", 5, plan("Pro", "default_claude_ai", start: day(2026, 9, 15, 8))),
                  input("p-org", "Org", 6, plan("Team", "default_claude_max_5x", type: "claude_team", start: day(2026, 5, 2))),
                  input("p-old", "Old", 7, nil),
                  // plans not billed here (billingType none, plan shown): Spare with its end empty, Gift with an end typed
                  input("p-spare", "Spare", 8, plan("Ultra", "default_claude_max_20x", billing: "none", start: day(2026, 11, 10, 9))),
                  input("p-gift", "Gift", 9, plan("Ultra", "default_claude_max_20x", billing: "none", start: day(2026, 11, 10, 9)))]
    // a suite of this render's own (per process): never the app's domain
    let suite = "cl-audit-capacity-test-\(getpid())"
    CapacityPrefsStore.domain = suite
    let store = CapacityPrefsStore.defaults   // the render process isn't the app: the domain just set
    store.removePersistentDomain(forName: suite)
    var prefs = CapacityPrefs()
    func k(_ n: Int) -> String { Capacity.key(Seat(account: acct(n), organization: nil), profile: "x") }
    prefs.update(k(1)) { $0.price = 200 }
    prefs.update(k(2)) { $0.price = 200; $0.renewal = day(2027, 1, 3, 10) }
    prefs.update(k(4)) { $0.cancelled = true; $0.renewal = day(2026, 12, 18, 9) }
    prefs.update(k(7)) { $0.cancelled = true; $0.renewal = day(2026, 12, 2) }
    prefs.update(k(9)) { $0.renewal = day(2026, 12, 31) }   // Gift: its end typed (Spare's stays empty)
    prefs.update(k(3)) { $0.excluded = true }               // Lab: the capacity switch off (the team seat, Org, stays lit)
    CapacityPrefsStore.save(prefs, to: store)
    let bill = CapacityBilling(defaults: store, calendar: utc, clock: { now }, gather: { inputs })
    bill.refresh(force: true)
    defer { store.removePersistentDomain(forName: suite) }
    // the same accounts with some prices typed and the rest at their list price (a store of its own)
    let priceSuite = suite + "-prices"
    let priceStore = UserDefaults(suiteName: priceSuite)!
    priceStore.removePersistentDomain(forName: priceSuite)
    var pricePrefs = CapacityPrefs()
    pricePrefs.update(k(1)) { $0.price = 250 }
    pricePrefs.update(k(3)) { $0.price = 90 }
    pricePrefs.update(k(4)) { $0.cancelled = true; $0.renewal = day(2026, 12, 18, 9) }
    CapacityPrefsStore.save(pricePrefs, to: priceStore)
    let mixedPrices = CapacityBilling(defaults: priceStore, calendar: utc, clock: { now }, gather: { inputs })
    mixedPrices.refresh(force: true)
    defer { priceStore.removePersistentDomain(forName: priceSuite) }
    // the Dashboard's capacity card with seven accounts (docs/design/capacity-widget-sketch.html, "The Dashboard"): Work and Main (Ultra),
    // Lab (Max, its capacity switch off in Billing), Side (Max, cancelled, ends 18 Dec), Test (Pro, full), Org (a team seat, paid by its
    // organisation) and Old (an ended plan, no plan any more); at 1000 (the wide card), 760 (the card's popover) and the narrow 460 and 340
    // (the rows under the timeline), Std and Silver; the wide ones are measured: the columns end where each other does
    do {
        func wideSet(main: String = "Main") -> [Capacity.ProfileInput] { [input("p-work", "Work", 1, plan("Ultra", "default_claude_max_20x", start: day(2026, 11, 22)), weekly: 60, days: 1.5),
                          input("p-main", main, 2, plan("Ultra", "default_claude_max_20x", start: day(2026, 6, 3, 10)), weekly: 35, days: 2),
                          input("p-lab", "Lab", 3, plan("Max", "default_claude_max_5x", start: day(2026, 8, 21, 9)), credits: 12, days: 4),
                          input("p-side", "Side", 4, plan("Max", "default_claude_max_5x", start: day(2026, 7, 18, 9)), weekly: 45, days: 5),
                          input("p-test", "Test", 5, plan("Pro", "default_claude_ai", start: day(2026, 9, 15, 8)), weekly: 0, days: 6),
                          input("p-org", "Org", 6, plan("Team", "default_claude_max_5x", type: "claude_team", start: day(2026, 5, 2)), weekly: 12, days: 2.5),
                          input("p-old", "Old", 7, nil)] }
        let wideInputs = wideSet()
        func cardOf(_ ins: [Capacity.ProfileInput]) -> CapacityBilling {
            let b = CapacityBilling(defaults: store, calendar: utc, clock: { now }, gather: { ins })
            b.refresh(force: true)
            return b
        }
        let wide = cardOf(wideInputs)
        // one account, two, twelve (five more of the sample names with a number), and a name too long for its column
        let one = cardOf([wideInputs[0]]), two = cardOf([wideInputs[0], wideInputs[3]])
        let twelve = cardOf(wideInputs + [input("p-w2", "Work 2", 10, plan("Ultra", "default_claude_max_20x", start: day(2026, 10, 2)), weekly: 20, days: 2),
                                          input("p-m2", "Main 2", 11, plan("Max", "default_claude_max_5x", start: day(2026, 10, 9)), weekly: 50, days: 3),
                                          input("p-s2", "Side 2", 12, plan("Pro", "default_claude_ai", start: day(2026, 10, 16)), weekly: 80, days: 4),
                                          input("p-l2", "Lab 2", 13, plan("Max", "default_claude_max_5x", start: day(2026, 10, 23)), weekly: 5, days: 5),
                                          input("p-t2", "Test 2", 14, plan("Pro", "default_claude_ai", start: day(2026, 10, 30)), weekly: 30, days: 6)])
        let longName = cardOf(wideSet(main: "Work Main Side Lab Test Org Old"))
        // payments under the axis: the next one beyond the 7 days (Work 22 Dec, Main 3 Jan, Lab 21 Dec: the pointer says Lab's), and four inside it
        // (Work and Main on the 12th, Lab on the 13th, Test on the 17th: the two of the 12th are said together)
        let beyond = cardOf([wideInputs[0], wideInputs[1], wideInputs[2]])
        let soon = cardOf([input("p-work", "Work", 21, plan("Ultra", "default_claude_max_20x", start: day(2026, 11, 12)), weekly: 60, days: 1.5),
                           input("p-main", "Main", 22, plan("Ultra", "default_claude_max_20x", start: day(2026, 10, 12)), weekly: 35, days: 2),
                           input("p-lab", "Lab", 23, plan("Max", "default_claude_max_5x", start: day(2026, 9, 13, 9)), weekly: 20, days: 4),
                           input("p-test", "Test", 24, plan("Pro", "default_claude_ai", start: day(2026, 8, 17, 8)), weekly: 10, days: 6)])
        AddressPrivacy.shared.apply(blur: false)
        for f in [Face.std, .silver] {
            let face = FaceTheme.of(f)
            func framed(_ v: some View, _ w: CGFloat) -> some View {
                v.frame(width: w, alignment: .leading).padding(16).background(face.light ? Color(white: 0.86) : Color(white: 0.1))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .environment(\.face, face).environment(\.colorScheme, face.light ? .light : .dark)
            }
            snapshot(framed(CapacityCard(feed: wide.card, privacy: AddressPrivacy.shared, billing: wide.source), 1000), "capacity-wide-\(f.rawValue)-w1000", 1032, 520)
            checkWideColumns("capacity-wide-\(f.rawValue)-w1000", pictureWidth: 1032, leftEdge: 16 + 14, rightEdge: 16 + 1000 - 14)
            checkListBars("capacity-wide-\(f.rawValue)-w1000", pictureWidth: 1032, rightEdge: 16 + 1000 - 14, rows: 7)
            // (the popover's card: its own 14 pt round it, as the Dashboard's popover draws it)
            snapshot(framed(CapacityCard(feed: wide.card, privacy: AddressPrivacy.shared, billing: wide.source).inPopup().padding(14).background(ChassisBackground()), 760),
                     "capacity-wide-popup-\(f.rawValue)-w760", 792, 520)
            checkWideColumns("capacity-wide-popup-\(f.rawValue)-w760", pictureWidth: 792, leftEdge: 16 + 14 + 14, rightEdge: 16 + 760 - 14 - 14)
            checkListBars("capacity-wide-popup-\(f.rawValue)-w760", pictureWidth: 792, rightEdge: 16 + 760 - 14 - 14, rows: 7)
            // Work's fields open under its row, in the popover: the right column is taller by the fields, and the timeline follows only to its limit
            snapshot(framed(CapacityCard(feed: wide.card, privacy: AddressPrivacy.shared, billing: wide.source).inPopup(opening: k(1)).padding(14).background(ChassisBackground()), 760),
                     "capacity-wide-popup-open-\(f.rawValue)-w760", 792, 640)
            // one and two accounts: the rows grow by 24 pt at the most, the list's own ground takes the rest, and the columns still end together
            // (the list's box is the right column's end); twelve: the list is the taller column, and the timeline grows only to its limit, so its
            // column ends earlier by design: the columns' ends are not compared there
            let cases: [(String, CapacityBilling, Int, CGFloat?)] = [("one", one, 1, 72), ("two", two, 2, 72), ("twelve", twelve, 12, nil), ("longname", longName, 7, nil)]
            for (what, b, n, limit) in cases {
                snapshot(framed(CapacityCard(feed: b.card, privacy: AddressPrivacy.shared, billing: b.source), 1000), "capacity-wide-\(what)-\(f.rawValue)-w1000", 1032, what == "twelve" ? 900 : 560)
                if n < 3 { checkWideColumns("capacity-wide-\(what)-\(f.rawValue)-w1000", pictureWidth: 1032, leftEdge: 16 + 14, rightEdge: 16 + 1000 - 14) }
                checkListBars("capacity-wide-\(what)-\(f.rawValue)-w1000", pictureWidth: 1032, rightEdge: 16 + 1000 - 14, rows: n, rowLimit: limit)
            }
            for w in [CGFloat(460), 340] {
                snapshot(framed(CapacityCard(feed: wide.card, privacy: AddressPrivacy.shared, billing: wide.source), w), "capacity-wide-\(f.rawValue)-w\(Int(w))", w + 32, 1000)
            }
            // the payments row: the next payment beyond the window as a pointer, and several inside it (two of one day said together)
            for (what, b) in [("beyond", beyond), ("soon", soon)] {
                snapshot(framed(CapacityCard(feed: b.card, privacy: AddressPrivacy.shared, billing: b.source), 1000), "capacity-renewals-\(what)-\(f.rawValue)-w1000", 1032, 520)
                snapshot(framed(CapacityCard(feed: b.card, privacy: AddressPrivacy.shared, billing: b.source), 340), "capacity-renewals-\(what)-\(f.rawValue)-w340", 372, 760)
            }
        }
    }
    for f in [Face.std, .silver] {
        let face = FaceTheme.of(f)
        func framed(_ v: some View, _ w: CGFloat) -> some View {
            v.frame(width: w, alignment: .leading).padding(16).background(face.light ? Color(white: 0.86) : Color(white: 0.1))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .environment(\.face, face).environment(\.colorScheme, face.light ? .light : .dark)
        }
        // 460: the Billing card alone (Settings' other column width), with the rows' columns lined up
        snapshot(framed(BillingCard(source: bill.source), 460), "capacity-billing-\(f.rawValue)-w460", 460 + 32, 1000)
        // typed and list prices mixed: Work 250 and Lab 90 typed, Main (Ultra), Side (Max) and Test (Pro) at their list prices, in grey
        snapshot(framed(BillingCard(source: mixedPrices.source), 460), "capacity-prices-\(f.rawValue)-w460", 460 + 32, 700)
        snapshot(framed(BillingCard(source: mixedPrices.source), 340), "capacity-prices-\(f.rawValue)-w340", 340 + 32, 800)
        for w in [CGFloat(420), 340] {
            snapshot(framed(CapacitySettingsCard(feed: bill.choices, options: CapacityBilling.options, change: bill.setChoices), w), "capacity-card-\(f.rawValue)-w\(Int(w))", w + 32, 380)
            snapshot(framed(BillingCard(source: bill.source), w), "capacity-billing-\(f.rawValue)-w\(Int(w))", w + 32, 1000)
            snapshot(framed(AccountBilling(profile: "p-work", source: bill.source), w), "capacity-account-\(f.rawValue)-w\(Int(w))", w + 32, 120)
            snapshot(framed(AccountBilling(profile: "p-side", source: bill.source), w), "capacity-account-ends-\(f.rawValue)-w\(Int(w))", w + 32, 120)
            snapshot(framed(AccountBilling(profile: "p-org", source: bill.source), w), "capacity-account-seat-\(f.rawValue)-w\(Int(w))", w + 32, 120)
            snapshot(framed(AccountBilling(profile: "p-lab", source: bill.source), w), "capacity-account-off-\(f.rawValue)-w\(Int(w))", w + 32, 120)
        }
        // a price being typed (Work's, the second field), a day on an estimated row (Work's, the first: "est." is there) and a day on a
        // row whose date is the person's (Main's, the third): the hint "Return saves · Esc undoes" sits under its field and runs to the
        // right without moving anything (snapshotTyping measures that); where it can't fit beside the date, the price goes under it
        // (leaving a field saves what is in it, as in the app: the edits are put back after each picture)
        for w in [CGFloat(460), 340] {
            // (the card's inner right edge: its padding is 14 on each side)
            let edge = 16 + w - 14
            snapshotTyping(framed(BillingCard(source: bill.source), w), "capacity-typing-price-\(f.rawValue)-w\(Int(w))", w + 32, 1000, field: 1, text: "250", limit: edge)
            bill.source.edit(k(1), .price(200))
            snapshotTyping(framed(BillingCard(source: bill.source), w), "capacity-typing-date-est-\(f.rawValue)-w\(Int(w))", w + 32, 1000, field: 0, text: "30 Dec", limit: edge, est: true)
            bill.source.edit(k(1), .date(nil))
            snapshotTyping(framed(BillingCard(source: bill.source), w), "capacity-typing-date-\(f.rawValue)-w\(Int(w))", w + 32, 1000, field: 2, text: "30 Dec", limit: edge)
            bill.source.edit(k(2), .date(day(2027, 1, 3, 10)))
        }
        // the same fields in the Dashboard's popover (a click on an account's payment in the Capacity card): 300 pt, 272 inside
        let workRow = CapacityRow(id: "p-work", name: "Work", nameHides: false, plan: "Ultra", level: 0.8, adds: "80%", line: [], money: [], dim: false, key: k(1), editable: true)
        for (what, field, text) in [("price", 1, "250"), ("date-est", 0, "30 Dec")] {
            snapshotTyping(CapacityBillingPanel(row: workRow, billing: bill.source, face: face).padding(16).background(face.light ? Color(white: 0.86) : Color(white: 0.1))
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading),
                           "capacity-popover-typing-\(what)-\(f.rawValue)", 332, 400, field: field, text: text, limit: 16 + 300 - 14, est: what == "date-est")
            bill.source.edit(k(1), .price(200)); bill.source.edit(k(1), .date(nil))
        }
    }
}

/// A borderless window that can take the keyboard focus (a text field needs it to be edited).
final class TypingWindow: NSWindow { override var canBecomeKey: Bool { true } }

/// What typing's measurements found wrong (the pictures' checks): printed at the end of the capacity- pictures, which then fail.
nonisolated(unsafe) var typingBad: [String] = []
/// A default render run (no RENDER_ONLY, no CAPACITY_ONLY) measures typing too, but only the cheap part of it.
nonisolated(unsafe) var typingLean = false

/// A picture of `v` with text typed into its `field`-th text field (in tree order), unsaved: the field's own hint shows. The
/// field is made the window's first responder and the text goes in through its editor, as a key press would.
/// It also measures, on the same two states (before and after the typing):
///  - no text field moves sideways, and none above or beside the typed one moves at all (the hint takes room below, never beside);
///  - the hint (the ink under the field) is whole (as wide as its words), starts at the field, is no wider than what the layout keeps for
///    it (BillingColumns.hint) and ends inside `limit` (the card's inner right edge, in points of the picture);
///  - what is under the hint starts below it.
@MainActor func snapshotTyping(_ v: some View, _ name: String, _ w: CGFloat, _ h: CGFloat, field: Int, text: String, limit: CGFloat = .infinity, est: Bool = false) {
    if let only = ProcessInfo.processInfo.environment["RENDER_ONLY"], !only.split(separator: ",").contains(where: { name.hasPrefix($0) }) { return }
    // a default run (no RENDER_ONLY) measures a few of them, each takes about 4 s: Std at 460 and the popovers (Silver's is the light chassis)
    if typingLean, !(name.hasSuffix("-std-w460") || name.contains("-popover-")) { return }
    _ = NSApplication.shared
    let host = NSHostingView(rootView: watched(v, name))
    host.frame = NSRect(x: 0, y: 0, width: w, height: h)
    let win = TypingWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
    win.contentView = host
    win.makeKeyAndOrderFront(nil)
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(1.5))
    func fields(_ v: NSView) -> [NSTextField] { (v as? NSTextField).map { [$0] } ?? v.subviews.flatMap(fields) }
    let all = fields(host).filter { $0.isEditable }
    // (a field or an editor that isn't there is a failure: nothing was measured)
    guard field < all.count else { print("\(name): no field \(field) of \(all.count)"); typingBad.append("\(name): no field \(field) of \(all.count)"); return }
    func frames() -> [NSRect] { all.map { host.convert($0.bounds, from: $0) } }     // (the hosting view is flipped: y grows downwards, as the bitmap's rows)
    let before = frames()
    win.makeFirstResponder(all[field])
    RunLoop.main.run(until: Date().addingTimeInterval(0.5))
    if let ed = all[field].currentEditor() as? NSTextView { ed.insertText(text, replacementRange: ed.selectedRange) }
    else { print("\(name): no editor"); typingBad.append("\(name): no editor in field \(field)"); return }
    RunLoop.main.run(until: Date().addingTimeInterval(1.5))
    host.layoutSubtreeIfNeeded()
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { typingBad.append("\(name): no picture"); return }
    host.cacheDisplay(in: host.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out + "/\(name).png"))
    print(name)
    // ---- the measurements
    let after = frames()
    var bad: [String] = []
    for i in all.indices {
        if abs(after[i].minX - before[i].minX) > 0.5 { bad.append("field \(i) moved sideways (\(before[i].minX) to \(after[i].minX))") }
        if before[i].minY <= before[field].minY + 1, abs(after[i].minY - before[i].minY) > 0.5 { bad.append("field \(i), above or beside the typed one, moved down (\(before[i].minY) to \(after[i].minY))") }
        if abs(after[i].width - before[i].width) > 0.5 { bad.append("field \(i) changed its width") }
    }
    // the hint: the ink in a band under the typed field (the field's underline is above it, the next line well below)
    let s = CGFloat(rep.pixelsWide) / host.bounds.width
    let f = after[field]
    let top = Int((f.maxY + 11) * s), bottom = Int((f.maxY + 20) * s)
    let leftEdge = max(Int((f.minX - 8) * s), 0)
    if let ref = rep.colorAt(x: leftEdge, y: (top + bottom) / 2)?.usingColorSpace(.sRGB) {
        var minX = Int.max, maxX = -1
        for py in top...bottom where py < rep.pixelsHigh {
            // (to the card's own edge, 14 pt past `limit`: past it is the card's border and the window, which are not the hint)
            for px in leftEdge..<(limit.isFinite ? min(Int((limit + 11) * s), rep.pixelsWide) : rep.pixelsWide) {
                guard let c = rep.colorAt(x: px, y: py)?.usingColorSpace(.sRGB) else { continue }
                if abs(c.redComponent - ref.redComponent) + abs(c.greenComponent - ref.greenComponent) + abs(c.blueComponent - ref.blueComponent) > 0.25 {
                    minX = min(minX, px); maxX = max(maxX, px)
                }
            }
        }
        if maxX < 0 { bad.append("no hint under the field") }
        else {
            let from = CGFloat(minX) / s, to = CGFloat(maxX + 1) / s
            print("  \(name): the hint runs \(Int(from)) to \(Int(to)) (field at \(Int(f.minX)), \(Int(to - f.minX)) pt from it; the card's edge \(limit))")
            if to - from < 120 { bad.append("the hint is \(Int(to - from)) pt wide: cut short") }
            if from < f.minX - 12 { bad.append("the hint starts at \(from), left of its field (\(f.minX))") }
            if to - f.minX > BillingColumns.hint { bad.append("the hint runs \(to - f.minX) pt from its field: more than the \(BillingColumns.hint) the layout keeps for it") }
            if to > limit { bad.append("the hint ends at \(to), past the card's edge (\(limit))") }
            // what is below the typed field's line starts under the hint (which ends 24 pt under the field)
            for i in all.indices where after[i].minY > f.maxY && after[i].minY < f.maxY + 24 { bad.append("field \(i) starts at \(after[i].minY), where the hint is") }
        }
        // "est." stays in its own column, just right of the date field (the field's frame holds its width whatever its hint: with the frame
        // gone the hint's width pushes "est." towards the price): ink in the 20 pt column, from 4 pt past the field's edge, at the field's height
        if est {
            let estWidth: CGFloat = BillingColumns.est
            let x0 = Int((f.maxX + 4) * s), x1 = Int((f.maxX + 6 + estWidth) * s)
            let y0 = Int((f.midY - 4) * s), y1 = Int((f.midY + 4) * s)
            var found = false
            for py in y0...y1 where py < rep.pixelsHigh {
                for px in x0...x1 where px < rep.pixelsWide {
                    guard let c = rep.colorAt(x: px, y: py)?.usingColorSpace(.sRGB) else { continue }
                    let d = abs(c.redComponent - ref.redComponent) + abs(c.greenComponent - ref.greenComponent) + abs(c.blueComponent - ref.blueComponent)
                    if d > 0.25 { found = true }
                }
            }
            if !found { bad.append("no \"est.\" in its column, \(Int(f.maxX + 4)) to \(Int(x1) / Int(s)) (it was pushed towards the price)") }
        }
    } else { bad.append("no picture to measure") }
    for b in bad { typingBad.append("\(name): \(b)") }
    win.contentView = nil                       // the page goes: the field saves what is in it (as the app does), before the caller puts it back
    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
}
// (a default run, with no RENDER_ONLY, takes this too: the typing measurements are checks, and a green run must have made them; lean there)
if ProcessInfo.processInfo.environment["RENDER_ONLY"] == nil || ProcessInfo.processInfo.environment["RENDER_ONLY"]?.contains("capacity-") == true || ProcessInfo.processInfo.environment["CAPACITY_ONLY"] != nil {
    typingLean = ProcessInfo.processInfo.environment["RENDER_ONLY"] == nil && ProcessInfo.processInfo.environment["CAPACITY_ONLY"] == nil
    MainActor.assumeIsolated { capacityRenders() }
    for b in typingBad { print("capacity-typing: FAIL \(b)") }
    if !typingBad.isEmpty { exit(1) }
}
if ProcessInfo.processInfo.environment["CAPACITY_ONLY"] != nil { print("done"); exit(0) }

// ==================================================================== capacity card (RENDER_ONLY=capcard-; CAPCARD_ONLY=1: this alone)
// docs/design/capacity-widget-sketch.html, "The unit", "The Dashboard · capacity card on top" and "Where it shows on the Dashboard":
// the card on Std, Black and Silver (wide and stacked), each state that changes its layout (no plan, one account, all full, no reading,
// old readings, signed out, a plan that ended, a plan of no known size, pace not known yet, a hidden address), the top panel at
// every width it shrinks through, and the Dashboard with each place (top, first card, above usage history, top panel, off) at 1180 and
// the least window width (940). Sample accounts only (Work, Main, Lab, Side, Test; ann@example.com).
// Files capcard-<what>-<face>-w<width>.png.
@MainActor func capcardRenders() {
    var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
    func acct(_ n: Int) -> String { String(format: "00000000-0000-4000-8000-%012d", n) }
    let ultra = "default_claude_max_20x", max5 = "default_claude_max_5x"
    func plan(_ name: String, _ tier: String, type: String = "claude_max", start: Date? = nil) -> Capacity.PlanFacts {
        Capacity.PlanFacts(name: name, organizationType: type, organizationTier: tier, billingType: "stripe_subscription", startedAt: start)
    }
    func stat(_ weekly: Double?, resets: Date?, read: Date, credits: Double? = nil, state: String = "ok") -> StatusRecord {
        var s = StatusRecord(state: state); s.weekly = weekly; s.weeklyResets = resets; s.updatedAt = read
        if let credits { s.credits = Credits(enabled: true, used: credits, cap: nil, currency: "USD", out: false) }
        return s
    }
    func prof(_ id: String, _ name: String, _ n: Int, _ p: Capacity.PlanFacts?, _ s: StatusRecord?, history: [LimitSnapshot] = []) -> Capacity.ProfileInput {
        // (a status as the app hands it over: Store.status returns record.current(), which has dropped a week whose reset passed)
        Capacity.ProfileInput(id: id, name: name, seat: Seat(account: acct(n), organization: nil), plan: p,
                              status: s?.current(now: utc.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 3))!), history: history)
    }
    func key(_ n: Int) -> String { Capacity.key(Seat(account: acct(n), organization: nil), profile: "x") }
    /// The sketch's five accounts, relative to `now`: Work and Main (Ultra), Lab and Side (Max), Test (Pro); Side cancelled, ending in a week.
    func sketch(_ now: Date) -> (ins: [Capacity.ProfileInput], prefs: CapacityPrefs) {
        func at(_ h: Double) -> Date { now.addingTimeInterval(h * 3600) }
        func snap(_ h: Double, _ week: Double, _ resets: Date, _ who: String) -> LimitSnapshot {
            LimitSnapshot(at: at(h), five: nil, fiveResets: nil, week: week, weekResets: resets, who: who)
        }
        let read = at(-0.03), wr = at(30), mr = at(84)
        let ins = [prof("p-work", "Work", 1, plan("Ultra", ultra, start: at(-24 * 19)), stat(92, resets: wr, read: read, credits: 12),
                        history: [snap(-130, 0, wr, "w"), snap(-100, 30, wr, "w"), snap(-60, 70, wr, "w"), snap(0, 92, wr, "w")]),
                   prof("p-main", "Main", 2, plan("Ultra", ultra, start: at(-24 * 190)), stat(30, resets: mr, read: read),
                        history: [snap(-84, 0, mr, "m"), snap(-40, 10, mr, "m"), snap(0, 30, mr, "m")]),
                   prof("p-lab", "Lab", 3, plan("Max", max5, start: at(-24 * 112)), stat(0, resets: at(15), read: read)),
                   prof("p-side", "Side", 4, plan("Max", max5, start: at(-24 * 146)), stat(0, resets: nil, read: read)),
                   prof("p-test", "Test", 5, plan("Pro", "default_claude_ai", type: "individual", start: at(-24 * 87)), stat(0, resets: at(56), read: read))]
        var p = CapacityPrefs()
        p.update(key(1)) { $0.price = 200 }; p.update(key(2)) { $0.price = 200 }; p.update(key(3)) { $0.price = 100 }
        p.update(key(4)) { $0.price = 100; $0.cancelled = true; $0.renewal = at(24 * 7) }; p.update(key(5)) { $0.price = 20 }
        return (ins, p)
    }
    /// The sketch's accounts with readings for every one of them (a whole past: the solid line is drawn from the start).
    func wholePast(_ now: Date) -> (ins: [Capacity.ProfileInput], prefs: CapacityPrefs) {
        let base = sketch(now)
        func snap(_ h: Double, _ week: Double, _ resets: Date?) -> LimitSnapshot {
            LimitSnapshot(at: now.addingTimeInterval(h * 3600), five: nil, fiveResets: nil, week: week, weekResets: resets, who: "x")
        }
        let ins = base.ins.map { i -> Capacity.ProfileInput in
            guard i.history.isEmpty else { return i }
            var j = i
            let r = i.status?.weeklyResets
            j.history = [snap(-60, 0, r), snap(-30, 0, r), snap(-0.03, 0, r)]
            return j
        }
        return (ins, base.prefs)
    }
    let fixed = utc.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 3))!
    let suite = "cl-audit-capcard-test-\(getpid())"
    CapacityPrefsStore.domain = suite
    let store = CapacityPrefsStore.defaults
    store.removePersistentDomain(forName: suite)
    defer { store.removePersistentDomain(forName: suite) }
    func bill(_ ins: [Capacity.ProfileInput], _ prefs: CapacityPrefs, now: Date = fixed) -> CapacityBilling {
        CapacityPrefsStore.save(prefs, to: store)
        let b = CapacityBilling(defaults: store, calendar: utc, clock: { now }, gather: { ins })
        b.refresh(force: true)
        return b
    }
    func face(_ f: Face) -> FaceTheme { FaceTheme.of(f) }
    func framed(_ v: some View, _ w: CGFloat, _ f: Face) -> some View {
        let t = face(f)
        return v.frame(width: w, alignment: .leading).padding(16).background(t.light ? Color(white: 0.86) : Color(white: 0.1))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .environment(\.face, t).environment(\.colorScheme, t.light ? .light : .dark)
    }
    AddressPrivacy.shared.apply(blur: false)
    let s5 = sketch(fixed)
    let main5 = bill(s5.ins, s5.prefs)
    // the card, three faces, wide and stacked
    for f in Face.allCases {
        snapshot(framed(CapacityCard(feed: main5.card, privacy: AddressPrivacy.shared), 900, f), "capcard-card-\(f.rawValue)-w900", 932, 640)
    }
    snapshot(framed(CapacityCard(feed: main5.card, privacy: AddressPrivacy.shared), 560, .std), "capcard-card-std-w560", 592, 1000)
    snapshot(framed(CapacityCard(feed: main5.card, privacy: AddressPrivacy.shared), 360, .silver), "capcard-card-silver-w360", 392, 1100)
    // the payment's click, in place (docs/design/capacity-widget-sketch.html, Billing): what the popover holds (the account's name as the row shows
    // it, its plan, the three fields) on each face, for a renewing plan, a cancelled one and one with no renewal day yet; the same fields under their
    // row inside the whole card's popover (a popover of a popover isn't relied on); and a hidden address as the name
    func panelRow(_ b: CapacityBilling, _ name: String) -> CapacityRow { b.card.value.rows.first { $0.name == name }! }
    for f in Face.allCases {
        snapshot(framed(CapacityBillingPanel(row: panelRow(main5, "Work"), billing: main5.source, face: face(f)), 300, f), "capcard-fields-panel-\(f.rawValue)-w300", 332, 150)
    }
    snapshot(framed(CapacityBillingPanel(row: panelRow(main5, "Side"), billing: main5.source, face: face(.std)), 300, .std), "capcard-fields-panel-cancelled-std-w300", 332, 150)
    snapshot(framed(CapacityCard(feed: main5.card, privacy: AddressPrivacy.shared, billing: main5.source).inPopup(opening: panelRow(main5, "Work").key), 760, .std),
             "capcard-fields-inline-std-w760", 792, 700)
    snapshot(framed(CapacityCard(feed: main5.card, privacy: AddressPrivacy.shared, billing: main5.source).inPopup(opening: panelRow(main5, "Side").key), 760, .silver),
             "capcard-fields-inline-cancelled-silver-w760", 792, 700)
    do {
        var ins = s5.ins
        ins[0] = prof("p-work", "ann@example.com", 1, ins[0].plan, ins[0].status, history: ins[0].history)
        let b = bill(ins, s5.prefs)
        AddressPrivacy.shared.apply(blur: true)
        snapshot(framed(CapacityBillingPanel(row: panelRow(b, "ann@example.com"), billing: b.source, face: face(.std)), 300, .std), "capcard-fields-panel-hidden-std-w300", 332, 150)
        snapshot(framed(CapacityCard(feed: b.card, privacy: AddressPrivacy.shared, billing: b.source).inPopup(opening: panelRow(b, "ann@example.com").key), 760, .std),
                 "capcard-fields-inline-hidden-std-w760", 792, 700)
        AddressPrivacy.shared.apply(blur: false)
    }
    // (last: every `bill` stores its prefs in the one throwaway domain, and the cards made before it follow them)
    do {
        let bare = bill([prof("p-bare", "Bare", 6, plan("Pro", "default_claude_ai", type: "individual"), stat(5, resets: fixed.addingTimeInterval(30 * 3600), read: fixed.addingTimeInterval(-120)))], CapacityPrefs())
        snapshot(framed(CapacityBillingPanel(row: panelRow(bare, "Bare"), billing: bare.source, face: face(.std)), 300, .std), "capcard-fields-panel-norenewalday-std-w300", 332, 150)
    }
    // the short form (the first card): at the width of a card in the grid, on two faces, with a whole past and with the sketch's partial one
    let whole5 = bill(wholePast(fixed).ins, wholePast(fixed).prefs)
    for f in [Face.std, .silver] {
        snapshot(framed(CapacityCard(feed: whole5.card, privacy: AddressPrivacy.shared, form: .short), 304, f), "capcard-short-\(f.rawValue)-w304", 336, 440)
    }
    snapshot(framed(CapacityCard(feed: main5.card, privacy: AddressPrivacy.shared, form: .short), 304, .std), "capcard-short-sketch-std-w304", 336, 440)
    // the chart's labels at three widths: a label goes to the other side of its line or shortens rather than sit under a line, by geometry
    if let ch = whole5.card.value.chart {
        for w in [CGFloat(420), 300, 240] {
            snapshot(framed(CapacityChartView(chart: ch, blur: false).padding(10).faceWindow(radius: 6, chart: true), w, .std), "capcard-labels-std-w\(Int(w))", w + 32, 240)
        }
    }
    // the states that change its layout
    let rd = fixed.addingTimeInterval(-120), later = fixed.addingTimeInterval(30 * 3600)
    let u = plan("Ultra", ultra, start: fixed.addingTimeInterval(-86400 * 40)), mx = plan("Max", max5, start: fixed.addingTimeInterval(-86400 * 80))
    var endedPrefs = s5.prefs; endedPrefs.update(key(4)) { $0.renewal = fixed.addingTimeInterval(-9 * 86400) }
    let edges: [(String, [Capacity.ProfileInput], CapacityPrefs)] = [
        ("noplans", [prof("p-a", "Work", 1, nil, stat(10, resets: later, read: rd)), prof("p-b", "Main", 2, nil, nil)], CapacityPrefs()),
        ("one", [prof("p-a", "Work", 1, u, stat(60, resets: later, read: rd))], CapacityPrefs()),
        ("allfull", [prof("p-a", "Work", 1, u, stat(0, resets: later, read: rd)), prof("p-b", "Lab", 3, mx, stat(0, resets: later, read: rd))], CapacityPrefs()),
        ("noreading", [prof("p-a", "Work", 1, u, nil), prof("p-b", "Lab", 3, mx, nil)], CapacityPrefs()),
        ("stale", [prof("p-a", "Work", 1, u, stat(40, resets: later, read: fixed.addingTimeInterval(-3 * 3600))),
                   prof("p-b", "Lab", 3, mx, stat(0, resets: later, read: rd))], CapacityPrefs()),
        ("signedout", [prof("p-a", "Work", 1, u, stat(40, resets: later, read: rd)),
                       prof("p-b", "Main", 2, u, stat(10, resets: later, read: rd, state: "noLogin")),
                       prof("p-c", "Lab", 3, mx, stat(nil, resets: nil, read: rd, state: "noPlan"))], CapacityPrefs()),
        ("ended", s5.ins, endedPrefs),
        ("unknownsize", [prof("p-a", "Work", 1, u, stat(40, resets: later, read: rd)),
                         prof("p-b", "Test", 5, plan("Max", "default_claude_max_7x"), stat(10, resets: later, read: rd))], CapacityPrefs()),
        ("nopace", sketch(fixed).ins.map { var i = $0; i.history = []; return i }, s5.prefs),
        // after the review: the week has reset and the next read isn't in; nothing left now; a reading with no plan facts; every account
        // without a plan (the record lagging); a whole past (readings for every account); a long address, and one account on two profiles
        ("weekreset", [prof("p-a", "Work", 1, u, stat(92, resets: fixed.addingTimeInterval(-36), read: fixed.addingTimeInterval(-180)),
                            history: [LimitSnapshot(at: fixed.addingTimeInterval(-9000), five: nil, fiveResets: nil, week: 70, weekResets: fixed.addingTimeInterval(-36), who: "w"),
                                      LimitSnapshot(at: fixed.addingTimeInterval(-180), five: nil, fiveResets: nil, week: 92, weekResets: fixed.addingTimeInterval(-36), who: "w")]),
                       prof("p-b", "Lab", 3, mx, stat(0, resets: later, read: rd))], CapacityPrefs()),
        ("nothingleft", [prof("p-a", "Work", 1, u, stat(100, resets: later, read: rd),
                              history: [LimitSnapshot(at: fixed.addingTimeInterval(-130 * 3600), five: nil, fiveResets: nil, week: 0, weekResets: later, who: "w"),
                                        LimitSnapshot(at: fixed.addingTimeInterval(-60 * 3600), five: nil, fiveResets: nil, week: 60, weekResets: later, who: "w"),
                                        LimitSnapshot(at: fixed.addingTimeInterval(-60), five: nil, fiveResets: nil, week: 100, weekResets: later, who: "w")])],
         CapacityPrefs()),
        ("noplanfacts", [prof("p-a", "Work", 1, nil, stat(40, resets: later, read: rd))], CapacityPrefs()),
        ("allnoplan", [prof("p-a", "Work", 1, u, stat(nil, resets: nil, read: rd, state: "noPlan")), prof("p-b", "Lab", 3, mx, stat(nil, resets: nil, read: rd, state: "noPlan"))],
         CapacityPrefs()),
        ("wholepast", wholePast(fixed).ins, wholePast(fixed).prefs),
        ("longaddress", [prof("p-a", "ann.sample.longaddress@example.com", 1, u, stat(60, resets: later, read: rd)),
                         prof("p-b", "Work", 3, mx, stat(0, resets: later, read: rd)),
                         Capacity.ProfileInput(id: "p-c", name: "Side", seat: Seat(account: acct(3), organization: nil), plan: mx, status: stat(0, resets: later, read: rd), history: [])],
         CapacityPrefs()),
    ]
    for (name, ins, prefs) in edges {
        let b = bill(ins, prefs)
        snapshot(framed(CapacityCard(feed: b.card, privacy: AddressPrivacy.shared), 700, .std), "capcard-edge-\(name)-std-w700", 732, 620)
    }
    snapshot(framed(CapacityCard(feed: bill([], CapacityPrefs()).card, privacy: AddressPrivacy.shared), 700, .std), "capcard-edge-noprofiles-std-w700", 732, 120)
    // a hidden address: the stand-in on the rows, "hidden address" nowhere else shown as text
    do {
        var ins = s5.ins
        ins[0] = prof("p-work", "ann@example.com", 1, ins[0].plan, ins[0].status, history: ins[0].history)
        let b = bill(ins, s5.prefs)
        AddressPrivacy.shared.apply(blur: true)
        snapshot(framed(CapacityCard(feed: b.card, privacy: AddressPrivacy.shared), 900, .std), "capcard-hidden-std-w900", 932, 640)
        AddressPrivacy.shared.apply(blur: false)
    }
    // the top panel on its own, at every width it shrinks through (the header's room between the title and the keys), three faces at 560
    for f in Face.allCases {
        snapshot(framed(CapacityTopPanel(feed: main5.card, privacy: AddressPrivacy.shared), 560, f), "capcard-panel-\(f.rawValue)-w560", 592, 72)
    }
    for w in [CGFloat(440), 330, 250, 170, 110] {
        snapshot(framed(CapacityTopPanel(feed: main5.card, privacy: AddressPrivacy.shared), w, .std), "capcard-panelfit-std-w\(Int(w))", w + 32, 72)
    }
    snapshot(framed(CapacityTopPanel(feed: bill([prof("p-a", "Work", 1, nil, nil)], CapacityPrefs()).card, privacy: AddressPrivacy.shared), 330, .std), "capcard-panelfit-noplan-std-w330", 362, 72)

    // the Dashboard itself, each place: the profiles are five sample accounts in the throwaway home, the shared capacity source reads the
    // sample accounts (a check build gathers nothing else) and the place is switched the way Settings does
    var entries: [AccountEntry] = []
    for (i, n) in ["Work", "Main", "Lab", "Side", "Test"].enumerated() {
        var e = AccountEntry(id: "cc\(i)", name: n, label: n.uppercased(), configDir: "~/.claude-capcard-\(n.lowercased())")
        e.seat = Seat(account: uuid(200 + i), organization: uuid(300 + i), email: "\(n.lowercased())@example.com")
        entries.append(e)
    }
    for e in entries { sign(e.configDir, e.seat!) }
    let beforeStore = Store.load(), styleBefore = DashboardPrefs.shared.cardStyle, historyBefore = DashboardPrefs.shared.history
    defer { try? Store.save(beforeStore); entries.forEach { Store.removeStatus($0.id) }; DashboardPrefs.shared.cardStyle = styleBefore; DashboardPrefs.shared.history = historyBefore }
    try! Store.save(entries)
    DashboardPrefs.shared.cardStyle = .segments
    DashboardPrefs.shared.history = false
    let nowR = Date()
    for (i, week) in [92.0, 30, 0, 0, 0].enumerated() {
        let e = entries[i], s = e.seat!
        var rec = StatusRecord(state: "ok"); rec.loginEmail = s.email; rec.numbersOwner = s.email; rec.expectedEmail = s.email
        rec.weekly = week; rec.weeklyResets = nowR.addingTimeInterval(2 * 86400 + 9 * 3600); rec.noFiveHour = true
        rec.plan = i < 2 ? "Ultra" : i < 4 ? "Max" : "Pro"; rec.updatedAt = nowR.addingTimeInterval(-60); rec.source = "Anthropic"
        rec.resolved = AccountResolver.resolve(e, among: [e], app: .unknown, code: s, loginEmail: s.email, names: [:], now: nowR)
        _ = Store.writeStatus(e.id, rec)
    }
    let live = sketch(nowR)
    let shared = CapacityBilling.shared
    CapacityBilling.sample = live.ins
    CapacityPrefsStore.save(live.prefs, to: CapacityPrefsStore.defaults)
    shared.refresh(force: true)
    let acts = LauncherActions(open: { _ in }, terminal: { _ in }, logIn: { _ in }, mainScreen: {}, settings: {})
    func place(_ p: Capacity.Placement) {
        var c = shared.choices.value; c.placement = p.rawValue; shared.setChoices(c)
    }
    for p in Capacity.Placement.allCases {
        place(p)
        let model = LauncherModel(); model.rows = entries.map { cardRow($0, now: nowR) }
        snapshot(MainScreenView(model: model, actions: acts).environment(\.face, face(.std)).environment(\.colorScheme, .dark),
                 "capcard-dash-\(p.rawValue)-std-w1180", 1180, 900)
    }
    // the first card among its neighbours at the least window width, too (1180 is in the loop above)
    place(.firstCard)
    do {
        let model = LauncherModel(); model.rows = entries.map { cardRow($0, now: nowR) }
        snapshot(MainScreenView(model: model, actions: acts).environment(\.face, face(.std)).environment(\.colorScheme, .dark),
                 "capcard-dash-firstCard-std-w940", 940, 900)
    }
    // the header with the top panel: the window at 1180 and at its least width, 940 (title, panel, keys on one row; the strip below)
    place(.topStrip)
    for w in [CGFloat(1180), 940] {
        let nav = WindowNav(); nav.page = .dashboard
        let model = LauncherModel(); model.rows = entries.map { cardRow($0, now: nowR) }
        snapshot(MainWindowView(nav: nav, model: model, stats: StatsModel(), settings: SettingsModel(), actions: acts),
                 "capcard-window-toppanel-std-w\(Int(w))", w, 640)
    }
    place(.top)
    do {
        let nav = WindowNav(); nav.page = .dashboard
        let model = LauncherModel(); model.rows = entries.map { cardRow($0, now: nowR) }
        snapshot(MainWindowView(nav: nav, model: model, stats: StatsModel(), settings: SettingsModel(), actions: acts),
                 "capcard-window-top-std-w940", 940, 900)
    }

    // ------------------------------------------------------------------ a Dashboard row's edges (RENDER_ONLY=capcard-row)
    // Cards that share a row line up, top and bottom, with no setting for it (CardGrid): the Capacity card in the first place beside two
    // profile cards, Main tall (a number from an old read, and a session waiting) and Work; the same with Lab and Side, both short
    // (Capacity is the taller there); five profiles in two rows (Capacity, Work, Lab; then Main tall beside Side and Test); and the
    // one-column window (rows of one). Std and Silver, at 1180 (the grid is 1148 wide, three cards a row).
    // Every card's top and bottom edge is read off the picture's pixels (the page behind the cards is one flat colour) and the
    // run fails for a row whose edges are more than 2 pt apart.
    do {
        place(.firstCard)
        var main = entries[1]; main.waiting = WaitingChoice()
        entries[1] = main
        try! Store.save(entries)
        let ms = main.seat!
        var rec = StatusRecord(state: "rateLimited"); rec.loginEmail = ms.email; rec.numbersOwner = ms.email; rec.expectedEmail = ms.email
        rec.weekly = 30; rec.weeklyResets = nowR.addingTimeInterval(2 * 86400 + 9 * 3600)
        rec.fiveHour = 12; rec.fiveHourResets = nowR.addingTimeInterval(3 * 3600 + 20 * 60)     // three limits: taller than Capacity
        rec.scoped = [ScopedLimit(name: "Fable", percent: 51, resets: nowR.addingTimeInterval(2 * 86400))]
        rec.plan = "Ultra"; rec.updatedAt = nowR.addingTimeInterval(-43 * 60); rec.source = "Anthropic"; rec.nextTry = nowR.addingTimeInterval(110)
        rec.waiting = WaitingLines([WaitingLine(session: "s-my-app", folder: "my-app", reason: "needsPermission", since: nowR.addingTimeInterval(-60))])
        rec.resolved = AccountResolver.resolve(main, among: [main], app: .unknown, code: ms, loginEmail: ms.email, names: [:], now: nowR)
        _ = Store.writeStatus(main.id, rec)
        UserDefaults.standard.removeObject(forKey: "waitingOpen.\(main.id)")
        let lead = AnyView(CapacityCard(feed: shared.card, privacy: AddressPrivacy.shared, billing: shared.source, form: .short))
        var failed: [String] = []
        /// The picture of `ProfileCards` with the capacity card in the first place, then its cards' edges: for each column the spans of
        /// pixels that differ from the page (one per card), and for each visual row the tops and the bottoms of its cards.
        func row(_ name: String, _ shown: [AccountEntry], _ f: Face, width w: CGFloat = 1148) {
            let t = FaceTheme.of(f), page = t.light ? Color(white: 0.86) : Color(white: 0.1)
            let model = LauncherModel(); model.rows = shown.map { cardRow($0, now: nowR) }
            func drawn(on page: Color) -> some View {
                ProfileCards(model: model, actions: acts, lead: lead).frame(width: w, alignment: .topLeading).padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(page)
                    .environment(\.face, t).environment(\.colorScheme, t.light ? .light : .dark)
            }
            let picture = "capcard-row-\(name)-\(f.rawValue)-w\(Int(w) + 32)"
            snapshot(drawn(on: page), picture, w + 32, 1500)
            // the same row on a page of one colour no card has (magenta), so every pixel that isn't it belongs to a card
            snapshot(drawn(on: Color(red: 1, green: 0, blue: 1)), "capcard-rowedge-\(name)-\(f.rawValue)-w\(Int(w) + 32)", w + 32, 1500)
            guard let rep = lastSnapshot else { return }
            let scale = CGFloat(rep.pixelsWide) / (w + 32)
            func rgb(_ x: Int, _ y: Int) -> [CGFloat] {
                let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) ?? .black
                return [c.redComponent, c.greenComponent, c.blueComponent]
            }
            // a pixel of the page is magenta (red and blue far above green; a shadow over it only darkens it), a pixel of a card is grey
            func isPage(_ x: Int, _ y: Int) -> Bool { let c = rgb(x, y); return c[0] - c[1] > 0.3 && c[2] - c[1] > 0.3 }
            let cols = CardGrid.columns(w, count: shown.count + 1, minWidth: ProfileCards.minWidth, spacing: ProfileCards.spacing)
            let colWidth = (w - CGFloat(cols - 1) * ProfileCards.spacing) / CGFloat(cols)
            // each column's cards, read down the column at 30, 70 and 110 pt in from its left edge (past the corner; a line a dark spot
            // of a card crosses is not a gap: the others say), top to bottom: a gap of 6 px or more of page between two cards
            var spans: [[(top: CGFloat, bottom: CGFloat)]] = []
            for c in 0..<cols {
                let xs = [30, 70, 110].map { Int((16 + CGFloat(c) * (colWidth + ProfileCards.spacing) + $0) * scale) }
                var found: [(top: CGFloat, bottom: CGFloat)] = [], start: Int?, gap = 0, last = 0
                for y in 0..<rep.pixelsHigh {
                    if xs.allSatisfy({ isPage($0, y) }) {
                        gap += 1
                        if let s = start, gap >= 6 { found.append((CGFloat(s) / scale, CGFloat(last + 1) / scale)); start = nil }
                    } else { if start == nil { start = y }; last = y; gap = 0 }
                }
                if let s = start { found.append((CGFloat(s) / scale, CGFloat(last + 1) / scale)) }
                spans.append(found)
            }
            let n = spans.map(\.count).max() ?? 0
            var report: [String] = []
            for r in 0..<n {
                let cards = spans.compactMap { $0.count > r ? $0[r] : nil }
                let tops = cards.map(\.top), bottoms = cards.map(\.bottom)
                let topGap = (tops.max() ?? 0) - (tops.min() ?? 0), bottomGap = (bottoms.max() ?? 0) - (bottoms.min() ?? 0)
                report.append("row \(r + 1): \(cards.count) cards, tops \(tops.map { Int($0.rounded()) }) bottoms \(bottoms.map { Int($0.rounded()) })")
                if topGap > 2 || bottomGap > 2 {
                    failed.append("\(picture): row \(r + 1) edges differ (tops \(topGap) pt, bottoms \(bottomGap) pt; \(bottoms.map { Int($0.rounded()) }))")
                }
            }
            if n == 0 || spans.first?.isEmpty == true { failed.append("\(picture): no cards found in the picture") }
            print("capcard-row \(picture):", report.joined(separator: " | "))
        }
        let (work, tall, lab, side, test) = (entries[0], entries[1], entries[2], entries[3], entries[4])
        for f in [Face.std, .silver] {
            row("tall", [tall, work], f)
            row("short", [lab, side], f)
        }
        row("five", [work, lab, tall, side, test], .std)
        row("five", [work, lab, tall, side, test], .silver)
        row("narrow", [tall, work], .std, width: 360)
        if !failed.isEmpty {
            failed.forEach { print("FAIL capcard-row \($0)") }
            exit(1)
        }
    }
}
if ProcessInfo.processInfo.environment["RENDER_ONLY"]?.contains("capcard-") == true || ProcessInfo.processInfo.environment["CAPCARD_ONLY"] != nil {
    MainActor.assumeIsolated { capcardRenders() }
}
if ProcessInfo.processInfo.environment["CAPCARD_ONLY"] != nil { print("done"); exit(0) }

// ==================================================================== capacity in the launcher (RENDER_ONLY=caplaunch-; CAPLAUNCH_ONLY=1: this alone)
// docs/design/capacity-widget-sketch.html, "The launcher": the palette a click on the Dock icon opens, with the capacity block above the search
// field, on Std, Black and Silver (the block follows the chosen face); the block's states (reading, no account with a plan, signed out, old
// numbers, one account, a hidden address); a short screen (the rows scroll, the block and the search stay); the switch off (the palette as it was);
// a typed filter (the block stays put). Sample accounts only (Work, Main, Lab, Side, Test; ann@example.com).
// Files caplaunch-<what>-<face>.png.
@MainActor func caplaunchRenders() {
    var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
    func acct(_ n: Int) -> String { String(format: "00000000-0000-4000-8000-%012d", n) }
    let ultra = "default_claude_max_20x", max5 = "default_claude_max_5x"
    let fixed = utc.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 3))!
    func plan(_ name: String, _ tier: String, type: String = "claude_max", start: Date? = nil) -> Capacity.PlanFacts {
        Capacity.PlanFacts(name: name, organizationType: type, organizationTier: tier, billingType: "stripe_subscription", startedAt: start)
    }
    func stat(_ weekly: Double?, resets: Date?, read: Date, credits: Double? = nil, state: String = "ok") -> StatusRecord {
        var s = StatusRecord(state: state); s.weekly = weekly; s.weeklyResets = resets; s.updatedAt = read
        if let credits { s.credits = Credits(enabled: true, used: credits, cap: nil, currency: "USD", out: false) }
        return s
    }
    func prof(_ id: String, _ name: String, _ n: Int, _ p: Capacity.PlanFacts?, _ s: StatusRecord?, history: [LimitSnapshot] = []) -> Capacity.ProfileInput {
        Capacity.ProfileInput(id: id, name: name, seat: Seat(account: acct(n), organization: nil), plan: p, status: s?.current(now: fixed), history: history)
    }
    func key(_ n: Int) -> String { Capacity.key(Seat(account: acct(n), organization: nil), profile: "x") }
    /// The sketch's five accounts, relative to `now` (as the capcard renders have them).
    func sketch(_ now: Date) -> (ins: [Capacity.ProfileInput], prefs: CapacityPrefs) {
        func at(_ h: Double) -> Date { now.addingTimeInterval(h * 3600) }
        func snap(_ h: Double, _ week: Double, _ resets: Date, _ who: String) -> LimitSnapshot {
            LimitSnapshot(at: at(h), five: nil, fiveResets: nil, week: week, weekResets: resets, who: who)
        }
        let read = at(-0.03), wr = at(30), mr = at(84)
        let ins = [prof("p-work", "Work", 1, plan("Ultra", ultra, start: at(-24 * 19)), stat(92, resets: wr, read: read, credits: 12),
                        history: [snap(-130, 0, wr, "w"), snap(-100, 30, wr, "w"), snap(-60, 70, wr, "w"), snap(0, 92, wr, "w")]),
                   prof("p-main", "Main", 2, plan("Ultra", ultra, start: at(-24 * 190)), stat(30, resets: mr, read: read),
                        history: [snap(-84, 0, mr, "m"), snap(-40, 10, mr, "m"), snap(0, 30, mr, "m")]),
                   prof("p-lab", "Lab", 3, plan("Max", max5, start: at(-24 * 112)), stat(0, resets: at(15), read: read)),
                   prof("p-side", "Side", 4, plan("Max", max5, start: at(-24 * 146)), stat(0, resets: nil, read: read)),
                   prof("p-test", "Test", 5, plan("Pro", "default_claude_ai", type: "individual", start: at(-24 * 87)), stat(0, resets: at(56), read: read))]
        var p = CapacityPrefs()
        p.update(key(1)) { $0.price = 200 }; p.update(key(2)) { $0.price = 200 }; p.update(key(3)) { $0.price = 100 }
        p.update(key(4)) { $0.price = 100; $0.cancelled = true; $0.renewal = at(24 * 7) }; p.update(key(5)) { $0.price = 20 }
        return (ins, p)
    }
    let facePrefs = FacePrefs.shared, faceBefore = facePrefs.face
    defer { facePrefs.face = faceBefore }
    let suite = "cl-audit-caplaunch-test-\(getpid())"
    CapacityPrefsStore.domain = suite
    let store = CapacityPrefsStore.defaults
    store.removePersistentDomain(forName: suite)
    defer { store.removePersistentDomain(forName: suite) }
    AddressPrivacy.shared.apply(blur: false)

    // the profiles: ten sample accounts in the throwaway home (the palette lists the first ones; a short screen needs them all)
    var entries: [AccountEntry] = []
    for (i, n) in ["Work", "Main", "Lab", "Side", "Test", "Spare", "Extra", "Old", "More", "Last"].enumerated() {
        var e = AccountEntry(id: "cl\(i)", name: n, label: n.uppercased(), configDir: "~/.claude-caplaunch-\(n.lowercased())")
        e.seat = Seat(account: uuid(800 + i), organization: uuid(900 + i), email: "\(n.lowercased())@example.com")
        entries.append(e)
    }
    for e in entries { sign(e.configDir, e.seat!) }
    let beforeStore = Store.load(), styleBefore = DashboardPrefs.shared.cardStyle, historyBefore = DashboardPrefs.shared.history
    defer { try? Store.save(beforeStore); entries.forEach { Store.removeStatus($0.id) }; DashboardPrefs.shared.cardStyle = styleBefore; DashboardPrefs.shared.history = historyBefore }
    try! Store.save(entries)
    DashboardPrefs.shared.cardStyle = .segments
    DashboardPrefs.shared.history = false
    let nowR = Date()
    for (i, week) in [92.0, 30, 0, 0, 0, 12, 40, 55, 3, 70].enumerated() {
        let e = entries[i], s = e.seat!
        var rec = StatusRecord(state: "ok"); rec.loginEmail = s.email; rec.numbersOwner = s.email; rec.expectedEmail = s.email
        rec.weekly = week; rec.weeklyResets = nowR.addingTimeInterval(2 * 86400 + 9 * 3600); rec.fiveHour = Double(i * 9 % 80)
        rec.fiveHourResets = nowR.addingTimeInterval(3 * 3600); rec.plan = i < 2 ? "Ultra" : i < 4 ? "Max" : "Pro"
        rec.updatedAt = nowR.addingTimeInterval(-60); rec.source = "Anthropic"
        rec.resolved = AccountResolver.resolve(e, among: [e], app: .unknown, code: s, loginEmail: s.email, names: [:], now: nowR)
        _ = Store.writeStatus(e.id, rec)
    }
    let shared = CapacityBilling.shared
    func read(_ ins: [Capacity.ProfileInput], _ prefs: CapacityPrefs) {
        CapacityBilling.sample = ins
        CapacityPrefsStore.save(prefs, to: CapacityPrefsStore.defaults)
        shared.refresh(force: true)
    }
    func model(_ n: Int, query: String = "") -> LauncherModel {
        let m = LauncherModel(); m.rows = entries.prefix(n).map { cardRow($0, now: nowR) }; m.query = query; m.selectMostRoom()
        return m
    }
    let acts = LauncherActions(open: { _ in }, terminal: { _ in }, logIn: { _ in }, mainScreen: {}, settings: {})
    func face(_ f: Face) -> FaceTheme { FaceTheme.of(f) }
    /// The palette as the panel shows it: on a desktop-coloured backdrop (the material is the window's, which a picture has none of).
    func palette(_ m: LauncherModel, cap: CGFloat? = nil, _ f: Face, height: CGFloat? = nil) -> some View {
        PaletteView(model: m, week: WeekSummary(), actions: acts, rowsCap: cap)
            .padding(20).frame(height: height.map { $0 + 40 }, alignment: .top)
            .background(f.isLight ? Color(white: 0.78) : Color(white: 0.08))
            .environment(\.colorScheme, f.isLight ? .light : .dark)
    }
    func fit(_ v: some View) -> CGSize { NSHostingView(rootView: v).fittingSize }
    func shot(_ m: LauncherModel, _ name: String, _ f: Face, cap: CGFloat? = nil, height: CGFloat? = nil) {
        facePrefs.face = f
        let size = fit(palette(m, cap: cap, f, height: height))
        snapshot(palette(m, cap: cap, f, height: height), "caplaunch-\(name)-\(f.rawValue)", size.width, size.height)
    }

    // the sketch's accounts, on every face
    let s5 = sketch(fixed)
    read(sketch(nowR).ins, sketch(nowR).prefs)
    let five = model(5)
    for f in Face.allCases { shot(five, "palette", f) }
    // the block alone, large, to look at its parts
    for f in [Face.std, .silver] {
        facePrefs.face = f
        let b = CapacityLauncherBlock(feed: shared.launcher, privacy: AddressPrivacy.shared, open: {}).face(f).padding(10).frame(width: 440)
            .background(f.isLight ? Color(white: 0.78) : Color(white: 0.08))
        snapshot(b, "caplaunch-block-\(f.rawValue)", 440, fit(b).height)
    }
    _ = s5
    // states without a total, and the ones that change its lines
    func states(_ name: String, _ ins: [Capacity.ProfileInput], _ prefs: CapacityPrefs = CapacityPrefs(), face f: Face = .std, model m: LauncherModel? = nil) {
        read(ins, prefs)
        shot(m ?? five, "state-\(name)", f)
    }
    let rd = nowR.addingTimeInterval(-120), later = nowR.addingTimeInterval(30 * 3600)
    func profR(_ id: String, _ name: String, _ n: Int, _ p: Capacity.PlanFacts?, _ s: StatusRecord?) -> Capacity.ProfileInput {
        Capacity.ProfileInput(id: id, name: name, seat: Seat(account: acct(n), organization: nil), plan: p, status: s?.current(now: nowR), history: [])
    }
    let uR = plan("Ultra", ultra, start: nowR.addingTimeInterval(-86400 * 40)), mR = plan("Max", max5, start: nowR.addingTimeInterval(-86400 * 80))
    states("noplans", [profR("p-a", "Work", 1, nil, stat(10, resets: later, read: rd)), profR("p-b", "Main", 2, nil, nil)])
    states("signedout", [profR("p-a", "Work", 1, uR, stat(nil, resets: nil, read: rd, state: "expired")), profR("p-b", "Main", 2, uR, stat(nil, resets: nil, read: rd, state: "expired"))])
    states("noreading", [profR("p-a", "Work", 1, uR, nil), profR("p-b", "Lab", 3, mR, nil)])
    states("old", [profR("p-a", "Work", 1, uR, stat(40, resets: later, read: nowR.addingTimeInterval(-3 * 3600))), profR("p-b", "Lab", 3, mR, stat(0, resets: later, read: rd))])
    states("one", [profR("p-a", "Work", 1, uR, stat(60, resets: later, read: rd))])
    states("nopace", sketch(nowR).ins.map { var i = $0; i.history = []; return i }, sketch(nowR).prefs)
    // reading: the first time, before anything is read
    do {
        let fresh = CapacityBilling(defaults: store, calendar: utc, clock: { fixed }, gather: { [] })
        facePrefs.face = .std
        let v = CapacityLauncherBlock(feed: fresh.launcher, privacy: AddressPrivacy.shared, open: {}).face(.std).padding(10).frame(width: 440)
            .background(Color(white: 0.08))
        snapshot(v, "caplaunch-state-reading-std", 440, fit(v).height)
    }
    // a hidden address: the account that renews next is "hidden address", never the address
    do {
        var ins = sketch(nowR).ins
        ins[4] = profR("p-test", "ann@example.com", 5, plan("Pro", "default_claude_ai", type: "individual", start: nowR.addingTimeInterval(-86400 * 87)), stat(0, resets: nowR.addingTimeInterval(56 * 3600), read: rd))
        read(ins, sketch(nowR).prefs)
        AddressPrivacy.shared.apply(blur: true)
        shot(five, "hidden", .std)
        AddressPrivacy.shared.apply(blur: false)
    }
    read(sketch(nowR).ins, sketch(nowR).prefs)
    // a short screen: ten accounts, 640 pt of screen: the rows scroll, the block and the search stay
    do {
        let ten = model(10)
        let natural = fit(palette(ten, .std)).height - 40
        let fixedH = fit(palette(ten, cap: 0, .std)).height - 40
        let cap = PaletteSize.rowsCap(natural: natural, fixed: fixedH, available: 640 - 16) ?? 0
        print("caplaunch: ten accounts \(natural) pt, without the rows \(fixedH) pt, on 640 pt of screen the rows get \(cap) pt")
        shot(ten, "small", .std, cap: cap, height: fixedH + cap)
        shot(ten, "small", .silver, cap: cap, height: fixedH + cap)
        shot(ten, "tall", .std)
    }
    // the switch off: the palette as it was
    do {
        var c = shared.choices.value; c.launcher = false; shared.setChoices(c)
        shot(five, "off", .std)
        c.launcher = true; shared.setChoices(c)
    }
    // a typed filter: the block and the search stay where they are (the panel keeps the size it was opened with)
    do {
        let h = fit(palette(five, .std)).height - 40
        shot(model(5, query: "lab"), "filter", .std, height: h)
    }
}
if ProcessInfo.processInfo.environment["RENDER_ONLY"]?.contains("caplaunch-") == true || ProcessInfo.processInfo.environment["CAPLAUNCH_ONLY"] != nil {
    MainActor.assumeIsolated { caplaunchRenders() }
}
if ProcessInfo.processInfo.environment["CAPLAUNCH_ONLY"] != nil { print("done"); exit(0) }

// ==================================================================== the Capacity widget (RENDER_ONLY=capwidget-)
// docs/design/capacity-widget-sketch.html, "The widget": the frames the agent writes (CapacityWidgetBuilder, the model's own numbers) drawn by the
// module's view (CapacityWidgetView) on the widget's plates, at the widget's three sizes (364x382, 364x170, 170x170): the sketch's five accounts on
// every plate (Std, Black, Silver, System light and dark), the states (no profiles, no plan, no reading, signed out, one account, everything
// full, short, some not counted, a reading that has turned old, a week that has reset, a hidden address) and the widget with no file.
@MainActor func capwidgetRenders() {
    var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
    let gb = Locale(identifier: "en_GB")
    let now = utc.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 3))!
    func at(_ h: Double) -> Date { now.addingTimeInterval(h * 3600) }
    func acct(_ n: Int) -> String { String(format: "00000000-0000-4000-8000-%012d", n) }
    let ultra = "default_claude_max_20x", max5 = "default_claude_max_5x"
    func plan(_ name: String, _ tier: String, type: String = "claude_max", start: Date? = nil) -> Capacity.PlanFacts {
        Capacity.PlanFacts(name: name, organizationType: type, organizationTier: tier, billingType: "stripe_subscription", startedAt: start)
    }
    func stat(_ weekly: Double?, resets: Date?, read: Date, credits: Double? = nil, state: String = "ok") -> StatusRecord {
        var s = StatusRecord(state: state); s.weekly = weekly; s.weeklyResets = resets; s.updatedAt = read
        if let credits { s.credits = Credits(enabled: true, used: credits, cap: nil, currency: "USD", out: false) }
        return s
    }
    func prof(_ id: String, _ name: String, _ n: Int, _ p: Capacity.PlanFacts?, _ s: StatusRecord?, history: [LimitSnapshot] = []) -> Capacity.ProfileInput {
        Capacity.ProfileInput(id: id, name: name, seat: Seat(account: acct(n), organization: nil), plan: p, status: s?.current(now: now), history: history)
    }
    func key(_ n: Int) -> String { Capacity.key(Seat(account: acct(n), organization: nil), profile: "x") }
    func snap(_ h: Double, _ week: Double, _ resets: Date, _ who: String) -> LimitSnapshot {
        LimitSnapshot(at: at(h), five: nil, fiveResets: nil, week: week, weekResets: resets, who: who)
    }
    let read = at(-0.03), wr = at(30), mr = at(84)
    func sketchWork(_ name: String = "Work") -> Capacity.ProfileInput {
        prof("p-work", name, 1, plan("Ultra", ultra, start: at(-24 * 19)), stat(92, resets: wr, read: read, credits: 12),
             history: [snap(-130, 0, wr, "w"), snap(-100, 30, wr, "w"), snap(-60, 70, wr, "w"), snap(0, 92, wr, "w")])
    }
    func sketch(_ workName: String = "Work") -> [Capacity.ProfileInput] {
        [sketchWork(workName),
         prof("p-main", "Main", 2, plan("Ultra", ultra, start: at(-24 * 190)), stat(30, resets: mr, read: read),
              history: [snap(-84, 0, mr, "m"), snap(-40, 10, mr, "m"), snap(0, 30, mr, "m")]),
         prof("p-lab", "Lab", 3, plan("Max", max5, start: at(-24 * 112)), stat(0, resets: at(15), read: read)),
         prof("p-side", "Side", 4, plan("Max", max5, start: at(-24 * 146)), stat(0, resets: nil, read: read)),
         prof("p-test", "Test", 5, plan("Pro", "default_claude_ai", type: "individual", start: at(-24 * 87)), stat(0, resets: at(56), read: read))]
    }
    var prefs = CapacityPrefs()
    prefs.update(key(1)) { $0.price = 200 }; prefs.update(key(2)) { $0.price = 200 }; prefs.update(key(3)) { $0.price = 100 }
    prefs.update(key(4)) { $0.price = 100; $0.cancelled = true; $0.renewal = at(24 * 7) }; prefs.update(key(5)) { $0.price = 20 }
    /// The file the agent writes for these inputs, and the frame in force at `drawn` (the widget's entry date).
    func frame(_ ins: [Capacity.ProfileInput], _ p: CapacityPrefs = prefs, blur: Bool = true, drawn: Date? = nil) -> CapacityWidgetFrame? {
        let ms = CapacityWidgetBuilder.models(ins, prefs: p, now: now, calendar: utc)
        return CapacityWidgetBuilder.file(ms, prefs: p, blur: blur, calendar: utc, locale: gb, written: now).frame(at: drawn ?? now)
    }
    let sizes: [(String, CapacityWidgetSize, CGFloat, CGFloat)] = [("large", .large, 364, 382), ("medium", .medium, 364, 170), ("small", .small, 170, 170)]
    /// One picture: the widget as macOS draws it, at the size, on the plate, with the widget's own frame at `drawn`.
    func picture(_ name: String, _ f: CapacityWidgetFrame?, _ size: CapacityWidgetSize, _ w: CGFloat, _ h: CGFloat, _ plate: WidgetLook.Plate,
                 dark: Bool = true, drawn: Date? = nil) {
        let scheme: ColorScheme = plate == .silver ? .light : plate == .system ? (dark ? .dark : .light) : .dark
        let v = CapacityWidgetView(frame: f, now: drawn ?? now, size: size, ink: .of(plate, dark: scheme == .dark), calendar: utc, locale: gb)
            .padding(14).frame(width: w, height: h)
            .background(plate == .system ? AnyView(Rectangle().fill(scheme == .dark ? Color(white: 0.17) : Color(white: 0.96))) : AnyView(WidgetPlate(plate: plate)))
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .environment(\.colorScheme, scheme)
            .padding(16).background(Color(white: scheme == .light ? 0.72 : 0.05))
        snapshot(v, name, w + 32, h + 32)
    }
    // the sketch on every plate and size
    let main = frame(sketch())
    for (sn, size, w, h) in sizes {
        for plate in [WidgetLook.Plate.std, .black, .silver] { picture("capwidget-sketch-\(sn)-\(plate.rawValue)", main, size, w, h, plate) }
        picture("capwidget-sketch-\(sn)-system-dark", main, size, w, h, .system)
        picture("capwidget-sketch-\(sn)-system-light", main, size, w, h, .system, dark: false)
    }
    // the states, on Std at the three sizes (the first two on Silver as well)
    let oneAccount = [prof("p-main", "Main", 2, plan("Ultra", ultra, start: at(-24 * 190)), stat(40, resets: mr, read: read),
                           history: [snap(-60, 5, mr, "m"), snap(0, 40, mr, "m")])]
    let allFull = sketch().map { i in prof(i.id, i.name, Int(i.seat!.account.suffix(2))!, i.plan, stat(0, resets: at(40), read: read)) }
    let burn = [prof("p-work", "Work", 1, plan("Pro", "default_claude_ai", type: "individual", start: at(-24 * 90)), stat(95, resets: at(60), read: read),
                     history: [snap(-100, 0, at(60), "w"), snap(-50, 50, at(60), "w"), snap(0, 95, at(60), "w")])]
    let someNot = sketch() + [prof("p-odd", "Odd", 6, nil, nil)]
    let noPlan = [prof("p-a", "Work", 1, nil, nil)]
    let noRead = [prof("p-a", "Work", 1, plan("Pro", "default_claude_ai", type: "individual", start: at(-24 * 90)), nil)]
    let signedOut = [prof("p-a", "Work", 1, plan("Pro", "default_claude_ai", type: "individual", start: at(-24 * 90)), stat(10, resets: at(30), read: read, state: "expired")),
                     prof("p-b", "Main", 2, plan("Ultra", ultra, start: at(-24 * 90)), stat(10, resets: at(30), read: read, state: "expired"))]
    let states: [(String, CapacityWidgetFrame?, Date?)] = [
        ("none", frame([]), nil), ("noplan", frame(noPlan), nil), ("noread", frame(noRead), nil), ("signedout", frame(signedOut), nil),
        ("one", frame(oneAccount), nil), ("full", frame(allFull), nil), ("short", frame(burn), nil), ("notcounted", frame(someNot), nil),
        // a reading that has turned old: the same frame, drawn 50 minutes on (the entry's date), and one drawn after Work's reset passed
        ("old", main, at(50 / 60)), ("reset", frame(sketch(), drawn: wr.addingTimeInterval(5)), wr.addingTimeInterval(5)),
        ("hidden", frame(sketch("ann@example.com"), blur: true), nil), ("shown", frame(sketch("ann@example.com"), blur: false), nil),
        ("nofile", nil, nil)]
    for (sn, f, drawn) in states {
        for (zn, size, w, h) in sizes { picture("capwidget-\(sn)-\(zn)-std", f, size, w, h, .std, drawn: drawn) }
        if ["none", "short", "old", "reset", "hidden", "nofile"].contains(sn) { for (zn, size, w, h) in sizes { picture("capwidget-\(sn)-\(zn)-silver", f, size, w, h, .silver, drawn: drawn) } }
    }
}
if ProcessInfo.processInfo.environment["RENDER_ONLY"]?.contains("capwidget-") == true || ProcessInfo.processInfo.environment["CAPWIDGET_ONLY"] != nil {
    MainActor.assumeIsolated { capwidgetRenders() }
}
if ProcessInfo.processInfo.environment["CAPWIDGET_ONLY"] != nil { print("done"); exit(0) }

// ==================================================================== Capacity in the menu bar (RENDER_ONLY=capmenu-; CAPMENU_ONLY=1: this alone)
// docs/design/capacity-widget-sketch.html, "The menu bar": the item on a light and a dark menu bar (quiet, lit, all full, nothing countable, an old number,
// each next to two profile icons' stand-ins), its three menus (quiet, lit, all full), the same menu with a hidden address, and a profile's own menu with the
// line under its limits (quiet, lit). The sketch's five accounts, as the widget's pictures have them.
@MainActor func capmenuRenders() {
    var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
    let gb = Locale(identifier: "en_GB")
    let now = utc.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 3))!
    func at(_ h: Double) -> Date { now.addingTimeInterval(h * 3600) }
    func acct(_ n: Int) -> String { String(format: "00000000-0000-4000-8000-%012d", n) }
    let ultra = "default_claude_max_20x", max5 = "default_claude_max_5x"
    func plan(_ name: String, _ tier: String, type: String = "claude_max") -> Capacity.PlanFacts {
        Capacity.PlanFacts(name: name, organizationType: type, organizationTier: tier, billingType: "stripe_subscription", startedAt: at(-24 * 90))
    }
    func stat(_ weekly: Double, resets: Date?, read: Date) -> StatusRecord {
        var s = StatusRecord(state: "ok"); s.weekly = weekly; s.weeklyResets = resets; s.updatedAt = read; return s
    }
    func prof(_ id: String, _ name: String, _ n: Int, _ p: Capacity.PlanFacts?, _ s: StatusRecord?) -> Capacity.ProfileInput {
        Capacity.ProfileInput(id: id, name: name, seat: Seat(account: acct(n), organization: nil), plan: p, status: s?.current(now: now), history: [])
    }
    let read = at(-0.03), wr = at(30), mr = at(84)
    func sketch(_ workName: String = "Work", used: Double = 92, mainUsed: Double = 30) -> [Capacity.ProfileInput] {
        [prof("p-work", workName, 1, plan("Ultra", ultra), stat(used, resets: wr, read: read)),
         prof("p-main", "Main", 2, plan("Ultra", ultra), stat(mainUsed, resets: mr, read: read)),
         prof("p-lab", "Lab", 3, plan("Max", max5), stat(0, resets: at(15), read: read)),
         prof("p-side", "Side", 4, plan("Max", max5), stat(0, resets: nil, read: read)),
         prof("p-test", "Test", 5, plan("Pro", "default_claude_ai", type: "individual"), stat(0, resets: at(56), read: read))]
    }
    func value(_ ins: [Capacity.ProfileInput], below: Int = 30, hides: @escaping (String) -> Bool = { _ in false }) -> CapacityBarValue? {
        var p = CapacityPrefs(); p.menuBarBelow = below
        let m = Capacity.model(ins, prefs: p, now: now, calendar: utc)
        return CapacityBarBuilder.value(m, prefs: p, detail: true, calendar: utc, locale: gb, hides: hides)
    }
    let quiet = value(sketch())!
    // the sketch's lit state: every account red, 7% of an Ultra week left (one Ultra account at 93% used), less than the level (30%)
    let lit = value([prof("p-work", "Work", 1, plan("Ultra", ultra), stat(93, resets: wr, read: read)),
                     prof("p-main", "Main", 2, plan("Ultra", ultra), stat(100, resets: mr, read: read))], below: 30)!
    let allFull = value(sketch(used: 0, mainUsed: 0).map { i in prof(i.id, i.name, Int(i.seat!.account.suffix(2))!, i.plan, stat(0, resets: at(40), read: read)) })!
    let nothing = value([prof("p-a", "Work", 1, nil, nil)])!
    var old = quiet; old.oldestRead = at(-0.8)

    /// The item between two profile icons' stand-ins, on a menu bar of the given look.
    func bar(_ v: CapacityBarValue, dark: Bool, name: String) {
        let ns = CapacityBarGlyph.image(v, now: now, dark: dark)
        let barColour = dark ? Color(white: 0.16) : Color(white: 0.93), ink: Color = dark ? .white : .black
        let icon = { (s: String) in
            Text(s).font(.system(size: 11, weight: .semibold)).foregroundStyle(ink)
                .frame(width: 26, height: 18).background(RoundedRectangle(cornerRadius: 4).fill(ink.opacity(0.14)))
        }
        let row = HStack(spacing: 12) { icon("M"); icon("W"); Image(nsImage: ns).renderingMode(.original); Spacer().frame(width: 10)
            Image(systemName: "wifi").foregroundStyle(ink); Text("Fri 11 Dec  03:00").font(.system(size: 12.5)).foregroundStyle(ink) }
            .padding(.horizontal, 14).frame(width: 380, height: 28, alignment: .leading).background(barColour)
            .environment(\.colorScheme, dark ? .dark : .light)
        snapshot(row.padding(8).background(dark ? Color(white: 0.05) : Color(white: 0.78)), name, 396, 44)
    }
    for (n, v) in [("quiet", quiet), ("lit", lit), ("full", allFull), ("nothing", nothing), ("old", old)] {
        bar(v, dark: false, name: "capmenu-bar-\(n)-light"); bar(v, dark: true, name: "capmenu-bar-\(n)-dark")
    }
    /// A menu as macOS draws it: rounded, on a plate, the rows of the item's menu under the hosted view.
    func menu(_ rows: some View, dark: Bool, _ name: String, _ h: CGFloat) {
        let v = rows.padding(.vertical, 6).frame(width: 336, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(dark ? Color(white: 0.2) : Color(white: 0.97)))
            .environment(\.colorScheme, dark ? .dark : .light).padding(12).background(dark ? Color(white: 0.06) : Color(white: 0.8))
        snapshot(v, name, 360, h)
    }
    func itemMenu(_ v: CapacityBarValue, privacy: AddressPrivacy = AddressPrivacy.shared) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            CapacityBarMenuView(value: v, privacy: privacy, now: now).frame(width: CapacityBarMenuView.width, alignment: .leading)
            Divider().padding(.vertical, 5)
            Text("Open the Dashboard").font(.system(size: 13)).padding(.horizontal, 14).padding(.vertical, 3)
            Text("Capacity settings").font(.system(size: 13)).padding(.horizontal, 14).padding(.vertical, 3)
        }
    }
    for dark in [false, true] {
        let l = dark ? "dark" : "light"
        menu(itemMenu(quiet), dark: dark, "capmenu-menu-quiet-\(l)", 330)
        menu(itemMenu(lit), dark: dark, "capmenu-menu-lit-\(l)", 330)
        menu(itemMenu(allFull), dark: dark, "capmenu-menu-full-\(l)", 150)
        menu(itemMenu(nothing), dark: dark, "capmenu-menu-nothing-\(l)", 130)
    }
    // a hidden address: the stand-in, in the menu's words ("hidden" is the setting; a click on it shows the address)
    let named = value(sketch("ann@example.com"), hides: { $0.contains("@") })!
    AddressPrivacy.shared.apply(blur: true)          // (the stand-in reads the one setting, as the profiles' menus do; nothing is written)
    menu(itemMenu(named), dark: false, "capmenu-menu-hidden-light", 330)
    AddressPrivacy.shared.apply(blur: false)
    menu(itemMenu(named, privacy: AddressPrivacy.shared), dark: false, "capmenu-menu-shown-light", 330)
    // one Pro account beside the Ultra comparison: a full Pro week is 10% of an Ultra week, so 5% left is quiet, not lit (the fix of the first review)
    let onePro = value([prof("p-test", "Test", 5, plan("Pro", "default_claude_ai", type: "individual"), stat(50, resets: at(56), read: read))])!
    bar(onePro, dark: false, name: "capmenu-bar-onepro-light"); bar(onePro, dark: true, name: "capmenu-bar-onepro-dark")
    menu(itemMenu(onePro), dark: false, "capmenu-menu-onepro-light", 300)
    // a long revealed address: one line, cut in the middle, at the same height as the hidden one (the stand-in), nothing wider than its room
    let longAddress = "averyveryverylongname@some-long-example-domain-name.example"
    let longNamed = value(sketch(longAddress), hides: { $0.contains("@") })!
    AddressPrivacy.shared.apply(blur: true)
    menu(itemMenu(longNamed), dark: false, "capmenu-menu-longhidden-light", 330)
    AddressPrivacy.shared.apply(blur: false)
    menu(itemMenu(longNamed), dark: false, "capmenu-menu-longshown-light", 330)
    menu(itemMenu(longNamed), dark: true, "capmenu-menu-longshown-dark", 330)
    // a profile's own menu: a few of its rows, then the capacity block, then the rest
    func profileMenu(_ v: CapacityBarValue, dark: Bool, _ name: String) {
        let rows = VStack(alignment: .leading, spacing: 0) {
            Text("Work").font(.system(size: 13, weight: .semibold)).padding(.horizontal, 14).padding(.vertical, 3)
            Text("Session 18% · Week 92%  (sample)").font(.system(size: 11.5)).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.vertical, 3)
            Divider().padding(.vertical, 5)
            CapacityProfileLineView(value: v, privacy: AddressPrivacy.shared, now: now)
            Divider().padding(.vertical, 5)
            Text("Open Claude").font(.system(size: 13)).padding(.horizontal, 14).padding(.vertical, 3)
            Text("Open the Dashboard").font(.system(size: 13)).padding(.horizontal, 14).padding(.vertical, 3)
        }
        menu(rows, dark: dark, name, 210)
    }
    for dark in [false, true] {
        profileMenu(quiet, dark: dark, "capmenu-profile-quiet-\(dark ? "dark" : "light")")
        profileMenu(lit, dark: dark, "capmenu-profile-lit-\(dark ? "dark" : "light")")
    }
}
if ProcessInfo.processInfo.environment["RENDER_ONLY"]?.contains("capmenu-") == true || ProcessInfo.processInfo.environment["CAPMENU_ONLY"] != nil {
    MainActor.assumeIsolated { capmenuRenders() }
}
if ProcessInfo.processInfo.environment["CAPMENU_ONLY"] != nil { print("done"); exit(0) }

// ==================================================================== what used my limit (RENDER_ONLY=limit-; LIMIT_ONLY=1: this alone)
// The pace ticks on the card's bars and the line about the week's newest jump (docs/design/what-used-my-limit-sketch.html, A):
// the 5-hour under pace (a neutral tick short of the end, "≈61% at reset"), the week over pace (the tick at the end in red,
// "100% by …"), no tick while there's no rate yet, the jump line, and the drivers it opens (the popover's content, drawn on its
// own). Std and Silver. Files limit-card-<case>-<face>.png, limit-drivers-<case>.png. Sample names only.
@MainActor func limitRenders() {
    let mo = Seat(account: uuid(51), organization: uuid(91), email: "mo@example.com")
    var e = AccountEntry(id: "lm", name: "Work", label: "WORK", configDir: "~/.claude-limit"); e.seat = mo
    sign(e.configDir, mo)
    let before = Store.load(), styleBefore = DashboardPrefs.shared.cardStyle
    defer { try? Store.save(before); Store.removeStatus(e.id); DashboardPrefs.shared.cardStyle = styleBefore }
    try! Store.save([e])
    DashboardPrefs.shared.cardStyle = .glow
    let now = Date()
    func framed(_ v: some View, _ w: CGFloat, _ f: Face = .std) -> some View {
        let face = FaceTheme.of(f)
        return v.frame(width: w, alignment: .leading).padding(16).background(face.light ? Color(white: 0.84) : Color(white: 0.1))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .environment(\.face, face).environment(\.colorScheme, face.light ? .light : .dark)
    }
    let acts = LauncherActions(open: { _ in }, terminal: { _ in }, logIn: { _ in }, mainScreen: {}, settings: {})
    let jump = JumpMark(from: now.addingTimeInterval(-3 * 3600), to: now.addingTimeInterval(-2 * 3600), fromPercent: 63, toPercent: 78,
                        projects: [JumpShare(name: "atlas", share: 0.62), JumpShare(name: "notes-site", share: 0.38)],
                        models: [JumpShare(name: "Opus 5.5", share: 0.8), JumpShare(name: "Haiku 5.5", share: 0.2)],
                        sessions: 3, replies: 140, tokens: 9_200_000)
    // (case, 5-hour %, its pace, week %, its pace, the jump)
    let cases: [(String, Double, PaceMark?, Double, PaceMark?, JumpMark?)] = [
        ("under", 40, PaceMark(projected: 61), 38, PaceMark(projected: 61), nil),
        ("over", 64, PaceMark(projected: 130, reaches: now.addingTimeInterval(3 * 3600)), 78,
         PaceMark(projected: 128, reaches: now.addingTimeInterval(17 * 3600)), jump),
        ("early", 8, nil, 1, nil, nil),
        ("jump", 41, PaceMark(projected: 55), 78, PaceMark(projected: 72), jump)]
    for (name, five, fivePace, week, weekPace, j) in cases {
        var rec = StatusRecord(state: "ok"); rec.loginEmail = mo.email; rec.numbersOwner = mo.email; rec.expectedEmail = mo.email
        rec.fiveHour = five; rec.fiveHourResets = now.addingTimeInterval(2 * 3600 + 600)
        rec.weekly = week; rec.weeklyResets = now.addingTimeInterval(name == "early" ? 6 * 86400 + 22 * 3600 : 17 * 3600)
        rec.plan = "Team"; rec.updatedAt = now; rec.source = "Anthropic"
        // (a pace is drawn only for the reset it was worked out against)
        func forReset(_ m: PaceMark?, _ r: Date?) -> PaceMark? { m.map { var x = $0; x.resets = r; return x } }
        rec.limitMarks = LimitMarks(at: now, five: forReset(fivePace, rec.fiveHourResets), week: forReset(weekPace, rec.weeklyResets), jump: j)
        rec.resolved = AccountResolver.resolve(e, among: [e], app: .unknown, code: mo, loginEmail: mo.email, names: [:], now: now)
        _ = Store.writeStatus(e.id, rec)
        for f in [Face.std, .silver] {
            snapshot(framed(AccountCard(row: cardRow(e, now: now), actions: acts).frame(width: 340).fixedSize(horizontal: false, vertical: true), 340, f),
                     "limit-card-\(name)-\(f.rawValue)", 372, 520)
        }
        if let j { snapshot(framed(LimitDriversView(info: LimitJumpWords.info(j, now: now)), 332), "limit-drivers-\(name)", 364, 330) }
    }
    // a jump nothing on this Mac ran in, and one while Usage history is off
    var none = jump; none.projects = []; none.models = []; none.sessions = nil
    snapshot(framed(LimitDriversView(info: LimitJumpWords.info(none, now: now)), 332), "limit-drivers-none", 364, 220)
    var off = none; off.historyOff = true
    snapshot(framed(LimitDriversView(info: LimitJumpWords.info(off, now: now)), 332), "limit-drivers-historyoff", 364, 220)
    print("limit: the line while history is off:", LimitJumpWords.info(off, now: now).headline)
    // the usage history's Limit card: the week's jumps, newest first, the first one selected; and while reading, and with none
    func step(_ ago: Double, _ len: Double, _ from: Double, _ to: Double, _ project: String?, _ model: String, _ sessions: Int?, _ tokens: Int) -> LimitStepRow {
        var m = jump
        m.from = now.addingTimeInterval(-ago * 3600); m.to = now.addingTimeInterval((-ago + len) * 3600); m.fromPercent = from; m.toPercent = to
        m.projects = project.map { [JumpShare(name: $0, share: 0.7), JumpShare(name: "notes-site", share: 0.3)] } ?? []
        m.models = project == nil ? [] : [JumpShare(name: model, share: 1)]; m.sessions = sessions; m.tokens = tokens
        let i = LimitJumpWords.info(m, now: now)
        return LimitStepRow(id: "\(Int(ago * 10))", when: i.when, points: "+\(LimitJumpWords.points(m))",
                            summary: project == nil ? "No session on this Mac" : i.headline.components(separatedBy: " · ").dropFirst().joined(separator: " · "),
                            tokens: tokens > 0 ? "≈ \(StatsFormat.tokens(tokens))" : "", info: i)
    }
    let steps = [step(3, 1.2, 63, 78, "atlas", "Opus 5.5", 3, 9_200_000), step(9, 1.8, 51, 63, "atlas", "Opus 5.5", 3, 7_400_000),
                 step(20, 2.7, 42, 51, "billing-api", "Sonnet 5.5", 2, 11_800_000), step(26, 0.7, 36, 42, nil, "", nil, 0)]
    for f in [Face.std, .silver] {
        snapshot(framed(LimitHistoryCard(profile: "Work", profiles: [LimitProfileChoice(id: "a", name: "Work"), LimitProfileChoice(id: "b", name: "Home")],
                                         profileID: "a", rows: steps, selected: steps[0].id, loading: false, select: { _ in }), 760, f),
                 "limit-history-\(f.rawValue)", 792, 420)
    }
    snapshot(framed(LimitHistoryCard(profile: "Work", rows: [], selected: nil, loading: true, select: { _ in }), 760), "limit-history-reading", 792, 140)
    snapshot(framed(LimitHistoryCard(profile: "Work", rows: [], selected: nil, loading: false, select: { _ in }), 760), "limit-history-none", 792, 140)
}
MainActor.assumeIsolated { limitRenders() }
if ProcessInfo.processInfo.environment["LIMIT_ONLY"] != nil { print("done"); exit(0) }

// ==================================================================== the switch atlas (ATLAS_SWITCH=1)
// Every state of a switch from the account in use to a standby one, on every surface, drawn by the app's own views: each
// state is set up through the app's own paths (the profile's record answered by AccountResolver through resolveNow, the
// runner's phases, the engine's real plan, move, receipt and Undo, FolderRules' noting and linkReached), then each surface
// is drawn from it as the app builds it. Files atlas-<row>-<column>-std.png (Std only); Checks/render/atlas.py composes them
// into one page. Sample data only: profile Main on ann@ (the Claude app and Claude Code), ben@ on standby; Work on cat@.

/// A menu as the app builds it (its NSMenuItems), drawn as its words: separators as lines, a submenu's items indented
/// under it (the ticked one with ✓), disabled items grey, the lit lamp as a green dot. The menu itself (an NSMenu) can't be
/// drawn off screen.
struct AtlasMenu: View {
    struct Row { var text: String; var sep = false; var on = true; var indent = false; var bold = false; var lamp = false; var tick = false }
    let rows: [Row]
    init(_ items: [NSMenuItem]) {
        var out: [Row] = []
        for i in items {
            if i.isSeparatorItem { out.append(Row(text: "", sep: true)); continue }
            // (a full limit's crimson line drawn bold and red; the profile's light as a lamp; the account in use ticked)
            let crimson = i.attributedTitle.map { $0.length > 0 && $0.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == Painter.crimson } ?? false
            out.append(Row(text: i.title + (i.submenu == nil ? "" : "  ›"), on: i.isEnabled, indent: i.state == .on, bold: crimson,
                           lamp: i.image != nil, tick: i.state == .on))
            for s in i.submenu?.items ?? [] {
                out.append(s.isSeparatorItem ? Row(text: "", sep: true)
                           : Row(text: s.title, on: s.isEnabled, indent: true, tick: s.state == .on))
            }
        }
        rows = out
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                if r.sep { Rectangle().fill(Color(white: 0.32)).frame(height: 1).padding(.vertical, 3) }
                else {
                    HStack(spacing: 5) {
                        if r.indent { Text(r.tick ? "✓" : " ").frame(width: 22, alignment: .trailing) }
                        if r.lamp { Circle().fill(Color.green).frame(width: 8, height: 8) }
                        Text(r.text).font(.system(size: 13, weight: r.bold ? .semibold : .regular))
                            .foregroundStyle(r.bold ? Color(red: 0.92, green: 0.27, blue: 0.36) : r.on ? Color.white : Color(white: 0.55))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(10).frame(width: 340, alignment: .leading)
        .background(Color(white: 0.19)).clipShape(RoundedRectangle(cornerRadius: 9))
    }
}

@MainActor func atlasSwitch() {
    // never a real `claude`: nothing here may open Terminal or sign in (the runner's start is only reached for a gone folder)
    ClaudeLocator.current = ClaudeLocator.Lookup(candidates: { [] }, npmPrefix: { nil }, shell: { nil }, appCopy: { nil })
    func aseat(_ n: Int, _ email: String) -> Seat { Seat(account: uuid(n), organization: uuid(n + 40), email: email) }
    let ann = aseat(11, "ann@example.com"), ben = aseat(12, "ben@example.com"), cat = aseat(13, "cat@example.com"), dan = aseat(14, "dan@example.com")
    let codeA = "~/.claude-ann", codeW = "~/.claude-cat"
    let wdTilde = "~/Library/Application Support/Claude-atlas"
    let wdA = expand(wdTilde)
    let backups = URL(fileURLWithPath: home + "/atlas-backups")
    /// A new file each time (a new inode), so no memo keyed by size, time and inode keeps the account before.
    func signNew(_ dir: String, _ s: Seat) { try? fm.removeItem(atPath: expand(dir) + "/.claude.json"); sign(dir, s) }
    func appOn(_ s: Seat) {
        let f = "\(wdA)/config.json"
        try? fm.removeItem(atPath: f)
        try! JSONSerialization.data(withJSONObject: ["lastKnownAccountUuid": s.account]).write(to: URL(fileURLWithPath: f))
    }
    let benStandby = StandbyAccount(email: ben.email!, seat: ben, id: "kb", plan: "Ultra", lastInUse: Date().addingTimeInterval(-3 * 86400),
                                    lastWeek: 12, lastWeekResets: Date().addingTimeInterval(4 * 86400))
    var main0 = AccountEntry(id: "main", name: "Main", label: "MAIN", configDir: codeA); main0.seat = ann
    main0.desktop = .separate; main0.desktopDataDir = wdTilde; main0.standby = [benStandby]
    var work0 = AccountEntry(id: "work", name: "Work", label: "WORK", configDir: codeW); work0.seat = cat; work0.claudeWindow = false
    try! Store.save([main0, work0])
    let model = SettingsModel()
    model.accounts = [main0, work0]
    let r = model.runner(of: "main")
    let acts = LauncherActions(open: { _ in }, terminal: { _ in }, logIn: { _ in }, mainScreen: {}, settings: {})
    let noop = DetailsActions(openClaude: {}, refresh: {}, settings: {}, logIn: {})
    let face = FaceTheme.of(.std)
    func framed(_ v: some View, _ w: CGFloat) -> some View {
        v.environment(\.settingsColumnWidth, w).frame(width: w, alignment: .leading).padding(16).background(Color(white: 0.1))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)    // drawn from the top; trim.py crops the rest
            .environment(\.face, face).environment(\.colorScheme, .dark)
    }
    /// The agent's read: the numbers of the account Claude Code is on, then the record answered again (resolveNow).
    func read(_ email: String, week: Double, resetsIn: Double = 2 * 86400) {
        status("main", email, week: week, fable: 40, resetsIn: resetsIn)
        model.resolveNow("main")
    }
    /// What the folder is signed in to now, read as the app reads it.
    let signedIn: (String) -> Seat? = { Account.signedInSeat(configDir: $0) }
    /// As the runner's end does for an account reached or another one: the move linked when the folder is on the account it
    /// went to (linkReached), the profiles follow their folders (FolderRules.noteAccounts), the record answered again.
    func noteFolder() {
        SwitchEngine.linkReached(model.accounts, signedIn: signedIn)
        model.accounts = FolderRules.noteAccounts(model.accounts, signedIn: signedIn)
        try? Store.save(model.accounts)
        model.resolveNow("main")
    }
    /// Before every row: Main on ann (the Claude app and Claude Code), ben on standby, 6 Code-tab sessions and 2 scheduled
    /// tasks in the window's folder under ann, no switch made yet, ann's week at 40%.
    func base() {
        r.reset()
        for p in [wdA, expand(codeA), expand(codeW), backups.path, SwitchLedger.root.path] { try? fm.removeItem(atPath: p) }
        let src = SwitchLedger.scopeDir(wdA, SeatID(ann))
        try! fm.createDirectory(atPath: src, withIntermediateDirectories: true)
        for i in 0..<6 { fm.createFile(atPath: "\(src)/local_\(uuid(80 + i)).json", contents: Data(#"{"isArchived":false}"#.utf8)) }
        fm.createFile(atPath: "\(src)/scheduled-tasks.json", contents: Data(#"{"scheduledTasks":[{"id":"t1"},{"id":"t2"}]}"#.utf8))
        signNew(codeA, ann); signNew(codeW, cat); appOn(ann)
        model.accounts = [main0, work0]
        try! Store.save([main0, work0])
        r.reset()
        r.preview(.ready, goal: nil, target: benStandby)
        read(ann.email!, week: 40)
    }
    let goal = SwitchRunner.Goal(standby: "kb", wantedSeat: ben, wantedEmail: ben.email!, from: ann, started: Date().addingTimeInterval(-75))
    func plan() -> SwitchPlan? {
        if case .success(let p) = SwitchEngine.plan(model.accounts[0], standby: benStandby, owned: []) { return p }
        print("atlas: no plan"); return nil
    }
    /// The engine's real move (a backup first, then the sessions and tasks), with the window "closed" for `closedFor` asks
    /// (nil: all of them): the receipt it leaves.
    func move(closedFor: Int? = nil) -> SwitchReceipt? {
        guard let p = plan() else { return nil }
        var asked = 0
        do { try SwitchEngine.run(p, windowClosed: { asked += 1; return closedFor.map { asked <= $0 } ?? true }, backups: backups) }
        catch { print("atlas: the move stopped: \(error)") }
        return SwitchLedger.receipts(profile: "main").first
    }

    // ---- the surfaces, each as the app builds it from the state as it stands
    func draw(_ row: String, page: Bool, alert: (title: String, body: String, buttons: [String])? = nil) {
        let now = Date()
        let e = model.accounts[0]
        // the menu bar icon's menu (MenuBarItems: the agent's Profile, then menuNeedsUpdate's items)
        let p = MenuBarItems.Profile(show: ProfileShow.load(e, now: now))
        // (the menu as menuNeedsUpdate builds it, under its row: the hosted MenuBarRow is drawn on its own above)
        let mbMenu = NSMenu(title: e.id)
        MenuBarItems(profiles: { [p] }, refresh: { _ in }).menuNeedsUpdate(mbMenu)
        let mb = Array(mbMenu.items.dropFirst())
        let menuBar = VStack(alignment: .leading, spacing: 6) {
            MenuBarRow(profile: p, now: now).frame(width: 340).background(Color(white: 0.19)).clipShape(RoundedRectangle(cornerRadius: 9))
            AtlasMenu(mb)
        }
        snapshot(framed(menuBar, 460), "atlas-\(row)-menubar-std", 492, 1400)

        // the Dock icon (its face), its menu and its usage panel, as they are drawn from the profile's one value
        // (DockIconPanel: model(), profileMenu(), detailsInfo())
        let dockApp = DockIconPanel(e); dockApp.show = ProfileShow.load(e, now: now)
        let tile = dockApp.model(), panel = dockApp.detailsInfo()
        let dock = VStack(alignment: .leading, spacing: 10) {
            Image(nsImage: Painter.image(tile, pixels: 128)).resizable().frame(width: 96, height: 96)
            AtlasMenu(dockApp.profileMenu().items)
            DetailsView(info: panel, actions: noop).fixedSize()       // the panel at its own size, as it opens by the Dock
        }
        snapshot(framed(dock, 520), "atlas-\(row)-dock-std", 552, 2000)

        // the dashboard card at its own height; Settings ▸ the profile from the top through its Sessions card (Profile,
        // Claude Code with the accounts, Sessions with a stopped switch's Undo and Leave it as it is)
        snapshot(framed(AccountCard(row: cardRow(e), actions: acts).frame(width: 460)
                            .fixedSize(horizontal: false, vertical: true), 460),
                 "atlas-\(row)-card-std", 492, 1000)
        snapshot(framed(AccountSettings(entry: .constant(e), model: model, width: 460).frame(height: 1180, alignment: .top).clipped(), 460),
                 "atlas-\(row)-settings-std", 492, 1300)
        if page {
            let target = e.standby.first { $0.id == "kb" } ?? benStandby
            snapshot(framed(SwitchPage(entry: e, standby: target, model: model, runner: r, width: 708), 708), "atlas-\(row)-switch-std", 740, 2400)
        }
        if let a = alert {
            let note = VStack(alignment: .leading, spacing: 5) {
                Text("cl_audit").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(white: 0.6))
                Text(a.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
                Text(a.body).font(.system(size: 13)).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    ForEach(a.buttons, id: \.self) { b in
                        Text(b).font(.system(size: 12, weight: .medium)).foregroundStyle(.white).padding(.horizontal, 12).padding(.vertical, 5)
                            .background(Color(white: 0.32)).clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                }.padding(.top, 4)
            }
            .padding(14).frame(width: 360, alignment: .leading).background(Color(white: 0.22)).clipShape(RoundedRectangle(cornerRadius: 14))
            snapshot(framed(note, 460), "atlas-\(row)-alert-std", 492, 500)
        }
    }

    // 01 before: ann in use (the Claude app and Claude Code), ben on standby
    base()
    draw("01", page: false)
    // 02 ann's week full: the agent's full-limit alert (Reader.checkThresholds' words), ben offered first everywhere
    read(ann.email!, week: 100, resetsIn: 7 * 3600)
    if let st = Store.status(for: model.accounts[0]), let resets = st.weeklyResets {
        let e = model.accounts[0]
        let back = "Back \(UsageReader.backWords(resets)), in \(TimeWords.countdown(resets))"
        let offer = SwitchOffer.fullOffer(for: e)             // (the alert's one offer, Reader.checkThresholds)
        let body = SwitchWords.alertLine(offer, accounts: e.standby.count).map { "\(back). \($0)" } ?? back
        draw("02", page: true, alert: ("Claude \(e.name): weekly limit full", body, offer == nil ? [] : [SwitchWords.button]))
    }
    // 03 the Switch page open: now ann, to ben (the week back to where it was, so the row shows the page, not the limit)
    read(ann.email!, week: 40)
    r.preview(.ready, goal: nil, target: benStandby)
    draw("03", page: true)
    // 04 switching: a the window closing, b the move, c the sign-in waited for (the move made for real: its receipt)
    let p4 = plan()
    r.preview(.closing, goal: goal, target: benStandby, planned: p4)
    draw("04a", page: true)
    r.preview(.moving, goal: goal, target: benStandby, planned: p4)
    draw("04b", page: true)
    let moved = move()
    r.preview(.waiting, goal: goal, target: benStandby, planned: p4, receipt: moved, seen: ann)
    let w = SwitchWaiting.words(profile: model.accounts[0].name, phase: .waiting)
    draw("04c", page: true, alert: w.map { ($0.title, $0.body, [SwitchWaiting.showButton, SwitchWaiting.cancelButton]) })
    // 05 done: Claude Code signed in as ben, the Claude app still on ann (after the agent's next read: ben's numbers)
    signNew(codeA, ben)
    noteFolder()
    read(ben.email!, week: 12, resetsIn: 4 * 86400)
    r.preview(.reached, goal: goal, target: benStandby, planned: p4, receipt: moved.flatMap { SwitchLedger.store.load($0.id) }, seen: ben)
    draw("05", page: true)
    // 06 the Claude app signed in to ben too: ben in use, ann on standby
    appOn(ben)
    model.resolveNow("main")
    draw("06", page: true)
    // 07 the sign-in landed on another account (dan, no profile's): the profile follows the folder
    base()
    let p7 = plan()
    let moved7 = move()
    signNew(codeA, dan)
    noteFolder()
    read(dan.email!, week: 55, resetsIn: 5 * 86400)
    r.preview(.other(dan.email!), goal: goal, target: benStandby, planned: p7, receipt: moved7.flatMap { SwitchLedger.store.load($0.id) }, seen: dan)
    draw("07", page: true)
    // 08 timed out: the sessions moved, no sign-in in 10 minutes (the folder still on ann)
    base()
    let p8 = plan()
    let moved8 = move()
    let late = SwitchRunner.Goal(standby: "kb", wantedSeat: ben, wantedEmail: ben.email!, from: ann, started: Date().addingTimeInterval(-11 * 60))
    r.preview(.timedOut, goal: late, target: benStandby, planned: p8, receipt: moved8, seen: ann)
    draw("08", page: true)
    // 09 stopped part way: the window opened during the move, after the scheduled tasks (they go first) and a session (the
    // engine stops; its receipt is open)
    base()
    let p9 = plan()
    let stopped = move(closedFor: 4)
    r.preview(.failed(SwitchError.windowOpen.description), goal: goal, target: benStandby, planned: p9, receipt: stopped, failedAt: .move)
    draw("09", page: true)
    // 10 partly undone: one moved session changed since, so Undo leaves it (the runner's words for it), the rest back;
    // the Sessions card offers Undo again and Leave it as it is
    if let s = stopped, let placed = s.steps.first(where: { $0.kind == .entry && $0.done }) {
        fm.createFile(atPath: placed.path, contents: Data(#"{"isArchived":false,"title":"changed"}"#.utf8))
        do {
            let back = try SwitchEngine.undo(s.id, windowClosed: { true })
            r.preview(back.undone != nil ? .undone : .failed(SwitchRunner.partlyWords(back)), goal: goal, target: benStandby, planned: p9,
                      receipt: back, failedAt: .move)
        } catch { print("atlas: undo: \(error)") }
    } else { print("atlas: row 9 left no moved session") }
    draw("10", page: true)
    // 11 the folder gone: the runner's own start refuses before anything
    base()
    try? fm.removeItem(atPath: expand(codeA))
    r.reset()
    if ClaudeCLI.goneLine(codeA) != nil { r.start(benStandby) } else { print("atlas: the folder isn't gone; start not called") }
    draw("11", page: true)
    // 12 cancelled before starting: Cancel while the window was asked to close (the runner's own cancel), nothing moved
    base()
    r.preview(.closing, goal: goal, target: benStandby, planned: plan())
    r.cancel()
    draw("12", page: true)
}

/// How a view lays out in `width`: its own width with no limit (what ViewThatFits measures each of its choices by) and the
/// size it takes when offered `width` (wider than `width`: something in it runs past).
struct WidthProbe: Layout {
    let width: CGFloat
    let seen: (CGFloat, CGSize) -> Void
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let s = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil))
        seen(subviews[0].sizeThatFits(.unspecified).width, s)
        return s
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(width: width, height: nil))
    }
}
@MainActor func measured(_ v: some View, in width: CGFloat) -> (own: CGFloat, taken: CGSize) {
    var own: CGFloat = 0, taken = CGSize.zero
    let host = NSHostingView(rootView: WidthProbe(width: width, seen: { own = $0; taken = $1 }) { v })
    host.frame = NSRect(x: 0, y: 0, width: width + 400, height: 200)
    host.layoutSubtreeIfNeeded()
    return (own, taken)
}

// ==================================================================== a profile's own light (PROFILE_LED_ONLY=1: this alone)
// The Settings tile bar (Main orange selected, Work teal, Studio pink, Lab with its Dock icon by usage: unlit) and the dashboard
// card's name line, on Std and Silver; the lime case: a lime profile's light above the in-use green lamp. pl-*.png.
MainActor.assumeIsolated {
    func ledProfile(_ id: String, _ name: String, accent: TileColor?, color: TileColor = .orange, dir: String? = nil) -> AccountEntry {
        var e = AccountEntry(id: id, name: name, label: name.uppercased(), configDir: dir ?? "~/.claude-\(id)")
        e.accent = accent; e.color = color
        return e
    }
    let mainP = ledProfile("ledmain", "Main", accent: .orange), workP = ledProfile("ledwork", "Work", accent: .teal)
    let studioP = ledProfile("ledstudio", "Studio", accent: .pink), labP = ledProfile("ledlab", "Lab", accent: nil, color: .usage)
    // the lime case on the render world's own signed-in profile (its record names the account in use: the green lamp)
    let limeP = ledProfile("main", "Lime", accent: .lime, dir: "~/.claude")
    let model = SettingsModel()
    let ledActs = LauncherActions(open: { _ in }, terminal: { _ in }, logIn: { _ in }, mainScreen: {}, settings: {})
    for f in [Face.std, .silver] {
        let face = FaceTheme.of(f)
        func framedL(_ v: some View, _ w: CGFloat) -> some View {
            v.frame(width: w, alignment: .leading).padding(16).background(face.light ? Color(white: 0.86) : Color(white: 0.1))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .environment(\.face, face).environment(\.colorScheme, face.light ? .light : .dark)
        }
        model.accounts = [mainP, workP, studioP, labP]; model.selection = mainP.id
        snapshot(framedL(ProfileTiles(model: model), 900), "pl-tiles-\(f.rawValue)", 932, 110)
        for p in [mainP, labP, limeP] {
            snapshot(framedL(AccountCard(row: cardRow(p), actions: ledActs), 460), "pl-card-\(p.name.lowercased())-\(f.rawValue)", 492, 420)
        }
        model.accounts = [limeP]; model.selection = nil
        snapshot(framedL(ProfileTiles(model: model), 300), "pl-tiles-lime-\(f.rawValue)", 332, 110)
        // the dashboard's top strip (every profile shown: latched keys, the strip in the profile's colour, dark for one with
        // none) and the charts' legend with two profiles with no colour of their own (each keyed by its grey)
        let lab2 = ledProfile("ledlab2", "Lab 2", accent: nil, color: .graphite)
        let strip = [mainP, workP, studioP, labP, lab2]
        let lm = LauncherModel()                    // (its hidden set: none in the throwaway home's preferences)
        lm.rows = strip.map { cardRow($0) }
        snapshot(framedL(AccountChips(model: lm, moveProfile: { _ in }), 620), "pl-chips-\(f.rawValue)", 652, 70)
        // a key mid-drag: Work picked up and moved right past Studio (lifted, the others aside, the lit socket where it lands)
        AccountChips.renderDrag = ProfileDrag(id: workP.id, offset: CGSize(width: 70, height: 2))
        snapshot(framedL(AccountChips(model: lm, moveProfile: { _ in }), 620), "pl-chips-drag-\(f.rawValue)", 652, 70)
        AccountChips.renderDrag = nil
        // the narrow window's strip on its own row (the window's least width, 940, less its margins) with five profiles
        // with long names: the keys, the display and the refresh key all inside the strip
        let long = [ledProfile("lnresearch", "Research Lab", accent: .teal), ledProfile("lnclient", "Client Studio", accent: .pink),
                    ledProfile("lnconsult", "Consulting Work", accent: nil, color: .usage),
                    ledProfile("lnpersonal", "Personal Projects", accent: .lime),
                    ledProfile("lnweekend", "Weekend Experiments", accent: nil, color: .graphite)]
        let ln = LauncherModel()
        ln.rows = long.map { cardRow($0) }
        snapshot(framedL(TopStrip(model: ln, dashboard: true, fill: true, refresh: {}, moveProfile: { _ in }), 908),
                 "pl-strip-narrow-long-\(f.rawValue)", 940, 70)
        // inside the strip: the row (keys, display, refresh key) takes no more than the 908 it's offered, and a key cut
        // short is exactly as wide as its place (a key that doesn't shrink: its own width, as before)
        let narrow = measured(TopStrip(model: ln, dashboard: true, fill: true, refresh: {}, moveProfile: { _ in }), in: 908)
        let wide = measured(TopStrip(model: ln, dashboard: true, refresh: {}, moveProfile: { _ in }), in: 908)
        let short = measured(TopStrip(model: lm, dashboard: true, refresh: {}, moveProfile: { _ in }), in: 908)
        let cut = [80, 140].map { w in measured(KeyLook(height: TopStrip.height, hPad: 11, squeeze: true) { Text("Weekend Experiments") }, in: w).taken.width }
        let whole = measured(KeyLook(height: TopStrip.height, hPad: 11) { Text("Weekend Experiments") }, in: 80)
        print("strip \(f.rawValue): own width \(wide.own) (long names), \(short.own) (short); in the narrow row \(narrow.taken.width) of 908;",
              "a key cut short in 80, 140: \(cut); one that doesn't shrink: \(whole.taken.width) (own \(whole.own))")
        guard narrow.taken.width <= 908.5, abs(cut[0] - 80) < 0.5, abs(cut[1] - 140) < 0.5, abs(whole.taken.width - whole.own) < 0.5 else {
            print("strip: FAIL the narrow strip's keys, display or refresh key run past it"); exit(1)
        }
        let greys = ProfileLED.series(strip, among: strip)
        snapshot(framedL(StatsLegend(profiles: StatsSection.profiles(strip, series: greys)), 620), "pl-legend-\(f.rawValue)", 652, 60)
    }
}
if ProcessInfo.processInfo.environment["PROFILE_LED_ONLY"] != nil { print("done"); exit(0) }

// ==================================================================== the dashboard card's chips keep their well (CHIPWELL_ONLY=1: this alone)
// CLAUDE WINDOW and DOCK ICON each sit in a recess of the card (face.win through faceWindow). A recess has to read as one:
// in a dark face (Std, Black) its inside is darker than the card's own surface around it, in a light face (Silver) a lighter
// window. The pixel colour of a clean spot inside the first chip (between its title and its switch) is compared with the
// card's surface just left of the chips, on the same rows. A well that is missing, or drawn so weakly that it is the
// card's own surface (the light lip under the well showing through its translucent fill, which made Black's chips a touch
// lighter than the card), reads about 1.0 and fails. Pictures chipwell-<face>.png.
@MainActor func chipWellCheck() {
    let e = AccountEntry(id: "chipwell", name: "Main", label: "MAIN", configDir: "~/.claude-chipwell")
    let acts = LauncherActions(open: { _ in }, terminal: { _ in }, logIn: { _ in }, mainScreen: {}, settings: {})
    var bad: [String] = []
    for f in [Face.std, .black, .silver] {
        let face = FaceTheme.of(f)
        // the chips row in a card's plate, as the dashboard card builds it: 15 pt of plate around, 460 wide, the chips side by side
        let view = ProfileControls(row: cardRow(e), actions: acts)
            .module(padding: 15).frame(width: 460)
            .padding(16).background(face.light ? Color(white: 0.86) : Color(white: 0.1))
            .environment(\.face, face).environment(\.colorScheme, face.light ? .light : .dark)
        _ = NSApplication.shared
        let host = NSHostingView(rootView: watched(view, "chipwell-\(f.rawValue)"))
        host.frame = NSRect(x: 0, y: 0, width: 492, height: 120)
        let win = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        win.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { bad.append("\(f.rawValue): no picture"); continue }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out + "/chipwell-\(f.rawValue).png"))
        print("chipwell-\(f.rawValue)")
        // the picture's points: the plate is at 16, its chips from 31 (the first one 212 wide, 40 tall at least, from y 31); the
        // first chip's title ends near 125 and its switch starts near 190 (Std's 8.5 pt print), so 140…180 is clean inside it
        let k = rep.pixelsWide / 492
        func mean(_ x0: Int, _ x1: Int, _ y0: Int, _ y1: Int) -> Double {
            var sum = 0.0, n = 0.0
            for x in (x0 * k)..<(x1 * k) { for y in (y0 * k)..<(y1 * k) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                sum += Double(c.redComponent + c.greenComponent + c.blueComponent) / 3 * 255; n += 1
            } }
            return n > 0 ? sum / n : 0
        }
        let inside = mean(140, 180, 40, 62), card = mean(20, 28, 40, 62)      // (the plate 4…12 pt left of the chips, same rows)
        let ratio = inside / max(card, 1)
        print(String(format: "chipwell %@: card %.1f, inside the chip %.1f, ratio %.2f", f.rawValue, card, inside, ratio))
        if card < 5 { bad.append("\(f.rawValue): no card surface found (card \(card))") }
        else if face.light ? ratio < 1.06 : ratio > 0.92 {
            bad.append("\(f.rawValue): the chip's inside (\(String(format: "%.1f", inside))) is \(String(format: "%.2f", ratio)) of the card's surface (\(String(format: "%.1f", card))), the well is gone (a dark face needs at most 0.92, a light one at least 1.06)")
        }
        // the lip: the 1 pt row just under the chip's bottom edge is the well's light lip (the well's shape lowered by 1 pt, only
        // what sticks out below it), lighter than the card's surface beside it on the same row. Std and Black's old lip read about
        // 1.28 and 1.5 of the card, Silver's 1.17 (1.26, 1.33 and 1.10 as this window averages them); a lip cut away (a mask that stops at the well's frame) reads 1.0 or less.
        let chipBottom = 31 + Int(measured(ProfileControls(row: cardRow(e), actions: acts), in: 430).taken.height.rounded())
        let lip = mean(140, 180, chipBottom, chipBottom + 1), plate = mean(20, 28, chipBottom, chipBottom + 1)
        print(String(format: "chipwell %@: lip row (y %d) %.1f, the card beside it %.1f, ratio %.2f", f.rawValue, chipBottom, lip, plate, lip / max(plate, 1)))
        if lip / max(plate, 1) < 1.05 {
            bad.append("\(f.rawValue): the row under the chip (\(String(format: "%.1f", lip))) is \(String(format: "%.2f", lip / max(plate, 1))) of the card's surface beside it (\(String(format: "%.1f", plate))): the well's light lip is gone (at least 1.05)")
        }
    }
    for b in bad { print("chipwell: FAIL \(b)") }
    if !bad.isEmpty { exit(1) }
}
MainActor.assumeIsolated { chipWellCheck() }

if ProcessInfo.processInfo.environment["ATLAS_SWITCH"] != nil {
    MainActor.assumeIsolated { atlasSwitch() }
    print("done"); exit(0)
}

// ==================================================================== the split (SPLIT_ONLY=1, B8)
// The Claude app on pat@, Claude Code on mo@ with mo's week full: the Main card, the Dock icon with its panel and the menu
// bar strip with its row, drawn from the records as the app keeps them (the headline one, and Claude Code's own for its
// labelled line). Std, 340, 460 and 708. Files split-<surface>-std-w<width>.png.
@MainActor func splitRenders() {
    let pat = Seat(account: uuid(31), organization: uuid(71), email: "pat@example.com")
    let mo = Seat(account: uuid(32), organization: uuid(72), email: "mo@example.com")
    var e = AccountEntry(id: "main", name: "Main", label: "MAIN", configDir: "~/.claude-split"); e.seat = mo
    e.desktop = .separate; e.desktopDataDir = "~/Library/Application Support/Claude-split"
    e.standby = [StandbyAccount(email: pat.email!, seat: pat, id: "kp", plan: "Max", lastInUse: Date().addingTimeInterval(-86400))]
    sign(e.configDir, mo)
    try? fm.createDirectory(atPath: expand(e.desktopDataDir), withIntermediateDirectories: true)
    try! JSONSerialization.data(withJSONObject: ["lastKnownAccountUuid": pat.account]).write(to: URL(fileURLWithPath: expand(e.desktopDataDir) + "/config.json"))
    try! Store.save([e])
    let now = Date()
    var rec = StatusRecord(state: "ok"); rec.loginEmail = mo.email; rec.numbersOwner = mo.email; rec.expectedEmail = mo.email
    rec.weekly = 100; rec.weeklyResets = now.addingTimeInterval(41 * 3600); rec.noFiveHour = true; rec.plan = "Ultra"; rec.updatedAt = now
    rec.source = "Anthropic"
    rec.resolved = AccountResolver.resolve(e, among: [e], app: AppSignIn.cached(for: e), code: mo, loginEmail: mo.email, names: [:], now: now)
    _ = Store.writeStatus("main", rec)
    let head = Store.status(for: e), own = Store.status(for: e, headline: false)
    print("split:", ProfileShow.load(e, now: now).display.split != nil ? "yes" : "NO (the app's account wasn't read)")
    let face = FaceTheme.of(.std)
    func framed(_ v: some View, _ w: CGFloat) -> some View {
        v.environment(\.settingsColumnWidth, w).frame(width: w, alignment: .leading).padding(16).background(Color(white: 0.1))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .environment(\.face, face).environment(\.colorScheme, .dark)
    }
    let acts = LauncherActions(open: { _ in }, terminal: { _ in }, logIn: { _ in }, mainScreen: {}, settings: {})
    // the Dock icon's face and panel, and the menu bar's item, as the apps draw them from the one value (ProfileShow)
    let show = ProfileShow.load(e, now: now)
    let dockApp = DockIconPanel(e); dockApp.show = show
    let tile = dockApp.model(), panel = dockApp.detailsInfo()
    let profileItem = MenuBarItems.Profile(show: show)
    let glyph = MenuBarGlyph(look: e.menuBarLook, item: MenuBarItems.item(profileItem, now: now)).image(dark: true)
    for w in [CGFloat(340), 460, 708] {
        snapshot(framed(AccountCard(row: cardRow(e, now: now), actions: acts).frame(width: min(w, 460))
                            .fixedSize(horizontal: false, vertical: true), w), "split-card-std-w\(Int(w))", w + 32, 1000)
        let dock = VStack(alignment: .leading, spacing: 10) {
            Image(nsImage: Painter.image(tile, pixels: 128)).resizable().frame(width: 96, height: 96)
            DetailsView(info: panel, actions: DetailsActions(openClaude: {}, refresh: {}, settings: {}, logIn: {})).fixedSize()
        }
        snapshot(framed(dock, w), "split-dock-std-w\(Int(w))", w + 32, 1400)
        let bar = VStack(alignment: .leading, spacing: 10) {
            Image(nsImage: glyph).padding(6).background(Color(white: 0.25)).clipShape(RoundedRectangle(cornerRadius: 5))
            MenuBarRow(profile: profileItem, now: now).frame(width: min(w, 320))
        }
        snapshot(framed(bar, w), "split-menubar-std-w\(Int(w))", w + 32, 600)
    }
    // the split as a switch waiting for the Claude app: the newest switch went from pat to mo (linked), the app still on
    // pat: the switched line, no key
    var moved = SwitchReceipt(id: SwitchLedger.receiptID(now, "main"), profile: "main", standby: "km", dataDir: "/x",
                              from: SeatID(pat), to: SeatID(mo), started: now.addingTimeInterval(-600))
    moved.steps = [SwitchReceipt.Step(kind: .entry, path: "/x/a", sha: nil, parked: nil, original: nil, done: true)]
    moved.linked = now.addingTimeInterval(-300)
    rec.resolved = AccountResolver.resolve(e, among: [e], app: AppSignIn.cached(for: e), code: mo, loginEmail: mo.email, names: [:],
                                           newestSwitch: moved, now: now)
    _ = Store.writeStatus("main", rec)
    print("switched:", ProfileShow.load(e, now: now).display.split?.switchWaits == true ? "yes" : "NO")
    snapshot(framed(AccountCard(row: cardRow(e, now: now), actions: acts)
                        .frame(width: 460).fixedSize(horizontal: false, vertical: true), 460), "split-card-switched-std-w460", 492, 1000)
    // signed out, the last reading's account (mo) kept: the card says Terminal is signed out, never "signed in to mo"
    var signedOut = rec; signedOut.state = "noLogin"
    // (the sign-in gone: its last reading is no verified word, cl_kit's rule)
    signedOut.resolved = AccountResolver.resolve(e, among: [e], app: AppSignIn.cached(for: e), code: nil, loginEmail: mo.email, readingVerified: false,
                                                 names: [:], now: now)
    _ = Store.writeStatus("main", signedOut)
    let outShow = ProfileShow.load(e, now: now)
    print("signed out:", outShow.display.split != nil ? "split kept" : "no split", "| notice:", UsageNotice.of(cardRow(e, now: now))?.heading ?? "none",
          "| line:", outShow.lineWords(short: false) ?? "none", "| age line:", outShow.noNumbersWords ?? "Reading usage…")
    snapshot(framed(AccountCard(row: cardRow(e, now: now), actions: acts)
                        .frame(width: 460).fixedSize(horizontal: false, vertical: true), 460), "split-card-signedout-std-w460", 492, 1000)
    // a split never read yet: the Dock panel's age line says the numbers aren't this account's, never "Reading usage…" for good
    var unread = rec; unread.updatedAt = nil; unread.weekly = nil; unread.weeklyResets = nil; unread.loginEmail = nil; unread.numbersOwner = nil
    unread.resolved = AccountResolver.resolve(e, among: [e], app: AppSignIn.cached(for: e), code: mo, loginEmail: nil, names: [:], now: now)
    _ = Store.writeStatus("main", unread)
    let unreadApp = DockIconPanel(e); unreadApp.show = ProfileShow.load(e, now: now)
    let unreadPanel = unreadApp.detailsInfo()
    print("split never read:", unreadApp.show?.display.split != nil ? "split" : "no split", "| age line:", unreadPanel.noNumbers ?? "Reading usage…")
    snapshot(framed(DetailsView(info: unreadPanel, actions: DetailsActions(openClaude: {}, refresh: {}, settings: {}, logIn: {})).fixedSize(), 340),
             "split-dock-unread-std-w340", 372, 1400)
}

if ProcessInfo.processInfo.environment["SPLIT_ONLY"] != nil {
    MainActor.assumeIsolated { splitRenders() }
    print("done"); exit(0)
}

// ==================================================================== two names (RENDER_ONLY=twonames-)
// The split by hand in the two names, the Claude app and Terminal: Main's Claude app on wu@, Terminal on zedekiah@, ines@ on
// standby. Settings ▸ Main ▸ ACCOUNTS and FOLDER with both rows in one amber band (std, 460 and 708), the dashboard card,
// the menu bar row and the Dock panel with the amber line (460), and the normal state (460). Files
// twonames-<surface>-std-w<width>.png. Sample addresses only.
@MainActor func twoNamesRenders() {
    let wu = Seat(account: uuid(36), organization: uuid(76), email: "wu@example.com")
    let zed = Seat(account: uuid(37), organization: uuid(77), email: "zedekiah@example.com")
    let ines = Seat(account: uuid(38), organization: uuid(78), email: "ines@example.com")
    var e = AccountEntry(id: "tn", name: "Main", label: "MAIN", configDir: "~/.claude-twonames"); e.seat = zed
    e.desktop = .separate; e.desktopDataDir = "~/Library/Application Support/Claude-twonames"
    e.standby = [StandbyAccount(email: wu.email!, seat: wu, id: "kw", plan: "Max", lastInUse: Date().addingTimeInterval(-86400)),
                 StandbyAccount(email: ines.email!, seat: ines, id: "ki", plan: "Max", lastInUse: Date().addingTimeInterval(-2 * 86400))]
    sign(e.configDir, zed)
    try? fm.createDirectory(atPath: expand(e.desktopDataDir), withIntermediateDirectories: true)
    try! JSONSerialization.data(withJSONObject: ["lastKnownAccountUuid": wu.account]).write(to: URL(fileURLWithPath: expand(e.desktopDataDir) + "/config.json"))
    // the profiles file as it was before, put back after (the later pages save their own)
    let before = Store.load()
    defer { try? Store.save(before); Store.removeStatus(e.id) }
    try! Store.save([e])
    let now = Date()
    var rec = StatusRecord(state: "ok"); rec.loginEmail = zed.email; rec.numbersOwner = zed.email; rec.expectedEmail = zed.email
    rec.weekly = 0; rec.weeklyResets = now.addingTimeInterval(6 * 86400); rec.noFiveHour = true; rec.plan = "Ultra"; rec.updatedAt = now
    rec.source = "Anthropic"
    rec.resolved = AccountResolver.resolve(e, among: [e], app: AppSignIn.cached(for: e), code: zed, loginEmail: zed.email, names: [:], now: now)
    _ = Store.writeStatus(e.id, rec)
    let show = ProfileShow.load(e, now: now)
    print("two names:", show.display.split != nil ? "split" : "NO split (the app's account wasn't read)",
          "| link:", UsageNotice.of(cardRow(e, now: now))?.link?.section ?? "none")
    let model = SettingsModel(); model.accounts = [e]
    let face = FaceTheme.of(.std)
    func framed(_ v: some View, _ w: CGFloat) -> some View {
        v.environment(\.settingsColumnWidth, w).frame(width: w, alignment: .leading).padding(16).background(Color(white: 0.1))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .environment(\.face, face).environment(\.colorScheme, .dark)
    }
    for w in [CGFloat(460), 708] {
        snapshot(framed(AccountSettings(entry: .constant(e), model: model, width: w).codeCard.fixedSize(horizontal: false, vertical: true), w),
                 "twonames-settings-std-w\(Int(w))", w + 32, 1200)
    }
    let acts = LauncherActions(open: { _ in }, terminal: { _ in }, logIn: { _ in }, mainScreen: {}, settings: {})
    snapshot(framed(AccountCard(row: cardRow(e, now: now), actions: acts).frame(width: 460).fixedSize(horizontal: false, vertical: true), 460),
             "twonames-card-std-w460", 492, 600)
    snapshot(framed(MenuBarRow(profile: MenuBarItems.Profile(show: show), now: now).frame(width: 330), 460),
             "twonames-menubar-std-w460", 492, 300)
    // the Dock icon's panel in the split, as its app builds it (the window open, as the sketch draws it)
    let dockApp = DockIconPanel(e); dockApp.show = show
    var panel = dockApp.detailsInfo(); panel.windowOpen = true
    snapshot(framed(DetailsView(info: panel, actions: DetailsActions(openClaude: {}, refresh: {}, settings: {}, logIn: {})).fixedSize(), 460),
             "twonames-dock-std-w460", 492, 600)
    // the normal state (no split: the Claude app's sign-in not known, so the record's account is the one in use): ACCOUNTS
    // and FOLDER, each header's hairline its one line
    var normal = rec
    normal.resolved = AccountResolver.resolve(e, among: [e], app: .unknown, code: zed, loginEmail: zed.email, names: [:], now: now)
    _ = Store.writeStatus(e.id, normal)
    model.tick += 1
    print("two names, normal:", ProfileShow.load(e, now: now).display.split == nil ? "no split" : "STILL A SPLIT")
    snapshot(framed(AccountSettings(entry: .constant(e), model: model, width: 460).codeCard.fixedSize(horizontal: false, vertical: true), 460),
             "twonames-settings-normal-std-w460", 492, 1200)
}
MainActor.assumeIsolated { twoNamesRenders() }
if ProcessInfo.processInfo.environment["TWONAMES_ONLY"] != nil { print("done"); exit(0) }

// ==================================================================== Dock icon ▸ Open Claude (RENDER_ONLY=dockclick-)
// The sketch's five states (docs/design/dock-open-claude-sketch.html, round 14): this profile (Open Claude after the
// usage), Open Claude off, at once (Usage shows for ▸ none), the Claude window off, the Dock icon off; each the Claude
// window card over the Dock icon card, while the Dock draws the tile; then Dock Tiles off (no heartbeat: Dock app runs'
// line says when the app runs). Std and Silver, 340 and 460. Sample names only.
@MainActor func dockClickRenders() {
    var on = AccountEntry(id: "dockclick", name: "Main", label: "MAIN", configDir: "~/.claude-dockclick")
    on.peekSeconds = 0.75
    var off = on; off.dockOpensClaude = false
    var atOnce = on; atOnce.peekSeconds = PeekDuration.none
    var noWindow = on; noWindow.claudeWindow = false
    var noDock = on; noDock.iconHidden = true
    let model = SettingsModel(); model.accounts = [on]
    let beat = DockTile.beatURL(on.id)
    try? FileManager.default.createDirectory(at: beat.deletingLastPathComponent(), withIntermediateDirectories: true)
    for f in [Face.std, .silver] {
        let face = FaceTheme.of(f)
        func framedF(_ v: some View, _ w: CGFloat) -> some View {
            v.environment(\.settingsColumnWidth, w).frame(width: w, alignment: .leading).padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(face.light ? Color(white: 0.86) : Color(white: 0.1))
                .environment(\.face, face).environment(\.colorScheme, face.light ? .light : .dark)
        }
        for w in [CGFloat(340), 460] {
            for (name, e, drawn) in [("on", on, true), ("off", off, true), ("atonce", atOnce, true), ("nowindow", noWindow, true),
                                     ("nodock", noDock, true), ("tilesoff", on, false)] {
                if drawn { FileManager.default.createFile(atPath: beat.path, contents: Data()) } else { try? FileManager.default.removeItem(at: beat) }
                let s = AccountSettings(entry: .constant(e), model: model, width: w)
                snapshot(framedF(VStack(spacing: 12) { s.windowCard; s.dockIconCard }.fixedSize(horizontal: false, vertical: true), w),
                         "dockclick-\(name)-\(f.rawValue)-w\(Int(w))", w + 32, 2400)
            }
        }
    }
    try? FileManager.default.removeItem(at: beat)
}
MainActor.assumeIsolated { dockClickRenders() }

// ==================================================================== the Settings display at rest (RENDER_ONLY=hdr-)
// The whole window at its least width (940) on Settings ▸ Dashboard, with a long made-up version and build: idle, the
// display reads "26.12.10 · BUILD 12345" inside its own width; just after a save, "SAVED · ORDER" as before.
MainActor.assumeIsolated {
    DashboardSettings.versionPreview = ("26.12.10", "12345")
    defer { DashboardSettings.versionPreview = nil }
    let nav = WindowNav(); nav.page = .settings
    let acts = LauncherActions(open: { _ in }, terminal: { _ in }, logIn: { _ in }, mainScreen: {}, settings: {})
    let settings = SettingsModel(); settings.selection = SettingsModel.dashboardID
    snapshot(MainWindowView(nav: nav, model: LauncherModel(), stats: StatsModel(), settings: settings, actions: acts),
             "hdr-settings-idle-version-long-w940", 940, 600)
    settings.savedNote = "order"
    snapshot(MainWindowView(nav: nav, model: LauncherModel(), stats: StatsModel(), settings: settings, actions: acts),
             "hdr-settings-saved-w940", 940, 600)
}

// ==================================================================== usage credits (RENDER_ONLY=credits-)
// The Credits row (docs/design/credits-bar-sketch.html, round 5), in every state of its table: nothing spent, spent earlier
// (no limit full), spending (the 5-hour full), spending near the cap, used up (the cap reached), out of credits, and no cap;
// the dashboard card (340) in each of the five looks on a dark (Std) and a light (Silver) face, the large Dock panel in each
// look, the menu bar row (its own bar and line, unchanged), and the limits alone at the narrow widths the Switch page and
// Settings' account boxes give them (180, 234). The breathing is drawn still (Breathing.still), at its middle. Files
// credits-<surface>-<look>[-<face>]-<state>.png. Sample addresses and amounts only.
@MainActor func creditsRenders() {
    let mo = Seat(account: uuid(41), organization: uuid(81), email: "mo@example.com")
    var e = AccountEntry(id: "cr", name: "Main", label: "MAIN", configDir: "~/.claude-credits"); e.seat = mo
    sign(e.configDir, mo)
    let before = Store.load(), styleBefore = DashboardPrefs.shared.cardStyle
    defer { try? Store.save(before); Store.removeStatus(e.id); DashboardPrefs.shared.cardStyle = styleBefore; Breathing.still = false }
    try! Store.save([e])
    Breathing.still = true
    let now = Date()
    // (state, credits, the 5-hour full or not)
    let cases: [(String, Credits, Bool)] = [
        ("none", Credits(enabled: true, used: 0, cap: 164, currency: "USD", out: false), false),
        ("spent", Credits(enabled: true, used: 20.6, cap: 164, currency: "USD", out: false), false),
        ("spending", Credits(enabled: true, used: 20.6, cap: 164, currency: "USD", out: false), true),
        ("near", Credits(enabled: true, used: 148, cap: 164, currency: "USD", out: false), true),
        ("usedup", Credits(enabled: true, used: 164, cap: 164, currency: "USD", out: true), true),
        ("out", Credits(enabled: false, used: 40, cap: 164, currency: "USD", out: true), true),
        ("nocap", Credits(enabled: true, used: 6.4, cap: nil, currency: "USD", out: false), true)]
    func framed(_ v: some View, _ w: CGFloat, _ f: Face = .std) -> some View {
        let face = FaceTheme.of(f)
        return v.frame(width: w, alignment: .leading).padding(16).background(face.light ? Color(white: 0.84) : Color(white: 0.1))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .environment(\.face, face).environment(\.colorScheme, face.light ? .light : .dark)
    }
    let acts = LauncherActions(open: { _ in }, terminal: { _ in }, logIn: { _ in }, mainScreen: {}, settings: {})
    let dockActs = DetailsActions(openClaude: {}, refresh: {}, settings: {}, logIn: {})
    for (name, credits, full) in cases {
        var rec = StatusRecord(state: "ok"); rec.loginEmail = mo.email; rec.numbersOwner = mo.email; rec.expectedEmail = mo.email
        rec.fiveHour = full ? 100 : 64; rec.fiveHourResets = now.addingTimeInterval(full ? 25 * 60 : 2 * 3600 + 600)
        rec.weekly = 17; rec.weeklyResets = now.addingTimeInterval(5 * 86400)
        rec.plan = "Max"; rec.updatedAt = now; rec.source = "Anthropic"; rec.credits = credits; rec.creditsAt = now
        rec.resolved = AccountResolver.resolve(e, among: [e], app: .unknown, code: mo, loginEmail: mo.email, names: [:], now: now)
        _ = Store.writeStatus(e.id, rec)
        let show = ProfileShow.load(e, now: now)
        snapshot(framed(MenuBarRow(profile: MenuBarItems.Profile(show: show), now: now).frame(width: 330), 330),
                 "credits-menubar-\(name)", 362, 260)
        for d in PanelDesign.allCases {
            DashboardPrefs.shared.cardStyle = d
            for f in [Face.std, .silver] {
                snapshot(framed(AccountCard(row: cardRow(e, now: now), actions: acts).frame(width: 340).fixedSize(horizontal: false, vertical: true), 340, f),
                         "credits-card-\(d.rawValue)-\(f.rawValue)-\(name)", 372, 600)
            }
            let dockApp = DockIconPanel(e); dockApp.show = show
            var panel = dockApp.detailsInfo(); panel.design = d
            snapshot(framed(DetailsView(info: panel, actions: dockActs).fixedSize(), 460), "credits-dock-\(d.rawValue)-\(name)", 492, 680)
            if name == "spending" {
                snapshot(framed(CompactView(info: panel).fixedSize(), 290), "credits-compact-\(d.rawValue)-\(name)", 322, 460)
                for w in [CGFloat(180), 234] {
                    snapshot(framed(CardLimits(limits: panel.limits, design: d, credits: credits, fullBox: false), w),
                             "credits-narrow\(Int(w))-\(d.rawValue)-\(name)", w + 32, 380)
                }
            }
        }
    }
    // old credits under fresh numbers: grey and hatched (glow, the card and the menu)
    var old = StatusRecord(state: "ok"); old.loginEmail = mo.email; old.numbersOwner = mo.email; old.expectedEmail = mo.email
    old.fiveHour = 42; old.weekly = 71; old.updatedAt = now; old.source = "Anthropic"
    old.credits = cases[1].1; old.creditsAt = now.addingTimeInterval(-3 * 3600)
    old.resolved = AccountResolver.resolve(e, among: [e], app: .unknown, code: mo, loginEmail: mo.email, names: [:], now: now)
    _ = Store.writeStatus(e.id, old)
    DashboardPrefs.shared.cardStyle = .glow
    print("credits: old credits", ProfileShow.load(e, now: now).creditsOld(now: now) ? "greyed" : "NOT GREYED")
    snapshot(framed(AccountCard(row: cardRow(e, now: now), actions: acts).frame(width: 340).fixedSize(horizontal: false, vertical: true), 340),
             "credits-card-glow-old", 372, 600)
    DashboardPrefs.shared.cardStyle = .segments
    snapshot(framed(AccountCard(row: cardRow(e, now: now), actions: acts).frame(width: 340).fixedSize(horizontal: false, vertical: true), 340),
             "credits-card-segments-old", 372, 600)
    snapshot(framed(MenuBarRow(profile: MenuBarItems.Profile(show: ProfileShow.load(e, now: now)), now: now).frame(width: 330), 330),
             "credits-menubar-old", 362, 260)
}
MainActor.assumeIsolated { creditsRenders() }
if ProcessInfo.processInfo.environment["CREDITS_ONLY"] != nil { print("done"); exit(0) }

// ==================================================================== old numbers, said plainly (RENDER_ONLY=stale-)
// docs/design/stale-data-sketch.html: Lab's numbers 43 min old, the usage service busy, the next try in 2 min. The card
// (Segmented and Glow, Std dark and Silver light), the Dock icon's panel and the menu bar menu's row (dark and light), and the
// menu bar icon's bars: hatched bars, dimmed numbers, the amber age, the amber line. Then fresh (read 12 min ago) and a refresh
// that failed with recent numbers, on the card, the panel and the menu. Files stale-<surface>-<case>.png. Sample names and
// addresses only.
@MainActor func staleRenders() {
    let ann = Seat(account: uuid(44), organization: uuid(84), email: "ann@example.com")
    var e = AccountEntry(id: "stale", name: "Lab", label: "LAB", configDir: "~/.claude-stale"); e.seat = ann
    sign(e.configDir, ann)
    let before = Store.load(), styleBefore = DashboardPrefs.shared.cardStyle
    defer { try? Store.save(before); Store.removeStatus(e.id); DashboardPrefs.shared.cardStyle = styleBefore }
    try! Store.save([e])
    let now = Date(), read = now.addingTimeInterval(-43 * 60)
    var rec = StatusRecord(state: "rateLimited"); rec.loginEmail = ann.email; rec.numbersOwner = ann.email; rec.expectedEmail = ann.email
    rec.fiveHour = 31; rec.fiveHourResets = now.addingTimeInterval(3 * 3600 + 53 * 60); rec.weekly = 20; rec.weeklyResets = now.addingTimeInterval(5 * 86400 + 21 * 3600)
    rec.plan = "Max"; rec.updatedAt = read; rec.source = "Anthropic"; rec.nextTry = now.addingTimeInterval(110)
    rec.credits = Credits(enabled: true, used: 20.6, cap: 164, currency: "USD", out: false); rec.creditsAt = read
    rec.resolved = AccountResolver.resolve(e, among: [e], app: .unknown, code: ann, loginEmail: ann.email, names: [:], now: now)
    _ = Store.writeStatus(e.id, rec)
    let show = ProfileShow.load(e, now: now)
    print("old numbers:", show.old(now: now).map { "\(OldNumbers.age($0.at, now: now)) | \($0.line)" } ?? "NOT OLD")
    func framed(_ v: some View, _ w: CGFloat, _ f: Face) -> some View {
        let face = FaceTheme.of(f)
        return v.frame(width: w, alignment: .leading).padding(16).background(face.light ? Color(white: 0.86) : Color(white: 0.1))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .environment(\.face, face).environment(\.colorScheme, face.light ? .light : .dark)
    }
    /// Where there's no face (the Dock panel, the menu): the system's light or dark appearance only.
    func plain(_ v: some View, _ w: CGFloat, dark: Bool) -> some View {
        v.frame(width: w, alignment: .leading).padding(16).background(dark ? Color(white: 0.17) : Color(white: 0.93))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .environment(\.colorScheme, dark ? .dark : .light)
    }
    let acts = LauncherActions(open: { _ in }, terminal: { _ in }, logIn: { _ in }, mainScreen: {}, settings: {})
    for d in [PanelDesign.segments, .glow] {
        DashboardPrefs.shared.cardStyle = d
        for f in [Face.std, .silver] {
            snapshot(framed(AccountCard(row: cardRow(e, now: now), actions: acts).frame(width: 352).fixedSize(horizontal: false, vertical: true), 352, f),
                     "stale-card-\(d.rawValue)-\(f.rawValue)", 384, 560)
        }
    }
    let dockApp = DockIconPanel(e); dockApp.show = show
    let dockActs = DetailsActions(openClaude: {}, refresh: {}, settings: {}, logIn: {})
    for dark in [true, false] {
        let mode = dark ? "dark" : "light"
        snapshot(plain(DetailsView(info: dockApp.detailsInfo(), actions: dockActs).fixedSize(), 360, dark: dark), "stale-dock-\(mode)", 392, 640)
        snapshot(plain(MenuBarRow(profile: MenuBarItems.Profile(show: show), now: now).frame(width: 330), 330, dark: dark), "stale-menubar-\(mode)", 362, 260)
        let item = MenuBarGlyph.Item(label: "LAB", accent: .systemOrange, five: 31, week: 20, stale: true, oldAge: "48m")
        let img = MenuBarGlyph(look: { var l = MenuBarLook(); l.label = true; return l }(), item: item).image(dark: dark)
        snapshot(Image(nsImage: img).padding(8).background(dark ? Color(white: 0.12) : Color(white: 0.93)),
                 "stale-menubar-icon-\(mode)", img.size.width + 16, 34)
    }
    // the two other cases, Segmented on Std and the dark panel and menu: fresh (read 12 min ago: "Updated 14:02 · 12 min
    // ago", the badge "UPDATED 14:02", no line) and a refresh that failed while the numbers are recent (the muted "Last
    // refresh failed: usage service busy · next try in 2 min")
    DashboardPrefs.shared.cardStyle = .segments
    for (name, state) in [("fresh", "ok"), ("failed", "rateLimited")] {
        var r = rec; r.state = state; r.updatedAt = now.addingTimeInterval(-12 * 60); r.creditsAt = r.updatedAt
        r.nextTry = state == "ok" ? nil : now.addingTimeInterval(110)
        _ = Store.writeStatus(e.id, r)
        let s = ProfileShow.load(e, now: now)
        print("\(name) numbers:", s.numbersLine(now: now).map { "\($0.old ? "old" : "muted") | \($0.text)" } ?? "no line")
        snapshot(framed(AccountCard(row: cardRow(e, now: now), actions: acts).frame(width: 352).fixedSize(horizontal: false, vertical: true), 352, .std),
                 "stale-card-\(name)-segments-std", 384, 560)
        let app = DockIconPanel(e); app.show = s
        snapshot(plain(DetailsView(info: app.detailsInfo(), actions: dockActs).fixedSize(), 360, dark: true), "stale-dock-\(name)-dark", 392, 640)
        snapshot(plain(MenuBarRow(profile: MenuBarItems.Profile(show: s), now: now).frame(width: 330), 330, dark: true), "stale-menubar-\(name)-dark", 362, 260)
    }
    // another program's numbers: with cl_audit's own sign-in gone (they show, and what is wrong with the sign-in under them), and
    // beside a model's limit only cl_audit read, long ago (that bar grey, the others not)
    for (name, state, alone) in [("shared-signedout", "noLogin", true), ("shared-expired", "expired", true), ("shared-onelimit", "ok", false)] {
        var r = rec; r.state = state; r.updatedAt = now.addingTimeInterval(-120); r.source = "Claude Code"; r.nextTry = nil
        r.creditsAt = r.updatedAt; r.numbersShared = alone ? true : nil
        if !alone {
            r.scoped = [ScopedLimit(name: "Fable", percent: 64, resets: now.addingTimeInterval(4 * 86400))]
            r.limitTimes = ["mfable": now.addingTimeInterval(-50 * 60)]
        }
        _ = Store.writeStatus(e.id, r)
        let s = ProfileShow.load(e, now: now)
        for f in [Face.std, .silver] {
            snapshot(framed(AccountCard(row: cardRow(e, now: now), actions: acts).frame(width: 352).fixedSize(horizontal: false, vertical: true), 352, f),
                     "stale-card-\(name)-\(f.rawValue)", 384, 560)
        }
        let app = DockIconPanel(e); app.show = s
        snapshot(plain(DetailsView(info: app.detailsInfo(), actions: dockActs).fixedSize(), 360, dark: true), "stale-dock-\(name)-dark", 392, 640)
        snapshot(plain(MenuBarRow(profile: MenuBarItems.Profile(show: s), now: now).frame(width: 330), 330, dark: true), "stale-menubar-\(name)-dark", 362, 260)
    }
    // a limit full on fresh numbers: the menu's header still says when they were read (beside the full words, or under)
    // (read a minute ago: a full limit shows only while its read is fresh)
    var fullRec = rec; fullRec.state = "ok"; fullRec.updatedAt = now.addingTimeInterval(-60); fullRec.creditsAt = fullRec.updatedAt
    fullRec.fiveHour = 100; fullRec.nextTry = nil
    _ = Store.writeStatus(e.id, fullRec)
    snapshot(plain(MenuBarRow(profile: MenuBarItems.Profile(show: ProfileShow.load(e, now: now)), now: now).frame(width: 330), 330, dark: true),
             "stale-menubar-full-fresh-dark", 362, 260)
    // two days old: the badge says days ("2 D OLD"), within it
    var longRec = rec; longRec.updatedAt = now.addingTimeInterval(-50 * 3600); longRec.creditsAt = longRec.updatedAt
    _ = Store.writeStatus(e.id, longRec)
    snapshot(framed(AccountCard(row: cardRow(e, now: now), actions: acts).frame(width: 352).fixedSize(horizontal: false, vertical: true), 352, .std),
             "stale-card-2d-segments-std", 384, 560)
    // the menu bar icon in the system's colours (a template, one ink): the outline warning sign and the age in its ink
    for dark in [true, false] {
        var look = MenuBarLook(); look.label = true; look.colours = .system
        let img = MenuBarGlyph(look: look, item: MenuBarGlyph.Item(label: "LAB", accent: .systemOrange, five: 31, week: 20, stale: true, oldAge: "3h")).image(dark: dark)
        snapshot(Image(nsImage: img).padding(8).background(dark ? Color(white: 0.12) : Color(white: 0.93)),
                 "stale-menubar-icon-system-\(dark ? "dark" : "light")", img.size.width + 16, 34)
    }
}
MainActor.assumeIsolated { staleRenders() }
if ProcessInfo.processInfo.environment["STALE_ONLY"] != nil { print("done"); exit(0) }

// ==================================================================== an account whose plan ended (RENDER_ONLY=ended-; ENDED_ONLY=1: this alone)
// "SIDE ended" in place of bars, ring or numbers: the menu bar icon in each style (levels colours and the system's), the Dock
// icon's tile in each style, the card (Segmented, Std dark and Silver light) with the badge "NO PLAN / SINCE 11 DEC" and its one
// muted line, the Dock icon's panel, the menu bar menu's row, and the widget (medium and small, one profile and two). The day
// is fixed, 11 Dec. Files ended-<surface>-<case>.png. Sample names and addresses only.
@MainActor func endedRenders() {
    let ann = Seat(account: uuid(45), organization: uuid(85), email: "ann@example.com")
    var e = AccountEntry(id: "ended", name: "Side", label: "SIDE", configDir: "~/.claude-ended"); e.seat = ann
    sign(e.configDir, ann)
    let before = Store.load(), styleBefore = DashboardPrefs.shared.cardStyle
    defer { try? Store.save(before); Store.removeStatus(e.id); DashboardPrefs.shared.cardStyle = styleBefore }
    try! Store.save([e])
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
    let since = cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 9))!
    let now = since.addingTimeInterval(3 * 3600)
    var rec = StatusRecord(state: "noPlan"); rec.loginEmail = ann.email; rec.numbersOwner = ann.email; rec.expectedEmail = ann.email
    rec.noPlanSince = since; rec.plan = "Max"        // (a plan name left from the old record: never shown)
    rec.resolved = AccountResolver.resolve(e, among: [e], app: .unknown, code: ann, loginEmail: ann.email, names: [:], now: now)
    _ = Store.writeStatus(e.id, rec)
    let show = ProfileShow.load(e, now: now)
    print("plan ended:", show.planEnded, show.planEndedSince.map { NoPlanWords.day($0, calendar: cal) } ?? "no day",
          "| menu:", NoPlanWords.menuLine(since, calendar: cal), "| badge:", NoPlanWords.badgeTop, NoPlanWords.badgeBottom(since, calendar: cal),
          "| row:", NoPlanWords.launcherLine(since, calendar: cal))
    func framed(_ v: some View, _ w: CGFloat, _ f: Face) -> some View {
        let face = FaceTheme.of(f)
        return v.frame(width: w, alignment: .leading).padding(16).background(face.light ? Color(white: 0.86) : Color(white: 0.1))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .environment(\.face, face).environment(\.colorScheme, face.light ? .light : .dark)
    }
    func plain(_ v: some View, _ w: CGFloat, dark: Bool) -> some View {
        v.frame(width: w, alignment: .leading).padding(16).background(dark ? Color(white: 0.17) : Color(white: 0.93))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .environment(\.colorScheme, dark ? .dark : .light)
    }
    let acts = LauncherActions(open: { _ in }, terminal: { _ in }, logIn: { _ in }, mainScreen: {}, settings: {})
    DashboardPrefs.shared.cardStyle = .segments
    for f in [Face.std, .silver] {
        snapshot(framed(AccountCard(row: cardRow(e, now: now), actions: acts).frame(width: 352).fixedSize(horizontal: false, vertical: true), 352, f),
                 "ended-card-segments-\(f.rawValue)", 384, 460)
    }
    let dockApp = DockIconPanel(e); dockApp.show = show
    let dockActs = DetailsActions(openClaude: {}, refresh: {}, settings: {}, logIn: {})
    for dark in [true, false] {
        let mode = dark ? "dark" : "light"
        snapshot(plain(DetailsView(info: dockApp.detailsInfo(), actions: dockActs).fixedSize(), 360, dark: dark), "ended-dock-panel-\(mode)", 392, 400)
        snapshot(plain(MenuBarRow(profile: MenuBarItems.Profile(show: show), now: now).frame(width: 330), 330, dark: dark), "ended-menubar-row-\(mode)", 362, 160)
        // the menu bar icon: every style, with the label on and off (the word brings the label), and the system's colours
        for style in MenuBarStyle.allCases {
            var look = MenuBarLook(); look.style = style; look.label = false
            let item = MenuBarGlyph.Item(label: "SIDE", accent: .systemOrange, five: nil, week: nil, ended: true)
            let img = MenuBarGlyph(look: look, item: item).image(dark: dark)
            snapshot(Image(nsImage: img).padding(8).background(dark ? Color(white: 0.12) : Color(white: 0.93)),
                     "ended-menubar-icon-\(style.rawValue)-\(mode)", img.size.width + 16, 34)
        }
        var sys = MenuBarLook(); sys.label = true; sys.colours = .system
        let simg = MenuBarGlyph(look: sys, item: MenuBarGlyph.Item(label: "SIDE", accent: .systemOrange, five: nil, week: nil, ended: true)).image(dark: dark)
        snapshot(Image(nsImage: simg).padding(8).background(dark ? Color(white: 0.12) : Color(white: 0.93)),
                 "ended-menubar-icon-system-\(mode)", simg.size.width + 16, 34)
    }
    // the Dock icon's tile (the launcher row's too), in four styles, large and at a small Dock's size
    for style in [IconStyle.bars, .rings, .number, .pace] {
        for px in [128, 56] {
            let m = TileModel(label: "SIDE", fiveHour: nil, weekly: nil, stale: true, style: style, tint: .orange, ended: true)
            snapshot(Image(nsImage: Painter.image(m, pixels: px * 2)).resizable().frame(width: CGFloat(px), height: CGFloat(px)).padding(12).background(Color(white: 0.3)),
                     "ended-tile-\(style.rawValue)-\(px)", CGFloat(px) + 24, CGFloat(px) + 24)
        }
    }
    // the widget: medium with the ended profile beside a working one, small with it alone, and a row list
    var working = AgentFiles.demo[0]; working.ended = false
    var gone = WidgetProfile(id: "side", name: "Side", accent: "teal", five: nil, fiveResets: nil, week: nil, weekResets: nil, fable: nil, plan: nil, updated: nil)
    gone.ended = true
    for (name, ps, size, w, h) in [("medium", [working, gone], WidgetSize.medium, 364, 170), ("small", [gone], .small, 170, 170),
                                   ("medium-one", [gone], .medium, 364, 170)] {
        for plate in [WidgetLook.Plate.std, .silver] {
            let look = WidgetLook(plate: plate, design: .segments, timeGone: .mark)
            let v = WidgetContent(profiles: ps, look: look, size: size)
                .padding(14).frame(width: CGFloat(w), height: CGFloat(h))
                .background(WidgetPlate(plate: plate)).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .environment(\.colorScheme, plate == .silver ? .light : .dark)
                .padding(16).background(Color(white: plate == .silver ? 0.7 : 0.05))
            snapshot(v, "ended-widget-\(name)-\(plate.rawValue)", CGFloat(w) + 32, CGFloat(h) + 32)
        }
    }
}
MainActor.assumeIsolated { endedRenders() }
if ProcessInfo.processInfo.environment["ENDED_ONLY"] != nil { print("done"); exit(0) }

// ==================================================================== the menu bar while signed out (RENDER_ONLY=signedout-)
// Terminal signed out and its sign-in expired: the menu bar icon (every style, the label off; the system's colours; beside
// waiting sessions) and the menu's row, dark and light. Files signedout-menubar-<case>.png. Sample names and addresses only.
@MainActor func signedOutRenders() {
    let ann = Seat(account: uuid(46), organization: uuid(86), email: "ann@example.com")
    var e = AccountEntry(id: "signedout", name: "Side", label: "SIDE", configDir: "~/.claude-signedout"); e.seat = ann
    sign(e.configDir, ann)
    let before = Store.load()
    defer { try? Store.save(before); Store.removeStatus(e.id) }
    try! Store.save([e])
    let now = Date()
    for state in ["noLogin", "expired"] {
        var rec = StatusRecord(state: state); rec.loginEmail = ann.email; rec.numbersOwner = ann.email; rec.expectedEmail = ann.email
        rec.resolved = AccountResolver.resolve(e, among: [e], app: .unknown, code: ann, loginEmail: ann.email, names: [:], now: now)
        _ = Store.writeStatus(e.id, rec)
        let p = MenuBarItems.Profile(show: ProfileShow.load(e, now: now))
        print("signed out:", state, "| item:", MenuBarItems.item(p, now: now).signIn, "| menu:", MenuBarRow.signInWords(p) ?? "none")
        for dark in [true, false] {
            let mode = dark ? "dark" : "light", ground = dark ? Color(white: 0.12) : Color(white: 0.93)
            snapshot(MenuBarRow(profile: p, now: now).frame(width: 330).padding(16).background(dark ? Color(white: 0.17) : Color(white: 0.93))
                        .environment(\.colorScheme, dark ? .dark : .light), "signedout-menubar-row-\(state)-\(mode)", 362, 110)
            guard state == "noLogin" else { continue }
            func icon(_ look: MenuBarLook, _ item: MenuBarGlyph.Item, _ name: String) {
                let img = MenuBarGlyph(look: look, item: item).image(dark: dark)
                snapshot(Image(nsImage: img).padding(8).background(ground), "signedout-menubar-icon-\(name)-\(mode)", img.size.width + 16, 34)
            }
            let item = MenuBarItems.item(p, now: now)
            for style in MenuBarStyle.allCases { var l = MenuBarLook(); l.style = style; l.label = false; icon(l, item, style.rawValue) }
            var system = MenuBarLook(); system.colours = .system; icon(system, item, "system")
            var busy = item; busy.waiting = 2; icon(MenuBarLook(), busy, "waiting")
        }
    }
}
MainActor.assumeIsolated { signedOutRenders() }

// ==================================================================== Claude's status (RENDER_ONLY=cstatus-)
// docs/design/claude-status-sketch.html, option A: Claude reports a problem. The card (Segmented, Std dark and Silver light) with
// the dot after the name and the line under the bars: an incident, an outage (red), a failed read during an incident (one line),
// a resolved one (muted, no dot) and, for comparison, nothing reported; the menu bar menu's row (dark and light) with the same
// lines, and the menu bar icon with the amber and the red dot. Files cstatus-<surface>-<case>-<face>.png. Sample names and
// incident titles only.
@MainActor func claudeStatusRenders() {
    let ann = Seat(account: uuid(45), organization: uuid(85), email: "ann@example.com")
    var e = AccountEntry(id: "cstatus", name: "Work", label: "WORK", configDir: "~/.claude-cstatus"); e.seat = ann
    sign(e.configDir, ann)
    let before = Store.load(), styleBefore = DashboardPrefs.shared.cardStyle
    defer { try? Store.save(before); Store.removeStatus(e.id); DashboardPrefs.shared.cardStyle = styleBefore }
    try! Store.save([e])
    DashboardPrefs.shared.cardStyle = .segments
    let now = Date()
    func feed(_ code: String, ai: String = "operational", incident: String?, impact: String = "minor") -> ClaudeStatus {
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime]
        let inc = incident.map { "{\"name\":\"\($0)\",\"status\":\"investigating\",\"impact\":\"\(impact)\",\"started_at\":\"\(iso.string(from: now.addingTimeInterval(-22 * 60)))\",\"components\":[{\"name\":\"Claude Code\"},{\"name\":\"claude.ai\"}]}" } ?? ""
        let json = "{\"status\":{\"indicator\":\"minor\"},\"components\":[{\"name\":\"Claude Code\",\"status\":\"\(code)\"},{\"name\":\"claude.ai\",\"status\":\"\(ai)\"},{\"name\":\"Claude API (api.anthropic.com)\",\"status\":\"operational\"}],\"incidents\":[\(inc)]}"
        return ClaudeStatus.parse(Data(json.utf8), now: now)!
    }
    let problem = feed("degraded_performance", incident: "Elevated errors on Claude Code")
    let outage = feed("operational", ai: "major_outage", incident: "claude.ai is unavailable", impact: "critical")
    let resolved = feed("operational", incident: nil).following(problem, now: now.addingTimeInterval(-9 * 60))
    func record(_ state: String, _ c: ClaudeStatus?, minutesAgo: Double = 2) -> StatusRecord {
        var rec = StatusRecord(state: state); rec.loginEmail = ann.email; rec.numbersOwner = ann.email; rec.expectedEmail = ann.email
        rec.fiveHour = 64; rec.fiveHourResets = now.addingTimeInterval(2 * 3600 + 10 * 60); rec.weekly = 78; rec.weeklyResets = now.addingTimeInterval(17 * 3600)
        rec.plan = "Team"; rec.updatedAt = now.addingTimeInterval(-minutesAgo * 60); rec.source = "Anthropic"
        rec.nextTry = state == "ok" ? nil : now.addingTimeInterval(110); rec.claudeStatus = c
        rec.resolved = AccountResolver.resolve(e, among: [e], app: .unknown, code: ann, loginEmail: ann.email, names: [:], now: now)
        return rec
    }
    func framed(_ v: some View, _ w: CGFloat, _ f: Face) -> some View {
        let face = FaceTheme.of(f)
        return v.frame(width: w, alignment: .leading).padding(16).background(face.light ? Color(white: 0.86) : Color(white: 0.1))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .environment(\.face, face).environment(\.colorScheme, face.light ? .light : .dark)
    }
    func plain(_ v: some View, _ w: CGFloat, dark: Bool) -> some View {
        v.frame(width: w, alignment: .leading).padding(16).background(dark ? Color(white: 0.17) : Color(white: 0.93))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .environment(\.colorScheme, dark ? .dark : .light)
    }
    let acts = LauncherActions(open: { _ in }, terminal: { _ in }, logIn: { _ in }, mainScreen: {}, settings: {})
    let cases: [(String, StatusRecord)] = [("problem", record("ok", problem)), ("outage", record("ok", outage)),
                                           ("failed", record("rateLimited", problem, minutesAgo: 12)), ("old", record("rateLimited", problem, minutesAgo: 43)),
                                           ("resolved", record("ok", resolved)), ("none", record("ok", nil))]
    for (name, rec) in cases {
        _ = Store.writeStatus(e.id, rec)
        let show = ProfileShow.load(e, now: now)
        print("cstatus \(name):", show.claudeNotice(now: now)?.text ?? "no notice", "|", show.claudeLine(now: now)?.text ?? "no own line", "|",
              show.numbersLine(now: now)?.text ?? "no numbers line")
        for f in [Face.std, .silver] {
            snapshot(framed(AccountCard(row: cardRow(e, now: now), actions: acts).frame(width: 352).fixedSize(horizontal: false, vertical: true), 352, f),
                     "cstatus-card-\(name)-\(f.rawValue)", 384, 560)
        }
        for dark in [true, false] {
            snapshot(plain(MenuBarRow(profile: MenuBarItems.Profile(show: show), now: now).frame(width: 330), 330, dark: dark),
                     "cstatus-menu-\(name)-\(dark ? "dark" : "light")", 362, 260)
        }
    }
    // the icon as the status item's button holds it: the glyph (a template image in the System look, inked by the bar: black on
    // a light bar, white on a dark one; the colour look is drawn in its own colours) and the dot as a view over its corner
    struct IconButton: NSViewRepresentable {
        let image: NSImage
        let dark: Bool
        let tone: ClaudeStatusTone?
        func makeNSView(context: Context) -> NSButton {
            let b = NSButton(frame: NSRect(x: 0, y: 0, width: image.size.width + 10, height: 22))
            b.isBordered = false; b.title = ""; b.image = image; b.imagePosition = .imageOnly
            b.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            b.contentTintColor = dark ? .white : .black
            ClaudeStatusIconMark.apply(to: b, tone: tone)
            return b
        }
        func updateNSView(_ b: NSButton, context: Context) {}
    }
    for system in [true, false] {
        for dark in [true, false] {
            var look = MenuBarLook(); look.label = true
            if system { look.colours = .system }
            let img = MenuBarGlyph(look: look, item: MenuBarGlyph.Item(label: "WORK", accent: .systemOrange, five: 64, week: 78)).image(dark: system ? nil : dark)
            for (name, tone) in [("amber", ClaudeStatusTone.problem), ("red", .outage), ("none", nil)] as [(String, ClaudeStatusTone?)] {
                snapshot(IconButton(image: img, dark: dark, tone: tone).padding(8).background(dark ? Color(white: 0.12) : Color(white: 0.93)),
                         "cstatus-icon-\(system ? "system" : "colour")-\(name)-\(dark ? "dark" : "light")", img.size.width + 26, 38)
            }
        }
    }
}
MainActor.assumeIsolated { claudeStatusRenders() }
if ProcessInfo.processInfo.environment["CSTATUS_ONLY"] != nil { print("done"); exit(0) }

// ==================================================================== Waiting on you (RENDER_ONLY=waiting-)
// The card's list: collapsed (2 need you, 1 finished), open, only finished (no count), 5 waiting collapsed, open at the top
// and moved to the end (3–5 of 5); the menu bar icons with the count (bars, number, the system's colours, 9+) and the menu's
// rows (3, and 5 with "2 more"); Settings ▸ the profile's WAITING ON YOU (open, like the other cards), on, off and with Claude Code's
// helpers switched off; the approval with Details closed and open, turning off, and the blocked one. Files
// waiting-<surface>-<case>.png. Sample names and folders only.
@MainActor func waitingRenders() {
    let mo = Seat(account: uuid(42), organization: uuid(82), email: "ann@example.com")
    var e = AccountEntry(id: "wt", name: "Main", label: "MAIN", configDir: "~/.claude-waiting"); e.seat = mo
    e.waiting = WaitingChoice()
    sign(e.configDir, mo)
    let before = Store.load(), styleBefore = DashboardPrefs.shared.cardStyle
    defer { try? Store.save(before); Store.removeStatus(e.id); DashboardPrefs.shared.cardStyle = styleBefore }
    try! Store.save([e])
    DashboardPrefs.shared.cardStyle = .glow
    let now = Date(), face = FaceTheme.of(.std)
    func framed(_ v: some View, _ w: CGFloat) -> some View {
        v.frame(width: w, alignment: .leading).padding(16).background(Color(white: 0.1))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .environment(\.face, face).environment(\.colorScheme, .dark)
    }
    func line(_ folder: String, _ reason: String, ago: TimeInterval) -> WaitingLine {
        WaitingLine(session: "s-\(folder)", folder: folder, reason: reason, since: now.addingTimeInterval(-ago))
    }
    // (in the agent's order: the ones that need you first, the longest waiting first, then the turns that ended, newest first)
    let three = WaitingWatch.order([line("my-app", "needsPermission", ago: 150), line("docs-site", "question", ago: 20),
                                    line("api-server", "finished", ago: 245)])
    let five = [line("my-app", "needsPermission", ago: 720), line("billing", "needsPermission", ago: 300), line("docs-site", "question", ago: 70),
                line("infra", "needsPermission", ago: 30), line("scripts", "question", ago: 10)]
    let ended = WaitingWatch.order([line("deploy", "failed", ago: 400), line("tests", "paused", ago: 200), line("api-server", "finished", ago: 60)])
    let finished = [line("api-server", "finished", ago: 245)]
    func record(_ lines: [WaitingLine]) {
        var rec = StatusRecord(state: "ok"); rec.loginEmail = mo.email; rec.numbersOwner = mo.email; rec.expectedEmail = mo.email
        rec.fiveHour = 34; rec.fiveHourResets = now.addingTimeInterval(2 * 3600 + 45 * 60); rec.weekly = 26; rec.weeklyResets = now.addingTimeInterval(5 * 86400)
        rec.plan = "Ultra"; rec.updatedAt = now.addingTimeInterval(-60); rec.source = "Anthropic"
        rec.waiting = WaitingLines(lines)
        rec.resolved = AccountResolver.resolve(e, among: [e], app: .unknown, code: mo, loginEmail: mo.email, names: [:], now: now)
        _ = Store.writeStatus(e.id, rec)
    }
    let acts = LauncherActions(open: { _ in }, terminal: { _ in }, logIn: { _ in }, mainScreen: {}, settings: {})
    // the card: the whole card collapsed (as remembered: off), then the list alone in each state at the card's width
    for (name, lines) in [("three", three), ("finished", finished), ("five", five), ("none", [WaitingLine]())] {
        record(lines)
        UserDefaults.standard.removeObject(forKey: "waitingOpen.\(e.id)")
        snapshot(framed(AccountCard(row: cardRow(e, now: now), actions: acts).frame(width: 340).fixedSize(horizontal: false, vertical: true), 340),
                 "waiting-card-collapsed-\(name)", 372, 460)
    }
    record(three)
    UserDefaults.standard.set(true, forKey: "waitingOpen.\(e.id)")
    snapshot(framed(AccountCard(row: cardRow(e, now: now), actions: acts).frame(width: 340).fixedSize(horizontal: false, vertical: true), 340),
             "waiting-card-open-three", 372, 520)
    record(five)
    snapshot(framed(AccountCard(row: cardRow(e, now: now), actions: acts).frame(width: 340).fixedSize(horizontal: false, vertical: true), 340),
             "waiting-card-open-five-top", 372, 520)
    UserDefaults.standard.removeObject(forKey: "waitingOpen.\(e.id)")
    for (name, top) in [("top", 0), ("middle", 1), ("end", 2), ("past", 9)] {
        snapshot(framed(WaitingCardList(lines: five, profile: e.id, now: now, forcedOpen: true, top: top), 310),
                 "waiting-list-five-\(name)", 342, 140)
    }
    snapshot(framed(WaitingCardList(lines: three, profile: e.id, now: now, forcedOpen: true), 310), "waiting-list-three-open", 342, 140)
    snapshot(framed(WaitingCardList(lines: ended, profile: e.id, now: now, forcedOpen: true), 310), "waiting-list-ended-open", 342, 140)
    snapshot(framed(WaitingCardList(lines: three, profile: e.id, now: now, forcedOpen: false), 310), "waiting-list-three-collapsed", 342, 80)
    let long = [line("a-folder-with-a-very-long-name-that-goes-on", "needsPermission", ago: 3 * 3600 + 300)] + Array(repeating: line("x", "question", ago: 5), count: 11).enumerated()
        .map { var l = $0.element; l.session += "\($0.offset)"; return l }
    snapshot(framed(WaitingCardList(lines: long, profile: e.id, now: now, forcedOpen: true), 310), "waiting-list-long-open", 342, 140)
    // the filter (docs/design/waiting-filter-slots-sketch.html, part 1): with Notify when ▸ Finished too, the whole card on
    // All, Needs you and Finished (as remembered), with Needs you no filter, and the list scrolled one row on All
    let mixed = WaitingWatch.order([line("my-app", "needsPermission", ago: 60), line("docs-site", "finished", ago: 17 * 60),
                                    line("api-server", "paused", ago: 22 * 60), line("billing", "finished", ago: 31 * 60),
                                    line("scripts", "question", ago: 40 * 60)])
    var withFinished = e; withFinished.waiting = WaitingChoice(notify: .finished)
    var needsOnly = e; needsOnly.waiting = WaitingChoice(notify: .needsYou)
    record(mixed)
    UserDefaults.standard.set(true, forKey: "waitingOpen.\(e.id)")
    for f in WaitingFilter.allCases {
        UserDefaults.standard.set(f.rawValue, forKey: "waitingFilter.\(e.id)")
        snapshot(framed(AccountCard(row: cardRow(withFinished, now: now), actions: acts).frame(width: 340).fixedSize(horizontal: false, vertical: true), 340),
                 "waiting-filter-card-\(f.rawValue)", 372, 560)
    }
    // the narrowest card the dashboard draws (ProfileCards.minWidth): every segment's words whole
    UserDefaults.standard.set(WaitingFilter.needsYou.rawValue, forKey: "waitingFilter.\(e.id)")
    let least = ProfileCards.minWidth
    snapshot(framed(AccountCard(row: cardRow(withFinished, now: now), actions: acts).frame(width: least).fixedSize(horizontal: false, vertical: true), least),
             "waiting-filter-card-narrow", least + 32, 560)
    UserDefaults.standard.set(WaitingFilter.finished.rawValue, forKey: "waitingFilter.\(e.id)")   // (remembered, but not shown)
    snapshot(framed(AccountCard(row: cardRow(needsOnly, now: now), actions: acts).frame(width: 340).fixedSize(horizontal: false, vertical: true), 340),
             "waiting-filter-card-notify-needsyou", 372, 560)
    UserDefaults.standard.removeObject(forKey: "waitingOpen.\(e.id)")
    UserDefaults.standard.removeObject(forKey: "waitingFilter.\(e.id)")
    snapshot(framed(WaitingCardList(lines: mixed, profile: e.id, now: now, notify: .finished, forcedOpen: true, forcedFilter: .all, top: 1), 310),
             "waiting-filter-list-scrolled", 342, 170)
    // a choice with nothing in it: its count 0, no rows (the filter stays)
    snapshot(framed(WaitingCardList(lines: five, profile: e.id, now: now, notify: .finished, forcedOpen: true, forcedFilter: .finished), 310),
             "waiting-filter-list-empty", 342, 140)
    // the menu bar icons with the count, on a dark and a light bar
    for (name, look) in [("bars", { var l = MenuBarLook(); l.label = true; return l }()),
                         ("number", { var l = MenuBarLook(); l.style = .number; return l }()),
                         ("system", { var l = MenuBarLook(); l.colours = .system; l.label = true; return l }())] {
        for n in [0, 2, 12] {
            let item = MenuBarGlyph.Item(label: "MAIN", accent: .systemOrange, five: 34, week: 26, waiting: n)
            for dark in [true, false] {
                let img = MenuBarGlyph(look: look, item: item).image(dark: dark)
                snapshot(Image(nsImage: img).padding(8).background(dark ? Color(white: 0.12) : Color(white: 0.93)),
                         "waiting-menubar-icon-\(name)-\(n)-\(dark ? "dark" : "light")", img.size.width + 16, 34)
            }
        }
    }
    // the menu's rows as the menu shows them: the profile's row, the header, at most 3 rows, then "2 more"
    for (name, lines) in [("three", three), ("five", five)] {
        record(lines)
        let show = ProfileShow.load(e, now: now)
        let menu = VStack(alignment: .leading, spacing: 0) {
            MenuBarRow(profile: MenuBarItems.Profile(show: show), now: now).frame(width: WaitingMenu.width)
            Divider().padding(.vertical, 4)
            WaitingMenuHeader(count: lines.filter(\.needsYou).count)
            ForEach(lines.prefix(3), id: \.key) { WaitingMenuRow(row: WaitingRow($0), age: WaitingRow.age($0.since, now)) }
            if lines.count > 3 {
                HStack { Text("\(lines.count - 3) more"); Spacer(); Image(systemName: "chevron.right") }
                    .font(.system(size: 13)).padding(.horizontal, 14).frame(width: WaitingMenu.width, height: 22)
            }
        }
        snapshot(framed(menu, WaitingMenu.width), "waiting-menu-\(name)", WaitingMenu.width + 32, 340)
    }
    // Settings ▸ the profile ▸ WAITING ON YOU, open like the Claude window card: on, off, and with the helpers switched off,
    // at 340 and 460 (the settings column's widths)
    var offEntry = e; offEntry.waiting = nil
    var finishedEntry = e; finishedEntry.waiting = WaitingChoice(notify: .finished, sound: false)
    let cases: [(String, AccountEntry, WaitingOnYou.State)] = [
        ("on", e, .on), ("finished", finishedEntry, .on), ("off", offEntry, .off),
        ("blocked", offEntry, .blocked), ("missing", e, .off)]
    for (name, entry, state) in cases {
        for w in [CGFloat(340), 460] {
            snapshot(framed(WaitingCard(entry: .constant(entry), renderState: state), w),
                     "waiting-settings-\(name)-w\(Int(w))", w + 32, entry.waiting == nil ? 200 : 320)
        }
    }
    // notifications for cl_audit off in System Settings: the amber line under Notifications
    for w in [CGFloat(340), 460] {
        snapshot(framed(WaitingCard(entry: .constant(e), renderState: .on, renderDenied: true), w),
                 "waiting-settings-denied-w\(Int(w))", w + 32, 360)
    }
    // the approval's Details like git diff, cl_audit's own pieces only (as the kit splices them; sample paths only), on and
    // off, and why when the change can't be made; dark (Std) and light (Silver)
    let helperPiece = ",\n  \"hooks\": {\n    \"Notification\": [\n      {\n        \"hooks\": [\n          {\n            \"type\": \"command\",\n            \"command\": \"'~/Library/Application Support/cl_audit/waiting/helper.zsh' notification\"\n          }\n        ]\n      }\n    ]\n  }"
    let onDiff = WaitingDetails.diff(SettingsDiff(path: "~/.claude/settings.json", newFile: false, added: [helperPiece], removed: []))
    let offDiff = WaitingDetails.diff(SettingsDiff(path: "~/.claude/settings.json", newFile: false, added: [], removed: [helperPiece]))
    let refused = WaitingDetails.refused(WaitingOnYou.Problem.settings(.link).words)
    for f in [Face.std, .silver] {
        let sheetFace = FaceTheme.of(f)
        for (name, ask, details, open) in [("on", WaitingApproval.Ask.turnOn, onDiff, false), ("on-details", .turnOn, onDiff, true),
                                           ("off", .turnOff, offDiff, false), ("off-details", .turnOff, offDiff, true),
                                           ("refused-details", .turnOn, refused, true), ("blocked", .blocked, onDiff, false)] {
            snapshot(WaitingApproval(ask: ask, profile: "Main", details: details, answer: { _ in }, detailsOpen: open)
                        .background(sheetFace.light ? Color(white: 0.93) : Color(white: 0.16))
                        .environment(\.face, sheetFace).environment(\.colorScheme, sheetFace.light ? .light : .dark),
                     "waiting-sheet-\(name)-\(f.rawValue)", 420, open ? 460 : 200)
        }
        // the card beside its neighbours, to compare: the menu bar card (its Label and When full rows are the model for
        // Notify when), then Waiting on you on and off; normal and narrow width
        func framedF(_ v: some View, _ w: CGFloat) -> some View {
            v.environment(\.settingsColumnWidth, w).frame(width: w, alignment: .leading).padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(sheetFace.light ? Color(white: 0.86) : Color(white: 0.1))
                .environment(\.face, sheetFace).environment(\.colorScheme, sheetFace.light ? .light : .dark)
        }
        var menuBarOn = e; menuBarOn.menuBar = true      // its Label and When full rows shown
        for w in [CGFloat(340), 460] {
            snapshot(framedF(VStack(spacing: 12) {
                MenuBarCard(entry: .constant(menuBarOn))
                WaitingCard(entry: .constant(e), renderState: .on)
                WaitingCard(entry: .constant(offEntry), renderState: .off)
            }, w), "waiting-compare-\(f.rawValue)-w\(Int(w))", w + 32, 1400)
        }
    }

    // the Details line opens with a click at its far end, not only on its chevron (a click sent to an offscreen window)
    final class Flag: ObservableObject { @Published var open = false }
    struct FoldProbe: View { @ObservedObject var flag: Flag; var body: some View { FoldLine(title: "Details", open: $flag.open).frame(width: 380, height: 18) } }
    let flag = Flag()
    let host = NSHostingView(rootView: FoldProbe(flag: flag))
    let win = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 380, height: 18), styleMask: [.borderless], backing: .buffered, defer: false)
    win.contentView = host; win.orderFrontRegardless(); host.layoutSubtreeIfNeeded()
    for (n, type) in [NSEvent.EventType.leftMouseDown, .leftMouseUp].enumerated() {
        if let ev = NSEvent.mouseEvent(with: type, location: NSPoint(x: 340, y: 9), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime + Double(n) * 0.05,
                                       windowNumber: win.windowNumber, context: nil, eventNumber: n, clickCount: 1, pressure: 1) { win.sendEvent(ev) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    win.orderOut(nil)
    if flag.open { print("ok: the Details line opens with a click on its words' side, not only the chevron") }
    else { print("FAIL: a click at the Details line's far end didn't open it"); exit(1) }
}
MainActor.assumeIsolated { waitingRenders() }
if ProcessInfo.processInfo.environment["WAITING_ONLY"] != nil { print("done"); exit(0) }

// ==================================================================== a dashboard row's slots (RENDER_ONLY=slots-)
// Rows of three cards at 1080 pt (one row), Segmented: the sketch's (Main the week only and Waiting on you, Work the week and
// Fable, Lab usage only with the week full beside Fable: two slots each, Main's second blank), Lab with two limits full, and
// a one-limit plan with Lab's full (one slot each); then Main and Lab alone as narrow as the dashboard draws a card
// (ProfileCards.minWidth). Fails unless every row's slot tops, its slots' feet and its keys' tops are level within 1 pt, and
// each of the two takes no more than that width. Files slots-<case>-std.png. Sample
// names and addresses only.
final class SlotMarksBox { var marks: [String: [CGFloat]] = [:] }
@MainActor func slotsRenders() {
    let ann = Seat(account: uuid(51), organization: uuid(91), email: "ann@example.com")
    let ben = Seat(account: uuid(52), organization: uuid(92), email: "ben@example.com")
    let cy = Seat(account: uuid(53), organization: uuid(93), email: "cy@example.com")
    var main = AccountEntry(id: "slm", name: "Main", label: "MAIN", configDir: "~/.claude-slots-main"); main.seat = ann
    main.waiting = WaitingChoice()
    var work = AccountEntry(id: "slw", name: "Work", label: "WORK", configDir: "~/.claude-slots-work"); work.seat = ben
    work.iconHidden = true
    var lab = AccountEntry(id: "sll", name: "Lab", label: "LAB", configDir: "~/.claude-slots-lab"); lab.seat = cy
    lab.claudeWindow = false; lab.iconHidden = true                                  // usage only
    let cards = [(main, ann), (work, ben), (lab, cy)]
    for (e, s) in cards { sign(e.configDir, s) }
    let before = Store.load(), styleBefore = DashboardPrefs.shared.cardStyle
    defer { try? Store.save(before); cards.forEach { Store.removeStatus($0.0.id) }; DashboardPrefs.shared.cardStyle = styleBefore }
    try! Store.save(cards.map(\.0))
    DashboardPrefs.shared.cardStyle = .segments                                      // the dashboard's own default
    let now = Date()
    func record(_ e: AccountEntry, _ s: Seat, week: Double, five: Double? = nil, fable: Double?, waiting: [WaitingLine] = []) {
        var rec = StatusRecord(state: "ok"); rec.loginEmail = s.email; rec.numbersOwner = s.email; rec.expectedEmail = s.email
        rec.weekly = week; rec.weeklyResets = now.addingTimeInterval(2 * 86400 + 9 * 3600)
        if let five { rec.fiveHour = five; rec.fiveHourResets = now.addingTimeInterval(3 * 3600 + 20 * 60) } else { rec.noFiveHour = true }
        if let fable { rec.scoped = [ScopedLimit(name: "Fable", percent: fable, resets: now.addingTimeInterval(2 * 86400))] }
        rec.plan = "Ultra"; rec.updatedAt = now.addingTimeInterval(-60); rec.source = "Anthropic"
        if !waiting.isEmpty { rec.waiting = WaitingLines(waiting) }
        rec.resolved = AccountResolver.resolve(e, among: [e], app: .unknown, code: s, loginEmail: s.email, names: [:], now: now)
        _ = Store.writeStatus(e.id, rec)
    }
    let waiting = [WaitingLine(session: "s-my-app", folder: "my-app", reason: "needsPermission", since: now.addingTimeInterval(-60))]
    UserDefaults.standard.removeObject(forKey: "waitingOpen.\(main.id)")
    let acts = LauncherActions(open: { _ in }, terminal: { _ in }, logIn: { _ in }, mainScreen: {}, settings: {})
    let width = 3 * ProfileCards.minWidth + 2 * ProfileCards.spacing                // 1080: the three in one row
    CardSlots.marks = true
    defer { CardSlots.marks = false }
    var failed: [String] = []
    /// The row as the records now say: measured on its own (whatever RENDER_ONLY picks), drawn, then checked: every card
    /// `n` slots, each slot's top and the keys' top level across the row within 1 pt.
    func checkRow(_ name: String, slots n: Int) {
        let model = LauncherModel(); model.rows = cards.map { cardRow($0.0, now: now) }
        let box = SlotMarksBox()
        let row = ProfileCards(model: model, actions: acts).onPreferenceChange(CardSlotMarks.self) { box.marks = $0 }
            .frame(width: width).padding(16).background(Color(white: 0.1))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .environment(\.face, FaceTheme.of(.std)).environment(\.colorScheme, .dark)
        let host = NSHostingView(rootView: watched(row, name))
        host.frame = NSRect(x: 0, y: 0, width: width + 32, height: 560)
        let win = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        win.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        let ids = cards.map(\.0.id)
        let slots = ids.map { (box.marks[$0] ?? []).sorted() }, keys = ids.map { box.marks["keys:" + $0]?.first }
        // the slots' foot: what comes under them (Waiting on you) starts there, so a full box taller than its slots shows
        // here even though the keys, at every card's foot, stay level
        let ends = ids.map { box.marks["end:" + $0]?.first }
        print("slots \(name):", zip(ids, slots).map { "\($0) \($1.map { Int($0.rounded()) })" }.joined(separator: ", "),
              "| ends:", ends.map { $0.map { Int($0.rounded()) } ?? -1 }, "| keys:", keys.map { $0.map { Int($0.rounded()) } ?? -1 })
        let level = { (v: [CGFloat]) in (v.max() ?? 0) - (v.min() ?? 0) <= 1 }
        let slotsLevel = slots.allSatisfy { $0.count == n } && (0..<n).allSatisfy { i in level(slots.map { $0[i] }) }
        let endsLevel = ends.allSatisfy { $0 != nil } && level(ends.compactMap { $0 })
        let keysLevel = keys.allSatisfy { $0 != nil } && level(keys.compactMap { $0 })
        snapshot(row, "slots-\(name)-std", width + 32, 560)          // drawn first, so a failure has its picture
        if !slotsLevel || !endsLevel || !keysLevel {
            let what = !slotsLevel ? "slot tops" : !endsLevel ? "slots' feet" : "keys"
            failed.append("\(name): the \(what) aren't level (\(n) slots each, within 1 pt)")
        }
    }
    // the sketch's row: Main the week (and Waiting on you), Work the week and Fable, Lab the week full beside Fable
    record(main, ann, week: 40, fable: nil, waiting: waiting)
    record(work, ben, week: 86, fable: 51)
    record(lab, cy, week: 100, fable: 19)
    checkRow("row-three", slots: 2)
    // Segmented, two limits full: Lab's 5-hour and week both full (its box says "5-hour full · Week too"), the others two each
    record(main, ann, week: 40, five: 12, fable: nil, waiting: waiting)
    record(lab, cy, week: 100, five: 100, fable: nil)
    checkRow("two-full", slots: 2)
    // a one-limit plan full: every card only the week, Lab's full; its box fits the one slot beside its one row
    record(main, ann, week: 40, fable: nil, waiting: waiting)
    record(work, ben, week: 64, fable: nil)
    record(lab, cy, week: 100, fable: nil)
    checkRow("one-full", slots: 1)
    // a card as narrow as the dashboard draws one, with its slots on: it takes no more than that width
    record(lab, cy, week: 30, fable: 19)
    let narrowest = ProfileCards.minWidth
    for (name, e) in [("main", main), ("lab", lab)] {
        let r = cardRow(e, now: now)
        let card = AccountCard(row: r, actions: acts).environment(\.cardSlots, AccountCard.slots(r, now: now))
            .environment(\.face, FaceTheme.of(.std)).environment(\.colorScheme, .dark)
        let taken = measured(card, in: narrowest).taken.width
        print("slots card-min-\(name): takes \(taken) of \(Int(narrowest))")
        snapshot(card.frame(width: narrowest).fixedSize(horizontal: false, vertical: true).padding(16).background(Color(white: 0.1))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading), "slots-card-min-\(name)-std", narrowest + 32, 560)
        if taken > narrowest + 0.5 { failed.append("card-min-\(name): takes \(taken) of \(Int(narrowest))") }
    }
    failed += fullRowRenders()
    if !failed.isEmpty {
        failed.forEach { print("FAIL slots \($0)") }
        exit(1)
    }
}

// ==================================================================== a full limit's rows: the words clear of the bar
// Everywhere CardLimits draws them, each at its least width inside: the dashboard's card (at its narrowest and at two
// columns), the Dock icon's panel large and compact, Settings ▸ Accounts' boxes and the preview under Settings ▸ Dock
// icon ▸ Usage panel (both in a column of three at its narrowest); the Switch page keeps the usual bars. Every design,
// dark and light, with the longest words, the widest date the app can write and a long model name, all on a fixed date
// (ViewClock.pinned), so it finds the same on any day. Fails when a row's words come within 4 pt beside a bar and 3 pt
// above or below it (or cross it) or within 4 pt of the full box, when anything reaches past its host, when a name is
// cut, when the bars of one card don't share a column, or when a row is missing. Pictures
// slots-words-<where>-<limits>-<design>-<face>.png.
final class RowMarksBox { var marks: [String: [CGRect]] = [:]; var fullBox: CGFloat? }
@MainActor func fullRowRenders() -> [String] {
    let cy = Seat(account: uuid(54), organization: uuid(94), email: "cy@example.com")
    var lab = AccountEntry(id: "slf", name: "Lab", label: "LAB", configDir: "~/.claude-slots-full"); lab.seat = cy
    lab.claudeWindow = false; lab.iconHidden = true
    sign(lab.configDir, cy)
    let before = Store.load(), styleBefore = DashboardPrefs.shared.cardStyle, marksBefore = CardSlots.marks
    defer { try? Store.save(before); Store.removeStatus(lab.id); DashboardPrefs.shared.cardStyle = styleBefore; CardSlots.marks = marksBefore }
    try! Store.save([lab])
    CardSlots.marks = true
    // a Wednesday, noon, in the Mac's own zone, so the written times are the same in any
    let gregorian = Calendar(identifier: .gregorian)
    let now = gregorian.date(from: DateComponents(year: 2031, month: 3, day: 12, hour: 12))!
    let pinnedBefore = ViewClock.pinned
    ViewClock.pinned = now
    defer { ViewClock.pinned = pinnedBefore }
    let acts = LauncherActions(open: { _ in }, terminal: { _ in }, logIn: { _ in }, mainScreen: {}, settings: {})
    let panelActs = DetailsActions(openClaude: {}, refresh: {}, settings: {}, logIn: {})
    let day: TimeInterval = 86400
    // the widest words a row can say: "full · resets 30 May 2034", the widest "d MMM yyyy" of 2026 to 2039 in the row's
    // font (another year's form; the other forms, "Wed 04:44" among them, are narrower)
    let widestDate = gregorian.date(from: DateComponents(year: 2034, month: 5, day: 30, hour: 12))!
    let widestWords = NSHostingView(rootView: Text("full · resets 30 May 2034").font(.system(size: 11.5)).lineLimit(1).fixedSize())
        .fittingSize.width
    let widest = widestDate.timeIntervalSince(now)
    // (percent, seconds to the reset); "longest": a reset in another year beside "in 47 h 59 min"; "widest": that widest
    // date, which still stands beside the box in the narrowest host (274 pt), with under 2 pt to spare; "long-name": a
    // model name longer than any of today's, which puts the box under the rows where it can't stand beside them
    let cases: [(name: String, five: (Double, TimeInterval), week: (Double, TimeInterval), fable: (Double, TimeInterval)?,
                 model: String)] = [
        ("two-full", (100, 3 * 3600 + 20 * 60), (100, 2 * day + 9 * 3600), nil, "Fable"),
        ("weekday", (100, 3 * 3600 + 20 * 60), (100, 5 * day), (100, 3 * day), "Fable"),
        ("longest", (45, 47 * 3600 + 59 * 60 + 40), (100, 500 * day), (100, 400 * day), "Fable"),
        ("widest", (45, 47 * 3600 + 59 * 60 + 40), (100, widest), (100, widest), "Fable"),
        ("long-name", (45, 3 * 3600 + 20 * 60), (100, 2 * day + 9 * 3600), (45, 3 * day), "Sonnet Extended 5.5"),
    ]
    var failed: [String] = []
    /// A limit's name at its whole width, as the full limit's rows print it.
    func whole(_ name: String) -> CGFloat {
        NSHostingView(rootView: Text(name).font(.system(size: 14, weight: .semibold)).lineLimit(1).fixedSize()).fittingSize.width
    }
    /// `v` laid out at its own height: its rows' marks checked, its picture drawn when RENDER_ONLY picks it. `inset`: the
    /// host's padding each side of the rows, so `width - 2 * inset` is all they may take. `fullBox`: the full box's width
    /// there, 172 in the wide sizes and 128 in the narrow (so a width that should take the wide ones does); nil: not checked.
    func look(_ v: some View, _ name: String, _ width: CGFloat, inset: CGFloat, names: [String], dark: Bool, fullBox: CGFloat?) {
        let rows = names.count
        let box = RowMarksBox()
        let view = v.onPreferenceChange(FullRowMarks.self) { box.marks = $0 }.onPreferenceChange(FullBoxWidth.self) { box.fullBox = $0 }
            .frame(width: width).padding(16)
            .fixedSize(horizontal: false, vertical: true).background(Color(white: dark ? 0.1 : 0.86))
            .environment(\.colorScheme, dark ? .dark : .light)
        let host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = NSRect(x: 0, y: 0, width: width + 32, height: 700)
        let win = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        win.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        host.frame = NSRect(x: 0, y: 0, width: width + 32, height: host.fittingSize.height.rounded(.up))
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        let words = box.marks["words"] ?? [], bars = box.marks["bar"] ?? []
        if words.count != rows || bars.count != rows { failed.append("\(name): \(words.count) words and \(bars.count) bars, want \(rows) of each") }
        if name.contains("-widest-"), (words.map(\.width).max() ?? 0) < widestWords - 0.5 {
            failed.append("\(name): no row says the widest words (\(Int(widestWords.rounded(.up))) pt), so the case checks nothing")
        }
        if let fullBox, box.fullBox != fullBox {
            failed.append("\(name): the full box is \(box.fullBox.map { "\(Int($0))" } ?? "not there") pt wide, want \(Int(fullBox))")
        }
        let boxes = box.marks["box"] ?? []
        if boxes.count != 1 { failed.append("\(name): \(boxes.count) full boxes") }
        for w in words {
            for b in boxes {
                let apart: CGFloat = max(max(b.minX - w.maxX, w.minX - b.maxX), max(b.minY - w.maxY, w.minY - b.maxY))
                if apart < 4 { failed.append("\(name): words \(Int(apart.rounded(.down))) pt from the full box") }
            }
        }
        let all = box.marks.values.flatMap { $0 }
        let left = all.map(\.minX).min() ?? 0, right = all.map(\.maxX).max() ?? 0
        let past = max(16 + inset - left, right - (16 + width - inset))
        if past > 0.5 {
            failed.append("\(name): the rows take \(Int((right - left).rounded(.up))) pt and reach \(Int(past.rounded(.up))) pt past an edge of their \(Int(width - 2 * inset)) pt host")
        }
        for n in Set(names) {
            let taken = box.marks["name:" + n]?.map(\.width).min() ?? 0, want = whole(n)
            if taken < want - 0.5 { failed.append("\(name): “\(n)” is cut (\(Int(taken)) of \(Int(want.rounded(.up))) pt)") }
        }
        // how far apart two rects are side by side and above or below (under 0: they overlap that way)
        var near: [(beside: CGFloat, over: CGFloat)] = []
        for w in words {
            for b in bars {
                let beside: CGFloat = max(b.minX - w.maxX, w.minX - b.maxX)
                let over: CGFloat = max(b.minY - w.maxY, w.minY - b.maxY)
                if beside < 4 && over < 3 { near.append((beside, over)) }
            }
        }
        if let n = near.first {
            let beside = Int(n.beside.rounded(.down)), over = Int(n.over.rounded(.down))
            failed.append("\(name): words touch a bar (\(near.count) time(s); beside by \(beside) pt, above or below by \(over) pt)")
        }
        let starts: [CGFloat] = bars.map { $0.minX }, widths: [CGFloat] = bars.map { $0.width }
        let spread = { (v: [CGFloat]) -> CGFloat in (v.max() ?? 0) - (v.min() ?? 0) }
        if spread(starts) > 1 || spread(widths) > 1 { failed.append("\(name): the bars don't share a column") }
        if let only = ProcessInfo.processInfo.environment["RENDER_ONLY"], !only.split(separator: ",").contains(where: { name.hasPrefix($0) }) { return }
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out + "/\(name).png"))
    }
    for c in cases {
        var rec = StatusRecord(state: "ok"); rec.loginEmail = cy.email; rec.numbersOwner = cy.email; rec.expectedEmail = cy.email
        rec.fiveHour = c.five.0; rec.fiveHourResets = now.addingTimeInterval(c.five.1)
        rec.weekly = c.week.0; rec.weeklyResets = now.addingTimeInterval(c.week.1)
        if let f = c.fable { rec.scoped = [ScopedLimit(name: c.model, percent: f.0, resets: now.addingTimeInterval(f.1))] }
        rec.plan = "Ultra"; rec.updatedAt = now.addingTimeInterval(-60); rec.source = "Anthropic"
        rec.resolved = AccountResolver.resolve(lab, among: [lab], app: .unknown, code: cy, loginEmail: cy.email, names: [:], now: now)
        _ = Store.writeStatus(lab.id, rec)
        let names = ["5-hour", "Week"] + (c.fable == nil ? [] : [c.model])
        // a long model name takes the narrow hosts' box under the rows: its width isn't the check there
        let long = c.name == "long-name"
        for d in PanelDesign.allCases {
            DashboardPrefs.shared.cardStyle = d
            let r = cardRow(lab, now: now)
            let show = ProfileShow.load(lab, now: now)
            var info = DetailsInfo.of(show, name: "Lab", icon: r.icon, problem: nil)
            info.design = d
            for f in [Face.std, .silver] {
                // 448: each of the two columns at the dashboard window's narrowest, where the rows take their wide sizes
                for (place, width, fullBox) in [("card", ProfileCards.minWidth, CGFloat(128)), ("card-wide", CGFloat(448), CGFloat(172))] {
                    look(AccountCard(row: r, actions: acts).environment(\.cardSlots, AccountCard.slots(r, now: now)).environment(\.face, FaceTheme.of(f)),
                         "slots-words-\(place)-\(c.name)-\(d.rawValue)-\(f.rawValue)", width, inset: 15, names: names, dark: !f.isLight,
                         fullBox: long ? nil : fullBox)
                }
                // Settings' two hosts in a card of three columns at its narrowest (340): Accounts' box, 290 inside (the
                // card's 14 and the box's 11 each side), and the Usage panel preview, 274 (the card's 14, SLooks' 7, 12)
                let account = SCard(title: "Accounts") {
                    AccountBox(lamp: FaceTheme.ledOn, badge: "In use", detail: "Ultra plan") {
                        AccountBoxTitle(text: "cy@example.com", clickable: false)
                    } content: {
                        CardLimits(limits: Limit.card(Store.status(for: lab, now: now), entry: lab, now: now), design: d, credits: rec.credits)
                    }
                }
                let preview = SCard(title: "Dock icon") {
                    SRow(label: "Usage panel", stacked: true) {
                        SLooks(options: PanelDesign.allCases, selection: .constant(d), title: { $0.shortTitle }) { d in
                            CardLimits(limits: info.limits, design: d, credits: info.credits).padding(12).faceWindow(radius: 5)
                        }
                    }
                }
                look(account.environment(\.face, FaceTheme.of(f)), "slots-words-accounts-\(c.name)-\(d.rawValue)-\(f.rawValue)",
                     340, inset: 25, names: names, dark: !f.isLight, fullBox: long ? nil : 128)
                look(preview.environment(\.face, FaceTheme.of(f)), "slots-words-usagepanel-\(c.name)-\(d.rawValue)-\(f.rawValue)",
                     340, inset: 33, names: names, dark: !f.isLight, fullBox: long ? nil : 128)
            }
            for dark in [true, false] {
                let mode = dark ? "dark" : "light"
                look(DetailsView(info: info, actions: panelActs), "slots-words-panel-\(c.name)-\(d.rawValue)-\(mode)",
                     452, inset: 16, names: names, dark: dark, fullBox: long ? nil : 172)
                look(CompactView(info: info), "slots-words-compact-\(c.name)-\(d.rawValue)-\(mode)",
                     358, inset: 14, names: names, dark: dark, fullBox: long ? nil : 128)
            }
        }
    }
    let bad = failed.count
    print("slots words: \(cases.count * PanelDesign.allCases.count * 12) pictures looked at, \(bad) problems")
    return failed
}
MainActor.assumeIsolated { slotsRenders() }
if ProcessInfo.processInfo.environment["SLOTS_ONLY"] != nil { print("done"); exit(0) }

// ==================================================================== New profile (NEWPROFILE_ONLY=1)
// New profile's page in each state of its sign-in: unnamed (every Sign in off, one grey line), named, signing in (waiting
// for the browser, amber), signed in without a Claude window (Create green), the Claude window step held by the desktop
// app (a stand-in process list, RunsMonitor.preview: never this Mac's own), done. Std, 1180 wide (three columns). Files
// newprofile-<state>-std-w1180.png. Sample names and addresses only.
@MainActor func newProfileRenders() {
    RunsMonitor.preview = []                          // nothing runs, unless a state says otherwise
    defer { RunsMonitor.preview = nil }
    let wu = Seat(account: uuid(46), organization: uuid(86), email: "wu@example.com")
    let model = SettingsModel(); model.accounts = []
    let face = FaceTheme.of(.std)
    func page(_ d: NewAccountDraft, _ name: String) {
        model.draft = d; model.tick += 1
        snapshot(NewAccountView(draft: .constant(d), model: model).frame(width: 1180, height: 760)
                    .background(Color(white: 0.1)).environment(\.face, face).environment(\.colorScheme, .dark),
                 "newprofile-\(name)-std-w1180", 1180, 760)
    }
    var d = NewAccountDraft(); d.color = .teal; d.menuBar = true      // (as New profile's page starts it: SettingsModel.startNew)
    page(d, "unnamed")
    d.name = "Work"
    page(d, "named")
    var s = d; try! NewAccountSetup.createCode(&s); s.signInRunning = true; s.signInAsked = Date()
    page(s, "signing-in")
    NewAccountSetup.discard(s, claude: nil)
    var off = d; off.claudeWindow = false; try! NewAccountSetup.createCode(&off); sign(off.configDir, wu)
    page(off, "signed-in-no-window")
    NewAccountSetup.discard(off, claude: nil)
    var w = d; try! NewAccountSetup.createCode(&w); sign(w.configDir, wu)
    RunsMonitor.preview = [ClaudeRun(id: 9911, kind: .desktop, folder: FolderKey.standardDataDir)]   // the desktop app open
    page(w, "window-step")
    RunsMonitor.preview = []
    try! NewAccountSetup.makeWindowFolder(&w)
    try! JSONSerialization.data(withJSONObject: ["lastKnownAccountUuid": wu.account]).write(to: URL(fileURLWithPath: expand(w.dataDir) + "/config.json"))
    page(w, "done")
    NewAccountSetup.discard(w, claude: nil)
    model.draft = nil
}
MainActor.assumeIsolated { newProfileRenders() }
if ProcessInfo.processInfo.environment["NEWPROFILE_ONLY"] != nil { print("done"); exit(0) }

// ==================================================================== the Dock icon's preview (DOCKPREVIEW_ONLY=1, ProfileCore step 0)
// The preview Settings' tile and the Dock's tile draw (`preview(_:status:)`), from each record as the app keeps it: a good read, a
// signed-out, an expired and a split profile (no numbers, not the samples 23 % and 41 %), a login on another account (the warning
// dot), and no record at all (the Dock: none; Settings' tile: the samples). Std, 340 and 460. Files dockpreview-std-w<width>.png.
@MainActor func dockPreviewRenders() {
    let now = Date()
    func entry(_ id: String, _ label: String) -> AccountEntry {
        var e = AccountEntry(id: id, name: id, label: label, configDir: "~/.claude-\(id)"); e.desktop = .separate
        e.desktopDataDir = "~/Library/Application Support/Claude-\(id)"; return e
    }
    func record(_ state: String, _ who: Seat, week: Double?, five: Double?) -> StatusRecord {
        var r = StatusRecord(state: state); r.loginEmail = state == "noLogin" ? nil : who.email; r.expectedEmail = who.email
        r.weekly = week; r.fiveHour = five; r.updatedAt = now.addingTimeInterval(-60); r.source = "Anthropic"
        r.weeklyResets = now.addingTimeInterval(2 * 86400); r.fiveHourResets = now.addingTimeInterval(3600); r.plan = "Max"
        return r
    }
    let pat = Seat(account: uuid(41), organization: uuid(81), email: "pat@example.com")
    let mo = Seat(account: uuid(42), organization: uuid(82), email: "mo@example.com")
    let okE = entry("dok", "OK"), outE = entry("dout", "OUT"), expE = entry("dexp", "EXP"), splE = entry("dspl", "SPL"),
        mixE = entry("dmix", "MIX"), noneE = entry("dnone", "NEW")
    _ = Store.writeStatus(okE.id, record("ok", pat, week: 64, five: 12))
    _ = Store.writeStatus(outE.id, record("noLogin", pat, week: 61, five: 22))      // numbers saved, then signed out
    _ = Store.writeStatus(expE.id, record("expired", pat, week: 90, five: 100))
    var mix = record("ok", pat, week: 35, five: 20); mix.loginEmail = mo.email       // Claude Code on another account than the folder names
    _ = Store.writeStatus(mixE.id, mix)
    sign(splE.configDir, mo)
    try? fm.createDirectory(atPath: expand(splE.desktopDataDir), withIntermediateDirectories: true)
    try! JSONSerialization.data(withJSONObject: ["lastKnownAccountUuid": pat.account]).write(to: URL(fileURLWithPath: expand(splE.desktopDataDir) + "/config.json"))
    var spl = record("ok", mo, week: 100, five: nil); spl.numbersOwner = mo.email; spl.noFiveHour = true
    spl.resolved = AccountResolver.resolve(splE, among: [splE], app: AppSignIn.cached(for: splE), code: mo, loginEmail: mo.email, names: [:], now: now)
    _ = Store.writeStatus(splE.id, spl)
    print("split:", ProfileShow.load(splE, now: now).display.split != nil ? "yes" : "NO (the app's account wasn't read)")
    let face = FaceTheme.of(.std)
    func tile(_ e: AccountEntry, _ what: String, sample: Bool = false, note: String? = nil) -> some View {
        VStack(spacing: 4) {
            Image(nsImage: preview(e, status: Store.status(for: e), sample: sample)).resizable().frame(width: 96, height: 96)
            Text(what).font(.system(size: 11, weight: .semibold)).foregroundColor(.white)
            Text(note ?? " ").font(.system(size: 10)).foregroundColor(Color(white: 0.65)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }.frame(width: 96)
    }
    for w in [CGFloat(340), 460] {
        let all = VStack(alignment: .leading, spacing: 14) {
            Text("The Dock icon's preview, from each profile's record").font(.system(size: 12, weight: .semibold)).foregroundColor(.white)
            HStack(alignment: .top, spacing: 10) {
                tile(okE, "Good read", note: "12 % and 64 %")
                tile(outE, "Signed out", note: "saved numbers dropped")
                tile(expE, "Expired", note: "saved numbers dropped")
            }
            HStack(alignment: .top, spacing: 10) {
                tile(splE, "Split", note: "app on pat@, Claude Code on mo@")
                tile(mixE, "Other account", note: "the warning dot")
                tile(noneE, "No record", note: "existing profile: none")
            }
            HStack(alignment: .top, spacing: 10) {
                tile(noneE, "New profile", sample: true, note: "not saved yet: samples")
            }
        }
        snapshot(VStack { all }.frame(width: w, alignment: .leading).padding(16).background(Color(white: 0.1))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .environment(\.face, face).environment(\.colorScheme, .dark), "dockpreview-std-w\(Int(w))", w + 32, 640)
        // Settings' panel preview (samplePanel): the limits it draws, from the same records; the samples only with no record
        func panel(_ e: AccountEntry, _ what: String, sample: Bool = false) -> some View {
            VStack(alignment: .leading, spacing: 6) {
                Text(what).font(.system(size: 11, weight: .semibold)).foregroundColor(.white)
                LimitsView(limits: samplePanel(e, status: Store.status(for: e), sample: sample).limits, design: .glow, large: false)
            }
        }
        let panels = VStack(alignment: .leading, spacing: 14) {
            Text("Settings' panel preview, from each profile's record").font(.system(size: 12, weight: .semibold)).foregroundColor(.white)
            panel(okE, "Good read"); panel(outE, "Signed out"); panel(expE, "Expired"); panel(splE, "Split")
            panel(noneE, "Existing profile, no record: none")
            panel(noneE, "New profile (not saved yet): the samples", sample: true)
        }
        snapshot(VStack { panels }.frame(width: w, alignment: .leading).padding(16).background(Color(white: 0.1))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .environment(\.face, face).environment(\.colorScheme, .dark), "dockpreview-panel-std-w\(Int(w))", w + 32, 1100)
    }
}

if ProcessInfo.processInfo.environment["DOCKPREVIEW_ONLY"] != nil {
    MainActor.assumeIsolated { dockPreviewRenders() }
    print("done"); exit(0)
}

// ==================================================================== the 3a surfaces (SHOW3A_ONLY=1, ProfileCore step 3a)
// The menu bar icon (Levels and System colours, on a dark bar) with its row and menu, and the Dock icon's face, menu and
// panel, as the apps draw them from each profile's one value (ProfileShow): fresh, last known with a full week (10 min),
// old (40 min), full and fresh, a sign-in that can't be read, a sign-in on another account, expired. Std, 460. Files
// show3a-<case>-std-w460.png. Sample data only: Main on ann@, ben@ on standby.
@MainActor func show3aRenders() {
    let now = Date()
    let ann = Seat(account: uuid(51), organization: uuid(91), email: "ann@example.com")
    let ben = Seat(account: uuid(52), organization: uuid(92), email: "ben@example.com")
    var e = AccountEntry(id: "s3a", name: "Main", label: "MAIN", configDir: "~/.claude-s3a"); e.seat = ann; e.claudeWindow = false
    e.standby = [StandbyAccount(email: ben.email!, seat: ben, id: "kb", plan: "Max", lastInUse: now.addingTimeInterval(-86400))]
    e.menuBar = true
    try! Store.save([e])
    func rec(_ state: String, week: Double, five: Double, age: TimeInterval, login: String? = "ann@example.com") -> StatusRecord {
        var r = StatusRecord(state: state); r.loginEmail = state == "noLogin" ? nil : login; r.expectedEmail = ann.email
        r.weekly = week; r.fiveHour = five; r.updatedAt = now.addingTimeInterval(-age); r.source = "Anthropic"; r.plan = "Max"
        r.weeklyResets = now.addingTimeInterval(2 * 86400 + 3 * 3600); r.fiveHourResets = now.addingTimeInterval(2 * 3600)
        r.resolved = AccountResolver.resolve(e, among: [e], app: .unknown, code: ann, loginEmail: login, names: [:], now: now)
        if state == "denied" { r.problem = FetchState.deniedWords }
        return r
    }
    let cases: [(String, StatusRecord)] = [
        ("fresh", rec("ok", week: 64, five: 12, age: 60)), ("lastknown", rec("ok", week: 100, five: 30, age: 10 * 60)),
        ("old", rec("ok", week: 64, five: 12, age: 40 * 60)), ("full", rec("ok", week: 100, five: 30, age: 60)),
        ("denied", rec("denied", week: 64, five: 12, age: 60)), ("mismatch", rec("ok", week: 64, five: 12, age: 60, login: ben.email)),
        ("expired", rec("expired", week: 64, five: 12, age: 60))]
    let face = FaceTheme.of(.std)
    for (name, r) in cases {
        _ = Store.writeStatus(e.id, r)
        // as the agent and the Dock app build them (Agent's MenuBarItems.Profile, DockIconPanel's face, menu and panel)
        let show = ProfileShow.load(e, now: now)
        let profile = MenuBarItems.Profile(show: show)
        let items = MenuBarItems(profiles: { [profile] }, refresh: { _ in })
        let barMenu = NSMenu(title: e.id); items.menuNeedsUpdate(barMenu)
        let dockApp = DockIconPanel(e); dockApp.show = show
        let tile = dockApp.model(), panel = dockApp.detailsInfo(), dockMenu = dockApp.profileMenu()
        func glyph(_ colours: MenuBarColours) -> NSImage {
            var look = e.menuBarLook; look.colours = colours; look.style = .barsNumber
            return MenuBarGlyph(look: look, item: MenuBarItems.item(profile, now: now)).image(dark: true)
        }
        let all = VStack(alignment: .leading, spacing: 10) {
            Text("\(name): the menu bar").font(.system(size: 12, weight: .semibold)).foregroundColor(.white)
            HStack(spacing: 8) {
                ForEach([MenuBarColours.levels, .system], id: \.self) { c in
                    Image(nsImage: glyph(c)).padding(6).background(Color(white: 0.25)).clipShape(RoundedRectangle(cornerRadius: 5))
                }
            }
            MenuBarRow(profile: profile, now: now).frame(width: 330).background(Color(white: 0.19)).clipShape(RoundedRectangle(cornerRadius: 9))
            AtlasMenu(Array(barMenu.items.dropFirst()))
            Text("\(name): the Dock icon").font(.system(size: 12, weight: .semibold)).foregroundColor(.white)
            Image(nsImage: Painter.image(tile, pixels: 128)).resizable().frame(width: 96, height: 96)
            AtlasMenu(dockMenu.items)
            DetailsView(info: panel, actions: DetailsActions(openClaude: {}, refresh: {}, settings: {}, logIn: {})).fixedSize()
        }
        snapshot(all.frame(width: 460, alignment: .leading).padding(16).background(Color(white: 0.1))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .environment(\.face, face).environment(\.colorScheme, .dark), "show3a-\(name)-std-w460", 492, 2000)
    }
}

if ProcessInfo.processInfo.environment["SHOW3A_ONLY"] != nil {
    MainActor.assumeIsolated { show3aRenders() }
    print("done"); exit(0)
}

// ==================================================================== the dashboard card (CARD3B_ONLY=1, ProfileCore step 3b)
// The card in each state, as the dashboard builds it from the profile's record: fresh, last known with a full week (10 min),
// old (40 and 70 min), full, a sign-in that can't be read (with numbers and without), on another account, expired, signed
// out, another profile's account, unconfirmed, the split (by hand, the app's account by id only, a switch waiting) and no
// record. Std, 340 and 460. Files card3b-<case>-std-w<width>.png. Sample data only: Main on ann@, ben@ on standby; Work on
// cat@; the split's Main2 with the app on pat@ and Claude Code on mo@.
@MainActor func card3bRenders() {
    let now = Date()
    let ann = Seat(account: uuid(71), organization: uuid(171), email: "ann@example.com")
    let ben = Seat(account: uuid(72), organization: uuid(172), email: "ben@example.com")
    let cat = Seat(account: uuid(73), organization: uuid(173), email: "cat@example.com")
    let pat = Seat(account: uuid(74), organization: uuid(174), email: "pat@example.com")
    let mo = Seat(account: uuid(75), organization: uuid(175), email: "mo@example.com")
    var e = AccountEntry(id: "c3b", name: "Main", label: "MAIN", configDir: "~/.claude-c3b"); e.seat = ann; e.claudeWindow = false
    e.standby = [StandbyAccount(email: ben.email!, seat: ben, id: "kb", plan: "Max", lastInUse: now.addingTimeInterval(-86400))]
    var work = AccountEntry(id: "c3w", name: "Work", label: "WORK", configDir: "~/.claude-c3w"); work.seat = cat; work.claudeWindow = false
    var s = AccountEntry(id: "c3s", name: "Main2", label: "MAIN", configDir: "~/.claude-c3s"); s.seat = mo; s.claudeWindow = true
    s.desktop = .separate; s.desktopDataDir = "~/Library/Application Support/Claude-c3s"
    s.standby = [StandbyAccount(email: pat.email!, seat: pat, id: "kp", plan: "Max")]
    try! Store.save([e, work, s])
    func rec(_ state: String, week: Double?, five: Double?, age: TimeInterval, login: String? = "ann@example.com", code: Seat? = nil,
             unconfirmed: Bool = false) -> StatusRecord {
        let code = code ?? ann
        var r = StatusRecord(state: state); r.loginEmail = state == "noLogin" ? nil : login; r.expectedEmail = code.email
        r.weekly = week; r.fiveHour = five; r.updatedAt = now.addingTimeInterval(-age); r.source = "Anthropic"; r.plan = "Max"
        r.weeklyResets = now.addingTimeInterval(2 * 86400 + 3 * 3600); r.fiveHourResets = now.addingTimeInterval(2 * 3600)
        r.resolved = AccountResolver.resolve(e, among: [e, work], app: .unknown, code: code, loginEmail: login, names: [:], now: now)
        if state == "denied" { r.problem = FetchState.deniedWords }
        if unconfirmed { r.ownerUnconfirmed = true }
        return r
    }
    func splitRec(_ app: AppSignIn.Login, newest: SwitchReceipt? = nil) -> StatusRecord {
        var r = StatusRecord(state: "ok"); r.loginEmail = mo.email; r.numbersOwner = mo.email; r.expectedEmail = mo.email
        r.weekly = 100; r.weeklyResets = now.addingTimeInterval(41 * 3600); r.noFiveHour = true; r.plan = "Ultra"; r.updatedAt = now
        r.source = "Anthropic"
        r.resolved = AccountResolver.resolve(s, among: [s], app: app, code: mo, loginEmail: mo.email, names: [:], newestSwitch: newest, now: now)
        return r
    }
    let appPat = AppSignIn.Login(account: pat.account, org: pat.organization, state: .known, source: "log", at: now)
    let appAnon = AppSignIn.Login(account: uuid(76), org: uuid(176), state: .known, source: "log", at: now)
    var toMo = SwitchReceipt(id: SwitchLedger.receiptID(now, "c3s"), profile: "c3s", standby: "km", dataDir: "/x", from: SeatID(pat), to: SeatID(mo), started: now)
    toMo.steps = [SwitchReceipt.Step(kind: .entry, path: "/x/a", sha: nil, parked: nil, original: nil, done: true)]
    toMo.linked = now
    let cases: [(String, AccountEntry, StatusRecord?)] = [
        ("fresh", e, rec("ok", week: 64, five: 12, age: 60)), ("lastknown", e, rec("ok", week: 100, five: 30, age: 10 * 60)),
        ("old40", e, rec("ok", week: 64, five: 12, age: 40 * 60)), ("old70", e, rec("ok", week: 64, five: 12, age: 70 * 60)),
        ("full", e, rec("ok", week: 100, five: 30, age: 60)), ("denied", e, rec("denied", week: 64, five: 12, age: 60)),
        ("denied-none", e, rec("denied", week: nil, five: nil, age: 60)), ("mismatch", e, rec("ok", week: 64, five: 12, age: 60, login: ben.email)),
        ("expired", e, rec("expired", week: 64, five: 12, age: 60)), ("signedout", e, rec("noLogin", week: 64, five: 12, age: 60)),
        ("clash", e, rec("ok", week: 64, five: 12, age: 60, login: cat.email, code: cat)),
        ("unconfirmed", e, rec("ok", week: 100, five: 30, age: 60, unconfirmed: true)),
        ("split", s, splitRec(appPat)), ("split-anon", s, splitRec(appAnon)), ("split-switching", s, splitRec(appPat, newest: toMo)),
        ("norecord", e, nil)]
    let face = FaceTheme.of(.std)
    let acts = LauncherActions(open: { _ in }, terminal: { _ in }, logIn: { _ in }, mainScreen: {}, settings: {})
    for (name, p, r) in cases {
        if let r { _ = Store.writeStatus(p.id, r) } else { Store.removeStatus(p.id) }
        for w in [CGFloat(340), 460] {
            snapshot(AccountCard(row: cardRow(p, now: now), actions: acts).frame(width: w).fixedSize(horizontal: false, vertical: true)
                        .environment(\.settingsColumnWidth, w).padding(16).background(Color(white: 0.1))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .environment(\.face, face).environment(\.colorScheme, .dark), "card3b-\(name)-std-w\(Int(w))", w + 32, 420)
        }
    }
}

if ProcessInfo.processInfo.environment["CARD3B_ONLY"] != nil {
    MainActor.assumeIsolated { card3bRenders() }
    print("done"); exit(0)
}

// ==================================================================== Settings ▸ Accounts, the Switch page, the Dock panel (SHOW3C_ONLY=1, step 3c)
// For each state: Settings ▸ Accounts (the profile's settings, its top), the Switch page's in-use box (the page's top), the
// Dock icon's panel and Settings' preview of it (side by side), as the app builds them from the profile's record: fresh, old
// (40 min), a sign-in that can't be read, expired, a clash (Main's folder on Work's account; Work also renamed), the split
// (by hand, and the app's account by id only) and no record. Std, 460. Files show3c-<case>-<surface>-std.png. Sample data
// only: Main on ann@ (ben@ on standby), Work on cat@; Main2 with the app on pat@, Claude Code on mo@.
@MainActor func show3cRenders() {
    let now = Date()
    let ann = Seat(account: uuid(91), organization: uuid(191), email: "ann@example.com")
    let ben = Seat(account: uuid(92), organization: uuid(192), email: "ben@example.com")
    let cat = Seat(account: uuid(93), organization: uuid(193), email: "cat@example.com")
    let pat = Seat(account: uuid(94), organization: uuid(194), email: "pat@example.com")
    let mo = Seat(account: uuid(95), organization: uuid(195), email: "mo@example.com")
    var e = AccountEntry(id: "c3m", name: "Main", label: "MAIN", configDir: "~/.claude-c3m"); e.seat = ann; e.claudeWindow = false
    e.standby = [StandbyAccount(email: ben.email!, seat: ben, id: "kb", plan: "Max", lastInUse: now.addingTimeInterval(-86400))]
    var work = AccountEntry(id: "c3k", name: "Work", label: "WORK", configDir: "~/.claude-c3k"); work.seat = cat; work.claudeWindow = false
    var s = AccountEntry(id: "c3t", name: "Main2", label: "MAIN", configDir: "~/.claude-c3t"); s.seat = mo; s.claudeWindow = true
    s.desktop = .separate; s.desktopDataDir = "~/Library/Application Support/Claude-c3t"
    s.standby = [StandbyAccount(email: pat.email!, seat: pat, id: "kp", plan: "Max")]
    for d in [e.configDir, work.configDir, s.configDir] { try? fm.createDirectory(atPath: expand(d), withIntermediateDirectories: true) }
    try! Store.save([e, work, s])
    let model = SettingsModel(); model.accounts = [e, work, s]
    func rec(_ state: String, week: Double?, five: Double?, age: TimeInterval, login: String? = "ann@example.com", code: Seat? = nil) -> StatusRecord {
        let code = code ?? ann
        var r = StatusRecord(state: state); r.loginEmail = state == "noLogin" ? nil : login; r.expectedEmail = code.email
        r.weekly = week; r.fiveHour = five; r.updatedAt = now.addingTimeInterval(-age); r.source = "Anthropic"; r.plan = "Max"
        r.weeklyResets = now.addingTimeInterval(2 * 86400 + 3 * 3600); r.fiveHourResets = now.addingTimeInterval(2 * 3600)
        r.resolved = AccountResolver.resolve(e, among: [e, work], app: .unknown, code: code, loginEmail: login, names: [:], now: now)
        if state == "denied" { r.problem = FetchState.deniedWords }
        return r
    }
    func splitRec(_ app: AppSignIn.Login) -> StatusRecord {
        var r = StatusRecord(state: "ok"); r.loginEmail = mo.email; r.numbersOwner = mo.email; r.expectedEmail = mo.email
        r.weekly = 30; r.weeklyResets = now.addingTimeInterval(41 * 3600); r.noFiveHour = true; r.plan = "Ultra"
        r.updatedAt = now.addingTimeInterval(-120); r.source = "Anthropic"
        r.resolved = AccountResolver.resolve(s, among: [s], app: app, code: mo, loginEmail: mo.email, names: [:], now: now)
        return r
    }
    let appPat = AppSignIn.Login(account: pat.account, org: pat.organization, state: .known, source: "log", at: now)
    let appAnon = AppSignIn.Login(account: uuid(96), org: uuid(196), state: .known, source: "log", at: now)
    var renamed = work; renamed.name = "Office"
    var longWork = work; longWork.name = "Marketing Campaigns Team"
    var longClash = rec("ok", week: nil, five: nil, age: 60, login: cat.email, code: cat)
    longClash.resolved = AccountResolver.resolve(e, among: [e, longWork], app: .unknown, code: cat, loginEmail: cat.email, names: [:], now: now)
    // the profile's own account (ann, ticked in a clash) also remembered on its standby list: one row in the menus, not two
    var ownStandby = e; ownStandby.standby.append(StandbyAccount(email: ann.email!, seat: ann, id: "ka"))
    // a record whose resolver worked out no account: the folder's own address stands in for the account in use (the Switch
    // page's in-use box), outside a clash
    var oldRecord = rec("ok", week: 64, five: 12, age: 60); oldRecord.resolved?.email = nil; oldRecord.resolved?.account = nil
    let cases: [(String, AccountEntry, StatusRecord?, [AccountEntry])] = [
        ("fresh", e, rec("ok", week: 64, five: 12, age: 60), [e, work, s]),
        ("oldrecord", e, oldRecord, [e, work, s]),
        ("clash-none", e, rec("ok", week: nil, five: nil, age: 60, login: cat.email, code: cat), [e, work, s]),
        // the other profile with a long name: the words don't fit the panel, the short form does
        ("clash-none-long", e, longClash, [e, longWork, s]),
        ("old40", e, rec("ok", week: 64, five: 12, age: 40 * 60), [e, work, s]),
        ("denied", e, rec("denied", week: 64, five: 12, age: 60), [e, work, s]),
        ("expired", e, rec("expired", week: 64, five: 12, age: 60), [e, work, s]),
        ("clash", e, rec("ok", week: 64, five: 12, age: 60, login: cat.email, code: cat), [e, work, s]),
        ("clash-renamed", e, rec("ok", week: 64, five: 12, age: 60, login: cat.email, code: cat), [e, renamed, s]),
        ("clash-own-standby", ownStandby, rec("ok", week: 64, five: 12, age: 60, login: cat.email, code: cat), [ownStandby, work, s]),
        ("split", s, splitRec(appPat), [e, work, s]), ("split-anon", s, splitRec(appAnon), [e, work, s]),
        ("norecord", e, nil, [e, work, s])]
    let face = FaceTheme.of(.std)
    func framed(_ v: some View, _ w: CGFloat) -> some View {
        v.environment(\.settingsColumnWidth, w).frame(width: w, alignment: .leading).padding(16).background(Color(white: 0.1))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .environment(\.face, face).environment(\.colorScheme, .dark)
    }
    let noop = DetailsActions(openClaude: {}, refresh: {}, settings: {}, logIn: {})
    for (name, p, r, all) in cases {
        model.accounts = all
        if let r { _ = Store.writeStatus(p.id, r) } else { Store.removeStatus(p.id) }
        model.tick += 1
        snapshot(framed(AccountSettings(entry: .constant(p), model: model, width: 460).frame(height: 760, alignment: .top).clipped(), 460),
                 "show3c-\(name)-settings-std", 492, 800)
        snapshot(framed(SwitchPage(entry: p, standby: p.standby[0], model: model, runner: model.runner(of: p.id), width: 460)
                            .frame(height: 560, alignment: .top).clipped(), 460), "show3c-\(name)-switch-std", 492, 600)
        // the clash move-back: the page with the profile's own account picked (its "What changes" says where cat stays)
        if let own = p.standby.first(where: { $0.id == "ka" }) {
            snapshot(framed(SwitchPage(entry: p, standby: own, model: model, runner: model.runner(of: p.id), width: 460)
                                .frame(height: 1500, alignment: .top).clipped(), 460), "show3c-\(name)-switch-back-std", 492, 1540)
        }
        let preview = samplePanel(p, status: Store.status(for: p), now: now)
        let panel = DetailsInfo.of(ProfileShow.load(p, now: now), name: preview.name, icon: preview.icon, problem: Store.status(for: p)?.problem)
        let panels = HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Dock panel").font(.caption.bold()).foregroundColor(.white)
                DetailsView(info: panel, actions: noop).fixedSize()
            }
            VStack(alignment: .leading, spacing: 6) {
                // only what Settings ▸ the Dock icon ▸ Usage panel draws of it: the limits as each look shows them, and
                // the credits (Settings.swift, SLooks over sampleInfo)
                Text("Settings' preview").font(.caption.bold()).foregroundColor(.white)
                CardLimits(limits: preview.limits, design: p.panelDesign, credits: preview.credits)
                    .padding(12).frame(width: 300).faceWindow(radius: 5)
            }
        }
        snapshot(framed(panels, 760), "show3c-\(name)-panel-std", 792, 700)
        // the menu bar row and the Dock icon's menu, as the agent and the Dock app build them from the same value
        let show = ProfileShow.load(p, now: now)
        let dockApp = DockIconPanel(p); dockApp.show = show
        let barProfile = MenuBarItems.Profile(show: show)
        let barMenu = NSMenu(title: p.id); MenuBarItems(profiles: { [barProfile] }, refresh: { _ in }).menuNeedsUpdate(barMenu)
        let menus = VStack(alignment: .leading, spacing: 8) {
            Text("Menu bar row").font(.caption.bold()).foregroundColor(.white)
            MenuBarRow(profile: barProfile, now: now)
                .background(Color(white: 0.19)).clipShape(RoundedRectangle(cornerRadius: 9))
            Text("Menu bar menu").font(.caption.bold()).foregroundColor(.white)
            AtlasMenu(Array(barMenu.items.dropFirst().prefix(5)))
            Text("Dock menu").font(.caption.bold()).foregroundColor(.white)
            AtlasMenu({ let items = dockApp.profileMenu().items; return Array(items.prefix(2)) + items.filter { $0.submenu != nil } }())
        }
        snapshot(framed(menus, 460), "show3c-\(name)-menus-std", 492, 900)
    }
}

if ProcessInfo.processInfo.environment["SHOW3C_ONLY"] != nil {
    MainActor.assumeIsolated { show3cRenders() }
    print("done"); exit(0)
}

MainActor.assumeIsolated {
    // (named "Main": the app puts "Claude " before a profile's name itself)
    var main = AccountEntry(id: "main", name: "Main", label: "MAIN", configDir: "~/.claude"); main.seat = u1
    main.desktop = .separate; main.desktopDataDir = "~/Library/Application Support/Claude-main"
    let k2 = StandbyAccount(email: u2.email!, seat: u2, id: "k2", plan: "Ultra", lastInUse: Date().addingTimeInterval(-3 * 86400),
                            lastWeek: 12, lastWeekResets: Date().addingTimeInterval(4 * 86400))
    let k3 = StandbyAccount(email: u3.email!, seat: u3, id: "k3", plan: "Max", lastInUse: Date().addingTimeInterval(-9 * 86400),
                            lastWeek: 100, lastWeekResets: Date().addingTimeInterval(2 * 86400))
    main.standby = [k2, k3]
    var empty = main; empty.id = "nobackups"      // the same profile, but no backup of it yet
    try! JSONEncoder().encode(ConfigFile(accounts: [main])).write(to: Store.configURL)
    let model = SettingsModel()
    model.accounts = [main]

    // ---- the backups: an older one, one by Back up now, one an old switch made (26.11.13 and earlier)
    let src = SessionsBackup.Source(main)
    let place = BackupPrefs.placeURL
    let now = Date()
    addEntries(0, 22, archivedBelow: 6); addTranscripts(0, 19); writeWindow(tasks: 2)
    let mOld = try! SessionsBackup.make(src, kind: .manual, place: place, now: now.addingTimeInterval(-20 * 86400)); fixPatch(mOld, seconds: 2)
    addEntries(22, 41, archivedBelow: 9); addTranscripts(19, 37); writeWindow(tasks: 3)
    let mMan = try! SessionsBackup.make(src, kind: .manual, place: place, now: now.addingTimeInterval(-2 * 86400 - 3600)); fixPatch(mMan, seconds: 3)
    let rid = SessionsBackup.newID(now.addingTimeInterval(-86400)) + "-main"
    var rc = SwitchReceipt(id: rid, profile: "main", standby: "k2", dataDir: wd, from: SeatID(u1), to: SeatID(u2), started: now.addingTimeInterval(-86400))
    let mSw = try! SessionsBackup.make(src, kind: .beforeSwitch(rid), transcripts: true, place: place, now: now.addingTimeInterval(-86400 - 7200)); fixPatch(mSw, seconds: 4)
    rc.backup = mSw.id; rc.backupPlace = place.path
    rc.steps = (0..<24).map { _ in SwitchReceipt.Step(kind: .entry, path: "/x", sha: nil, parked: "/p", original: "/o", done: true) }
    var saved = rc; saved.linked = now.addingTimeInterval(-86400 + 600)      // a switch that finished: not "stopped half way"
    saveReceipt(saved)
    print("backups:", mOld.id, mMan.id, mSw.id)

    let bgDark = Color(white: 0.1), bgLight = Color(white: 0.84)
    @MainActor func framed(_ v: some View, _ f: Face, _ w: CGFloat, column: CGFloat? = nil) -> some View {
        let face = FaceTheme.of(f)
        return v.environment(\.settingsColumnWidth, column ?? w)
            .frame(width: w).padding(16)
            .background(face.light ? bgLight : bgDark)
            .environment(\.face, face).environment(\.colorScheme, face.light ? .light : .dark)
    }
    let widths: [(String, CGFloat)] = [("w460", 460), ("w340", 340)]

    // the default-profile page (its Experimental panel first): Main's own window as the one that becomes the usual app's
    if ProcessInfo.processInfo.environment["EXPERIMENTAL_ONLY"] != nil {
        let dpr = DefaultProfileRunner(situation: DefaultProfile.Situation(kind: .windowOnly, old: main, target: nil), model: model)
        for w in [CGFloat(340), 460, 708] {          // (340: its strip's short form fits)
            snapshot(framed(DefaultProfilePage(model: model, runner: dpr, width: w, counts: DefaultProfile.Preview(), importCarried: false), .std, w),
                     "xdp-default-profile-std-w\(Int(w))", w + 32, 3000)
        }
        // the consent sheet before a risky run: the box off (Continue dimmed), then ticked
        for (tag, on) in [("unticked", false), ("ticked", true)] { for w in [CGFloat(460), 708] {
            snapshot(framed(ExperimentalConsent(flow: "Account switching", onCancel: {}, onContinue: { _ in }, understood: on).frame(width: w), .std, w),
                     "xcs-consent-\(tag)-std-w\(Int(w))", w + 32, 900)
        } }
    }

    // the same page at .moving with its inner restore stopped, being undone and left as it is: the top line says that, not "Moving ●"
    // (xdp-moving-<state>-std-w340/460/708; always drawn, not only under EXPERIMENTAL_ONLY)
    do {
        let dpm = DefaultProfileRunner(situation: DefaultProfile.Situation(kind: .windowOnly, old: main, target: nil), model: model)
        let inner = RestoreRunner(key: RestoreKey(profile: "main", backup: mSw.id, place: place.path), model: model)
        let states: [(String, RestoreRunner.Phase)] = [("stopped", .stopped("Stopped by you. What is back is kept.")), ("undoing", .undoing), ("left", .left)]
        for (tag, ph) in states {
            inner.preview(ph, progress: (52, 86))
            dpm.preview(.moving, inner: inner)
            for w in [CGFloat(340), 460, 708] {
                snapshot(framed(DefaultProfilePage(model: model, runner: dpm, width: w, counts: DefaultProfile.Preview(), importCarried: false), .std, w),
                         "xdp-moving-\(tag)-std-w\(Int(w))", w + 32, 3000)
            }
        }
    }

    // a. the one account answer (AccountResolver): every surface from the same record, side by side, for "the Claude app and
    // Claude Code on different accounts" and "the same account"; the Dock panel before its first read and after; a standby
    // account whose kept sign-in ran out
    let aWidths: [(String, CGFloat)] = [("w340", 340), ("w460", 460), ("w708", 708)]
    let acts = LauncherActions(open: { _ in }, terminal: { _ in }, logIn: { _ in }, mainScreen: {}, settings: {})
    let noop = DetailsActions(openClaude: {}, refresh: {}, settings: {}, logIn: {})
    // the record as it is before each run of record cases (taken again before the one-folder cards below), put back after
    var plainRecord = Store.status("main")
    for (tag, app) in [("a1-surfaces-different", AppSignIn.Login(account: u2.account, org: u2.organization, state: .known, source: "log", at: now)),
                       ("a2-surfaces-same", AppSignIn.Login(account: u1.account, org: u1.organization, state: .known, source: "log", at: now))] {
        var rec = plainRecord ?? StatusRecord(state: "ok")
        rec.resolved = AccountResolver.resolve(main, among: [main], app: app, code: u1, loginEmail: u1.email, names: [:])
        _ = Store.writeStatus("main", rec)
        let st = Store.status(for: main)
        let v = AccountView.of(st)
        let mp = MenuBarItems.Profile(show: ProfileShow.load(main, now: now))
        let panel = DetailsInfo(name: main.name, icon: NSImage(size: NSSize(width: 64, height: 64)), login: st?.loginEmail, expected: nil, mismatch: false,
                                plan: st?.plan, fiveHour: st?.fiveHour, fiveHourResets: st?.fiveHourResets, weekly: st?.weekly, weeklyResets: st?.weeklyResets,
                                updated: now.addingTimeInterval(-60), source: nil, problem: nil, renewNote: nil, needsLogin: false,
                                ownColor: main.ownColor).with(v)
        for f in [Face.std, .silver] { for (wn, w) in aWidths {
            let col = VStack(alignment: .leading, spacing: 12) {
                Text("Menu bar").font(.caption.bold())
                MenuBarRow(profile: mp, now: now).frame(width: min(w, 320))
                Text("Dock menu").font(.caption.bold())
                VStack(alignment: .leading, spacing: 3) {
                    // (its top: the profile and the Claude window, DockTileMenu; no accounts or numbers)
                    Text(DockTileMenu.lines(DockTileMenu.rows(main, ProfileShow.load(main, now: now), windowOpen: false)).prefix(3).joined(separator: "\n"))
                }.font(.system(size: 13))
                Text("Dock panel").font(.caption.bold())
                DetailsView(info: panel, actions: noop).frame(width: min(w, 340))
                Text("Card").font(.caption.bold())
                AccountCard(row: cardRow(main), actions: acts).frame(width: min(w, 460))
                Text("Settings ▸ Accounts").font(.caption.bold())
                AccountSettings(entry: .constant(main), model: model, width: w)
            }
            snapshot(framed(col, f, w), "\(tag)-\(f.rawValue)-\(wn)", w + 32, 4200)
        } }
    }
    // the Dock panel before its first read, and after
    for (tag, updated) in [("a3-panel-reading", Date?.none), ("a4-panel-updated", Date?.some(now.addingTimeInterval(-60)))] {
        let info = DetailsInfo(name: main.name, icon: NSImage(size: NSSize(width: 64, height: 64)), login: u1.email, expected: nil, mismatch: false,
                               plan: "Ultra", fiveHour: nil, fiveHourResets: nil, weekly: updated == nil ? nil : 42, weeklyResets: now.addingTimeInterval(3 * 86400),
                               updated: updated, source: nil, problem: nil, renewNote: nil, needsLogin: false, ownColor: main.ownColor, noFiveHour: true)
            .with(AccountView(label: u1.email, numbersOwner: u1.email, lit: true))
        for f in [Face.std, .silver] { for (wn, w) in aWidths {
            snapshot(framed(DetailsView(info: info, actions: noop).frame(width: min(w, 340)), f, w), "\(tag)-\(f.rawValue)-\(wn)", w + 32, 900)
        } }
    }
    // a standby account whose kept sign-in ran out: no numbers, when they were last read
    var expired = StatusRecord(state: "expired"); expired.loginEmail = u2.email; expired.weekly = 97; expired.updatedAt = now.addingTimeInterval(-3 * 86400)
    let keptStandby = Store.status("main~k2")
    _ = Store.writeStatus("main~k2", expired)
    try? fm.createDirectory(atPath: expand("~/.claude-ultra-2"), withIntermediateDirectories: true)
    for f in [Face.std, .silver] { for (wn, w) in aWidths {
        snapshot(framed(AccountSettings(entry: .constant(main), model: model, width: w), f, w), "a5-standby-expired-\(f.rawValue)-\(wn)", w + 32, 4200)
    } }
    if let k = keptStandby { _ = Store.writeStatus("main~k2", k) }
    if let p = plainRecord { _ = Store.writeStatus("main", p) }

    // 1. Sessions card with 3 backups; 2. with none
    for f in [Face.std, .silver] { for (wn, w) in widths {
        snapshot(framed(SessionsCard(entry: main, model: model), f, w), "1-sessions-3-backups-\(f.rawValue)-\(wn)", w + 32)
        snapshot(framed(SessionsCard(entry: empty, model: model), f, w), "2-sessions-none-\(f.rawValue)-\(wn)", w + 32)
    } }

    // 3. General: the whole column (cropped later): default place, then a custom one
    for f in [Face.std, .silver] { for (wn, w) in widths {
        snapshot(framed(DashboardSettings(width: w), f, w), "3a-general-default-\(f.rawValue)-\(wn)", w + 32, 4200)
    } }
    BackupPrefs.shared.place = "~/Documents/Claude backups/cl_audit"
    for f in [Face.std, .silver] { for (wn, w) in widths {
        snapshot(framed(DashboardSettings(width: w), f, w), "3b-general-custom-\(f.rawValue)-\(wn)", w + 32, 4200)
    } }
    BackupPrefs.shared.place = ""

    // o. the one-folder model: the Switch page in each state, the dashboard card with standby accounts, the Accounts card
    // (Add account's address row, the folders from before), at 340, 460 and 708, Std and Silver
    let oWidths: [(String, CGFloat)] = [("w340", 340), ("w460", 460), ("w708", 708)]
    let r = model.runner(of: "main")
    @MainActor func page(_ e: AccountEntry, _ s: StandbyAccount, _ name: String) {
        for f in [Face.std, .silver] { for (wn, w) in oWidths {
            snapshot(framed(SwitchPage(entry: e, standby: s, model: model, runner: r, width: w), f, w), "\(name)-\(f.rawValue)-\(wn)", w + 32, 2400)
        } }
    }
    let goal = SwitchRunner.Goal(standby: "k2", wantedSeat: u2, wantedEmail: u2.email!, from: u1, started: Date().addingTimeInterval(-75))
    r.preview(.ready, goal: nil, target: k2)
    page(main, k2, "o1-switch-ready")
    // files in ultra-1's folder named like a Code-tab session that aren't one: "Will stay with …" before Switch is pressed,
    // "Left with …" after a switch that moved, and not said after a switch that stopped before the move (LEFT_ONLY=1: these alone)
    let oddNames = ["local_draft.json", "local_copy-2.json"]
    oddNames.forEach { fm.createFile(atPath: "\(odir)/\($0)", contents: Data("{}".utf8)) }
    page(main, k2, "ol1-switch-ready-left")
    let leftPlan: SwitchPlan? = { if case .success(let p) = SwitchEngine.plan(main, standby: k2, owned: []) { return p }; return nil }()
    print("left in place:", leftPlan?.odd.count ?? -1)
    r.preview(.failed("Main's Claude window didn't close; it may be asking about work under way. Answer it, then try again. Nothing moved."),
              goal: goal, target: k2, planned: leftPlan, note: leftPlan.flatMap(SwitchRunner.stayWords), left: leftPlan.flatMap(SwitchRunner.leftBehind),
              failedAt: .closing)
    page(main, k2, "ol2-switch-failed-left")
    // after a switch that moved: its note says what was left (the receipt exists, so the page shows it)
    var leftMoved = SwitchReceipt(id: SwitchLedger.receiptID(Date(), "main"), profile: "main", standby: "k2", dataDir: wd, from: SeatID(u1), to: SeatID(u2), started: Date())
    leftMoved.steps = (leftPlan?.move ?? []).map { SwitchReceipt.Step(kind: .entry, path: $0, sha: nil, parked: nil, original: nil, done: true) }
    r.preview(.waiting, goal: goal, target: k2, planned: leftPlan, receipt: leftMoved, note: leftPlan.flatMap(SwitchRunner.stayWords),
              left: leftPlan.flatMap(SwitchRunner.leftBehind), seen: u1)
    page(main, k2, "ol3-switch-moved-left")
    r.preview(.ready, goal: nil, target: k2)
    oddNames.forEach { try? fm.removeItem(atPath: "\(odir)/\($0)") }
    if ProcessInfo.processInfo.environment["LEFT_ONLY"] != nil { print("done"); exit(0) }
    // the move: what it plans (the window's sessions under ultra-1), then the receipt it leaves (for Undo)
    let swPlan: SwitchPlan? = { if case .success(let p) = SwitchEngine.plan(main, standby: k2, owned: []) { return p }; return nil }()
    var moved = SwitchReceipt(id: SwitchLedger.receiptID(Date(), "main"), profile: "main", standby: "k2", dataDir: wd, from: SeatID(u1), to: SeatID(u2), started: Date())
    moved.steps = (swPlan?.move ?? []).map { SwitchReceipt.Step(kind: .entry, path: $0, sha: nil, parked: nil, original: nil, done: true) }
    r.preview(.closing, goal: goal, target: k2, planned: swPlan)
    page(main, k2, "o10-switch-closing")
    r.preview(.moving, goal: goal, target: k2, planned: swPlan)
    page(main, k2, "o11-switch-moving")
    r.preview(.waiting, goal: goal, target: k2, planned: swPlan, receipt: moved, note: SwitchRunner.heldWords(1), seen: u1)
    page(main, k2, "o2-switch-waiting")
    // the folder signed in to ultra-2: the profile follows it (FolderRules.noteAccounts), ultra-1 stands by
    // (each ends as the app's runner does: noteAccounts, then the record answered again, resolveNow; the window's Claude
    // app signed in to the same account, as the page asks; o3b: the app still on ultra-1)
    func appOn(_ s: Seat) { try! JSONSerialization.data(withJSONObject: ["lastKnownAccountUuid": s.account]).write(to: URL(fileURLWithPath: "\(wd)/config.json")) }
    sign("~/.claude", u2); appOn(u2)
    let after = FolderRules.noteAccounts([main], signedIn: { $0 == "~/.claude" ? u2 : nil }, status: { _ in Store.status(for: main) })[0]
    model.accounts = [after]
    model.resolveNow("main")             // as the runner's end does: the record names ultra-2 at once
    var linked = moved; linked.linked = Date()
    r.preview(.reached, goal: goal, target: k2, planned: swPlan, receipt: linked, seen: u2)
    page(after, k2, "o3-switch-reached")
    // the Claude app not signed in to ultra-2 yet: it is still on ultra-1, which is then the account in use (A's rule),
    // its numbers say they are Claude Code's on ultra-2, and ultra-1 isn't shown as "before" too
    appOn(u1)
    model.resolveNow("main")
    page(after, k2, "o3b-switch-reached-app-still-on-ultra-1")
    // the browser was signed in as ultra-3: the profile is on ultra-3 now
    sign("~/.claude", u3); appOn(u3)
    let onOther = FolderRules.noteAccounts([main], signedIn: { $0 == "~/.claude" ? u3 : nil }, status: { _ in Store.status(for: main) })[0]
    model.accounts = [onOther]
    model.resolveNow("main")
    r.preview(.other(u3.email!), goal: goal, target: k2, planned: swPlan, receipt: moved, seen: u3)
    page(onOther, k2, "o4-switch-other-account")
    sign("~/.claude", u1); appOn(u1)
    model.accounts = [main]
    model.resolveNow("main")
    r.preview(.timedOut, goal: goal, target: k2, planned: swPlan, receipt: moved, seen: u1)
    page(main, k2, "o5-switch-timed-out")
    var undone = moved; undone.undone = Date()
    r.preview(.undone, goal: goal, target: k2, planned: swPlan, receipt: undone)
    page(main, k2, "o12-switch-undone")
    // an Undo that left some things as they were: "Partly undone: … left as …" (one session that changed since, and a file that isn't a
    // session), the receipt open for another Undo (the atlas's row 10 draws it too, but only under ATLAS_SWITCH)
    var partlyBack = moved; partlyBack.left = [URL(fileURLWithPath: moved.steps.first?.path ?? "/x/local_x.json").lastPathComponent, "settings.json"]; partlyBack.partlyUndone = Date()
    r.preview(.failed(SwitchRunner.partlyWords(partlyBack)), goal: goal, target: k2, planned: swPlan, receipt: partlyBack, failedAt: .move)
    page(main, k2, "o13-switch-partly-undone")
    // a session whose Code-tab record is too large to read (over SafeRead.entryMax): held, said apart from a running Claude Code's
    let bigEntry = "\(odir)/local_\(uuid(5001)).json"
    fm.createFile(atPath: bigEntry, contents: Data("{}".utf8))
    if let h = FileHandle(forWritingAtPath: bigEntry) { try? h.truncate(atOffset: UInt64(SafeRead.entryMax + 1)); try? h.close() }
    let bigPlan: SwitchPlan? = { if case .success(let p) = SwitchEngine.plan(main, standby: k2, owned: []) { return p }; return nil }()
    print("too large to read:", bigPlan?.unreadable.count ?? -1, "held:", bigPlan?.held.count ?? -1)
    // (the picture shows another state if the plan didn't find it: stop red, not a quiet wrong picture)
    guard bigPlan?.unreadable.count == 1 else { print("refusing: o14's plan doesn't find the one session too large to read"); exit(1) }
    r.preview(.waiting, goal: goal, target: k2, planned: bigPlan, receipt: moved, note: bigPlan.flatMap(SwitchRunner.stayWords), seen: u1)
    page(main, k2, "o14-switch-unreadable-session")
    try? fm.removeItem(atPath: bigEntry)
    r.preview(.ready, goal: nil, target: k2)
    let again = SwitchRunner.Goal(standby: nil, wantedSeat: u1, wantedEmail: u1.email!, from: u1, started: Date().addingTimeInterval(-30))
    r.preview(.waiting, goal: again, target: nil)
    page(main, k2, "o6-switch-sign-in-again")
    r.preview(.ready, goal: nil, target: k2)
    if swPlan?.moves != true { print("note: the render world has no window sessions to move; o1–o5 show no move") }

    // the dashboard card: the account in use's limits, the standby accounts in unlit trays (no levels); then its week full,
    // the one offered first selected (the card's actions: `acts`, as for the a-renders)
    for f in [Face.std, .silver] { for (wn, w) in oWidths {
        snapshot(framed(AccountCard(row: cardRow(main), actions: acts).frame(width: min(w, 460)), f, w),
                 "o7a-card-standby-\(f.rawValue)-\(wn)", w + 32, 900)
    } }
    status("main", u1.email!, week: 100, fable: 60, resetsIn: 7 * 3600)
    for f in [Face.std, .silver] { for (wn, w) in oWidths {
        snapshot(framed(AccountCard(row: cardRow(main), actions: acts).frame(width: min(w, 460)), f, w),
                 "o7b-card-standby-full-\(f.rawValue)-\(wn)", w + 32, 900)
    } }
    status("main", u1.email!, week: 94, fable: 60, resetsIn: 7 * 3600)
    // the Claude app signed in to ultra-2 while Claude Code is on ultra-1: ultra-2 is in use, the numbers say whose they are;
    // then the app signed out: Claude Code's account, with the muted line
    let appOn2 = AppSignIn.Login(account: u2.account, org: u2.organization, state: .known, source: "log", at: Date())
    let appOut = AppSignIn.Login(account: nil, org: nil, state: .loggedOut, source: "log", at: Date())
    plainRecord = Store.status(for: main)
    for (tag, app) in [("o7c-card-app-other", appOn2), ("o7d-card-app-signed-out", appOut)] {
        // the record as the agent writes it (AccountResolver), then every surface from it
        var rec = plainRecord ?? StatusRecord(state: "ok")
        rec.resolved = AccountResolver.resolve(main, among: [main], app: app, code: u1, loginEmail: u1.email, names: [u2.account: u2.email!])
        _ = Store.writeStatus("main", rec)
        let row = cardRow(main)
        for f in [Face.std, .silver] { for (wn, w) in oWidths {
            snapshot(framed(AccountCard(row: row, actions: acts).frame(width: min(w, 460)), f, w), "\(tag)-\(f.rawValue)-\(wn)", w + 32, 900)
        } }
        if tag == "o7c-card-app-other" {
            // all surfaces side by side: the menu bar row, the Dock menu's top lines, the Dock panel, the card, Settings ▸
            // Accounts and the Switch page's in-use box
            let mp = MenuBarItems.Profile(show: ProfileShow.load(main))
            let v = AccountView.of(Store.status(for: main))
            let panel = DetailsInfo(name: main.name, icon: NSImage(size: NSSize(width: 64, height: 64)), login: rec.loginEmail, expected: nil, mismatch: false,
                                    plan: rec.plan, fiveHour: nil, fiveHourResets: nil, weekly: rec.weekly, weeklyResets: rec.weeklyResets,
                                    updated: Date(), source: nil, problem: nil, renewNote: nil, needsLogin: false, ownColor: main.ownColor,
                                    noFiveHour: true).with(v)
            let noop = DetailsActions(openClaude: {}, refresh: {}, settings: {}, logIn: {})
            for f in [Face.std, .silver] {
                let side = HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Menu bar").font(.caption.bold())
                        MenuBarRow(profile: mp, now: Date()).frame(width: 300)
                        Text("Dock menu").font(.caption.bold())
                        VStack(alignment: .leading, spacing: 3) {
                            Text(DockTileMenu.lines(DockTileMenu.rows(main, ProfileShow.load(main), windowOpen: false)).prefix(3).joined(separator: "\n"))
                        }.font(.system(size: 13)).frame(width: 300, alignment: .leading)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Dock panel").font(.caption.bold())
                        DetailsView(info: panel, actions: noop).frame(width: 340)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Card").font(.caption.bold())
                        AccountCard(row: row, actions: acts).frame(width: 340)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Settings ▸ Accounts").font(.caption.bold())
                        AccountSettings(entry: .constant(main), model: model, width: 340).frame(width: 340, height: 700, alignment: .top).clipped()
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Switch page").font(.caption.bold())
                        SwitchPage(entry: main, standby: k2, model: model, runner: r, width: 340).frame(width: 340, height: 700, alignment: .top).clipped()
                    }
                }.padding(16)
                snapshot(framed(side, f, 1880), "o13-surfaces-app-other-\(f.rawValue)", 1912, 900)
            }
        }
    }
    if let p = plainRecord { _ = Store.writeStatus("main", p) }

    // the Accounts card (the profile's settings page, cropped later): standby rows, a folder from before (~/.claude-ultra-2,
    // signed in, no profile's) offered to the Trash; then the accounts found on this Mac, one known by its id only
    var withOld = main; withOld.leftoverFolders = ["~/.claude-ultra-2"]
    withOld.standby.append(StandbyAccount(email: "ultra-4@example.com", id: "k4"))      // remembered by its address only
    model.accounts = [withOld]
    LeftoverCounts.shared.countNow(withOld.leftoverFolders)      // the card counts off the main thread; a picture can't wait
    var found = main
    found.standby.append(StandbyAccount(email: "", seat: Seat(account: "00000000-0000-4000-8000-000000000071", organization: nil, email: nil), id: "k7"))
    for f in [Face.std, .silver] { for (wn, w) in oWidths {
        snapshot(framed(AccountSettings(entry: .constant(withOld), model: model, width: w), f, w), "o8-accounts-leftover-\(f.rawValue)-\(wn)", w + 32, 3200)
        snapshot(framed(AccountSettings(entry: .constant(found), model: model, width: w), f, w), "o9-accounts-found-\(f.rawValue)-\(wn)", w + 32, 3200)
    } }
    // a folder from before that holds sessions: never offered for the Trash, Show in Finder instead
    sign("~/.claude-old-work", u3)
    for n in 0..<2 { try? fm.createDirectory(atPath: expand("~/.claude-old-work/projects/-p"), withIntermediateDirectories: true)
                     fm.createFile(atPath: expand("~/.claude-old-work/projects/-p/\(uuid(900 + n)).jsonl"), contents: Data("{}\n".utf8)) }
    var withWork = main; withWork.leftoverFolders = ["~/.claude-old-work"]
    model.accounts = [withWork]
    LeftoverCounts.shared.countNow(withWork.leftoverFolders)
    for f in [Face.std, .silver] { for (wn, w) in oWidths {
        snapshot(framed(AccountSettings(entry: .constant(withWork), model: model, width: w), f, w), "o8f-accounts-leftover-sessions-\(f.rawValue)-\(wn)", w + 32, 3200)
    } }
    // Settings ▸ Accounts when this account is another profile's too: the IN USE box's last line, in the info cyan
    // (docs/design/shared-account-sketch.html): in use in “Studio”, in “Studio” and one other, on standby in “Studio”,
    // nobody else (no line). Sample profiles only.
    func sharer(_ id: String, _ name: String, standby: Bool) -> AccountEntry {
        var p = main; p.id = id; p.name = name; p.label = name.uppercased(); p.configDir = "~/.claude-" + id
        if standby {
            p.seat = Seat(account: "00000000-0000-4000-8000-000000000081", organization: nil, email: "studio@example.com")
            p.standby = [StandbyAccount(email: main.seat?.email ?? "", seat: main.seat, id: "sb-" + id)]
        }
        return p
    }
    let sharedCases: [(String, [AccountEntry])] = [
        ("one", [sharer("studio", "Studio", standby: false)]),
        ("two", [sharer("studio", "Studio", standby: false), sharer("lab", "Lab", standby: false)]),
        ("standby", [sharer("studio", "Studio", standby: true)]),
        ("none", [])]
    for (name, others) in sharedCases {
        model.accounts = [main] + others
        for f in [Face.std, .silver] { for (wn, w) in oWidths where w < 700 {
            snapshot(framed(AccountSettings(entry: .constant(main), model: model, width: w).codeCard.fixedSize(horizontal: false, vertical: true), f, w),
                     "shared-\(name)-\(f.rawValue)-\(wn)", w + 32, 900)
        } }
    }
    model.accounts = [main]
    // the account in use signed out, then expired: no bars, Sign in… the one key
    let keepRecord = Store.status("main")
    for (tag, state) in [("o14a-accounts-signed-out", "noLogin"), ("o14b-accounts-expired", "expired")] {
        var st = StatusRecord(state: state); st.loginEmail = state == "expired" ? u1.email : nil; st.expectedEmail = u1.email
        st.resolved = AccountResolver.resolve(main, among: [main], app: .unknown, code: u1, loginEmail: st.loginEmail, names: [:])
        _ = Store.writeStatus("main", st)
        for f in [Face.std, .silver] { for (wn, w) in oWidths {
            snapshot(framed(AccountSettings(entry: .constant(main), model: model, width: w), f, w), "\(tag)-\(f.rawValue)-\(wn)", w + 32, 2400)
        } }
    }
    if let k = keepRecord { _ = Store.writeStatus("main", k) }
    // a sign-in on a profile whose Claude Code folder was deleted: the line, nothing started
    var goneEntry = main; goneEntry.configDir = "~/.claude-gone-render"
    try? fm.removeItem(atPath: expand(goneEntry.configDir))
    let goneWhy = ClaudeCLI.goneLine(goneEntry.configDir) ?? "?"
    r.preview(.failed(goneWhy), goal: goal, target: k2, failedAt: .notStarted)
    page(goneEntry, k2, "o15-switch-folder-gone")
    // a switch that stopped: at the window's close (nothing moved), and at the move with sessions moved (Undo)
    r.preview(.failed("Main's Claude window didn't close; it may be asking about work under way. Answer it, then try again. Nothing moved."),
              goal: goal, target: k2, planned: swPlan, failedAt: .closing)
    page(main, k2, "o16a-switch-failed-window")
    // stopped part way: 12 of the sessions already placed under ultra-2 (real files), the rest not: the tile and What
    // changed give that count, as the app does
    var stoppedPart = moved; stoppedPart.finished = nil
    let dstR = SwitchLedger.scopeDir(wd, SeatID(u2))
    stoppedPart.steps = (swPlan?.move ?? []).prefix(12).map { n in
        let p = (dstR as NSString).appendingPathComponent(n)
        try? fm.createDirectory(atPath: dstR, withIntermediateDirectories: true)
        fm.createFile(atPath: p, contents: Data(#"{"isArchived":false}"#.utf8))
        return SwitchReceipt.Step(kind: .entry, path: p, sha: nil, parked: nil, original: nil, done: true)
    }
    r.preview(.failed("A session couldn't be placed; stopped. Undo puts back what moved."), goal: goal, target: k2, planned: swPlan,
              receipt: stoppedPart, failedAt: .move)
    page(main, k2, "o16b-switch-stopped-part-way")
    stoppedPart.steps.forEach { try? fm.removeItem(atPath: $0.path) }
    r.preview(.ready, goal: nil, target: k2)
    if ProcessInfo.processInfo.environment["ONEFOLDER_ONLY"] != nil { print("done"); exit(0) }

    // ================================================================ stage B2: the Restore page, Undo this switch
    SessionsRestore.runningSessions = { [uuid(2000 + 25).lowercased()] }
    let b2Now = Date()
    // the live state moves on from the backup mSw: 4 entries and 13 transcripts gone, 3 entries changed, 6 made after, 1 deleted
    for i in 30..<34 { try? fm.removeItem(atPath: "\(odir)/local_\(uuid(1000 + i)).json") }
    for i in 20..<33 where i != 25 { try? fm.removeItem(atPath: expand("~/.claude/projects/-Users-me-proj\(i % 3)/\(uuid(2000 + i)).jsonl")) }
    try? fm.removeItem(atPath: expand("~/.claude/projects/-Users-me-proj0/\(uuid(2000)).jsonl"))
    for i in 10..<13 { fm.createFile(atPath: "\(odir)/local_\(uuid(1000 + i)).json", contents: Data(#"{"isArchived":false,"edited":true}"#.utf8)) }
    for k in 0..<6 { fm.createFile(atPath: "\(odir2)/local_\(uuid(3000 + k)).json", contents: Data(#"{"isArchived":false}"#.utf8)) }
    try? fm.removeItem(atPath: "\(odir)/local_\(uuid(1036)).json"); fm.createFile(atPath: "\(odir2)/deleted_\(uuid(1036))", contents: Data())
    let backupRef = SessionsRestore.Backup(profile: "main", id: mSw.id, place: place)
    var plan = SessionsRestore.plan(SessionsRestore.Target(after), backupRef)
    let sidebarSessions = plan.entries.prefix(3).map { "local_" + String($0.leaf.dropFirst(6).dropLast(5)) }
    plan.sidebar = SidebarPlan(groups: [SidebarPlan.Group(id: "cg-1", name: "Work", sort: nil, sessions: Array(sidebarSessions.prefix(2))),
                                        SidebarPlan.Group(id: "cg-2", name: "Notes", sort: nil, sessions: Array(sidebarSessions.suffix(1)))],
                               pinned: [sidebarSessions[0]], restored: true)
    plan.partial = ["-Users-me-proj1/\(uuid(2013)).jsonl"]            // a copy a crash cut short (the Partial copy row)
    print("plan:", plan.entries.count, "entries", plan.transcripts.count, "transcripts", plan.backEntries, "back", plan.changed.count, "changed", plan.inUse.count, "in use", plan.old, "old", plan.madeAfter, "after", plan.deletedSince.count, "deleted", plan.refusal ?? "")
    let rkey = RestoreKey(profile: "main", backup: mSw.id, place: place.path)
    let rrun = model.restoreRunner(rkey)
    @MainActor func restorePage(_ name: String) {
        for f in [Face.std, .silver] { for (wn, w) in [("page708", CGFloat(708)), ("page1248", CGFloat(1248))] {
            snapshot(framed(RestorePage(entry: after, key: rkey, model: model, runner: rrun, width: w), f, w), "\(name)-\(f.rawValue)-\(wn)", w + 32, 3000)
        } }
    }
    rrun.preview(.ready, plan: plan)
    restorePage("6a-restore-preview")
    let planN = plan.count
    rrun.preview(.writing, plan: plan, receipt: nil, progress: (52, 86))
    restorePage("6b-restore-restoring")
    var rcpt = SessionsRestore.Receipt(id: SessionsRestore.receiptID(b2Now, "main"), profile: "main", dataDir: wd, codeDir: expand("~/.claude"), backup: mSw.id,
                                       backupPlace: place.path, target: SeatID(u2), started: b2Now, planned: 86, finished: b2Now)
    rcpt.steps = (0..<86).map { SessionsRestore.Receipt.Step(kind: .entry, path: "/x/\($0)", sha: "x", bytes: 1, done: true) }
    rcpt.changedCount = plan.changed.count; rcpt.changed = plan.changed; rcpt.inUseCount = plan.inUse.count; rcpt.inUse = plan.inUse; rcpt.sidebar = plan.sidebar
    rrun.preview(.done, plan: plan, receipt: rcpt, progress: (86, 86))
    restorePage("6c-restore-restored")
    rrun.preview(.stopped("Stopped by you. What is back is kept."), plan: plan, receipt: { var r = rcpt; r.finished = nil; r.stopped = "Stopped by you. What is back is kept."; r.steps = Array(r.steps.prefix(52)); return r }(), progress: (52, 86))
    restorePage("6d-restore-stopped")
    rrun.preview(.ready, plan: plan, notYet: RestoreRunner.NotYet(title: "A restore of Main is unfinished",
        words: "A restore of this profile stopped half way on 5 Nov 18:40. Finish it or undo it first."))
    restorePage("6e-restore-not-yet")
    var refused = plan; refused.refusal = "A file in the backup isn't a plain file with one link, or isn't there (local_x.json). Nothing is restored from it."
    rrun.preview(.ready, plan: refused)
    restorePage("6f-restore-refused")
    _ = planN
    rrun.preview(.undoing, plan: plan, receipt: rcpt, progress: (86, 86))
    restorePage("6i-restore-undoing")
    var partly = rcpt; partly.undoLeft = 2
    rrun.preview(.done, plan: plan, receipt: partly, progress: (86, 86))
    restorePage("6k-restore-partly-undone")

    // a backup a receipt names in another place is listed in the Sessions card with where it is
    let placeOld = URL(fileURLWithPath: expand("~/Old/backups"))
    let mOther = try! SessionsBackup.make(src, kind: .manual, window: false, transcripts: false, place: placeOld, now: b2Now.addingTimeInterval(-3 * 86400))
    var rOther = SwitchReceipt(id: SwitchLedger.receiptID(b2Now.addingTimeInterval(-3 * 86400), "main"), profile: "main", standby: "k3", dataDir: wd,
                               from: SeatID(u1), to: SeatID(u3), started: b2Now.addingTimeInterval(-3 * 86400))
    rOther.backup = mOther.id; rOther.backupPlace = placeOld.path; rOther.linked = b2Now.addingTimeInterval(-3 * 86400 + 600)
    saveReceipt(rOther)
    for f in [Face.std, .silver] {
        snapshot(framed(SessionsCard(entry: after, model: model), f, 460), "6j-sessions-other-place-\(f.rawValue)-w460", 492)
    }
    // an old switch that stopped half way: the Sessions card says what it left where, once
    var stopped = rc; stopped.id = SwitchLedger.receiptID(b2Now.addingTimeInterval(-5 * 86400), "main"); stopped.started = b2Now.addingTimeInterval(-5 * 86400)
    stopped.steps = (0..<7).map { _ in SwitchReceipt.Step(kind: .entry, path: "/x", sha: nil, parked: "/p", original: "/o", done: true) }
    saveReceipt(stopped)
    for f in [Face.std, .silver] {
        snapshot(framed(SessionsCard(entry: after, model: model), f, 460), "6l-sessions-old-switch-\(f.rawValue)-w460", 492)
    }
    try? fm.removeItem(at: SwitchLedger.root.appendingPathComponent(stopped.id))

    // ================================================================ stage E: Export and Import
    // Sample data only: made-up profiles "Main" (what is exported), "Work" (the file imported) and "Main" again as the target,
    // example.com addresses, planted keys that are obviously fake.
    setbuf(stdout, nil)
    func settleE(_ what: String, secs: Double = 60, _ done: () -> Bool) {
        let end = Date().addingTimeInterval(secs)
        while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        if !done() { print("(timed out waiting for \(what))") }
    }
    func exLine(_ i: Int, _ n: Int, cwd: String, extra: String = "") -> String {
        let c = String(data: try! JSONEncoder().encode(cwd), encoding: .utf8)!
        return "{\"type\":\"user\",\"n\":\(n),\"cwd\":\(c),\"text\":\"line \(i)-\(n) \(extra)\"}\n"
    }
    func exTranscript(_ i: Int, lines: Int = 3, cwd: String, extra: String = "") -> String { (1...lines).map { exLine(i, $0, cwd: cwd, extra: extra) }.joined() }
    func putE(_ path: String, _ text: String, mb: Int = 0, daysAgo: Double = 2) {
        try? fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        fm.createFile(atPath: path, contents: Data(text.utf8))
        if mb > 0 { let h = FileHandle(forWritingAtPath: path)!; try! h.truncate(atOffset: UInt64(mb) * 1_048_576); try! h.close() }
        try? fm.setAttributes([.modificationDate: Date().addingTimeInterval(-daysAgo * 86400)], ofItemAtPath: path)
    }
    let appCwd = expand("~/projects/app"), siteCwd = expand("~/projects/site"), infraCwd = expand("~/projects/infra-other")
    try! fm.createDirectory(atPath: appCwd, withIntermediateDirectories: true)
    try! fm.createDirectory(atPath: siteCwd, withIntermediateDirectories: true)
    let ghFake = "gh\("")p_FAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKE0000", pemFake = "---\("")--BEGIN RSA PRIVATE KEY-----\\nFAKEFAKEFAKE\\n-----END RSA PRIVATE KEY-----"

    // Main: the profile the Export page is about. 40 sessions in three project folders, 5 holding fake keys, 2 in use.
    let mdata = expand("~/Library/Application Support/Claude-exmain"), mcode = expand("~/.claude-exmain")
    var inUseIDs: [String] = []
    for k in 0..<22 { putE("\(mcode)/projects/-app/\(uuid(7000 + k)).jsonl", exTranscript(k, cwd: appCwd, extra: k == 3 || k == 9 ? ghFake : ""), mb: k < 12 ? 160 : 4) }
    for k in 0..<12 { putE("\(mcode)/projects/-site/\(uuid(7100 + k)).jsonl", exTranscript(k, cwd: siteCwd), mb: k < 8 ? 130 : 6) }
    for k in 0..<6 { putE("\(mcode)/projects/-infra/\(uuid(7200 + k)).jsonl", exTranscript(k, cwd: infraCwd, extra: k < 3 ? pemFake : (k == 3 ? ghFake : "")), mb: 2) }
    putE("\(mcode)/projects/-infra/\(uuid(7205)).jsonl", exTranscript(5, cwd: infraCwd, extra: pemFake), mb: 2)
    inUseIDs = [uuid(7001).lowercased(), uuid(7002).lowercased()]
    let mscope = "\(mdata)/claude-code-sessions/\(u1.account)/\(u1.organization!)"
    for k in 0..<84 { putE("\(mscope)/local_\(uuid(7300 + k)).json", k % 4 == 0 ? #"{"isArchived":true}"# : #"{"isArchived":false}"#) }
    putE("\(mscope)/scheduled-tasks.json", "{\"scheduledTasks\":[" + (0..<12).map { "{\"id\":\"t\($0)\",\"name\":\"Task \($0)\"}" }.joined(separator: ",") + "]}")
    var exmain = AccountEntry(id: "exmain", name: "Main", label: "MAIN", configDir: mcode); exmain.seat = u1; exmain.desktop = .separate; exmain.desktopDataDir = mdata

    // Work: what gets exported to a file (small, real), and the target "Main" that imports it, with some of it already there
    let wdata = expand("~/Library/Application Support/Claude-exwork"), wcode = expand("~/.claude-exwork")
    let wscope = "\(wdata)/claude-code-sessions/\(u3.account)/\(u3.organization!)"
    for k in 0..<26 { putE("\(wcode)/projects/-app/\(uuid(7500 + k)).jsonl", exTranscript(100 + k, cwd: appCwd), daysAgo: k < 4 ? 50 : 3) }
    for k in 0..<10 { putE("\(wcode)/projects/-infra/\(uuid(7600 + k)).jsonl", exTranscript(200 + k, cwd: infraCwd), daysAgo: 3) }
    putE("\(wcode)/projects/-app/memory/MEMORY.md", "Remember: this project prefers tabs.\n", daysAgo: 3)
    putE("\(wcode)/projects/-app/memory/style.md", "Short sentences.\n", daysAgo: 3)
    for k in 0..<14 { putE("\(wscope)/local_\(uuid(7700 + k)).json", #"{"sessionId":"local_\#(uuid(7700 + k))","title":"w\#(k)"\#(k >= 12 ? #","scheduledTaskId":"t1""# : "")}"#) }
    putE("\(wscope)/scheduled-tasks.json", #"{"scheduledTasks":[{"id":"t1","name":"Nightly digest"}]}"#)
    var exwork = AccountEntry(id: "exwork", name: "Work", label: "WORK", configDir: wcode); exwork.seat = u3; exwork.desktop = .separate; exwork.desktopDataDir = wdata
    let tdata = expand("~/Library/Application Support/Claude-imain"), tcode = expand("~/.claude-imain")
    let tscope = "\(tdata)/claude-code-sessions/\(u2.account)/\(u2.organization!)"
    try! fm.createDirectory(atPath: tscope, withIntermediateDirectories: true)
    for k in 0..<6 { putE("\(tcode)/projects/-app/\(uuid(7500 + 4 + k)).jsonl", exTranscript(104 + k, cwd: appCwd), daysAgo: 4) }            // the same content
    for k in 0..<2 { putE("\(tcode)/projects/-app/\(uuid(7500 + 12 + k)).jsonl", exTranscript(112 + k, lines: 5, cwd: appCwd), daysAgo: 4) }   // longer here
    for k in 0..<3 { putE("\(tcode)/projects/-app/\(uuid(7500 + 16 + k)).jsonl", "{\"other\":\(k)}\n", daysAgo: 4) }                          // different
    var imain = AccountEntry(id: "imain", name: "Main", label: "MAIN", configDir: tcode); imain.seat = u2; imain.desktop = .separate; imain.desktopDataDir = tdata

    model.accounts = [exmain, exwork, imain]
    SessionsRestore.runningSessions = { Set(inUseIDs) }
    let exportsDir = expand("~/Exports")
    try! fm.createDirectory(atPath: exportsDir, withIntermediateDirectories: true)

    @MainActor func eShots<V: View>(_ name: String, _ make: (CGFloat) -> V, height: CGFloat = 3000) {
        for f in [Face.std, .silver] { for (wn, w) in [("page708", CGFloat(708)), ("page1248", CGFloat(1248))] {
            snapshot(framed(make(w), f, w), "\(name)-\(f.rawValue)-\(wn)", w + 32, height)
        } }
    }

    // ---- 7a/7b the Sessions card: Export and Import rows, never used and used
    for f in [Face.std, .silver] { for (wn, w) in [("w460", CGFloat(460)), ("w340", CGFloat(340))] {
        snapshot(framed(SessionsCard(entry: exmain, model: model), f, w), "7a-sessions-card-never-\(f.rawValue)-\(wn)", w + 32)
    } }
    ExportPrefs.remember(profile: "exmain", date: Date().addingTimeInterval(-2 * 86400), bytes: 5_500_000_000)
    var doneImport = SessionsRestore.Receipt(id: SessionsRestore.receiptID(Date().addingTimeInterval(-86400), "exmain"), profile: "exmain", dataDir: mdata, codeDir: mcode, backup: SessionsBackup.newID(),
                                              backupPlace: BackupPrefs.placeURL.path, target: SeatID(u1), started: Date().addingTimeInterval(-86400), finished: Date().addingTimeInterval(-86400 + 60))
    doneImport.importedFrom = "cl_audit Work 2026-10-30.zip"; doneImport.sessionsAdded = 180; doneImport.entriesAdded = 30
    try! SessionsRestore.store.save(doneImport)
    for f in [Face.std, .silver] { for (wn, w) in [("w460", CGFloat(460)), ("w340", CGFloat(340))] {
        snapshot(framed(SessionsCard(entry: exmain, model: model), f, w), "7b-sessions-card-last-\(f.rawValue)-\(wn)", w + 32)
    } }
    try? fm.removeItem(at: SessionsRestore.root)
    ExportPrefs.remember(profile: "exmain", date: Date().addingTimeInterval(-2 * 86400), bytes: 5_500_000_000)

    // ---- 7c.. the Export page
    let xr = model.exportRunner(for: "exmain")
    xr.refresh()
    settleE("the export preview") { xr.previews != nil }
    print("export preview:", xr.total?.sessions ?? -1, "sessions", xr.total?.keyedSessions ?? -1, "keyed", xr.total?.inUse ?? -1, "in use", xr.total?.keyKinds ?? [:])
    @MainActor func exportPage(_ name: String) { eShots(name, { ExportPage(entry: exmain, model: model, runner: xr, width: $0) }) }
    exportPage("7c-export-preview-zip")
    xr.keys = .keep
    exportPage("7d-export-keep-image")
    xr.password = "typed-in-a-secure-field"; xr.again = "typed-in-a-secure-field"
    exportPage("7d2-export-keep-image-password")
    xr.password = ""; xr.again = ""
    xr.keys = .leaveOut
    let oc = SessionsExport.Outcome(file: URL(fileURLWithPath: exportsDir + "/cl_audit Main 2026-11-05.zip"), bytes: 5_100_000_000,
                                    parts: [SessionsExport.PartOutcome(name: "Main", sessions: 35, entries: 84, tasks: 12, bytes: 5_300_000_000, keysLeftOut: 5, keysKept: 0, cut: 2)])
    xr.preview(.working("making the zip", 0.42), previews: xr.previews ?? [])
    exportPage("7e-export-exporting")
    xr.preview(.done(oc), previews: xr.previews ?? [])
    exportPage("7f-export-exported")
    xr.preview(.failed("The zip couldn't be made (No space left on device). Nothing was left behind."), previews: xr.previews ?? [])
    exportPage("7f2-export-failed")

    // ---- the Import page: Work's file, made for real
    let exportNow = Date().addingTimeInterval(-7 * 86400)
    let workZip = URL(fileURLWithPath: exportsDir + "/cl_audit Work 2026-10-30.zip")
    let made = try! Images.export(SessionsExport.Job(parts: [SessionsExport.Part(profile: "exwork", name: "Work", source: SessionsBackup.Source(exwork), emails: [u3.email!])], keys: .leaveOut,
                                                           destination: workZip, rootName: "cl_audit Work 2026-10-30", now: exportNow))
    print("work export:", made.sessions, "sessions", SessionsBackup.sizeWords(made.bytes))
    let ir0 = ImportRunner(profile: "imain", model: model)
    @MainActor func importPage(_ name: String, _ r: ImportRunner) { eShots(name, { ImportPage(entry: imain, model: model, runner: r, width: $0) }) }
    importPage("7g-import-choose", ir0)
    let irPw = ImportRunner(profile: "imain", model: model)
    irPw.preview(.password(nil), file: URL(fileURLWithPath: exportsDir + "/cl_audit Work 2026-10-30.dmg"))
    importPage("7h-import-password", irPw)
    irPw.preview(.password("That password isn't right."))
    importPage("7h2-import-password-wrong", irPw)
    let irRead = ImportRunner(profile: "imain", model: model)
    irRead.preview(.opening("unpacking"), file: workZip)
    importPage("7i-import-reading", irRead)
    let irBad = ImportRunner(profile: "imain", model: model)
    irBad.preview(.refused("The zip holds a link (profiles/p1/lnk); refused."), file: URL(fileURLWithPath: exportsDir + "/cl_audit Work 2026-10-30 (edited).zip"))
    importPage("7j-import-refused", irBad)

    let ir = model.importRunner(for: "imain")
    ir.setFile(workZip)
    settleE("the import preview") { ir.phase == .ready && ir.plan != nil && ir.counting?.notYet == nil && ir.counting?.plan != nil }
    var anotherMac = ir.opened!; anotherMac.sameMac = false
    let o0 = ir.opened!, s0 = ir.staged!, c0 = ir.counting!
    ir.preview(.ready, opened: anotherMac)
    if let p = ir.plan {
        print("import plan: new", p.transcripts.count, "transcripts", p.entries.count, "entries; here", p.backTranscripts, "/", p.backEntries, "; grown/different", p.changed.count + p.partial.count,
              "; tasks", p.taskSessions.count, "; folders", c0.foldersMissing, "; old", p.old, "; refusal", p.refusal ?? "none")
    }
    importPage("7k-import-preview", ir)
    c0.preview(.ready, plan: c0.plan, notYet: RestoreRunner.NotYet(title: "A restore of Main is unfinished",
        words: "A restore of this profile stopped half way on 5 Nov at 18:40. Finish it or undo it first."))
    importPage("7n-import-not-yet", ir)
    c0.preview(.ready, plan: c0.plan, notYet: nil)

    // importing: the Restore page's steps, in import words
    let key0 = RestoreKey(profile: "imain", backup: s0.id, place: s0.stage.path, resume: "render-only")      // (its own runner: the real run below has the same backup id)
    let irRun = ImportRunner(profile: "imain", model: model)
    irRun.preview(.running(key0))
    let rrMid = model.restoreRunner(key0)
    rrMid.preview(.writing, plan: c0.plan, receipt: nil, progress: (3, 8))
    importPage("7l-import-importing", irRun)
    _ = o0

    // the real thing: Close and import, Imported
    ir.preview(.ready, opened: o0)
    ir.commit()
    guard case .running(let key) = ir.phase else { fatalError("the import didn't start") }
    let rr = model.restoreRunner(key)
    settleE("the import") { rr.phase == .done }
    print("imported:", rr.receipt?.back ?? -1, "added", rr.receipt?.changedCount ?? -1, "listed", rr.receipt?.sessionsAdded ?? -1, "sessions", rr.receipt?.entriesAdded ?? -1, "entries")
    importPage("7m-import-imported", ir)
    rr.undo()
    settleE("the undo") { rr.phase == .undone }
    importPage("7o-import-undone", ir)

    // ================================================================ stage E2: Claude Code's setup (renders 8a..8e)
    // The setup row of the Export, Import and Restore pages, at 340, 460 and 708, Std and Silver. Sample data only: made-up profiles,
    // example.com addresses, fake keys.
    do {
        let c2 = expand("~/.claude-e2main"), d2 = expand("~/Library/Application Support/Claude-e2main")
        let away = expand("~/elsewhere-e2")
        func w2(_ c: String, _ rel: String, _ text: String, exec: Bool = false) {
            putE("\(c)/\(rel)", text, daysAgo: 30)
            if exec { chmod("\(c)/\(rel)", 0o755) }
        }
        func plant2(_ c: String, links: Bool) {
            w2(c, "CLAUDE.md", "# My rules\n@docs/style.md\nsee @~/notes-outside-e2/rules.md\n"); w2(c, "docs/style.md", "style")
            for (i, s) in ["pdf-tools", "release-notes", "git-helper", "sql-review", "writing-style", "data-clean"].enumerated() {
                w2(c, "skills/\(s)/SKILL.md", "skill \(s)"); if i < 3 { w2(c, "skills/\(s)/run.sh", "#!/bin/sh\n", exec: true) }
            }
            w2(c, "skills/keyed-skill/SKILL.md", "keyed"); w2(c, "skills/keyed-skill/deploy.py", "KEY = '\(ghFake)'\n")
            for a in ["reviewer", "planner", "tester", "writer"] { w2(c, "agents/\(a).md", "agent \(a)") }
            for k in ["ship", "triage", "standup", "changelog", "bump", "audit"] { w2(c, "commands/\(k).md", "command \(k)") }
            w2(c, "output-styles/terse.md", "terse"); w2(c, "keybindings.json", "{}")
            w2(c, "settings.json", "{\"hooks\":{\"PreToolUse\":[{\"hooks\":[{\"type\":\"command\",\"command\":\"\(c)/bin/guard.sh\"}]}],\"Stop\":[{\"hooks\":[{\"type\":\"command\",\"command\":\"/opt/tools-e2/notify.sh\"}]}],\"PostToolUse\":[{\"hooks\":[{\"type\":\"command\",\"command\":\"\(c)/bin/fmt.sh\"}]}],\"SessionStart\":[{\"hooks\":[{\"type\":\"command\",\"command\":\"\(c)/bin/start.sh\"}]}]},\"statusLine\":{\"type\":\"command\",\"command\":\"\(c)/bin/line.sh\"}}")
            for s in ["guard", "fmt", "start"] { w2(c, "bin/\(s).sh", "#!/bin/sh\n", exec: true) }; w2(c, "bin/line.sh", "#!/bin/sh\n", exec: true)
            w2(c, "plugins/installed_plugins.json", "{\"plugins\":{\"a@m\":{},\"b@m\":{}}}"); w2(c, "plugins/known_marketplaces.json", "{}")
            if links {
                try? fm.createDirectory(atPath: away + "/skills/foo", withIntermediateDirectories: true)
                symlink(away + "/skills/foo", c + "/skills/linked-one"); symlink(away + "/skills/foo", c + "/skills/linked-two")
            }
        }
        putE(expand("~/notes-outside-e2/rules.md"), "outside", daysAgo: 30)
        plant2(c2, links: true)
        for k in 0..<6 { putE("\(c2)/projects/-app/\(uuid(8000 + k)).jsonl", exTranscript(k, cwd: appCwd, extra: k < 2 ? ghFake : ""), daysAgo: 3) }
        try! fm.createDirectory(atPath: "\(d2)/claude-code-sessions/\(u1.account)/\(u1.organization!)", withIntermediateDirectories: true)
        var e2main = AccountEntry(id: "e2main", name: "Main", label: "MAIN", configDir: c2); e2main.seat = u1; e2main.desktop = .separate; e2main.desktopDataDir = d2
        model.accounts = [exmain, exwork, imain, e2main]
        SessionsRestore.runningSessions = { [] }
        @MainActor func e2Shots<V: View>(_ name: String, _ make: (CGFloat) -> V, height: CGFloat = 3200) {
            for f in [Face.std, .silver] { for w in [CGFloat(340), 460, 708] {
                snapshot(framed(make(w), f, w), "\(name)-\(f.rawValue)-w\(Int(w))", w + 32, height)
            } }
        }

        // ---- 8a/8b the Export page: the setup row on a zip (sensitive part left out, links listed), then the image with a skill that holds a key
        let xr2 = model.exportRunner(for: "e2main")
        xr2.refresh()
        settleE("the setup export preview") { xr2.previews != nil }
        print("setup preview:", xr2.total?.setup.units.count ?? -1, "units", xr2.total?.setup.keyedUnits.count ?? -1, "keyed", xr2.total?.setup.linked.count ?? -1, "linked")
        @MainActor func exportPage2(_ name: String) { e2Shots(name, { ExportPage(entry: e2main, model: model, runner: xr2, width: $0) }) }
        exportPage2("8a-export-setup-zip")
        xr2.keys = .keep
        xr2.password = "typed-in-a-secure-field"; xr2.again = "typed-in-a-secure-field"
        exportPage2("8b-export-setup-image-keys")
        xr2.password = ""; xr2.again = ""; xr2.keys = .leaveOut

        // ---- 8c/8d the Import page: a real image made from another profile, and a target that has some of it
        let c3 = expand("~/.claude-e2work"), d3 = expand("~/Library/Application Support/Claude-e2work")
        plant2(c3, links: false)
        for k in 0..<4 { putE("\(c3)/projects/-app/\(uuid(8100 + k)).jsonl", exTranscript(300 + k, cwd: appCwd), daysAgo: 3) }
        let wscope3 = "\(d3)/claude-code-sessions/\(u3.account)/\(u3.organization!)"
        try! fm.createDirectory(atPath: wscope3, withIntermediateDirectories: true)
        var e2work = AccountEntry(id: "e2work", name: "Work", label: "WORK", configDir: c3); e2work.seat = u3; e2work.desktop = .separate; e2work.desktopDataDir = d3
        let tc = expand("~/.claude-e2imain"), td = expand("~/Library/Application Support/Claude-e2imain")
        let tscope3 = "\(td)/claude-code-sessions/\(u2.account)/\(u2.organization!)"
        try! fm.createDirectory(atPath: tscope3, withIntermediateDirectories: true)
        w2(tc, "skills/pdf-tools/SKILL.md", "my own version, different"); w2(tc, "skills/git-helper/SKILL.md", "skill git-helper"); w2(tc, "skills/git-helper/run.sh", "#!/bin/sh\n", exec: true)
        w2(tc, "agents/reviewer.md", "agent reviewer"); w2(tc, "settings.json", "{\"model\":\"opus\",\"env\":{\"MINE\":\"x\"}}")
        var e2imain = AccountEntry(id: "e2imain", name: "Main", label: "MAIN", configDir: tc); e2imain.seat = u2; e2imain.desktop = .separate; e2imain.desktopDataDir = td
        model.accounts = [exmain, exwork, imain, e2main, e2work, e2imain]
        let pw2 = "render-password-not-secret"
        let img2 = URL(fileURLWithPath: exportsDir + "/cl_audit Work 2026-11-07.dmg")
        try? fm.removeItem(at: img2)
        _ = try! Images.export(SessionsExport.Job(parts: [SessionsExport.Part(profile: "e2work", name: "Work", source: SessionsBackup.Source(e2work), emails: [u3.email!])], keys: .leaveOut,
                                                       password: pw2, destination: img2, rootName: "cl_audit Work 2026-11-07", now: Date().addingTimeInterval(-86400)))
        let ir2 = model.importRunner(for: "e2imain")
        ir2.setFile(img2)                              // (an image asks for its password: setFile empties it, so it is typed after)
        ir2.password = pw2
        ir2.open()
        settleE("the setup import preview") { ir2.phase == .ready && ir2.plan != nil && ir2.counting?.notYet == nil && ir2.counting?.plan != nil }
        @MainActor func importPage2(_ name: String) { e2Shots(name, { ImportPage(entry: e2imain, model: model, runner: ir2, width: $0) }, height: 3800) }
        importPage2("8c-import-setup-left-out")
        ir2.setSetup(true)
        settleE("the setup import counted again") { ir2.plan?.setup.leftOut == false }
        SetupRow.renderOpen = true
        importPage2("8d-import-setup-added-open")
        SetupRow.renderOpen = false

        // ---- 8e the Restore page: a backup of Main from before two things were deleted on purpose
        let bk2 = try! SessionsBackup.make(SessionsBackup.Source(e2main), kind: .manual, window: false, place: BackupPrefs.placeURL, now: Date().addingTimeInterval(-3600))
        try? fm.removeItem(atPath: c2 + "/skills/data-clean"); try? fm.removeItem(atPath: c2 + "/agents/tester.md"); try? fm.removeItem(atPath: c2 + "/commands/audit.md")
        let rk2 = RestoreKey(profile: "e2main", backup: bk2.id, place: BackupPrefs.placeURL.path)
        let rr2 = model.restoreRunner(rk2)
        rr2.refresh()
        settleE("the setup restore preview") { rr2.plan != nil }
        SetupRow.renderOpen = true
        e2Shots("8e-restore-setup", { RestorePage(entry: e2main, key: rk2, model: model, runner: rr2, width: $0) }, height: 3800)
        SetupRow.renderOpen = false

        // ---- 8f the Restore page: a backup that found keys (settings.json's values left blank, a script and the marketplaces left out)
        let c8f = expand("~/.claude-e2bscan")
        w2(c8f, "CLAUDE.md", "# My rules\n"); w2(c8f, "skills/review/SKILL.md", "skill review")
        w2(c8f, "bin/deploy.sh", "#!/bin/sh\ncurl -H 'Authorization: Bearer \(ghFake)' https://example.com\n", exec: true)
        w2(c8f, "bin/lint.sh", "#!/bin/sh\n", exec: true)
        w2(c8f, "plugins/known_marketplaces.json", "{\"m\":{\"url\":\"https://example.com/m.git\",\"token\":\"\(ghFake)\"}}")
        w2(c8f, "settings.json", "{\"apiKeyHelper\":\"echo \(ghFake)\",\"model\":\"opus\",\"permissions\":{\"allow\":[\"Bash(ls:*)\",\"WebFetch(curl -H 'Authorization: Bearer \(ghFake)')\"]},\"hooks\":{\"PreToolUse\":[{\"matcher\":\"Bash\",\"hooks\":[{\"type\":\"http\",\"url\":\"https://hooks.example.com/check?token=\(ghFake)\"}]}],\"Stop\":[{\"hooks\":[{\"type\":\"command\",\"command\":\"\(c8f)/bin/deploy.sh\"},{\"type\":\"command\",\"command\":\"\(c8f)/bin/lint.sh\"}]}]}}")
        var e2bscan = AccountEntry(id: "e2bscan", name: "Work", label: "WORK", configDir: c8f); e2bscan.seat = u1
        model.accounts = model.accounts + [e2bscan]
        let bk8f = try! SessionsBackup.make(SessionsBackup.Source(e2bscan), kind: .manual, window: false, place: BackupPrefs.placeURL, now: Date().addingTimeInterval(-3600))
        print("keys backup:", bk8f.secretBlanked ?? [], bk8f.secretLeftOut ?? [])
        try? fm.removeItem(atPath: c8f + "/settings.json"); try? fm.removeItem(atPath: c8f + "/bin/lint.sh")
        let rk8f = RestoreKey(profile: "e2bscan", backup: bk8f.id, place: BackupPrefs.placeURL.path)
        let rr8f = model.restoreRunner(rk8f)
        rr8f.refresh()
        settleE("the keys restore preview") { rr8f.plan != nil }
        SetupRow.renderOpen = true
        e2Shots("8f-restore-keys-left-out", { RestorePage(entry: e2bscan, key: rk8f, model: model, runner: rr8f, width: $0) }, height: 3800)
        SetupRow.renderOpen = false

        // ---- 9: the Claude window's MCP settings and scheduled tasks (stage E2b) on the Export, Import and Restore pages
        let c9 = expand("~/.claude-e2bsrc"), d9 = expand("~/Library/Application Support/Claude-e2bsrc")
        let s9 = "\(d9)/claude-code-sessions/\(u3.account)/\(u3.organization!)"
        try! fm.createDirectory(atPath: s9, withIntermediateDirectories: true)
        let mcp: [String: Any] = ["mcpServers": ["github": ["command": "npx", "args": ["-y", "@example/server-github"], "env": ["GITHUB_TOKEN": "sample-value"]],
                                                 "postgres": ["command": "/opt/homebrew/bin/postgres-mcp", "args": ["--read-only"]],
                                                 "linear": ["url": "https://mcp.example.com/sse"]],
                                  "globalShortcut": "Alt+Space", "preferences": ["menuBarEnabled": true]]
        try! JSONSerialization.data(withJSONObject: mcp, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: d9 + "/claude_desktop_config.json"))
        let tasks9: [[String: Any]] = [
            ["id": "nightly-digest", "displayName": "Nightly digest", "cronExpression": "0 3 * * *", "enabled": true, "filePath": c9 + "/scheduled-tasks/nightly-digest/SKILL.md", "cwd": appCwd, "createdAt": 1],
            ["id": "weekly-report", "displayName": "Weekly report", "cronExpression": "0 9 * * 1", "enabled": true, "filePath": c9 + "/scheduled-tasks/weekly-report/SKILL.md", "cwd": appCwd, "createdAt": 1,
             "permissionMode": "bypassPermissions", "approvedPermissions": ["Bash(git push:*)"]],
            ["id": "dependency-check", "displayName": "Dependency check", "cronExpression": "0 8 * * *", "enabled": true, "filePath": c9 + "/scheduled-tasks/dependency-check/SKILL.md", "cwd": appCwd, "createdAt": 1]]
        try! JSONSerialization.data(withJSONObject: ["scheduledTasks": tasks9], options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: s9 + "/scheduled-tasks.json"))
        for t in ["nightly-digest", "weekly-report"] { w2(c9, "scheduled-tasks/\(t)/SKILL.md", "---\nname: \(t)\n---\nThe \(t) prompt.\n") }
        for k in 0..<5 {
            let task = k == 4 ? ",\"scheduledTaskId\":\"nightly-digest\"" : ""
            putE("\(s9)/local_\(uuid(9000 + k)).json", "{\"sessionId\":\"local_\(uuid(9000 + k))\",\"cliSessionId\":\"\(uuid(9100 + k))\",\"title\":\"session \(k)\",\"cwd\":\"\(appCwd)\",\"isArchived\":false\(task)}", daysAgo: 2)
            putE("\(c9)/projects/-app/\(uuid(9100 + k)).jsonl", exTranscript(400 + k, cwd: appCwd), daysAgo: 2)
        }
        var e2bsrc = AccountEntry(id: "e2bsrc", name: "Work", label: "WORK", configDir: c9); e2bsrc.seat = u3; e2bsrc.desktop = .separate; e2bsrc.desktopDataDir = d9
        let tc9 = expand("~/.claude-e2bdst"), td9 = expand("~/Library/Application Support/Claude-e2bdst")
        try! fm.createDirectory(atPath: "\(td9)/claude-code-sessions/\(u2.account)/\(u2.organization!)", withIntermediateDirectories: true)
        try! fm.createDirectory(atPath: tc9 + "/projects", withIntermediateDirectories: true)
        var e2bdst = AccountEntry(id: "e2bdst", name: "Main", label: "MAIN", configDir: tc9); e2bdst.seat = u2; e2bdst.desktop = .separate; e2bdst.desktopDataDir = td9
        let hc9 = expand("~/.claude-e2bhas"), hd9 = expand("~/Library/Application Support/Claude-e2bhas")
        let hs9 = "\(hd9)/claude-code-sessions/\(u2.account)/\(u2.organization!)"
        try! fm.createDirectory(atPath: hs9, withIntermediateDirectories: true)
        try! fm.createDirectory(atPath: hc9 + "/projects", withIntermediateDirectories: true)
        putE(hd9 + "/claude_desktop_config.json", #"{"mcpServers":{"github":{"command":"npx"},"notes":{"command":"notes-mcp"}}}"#, daysAgo: 10)
        putE(hs9 + "/scheduled-tasks.json", #"{"scheduledTasks":[{"id":"weekly-report","displayName":"Weekly report","enabled":true}]}"#, daysAgo: 10)
        var e2bhas = AccountEntry(id: "e2bhas", name: "Laptop", label: "LAPTOP", configDir: hc9); e2bhas.seat = u2; e2bhas.desktop = .separate; e2bhas.desktopDataDir = hd9
        model.accounts = [exmain, exwork, imain, e2main, e2work, e2imain, e2bsrc, e2bdst, e2bhas]

        // 9a/9b the Export page: the MCP settings left out of a zip (and why), carried in the image; the tasks travel with their prompts
        let xr9 = model.exportRunner(for: "e2bsrc")
        xr9.refresh()
        settleE("the window export preview") { xr9.previews != nil }
        @MainActor func exportPage9(_ name: String) { e2Shots(name, { ExportPage(entry: e2bsrc, model: model, runner: xr9, width: $0) }) }
        exportPage9("9a-export-window-zip")
        xr9.container = .image
        xr9.password = "typed-in-a-secure-field"; xr9.again = "typed-in-a-secure-field"
        exportPage9("9b-export-window-image")
        xr9.password = ""; xr9.again = ""; xr9.container = .zip

        // 9c/9d the Import page: left out by default, then both added (the servers and the tasks listed)
        let img9 = URL(fileURLWithPath: exportsDir + "/cl_audit Work 2026-11-09.dmg")
        try? fm.removeItem(at: img9)
        _ = try! Images.export(SessionsExport.Job(parts: [SessionsExport.Part(profile: "e2bsrc", name: "Work", source: SessionsBackup.Source(e2bsrc), emails: [u3.email!])], keys: .leaveOut,
                                                       password: pw2, destination: img9, rootName: "cl_audit Work 2026-11-09", now: Date().addingTimeInterval(-3600)))
        @MainActor func openImport(_ id: String) -> ImportRunner {
            let ir = model.importRunner(for: id)
            ir.setFile(img9); ir.password = pw2; ir.open()
            settleE("the window import preview (\(id))") { ir.phase == .ready && ir.plan != nil && ir.counting?.notYet == nil && ir.counting?.plan != nil }
            return ir
        }
        let ir9 = openImport("e2bdst")
        @MainActor func importPage9(_ name: String, _ e: AccountEntry, _ ir: ImportRunner) { e2Shots(name, { ImportPage(entry: e, model: model, runner: ir, width: $0) }, height: 4400) }
        importPage9("9c-import-window-left-out", e2bdst, ir9)
        // 9i the tasks added (the config still left out), a task flagged for bypassed and approved permissions
        ir9.setTasks(true)
        settleE("the window import, tasks added") { ir9.plan?.taskPlan.leftOut == false }
        SetupRow.renderOpen = true
        importPage9("9i-import-task-flagged", e2bdst, ir9)
        ir9.setConfig(true)
        settleE("the window import, config added") { ir9.plan?.config.leftOut == false }
        importPage9("9d-import-window-added-open", e2bdst, ir9)
        // 9h the import run: the done page (tasks added paused, the config added, with its Undo line)
        ir9.commit()
        if case .running(let key9) = ir9.phase {
            let run9 = model.restoreRunner(key9)
            settleE("the window import ran") { run9.phase == .done }
            importPage9("9h-import-window-done", e2bdst, ir9)
        } else { print("the window import didn't start") }
        // 9e into a profile that has its own config and task file: both stay, what they lack is listed
        let ih9 = openImport("e2bhas")
        ih9.setConfig(true)
        settleE("the window import (has its own), config") { ih9.plan?.config.leftOut == false }
        ih9.setTasks(true)
        settleE("the window import (has its own), tasks") { ih9.plan?.taskPlan.leftOut == false }
        importPage9("9e-import-window-here-stays", e2bhas, ih9)
        SetupRow.renderOpen = false

        // 9f/9g the Restore page: a backup of Work from before its config, task file and a prompt went: left out, then added
        // (a plain backup keeps no MCP settings, and settings.json with its env values blank: the setup row says so)
        w2(c9, "settings.json", "{\"env\":{\"DEPLOY_TOKEN\":\"sample-value\",\"REGION\":\"eu-west-1\"},\"model\":\"opus\"}")
        let bk9 = try! SessionsBackup.make(SessionsBackup.Source(e2bsrc), kind: .manual, place: BackupPrefs.placeURL, now: Date().addingTimeInterval(-1800))
        try? fm.removeItem(atPath: d9 + "/claude_desktop_config.json"); try? fm.removeItem(atPath: s9 + "/scheduled-tasks.json"); try? fm.removeItem(atPath: c9 + "/scheduled-tasks/weekly-report")
        try? fm.removeItem(atPath: c9 + "/settings.json")
        let rk9 = RestoreKey(profile: "e2bsrc", backup: bk9.id, place: BackupPrefs.placeURL.path)
        let rr9 = model.restoreRunner(rk9)
        rr9.refresh()
        settleE("the window restore preview") { rr9.plan != nil }
        @MainActor func restorePage9(_ name: String) { e2Shots(name, { RestorePage(entry: e2bsrc, key: rk9, model: model, runner: rr9, width: $0) }, height: 4000) }
        restorePage9("9f-restore-window-left-out")
        rr9.setSetup(true)
        settleE("the window restore, setup added") { rr9.plan?.setup.leftOut == false }
        SetupRow.renderOpen = true
        restorePage9("9g-restore-window-setup-added")
        SetupRow.renderOpen = false

        // ---- m: a move to another Mac (stage E2c): the Export page with the Move preset on, the Import page of a move file (the profiles it
        // makes, the settings row), and the done page (the sign-ins to do, the Dock step). Two made-up profiles, Studio and Travel, are the
        // "other Mac" here: they are in the list only while the Export page is drawn. (No sidebar records and no Claude window for them:
        // the import's run opens nothing.)
        SessionsMove.prefs = MemoryPrefs()
        Store.announce = {}
        DockWriter.backend = DockWriter.Backend(read: { DockWriter.Lists(pinned: [], recent: []) }, write: { _ in }, restart: {})
        let u4 = seat(4, "studio-1@example.com"), u5 = seat(5, "studio-2@example.com"), u6 = seat(6, "travel-1@example.com")
        func mvProfile(_ id: String, _ name: String, _ s: Seat, standby: Seat?) -> AccountEntry {
            var e = AccountEntry(id: id, name: name, label: name.uppercased(), configDir: "~/.claude-\(id)")
            e.seat = s; e.desktop = .separate; e.desktopDataDir = "~/Library/Application Support/Claude-\(id)"; e.claudeWindow = false
            if let q = standby { e.standby = [StandbyAccount(email: q.email!, seat: q, id: "q\(id.prefix(3))")] }
            let scope = expand(e.desktopDataDir) + "/claude-code-sessions/\(s.account)/\(s.organization!)"
            for k in 0..<3 {
                putE("\(scope)/local_\(uuid(9500 + k + (id == "mvstudio" ? 0 : 10))).json", "{\"sessionId\":\"local_\(uuid(9500 + k))\",\"cliSessionId\":\"\(uuid(9600 + k + (id == "mvstudio" ? 0 : 10)))\",\"title\":\"\(name) session \(k)\",\"cwd\":\"\(appCwd)\",\"isArchived\":false}", daysAgo: 2)
                putE(expand(e.configDir) + "/projects/-app/\(uuid(9600 + k + (id == "mvstudio" ? 0 : 10))).jsonl", exTranscript(500 + k, cwd: appCwd), daysAgo: 2)
            }
            if id == "mvstudio" {
                let t: [[String: Any]] = [["id": "morning-brief", "displayName": "Morning brief", "cronExpression": "0 8 * * *", "enabled": true,
                                           "filePath": expand(e.configDir) + "/scheduled-tasks/morning-brief/SKILL.md", "cwd": appCwd, "createdAt": 1]]
                try! JSONSerialization.data(withJSONObject: ["scheduledTasks": t]).write(to: URL(fileURLWithPath: scope + "/scheduled-tasks.json"))
                w2(expand(e.configDir), "scheduled-tasks/morning-brief/SKILL.md", "The morning brief.\n")
                w2(expand(e.configDir), "CLAUDE.md", "# Studio rules\n")
                e.color = .teal; e.menuBar = true
            } else { e.iconHidden = true; e.color = .pink }
            return e
        }
        let mvStudio = mvProfile("mvstudio", "Studio", u4, standby: u5), mvTravel = mvProfile("mvtravel", "Travel", u6, standby: nil)
        let before = model.accounts
        model.accounts = [mvStudio, mvTravel]
        // the other Mac's settings: Silver, emails hidden, 7 backups kept
        SessionsMove.prefs.set("silver", forKey: "face"); SessionsMove.prefs.set(false, forKey: AddressSettings.key); BackupPrefs.store.set(7, forKey: BackupPrefs.lastKey)
        let xrM = model.exportRunner(for: "mvstudio")
        xrM.movePreset()
        xrM.refresh()
        settleE("the move export preview") { xrM.previews != nil }
        xrM.password = "typed-in-a-secure-field"; xrM.again = "typed-in-a-secure-field"
        e2Shots("ma-export-move", { ExportPage(entry: mvStudio, model: model, runner: xrM, width: $0) }, height: 3800)
        xrM.password = ""; xrM.again = ""
        let imgM = URL(fileURLWithPath: exportsDir + "/cl_audit all profiles 2026-11-09.dmg")
        try? fm.removeItem(at: imgM)
        var jobM = SessionsExport.Job(parts: [mvStudio, mvTravel].map { SessionsExport.Part(profile: $0.id, name: $0.name, source: SessionsBackup.Source($0), emails: [$0.seat?.email].compactMap { $0 }) },
                                      keys: .keep, password: pw2, destination: imgM, rootName: "cl_audit all profiles 2026-11-09", now: Date().addingTimeInterval(-600))
        jobM.move = true; jobM.profiles = SessionsMove.make([mvStudio, mvTravel], parts: ["mvstudio": "p1", "mvtravel": "p2"], all: [mvStudio, mvTravel], move: true)
        _ = try! Images.export(jobM)
        // the new Mac: Studio's and Travel's folders aren't on it (moved aside in this throwaway home), this Mac's own settings (none
        // stored), and the list without Studio and Travel
        for id in ["mvstudio", "mvtravel"] {
            for d in [expand("~/.claude-\(id)"), expand("~/Library/Application Support/Claude-\(id)")] { try? fm.moveItem(atPath: d, toPath: d + "-other-mac") }
        }
        SessionsMove.prefs = MemoryPrefs(); BackupPrefs.store.set(nil, forKey: BackupPrefs.lastKey)
        model.accounts = before
        try! Store.save(before)
        let irM = model.importRunner(for: "e2bdst")
        irM.setFile(imgM); irM.password = pw2; irM.open()
        settleE("the move import preview") { irM.phase == .ready && irM.movePlan != nil && irM.counting?.plan != nil }
        irM.takeSettings = true
        @MainActor func importPageM(_ name: String) { e2Shots(name, { ImportPage(entry: e2bdst, model: model, runner: irM, width: $0) }, height: 4400) }
        importPageM("mb-import-move-profiles")
        irM.takeSettings = false
        irM.applyMove()
        settleE("the move's profiles made") { irM.moved != nil && !irM.moveBusy && irM.counting?.plan != nil && irM.phase == .ready && irM.suggestedInto != nil }
        importPageM("mc-import-move-made")
        // Into stays the person's: the page offers Studio, and the person picks it
        irM.setInto("mvstudio")
        settleE("into Studio, counted") { irM.staged?.target == "mvstudio" && irM.counting?.plan != nil && irM.phase == .ready }
        irM.setTasks(true)
        settleE("the move import, tasks added") { irM.plan?.taskPlan.leftOut == false }
        irM.commit()
        if case .running(let keyM) = irM.phase {
            let runM = model.restoreRunner(keyM)
            settleE("the move import ran") { runM.phase == .done }
            importPageM("md-import-move-done")
        } else { print("the move import didn't start: \(irM.note ?? "")") }
    }
}
print("done")
