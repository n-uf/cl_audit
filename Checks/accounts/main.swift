// The one-folder model's checks for cl_audit (cl_quick's model): a profile is one Claude Code folder, its account in use is
// the one signed in there, its standby accounts are remembered signed out. What an older profiles file becomes, the folders
// it kept (offered to the Trash, never deleted silently, their Keychain items never touched), the folder's account followed
// by itself, the account book, the switch's watch, the sign-in script, the accounts found on this Mac (claude-transplant's
// way), the move inside the one folder with Undo, the menus' lines, the clean-up of the standby accounts' old files, and the
// old switches' receipts read only. The Claude app's account and the one account answer every surface reads are
// Checks/surfaces'.
//
// Runs only with HOME and CFFIXED_USER_HOME = .../Checks/.work/accounts/home (Checks/run.sh sets and guards it). Sample
// accounts only (example.com). Nothing opens Terminal, the Dock or any app, and nothing touches the Keychain: the Terminal
// opener is a stand-in that records the script, the Trash is a stand-in that records the folder, and `claude` is a stub
// script that is never run (the script that would run it is only written).

import AddressPrivacy
import AppKit
import audit_ui
import ClaudeAuth
import ProfileCore
import SwiftUI
@testable import UsageDockChecks

var passed = 0, failed = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { passed += 1 } else { failed += 1; print("FAIL (line \(line)): \(what)") }
}

setbuf(stdout, nil)
let home = NSHomeDirectory()
guard home.hasSuffix("/Checks/.work/accounts/home"), expand("~") == home else { print("refusing: HOME is \(home)"); exit(2) }
AddressPrivacy.shared.apply(blur: false)     // Show emails on, as every suite reads addresses in clear unless it tests the setting (nothing is written)
let fm = FileManager.default
SettingsModel.followsDock = false
Store.announce = {}
Store.announceStatus = { _ in }
BackupPrefs.store = MemoryPrefs()
var opened: [String] = []                                // the scripts Terminal would have opened
ClaudeCLI.openTerminal = { url in opened.append((try? String(contentsOf: url, encoding: .utf8)) ?? ""); return true }
var trashed: [String] = []
Leftovers.toTrash = { url in trashed.append(url.path) }

func uuid(_ n: Int) -> String { "00000000-0000-4000-8000-" + String(format: "%012d", n) }
func seat(_ n: Int, _ email: String) -> Seat { Seat(account: uuid(n), organization: uuid(n + 100), email: email) }
let u1 = seat(1, "ultra-1@example.com"), u2 = seat(2, "ultra-2@example.com"), u3 = seat(3, "ultra-3@example.com"), u4 = seat(4, "ultra-4@example.com")
func put(_ path: String, _ text: String) {
    try? fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    fm.createFile(atPath: path, contents: Data(text.utf8))
}
/// A folder's .claude.json naming an account (ids and an address only, never a token).
func sign(_ dir: String, _ s: Seat?) {
    let file = dir == "~/.claude" ? expand("~/.claude.json") : expand(dir) + "/.claude.json"
    try? fm.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    guard let s else { try? fm.removeItem(atPath: file); return }
    let o: [String: Any] = ["accountUuid": s.account, "organizationUuid": s.organization!, "emailAddress": s.email!, "planDisplayName": "Ultra"]
    try! JSONSerialization.data(withJSONObject: ["oauthAccount": o]).write(to: URL(fileURLWithPath: file))
}
func tree(_ dir: String) -> String {
    ((fm.enumerator(atPath: dir)?.allObjects as? [String]) ?? []).sorted().map { r in
        let d = fm.contents(atPath: dir + "/" + r) ?? Data()
        return "\(r)=\(SwitchLedger.sha(d))"
    }.joined(separator: "\n")
}
func profile(_ id: String, _ dir: String, _ s: Seat?, standby: [StandbyAccount] = []) -> AccountEntry {
    var e = AccountEntry(id: id, name: id.capitalized, label: id.uppercased(), configDir: dir); e.seat = s; e.standby = standby
    return e
}
let t0 = Date(timeIntervalSince1970: 1_800_000_000)
_ = NSApplication.shared

// ============ 1. an older profiles file: kept folders and standby folders become leftovers ============
do {
    let old = """
    {"accounts":[{"id":"main","name":"Main","label":"MAIN","configDir":"~/.claude","keptFolder":"~/.claude-ultra-1","sessionsFollow":false,
      "seat":{"account":"\(u1.account)","organization":"\(u1.organization!)","email":"ultra-1@example.com"},
      "standby":[{"id":"k2","email":"ultra-2@example.com","seat":{"account":"\(u2.account)","organization":"\(u2.organization!)","email":"ultra-2@example.com"},"configDir":"~/.claude-ultra-2","addedAt":784000000},
                 {"id":"k3","email":"ultra-3@example.com","configDir":"~/.claude-ultra-3"},
                 {"id":"bad","email":7},
                 {"id":"k4","email":"ultra-4@example.com","configDir":"~/.claude"}]},
     {"id":"work","name":"Work","label":"WORK","configDir":"~/.claude-work","keptFolder":"~/.claude-work"}]}
    """
    for d in ["~/.claude-ultra-1", "~/.claude-ultra-2", "~/.claude-ultra-3"] { put(expand(d) + "/settings.json", "{}") }
    sign("~/.claude-ultra-2", u2)
    try! fm.createDirectory(at: Store.folder, withIntermediateDirectories: true)
    try! Data(old.utf8).write(to: Store.configURL)
    let before = tree(home + "/.claude-ultra-1") + tree(home + "/.claude-ultra-2") + tree(home + "/.claude-ultra-3")
    let list = Store.load()
    let m = list.first { $0.id == "main" }, w = list.first { $0.id == "work" }
    check(list.count == 2 && m?.standby.map(\.id) == ["k2", "k3", "k4"], "an older file loads: its standby accounts stay (one that can't be read is left out)")
    check(m?.standby.first?.seat?.account == u2.account && m?.standby.first?.addedAt != nil, "a standby account keeps its seat and when it was added")
    check(m?.leftoverFolders == ["~/.claude-ultra-1", "~/.claude-ultra-2", "~/.claude-ultra-3"],
          "its kept folder and the standby accounts' folders are listed once each as left over (never the profile's own folder): \(m?.leftoverFolders ?? [])")
    check(w?.leftoverFolders == [], "a kept folder that is the profile's own folder isn't left over")
    try! Store.save(list)
    check(String(data: try! Data(contentsOf: Store.configURL), encoding: .utf8)!.contains("keptFolder"), "nothing changed: the file isn't written at all")
    var renamed = list; renamed[1].name = "Work 2"
    try! Store.save(renamed)                      // the next save of any change writes the file as it is now
    let saved = String(data: try! Data(contentsOf: Store.configURL), encoding: .utf8)!
    check(!saved.contains("keptFolder") && !saved.contains("sessionsFollow") && !saved.contains("\"configDir\" : \"~/.claude-ultra-2\""),
          "saved again: no keptFolder, no sessionsFollow, no standby folder")
    check(saved.contains("leftoverFolders"), "…and the leftovers list is saved")
    let again = Store.load()
    check(again == renamed, "read again: the same profiles (the leftovers listed once, not twice)")
    check(tree(home + "/.claude-ultra-1") + tree(home + "/.claude-ultra-2") + tree(home + "/.claude-ultra-3") == before && trashed.isEmpty,
          "nothing in those folders changed, nothing went to the Trash")
    // a hand-edited refresh period: read as 1 to 60 minutes, so the readers' seconds never overflow
    let polls = [Int.max, 0, -5, 61, 10].map { n -> Int? in
        try? JSONDecoder().decode(AccountEntry.self, from: Data(#"{"id":"p","configDir":"~/.claude","pollMinutes":\#(n)}"#.utf8)).pollMinutes
    }
    let unset = try? JSONDecoder().decode(AccountEntry.self, from: Data(#"{"id":"p","configDir":"~/.claude"}"#.utf8)).pollMinutes
    check(polls == [60, 1, 1, 60, 10] && unset == 5, "pollMinutes is read as 1 to 60 (Int.max, 0, -5, 61, 10 → \(polls)), 5 when unset (\(String(describing: unset)))")
}

// ============ 2. the folders from before: offered, asked about, moved to the Trash ============
do {
    let all = [profile("main", "~/.claude", u1), profile("work", "~/.claude-work", u3)]
    put(expand("~/.claude-work/settings.json"), "{}")
    check(Leftovers.offerable("~/.claude-ultra-2", among: all), "a plain folder in the home folder that no profile uses is offered")
    check(!Leftovers.offerable("~/.claude-gone", among: all), "one that isn't there isn't")
    check(!Leftovers.offerable("~/.claude", among: all), "~/.claude never is")
    check(!Leftovers.offerable("~/.claude-work", among: all), "a profile's own folder isn't")
    try? fm.createSymbolicLink(atPath: expand("~/.claude-linked"), withDestinationPath: expand("~/.claude-ultra-1"))
    check(!Leftovers.offerable("~/.claude-linked", among: all), "a link isn't (it would be the link that moves)")
    put(expand("~/.claude-file"), "x")
    check(!Leftovers.offerable("~/.claude-file", among: all), "a file isn't")
    check(!Leftovers.offerable("/private/tmp", among: all), "a folder outside the home folder isn't")
    var e = all[0]; e.leftoverFolders = ["~/.claude-ultra-2", "~/.claude-gone", "~/.claude-linked"]
    let offered = Leftovers.offered(e, among: all)
    check(offered.map(\.path) == ["~/.claude-ultra-2"], "only the ones still there are listed")
    let item = offered.first?.keychainItem ?? ""
    check(item == "Claude Code-credentials-" + Account.sha8(expand("~/.claude-ultra-2")),
          "its Keychain item is named the way Claude Code names it (the first 8 hex of the path's SHA-256): \(item)")
    let q = Leftovers.question(offered[0])
    check(q.title == "Move ~/.claude-ultra-2 to the Trash?" && q.detail.contains(item) && q.detail.contains("doesn't touch it"),
          "the question names the folder and its Keychain item, and says cl_audit leaves the item alone")
    check(Leftovers.trash(offered[0], among: all) == nil && trashed == [expand("~/.claude-ultra-2")], "Move to Trash moves exactly that folder (to the Trash)")
    check(Leftovers.dropping("~/.claude-ultra-2", from: e).leftoverFolders == ["~/.claude-gone", "~/.claude-linked"], "…and it leaves the list (so does Keep it)")
    // changed since it was listed: a profile uses it now
    let now = all + [profile("x", "~/.claude-ultra-2", u4)]
    check(Leftovers.trash(offered[0], among: now) != nil && trashed.count == 1, "checked again before it moves: a profile uses it now, nothing moves")
}

// ============ 3. the folder's account is followed by itself (FolderRules.noteAccounts) ============
do {
    var st = StatusRecord(state: "ok"); st.plan = "Ultra"; st.weekly = 97; st.weeklyResets = t0.addingTimeInterval(86400)
    let main = profile("main", "~/.claude", u1)
    var dirs: [String: Seat] = ["~/.claude": u2]
    func note(_ list: [AccountEntry]) -> [AccountEntry] { FolderRules.noteAccounts(list, signedIn: { dirs[$0] }, status: { _ in st }, now: t0) }
    let out = note([main])[0]
    check(out.seat.map { $0.same(u2) } == true && out.seat?.linkedAt == t0 && out.seat?.was == u1.email, "another account signed in to the folder is the one in use, by itself")
    let was = out.standby.first
    check(out.standby.count == 1 && was?.seat.map { $0.same(u1) } == true && was?.lastInUse == t0 && was?.plan == "Ultra" && was?.lastWeek == 97
          && was?.lastWeekResets == st.weeklyResets && was?.seat?.linkedAt == nil,
          "the account before stands by: its plan, when it left and its last week remembered, never a folder")
    check(note([out]) == [out], "noted twice: nothing more changes")
    dirs["~/.claude"] = nil
    check(note([out]) == [out], "the folder signed out: nothing changes (the account stays the profile's)")
    // back to the first: it leaves standby, the other one stands by
    dirs["~/.claude"] = u1
    let back = note([out])[0]
    check(back.seat.map { $0.same(u1) } == true && back.standby.map { $0.seat?.account } == [u2.account], "switched back: one standby entry each, never the one in use")
    // another profile's account in use: taken here too (shared seats), that profile unchanged
    let work = profile("work", "~/.claude-work", u3)
    dirs = ["~/.claude": u3, "~/.claude-work": u3]
    let sharedSeat = note([main, work])
    check(sharedSeat[0].seat.map { $0.same(u3) } == true && sharedSeat[1] == work && sharedSeat[0].standby.map { $0.seat?.account } == [u1.account],
          "shared seats: an account another profile works on is taken here too, the other profile unchanged")
    check(FolderRules.sharedNote(FolderRules.seatSharers(u3, among: sharedSeat, except: "main", signedIn: { dirs[$0] }))
          == "This account is also in use in “Work”.\nBoth profiles show the same numbers.", "…with the muted note, no address in it")
    // the same seat twice in one profile: still never (noted again, it's in use once and not on its own standby)
    check(note(sharedSeat) == sharedSeat && !sharedSeat[0].standby.contains { $0.seat.map { $0.same(u3) } == true },
          "the same seat twice in one profile: never")
    // on another profile's standby: it comes here, with a note on both
    var w2 = profile("work", "~/.claude-work", u3, standby: [StandbyAccount(email: u4.email!, seat: u4, id: "w4")])
    dirs = ["~/.claude": u4, "~/.claude-work": u3]
    let moved = note([main, w2])
    check(moved[0].seat.map { $0.same(u4) } == true && moved[1].standby.isEmpty, "an account on another profile's standby list moves here (\"it moves to A\")")
    check(moved[0].accountNote?.kind == .came && moved[0].accountNote?.profile == "Work" && moved[1].accountNote?.kind == .left && moved[1].accountNote?.profile == "Main",
          "…said on both profiles")
    check(moved[1].accountNote?.words.contains("left for Main") == true, "the other profile's line says where it went")
    w2.standby = []
    // remembered by its address only: found by the address
    let byAddress = profile("main", "~/.claude", u1, standby: [StandbyAccount(email: "ULTRA-2@example.com", id: "a2")])
    dirs = ["~/.claude": u2]
    let found = note([byAddress])[0]
    check(found.seat.map { $0.same(u2) } == true && found.standby.map(\.email) == [u1.email!], "an account remembered by its address leaves standby once it signs in (by its address, any case)")
    // not linked yet: every profile signed in to it takes it (shared seats: an account may be in several profiles)
    let a = profile("a", "~/.claude-a", nil), b = profile("b", "~/.claude-b", nil)
    dirs = ["~/.claude-a": u4, "~/.claude-b": u4]
    let linked = note([a, b])
    check(linked[0].seat.map { $0.same(u4) } == true && linked[1].seat.map { $0.same(u4) } == true
          && linked[0].standby.isEmpty && linked[1].standby.isEmpty, "not linked yet: both profiles signed in to it take it (shared seat), no standby made")
}

// ============ 4. the account book: which standby account a full limit offers ============
do {
    let now = t0
    func s(_ id: String, week: Double?, resets: Date? = nil, last: Date? = nil, linked: Bool = true) -> StandbyAccount {
        StandbyAccount(email: "\(id)@example.com", seat: linked ? seat(Int(id.filter(\.isNumber)) ?? 9, "\(id)@example.com") : nil, id: id,
                       lastInUse: last, lastWeek: week, lastWeekResets: resets)
    }
    let full = s("s1", week: 100, resets: now.addingTimeInterval(3600))
    let reset = s("s2", week: 100, resets: now.addingTimeInterval(-60))
    let low = s("s3", week: 20), mid = s("s4", week: 60), unknown = s("s5", week: nil, last: now.addingTimeInterval(-60))
    let unknownOld = s("s6", week: nil, last: now.addingTimeInterval(-86400)), address = s("s7", week: nil, linked: false)
    let order = AccountBook.offerOrder([full, mid, unknownOld, address, unknown, low, reset], now: now).map(\.id)
    check(order == ["s2", "s3", "s4", "s5", "s6", "s1", "s7"],
          "not known to be full first, least used first (a week that started again counts as unused), then unknown by last in use; full, then address-only last: \(order)")
    check(AccountBook.best([full, mid, low], now: now)?.id == "s3", "the one offered: the least used not known to be full")
    check(AccountBook.best([full], now: now) == nil, "all known to be full: none offered")
    check(full.knownFull(now: now) && !reset.knownFull(now: now) && !low.knownFull(now: now), "known to be full only until its week starts again")
    check(AccountBook.ago(now.addingTimeInterval(-30), now: now) == "just now" && AccountBook.ago(now.addingTimeInterval(-3 * 86400), now: now) == "3 days ago"
          && AccountBook.ago(now.addingTimeInterval(-30 * 86400), now: now) == "4 weeks ago", "how long ago, in words")
    check(AccountBook.switchWords(folder: "~/.claude", email: "u2", isDefault: true)
          == "Terminal and editors on ~/.claude move to u2, sessions running now included; the Claude app keeps its own sign-in. Finish the sign-in in Terminal and the browser as that account.",
          "what a switch affects, for ~/.claude (under the row named Claude Code)")
    check(AccountBook.switchWords(folder: "~/.claude-work", email: "u2", isDefault: false).hasPrefix("Terminal and editors using ~/.claude-work move to u2"),
          "…and for another folder")
    var e = profile("main", "~/.claude", u1, standby: [full, low]); e.id = "main"
    let lines = SwitchMenu.lines(e, now: now)
    check(lines.map(\.key) == ["main~s3", "main~s1"] && lines[1].words == "" && !lines[1].room && SwitchMenu.best(lines)?.key == "main~s3",
          "the menus: the order offered, the kept week never shown (only when last in use), the best not known to be full")
    check(!SwitchOffer(profile: "main", standby: full).lineWords(now: now).contains("full"), "the card's tray never shows the kept week")
    check(!lines.contains { $0.words.contains("%") }, "the menus show no standby usage")
    check(SwitchWords.alertLine(SwitchOffer(profile: "main", standby: low), accounts: 2)?.contains("@") == false, "the alert names no account")
}

// ============ 5. the switch's watch (SwitchRunner.judge) ============
do {
    let g = SwitchRunner.Goal(standby: "k2", wantedSeat: u2, wantedEmail: u2.email!, from: u1, started: t0)
    func j(_ s: Seat?, after: Double = 10, marker: Bool = false, _ goal: SwitchRunner.Goal = g) -> SwitchRunner.Outcome? {
        SwitchRunner.judge(goal, now: s, markerDone: marker, at: t0.addingTimeInterval(after))
    }
    check(j(nil) == nil && j(u1) == nil, "signed out for a moment, or still the account it was on: still waiting")
    check(j(u2) == .reached, "the account wanted: reached")
    check(j(u3) == .other(u3), "another account: said at once")
    check(j(u1, after: 601) == .timedOut && j(u2, after: 601) == .timedOut, "past 10 minutes: timed out")
    let byAddress = SwitchRunner.Goal(standby: "k5", wantedSeat: nil, wantedEmail: "Ultra-3@example.com", from: u1, started: t0)
    check(j(u3, byAddress) == .reached && j(u4, byAddress) == .other(u4), "an address remembered without a seat: found by its address, any case")
    let again = SwitchRunner.Goal(standby: nil, wantedSeat: u1, wantedEmail: u1.email!, from: u1, started: t0)
    check(again.again && !g.again, "a sign-in again is the one with no standby account on an account in use")
    check(j(u1, again) == nil && j(u1, marker: true, again) == .reached && j(u3, again) == .other(u3),
          "signing in again: the same account only on Claude Code's done-marker, another account at once")
}

// ============ 6. the sign-in script (ClaudeCLI.loginLines) ============
do {
    let std = Account(profile("main", "~/.claude", u1)), other = Account(profile("work", "~/.claude-o'brien", u1))
    let l1 = ClaudeCLI.loginLines("/opt/claude", account: std, email: "ultra-2@example.com")
    // (ClaudeAuth's SignInScript since landing 2: a base URL and extra headers are unset too, and the lines it shows are
    // printed raw: `print -r --`, never zsh's echo, which takes a backslash in a path for an escape)
    let unset = "unset ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN CLAUDE_CODE_OAUTH_TOKEN CLAUDE_CODE_USE_BEDROCK CLAUDE_CODE_USE_VERTEX CLAUDE_CODE_USE_FOUNDRY ANTHROPIC_BASE_URL ANTHROPIC_CUSTOM_HEADERS"
    let cmd = l1.firstIndex { $0.contains("auth login") } ?? 0
    check(l1.firstIndex(of: unset).map { $0 < cmd } == true, "a key, another provider, a base URL or extra headers from the shell's settings are unset before the sign-in")
    check(l1.contains("unset CLAUDE_CONFIG_DIR") && l1[cmd] == "'/opt/claude' auth login --claudeai --email 'ultra-2@example.com'",
          "~/.claude signs in with CLAUDE_CONFIG_DIR unset, the address filled in")
    check(!l1.contains { $0.contains(".done") }
          && l1.contains("if [ $s -eq 0 ]; then print -r -- 'Done. cl_audit picks up the new sign-in by itself within seconds.'; else print -r -- 'The sign-in did not finish. Close this window and try again from cl_audit.'; fi"),
          "no marker for a switch; \"Done.\" only when the login ended well, in cl_audit's words")
    check(l1.contains("print -r -- 'Signing in to Claude Code for ~/.claude…'") && !l1.contains { $0.hasPrefix("echo '") },
          "the folder named as ~, printed raw")
    let marker = URL(fileURLWithPath: home + "/m it's.done")
    let l2 = ClaudeCLI.loginLines("/opt/claude", account: other, email: "a'b@example.com", marker: marker)
    check(l2.contains("export CLAUDE_CONFIG_DIR='\(home)/.claude-o'\\''brien'") && l2.contains { $0.hasSuffix("--email 'a'\\''b@example.com'") },
          "another folder is exported, every path and address quoted")
    check(l2.contains("s=$?") && l2.contains("if [ $s -eq 0 ]; then : > '\(home)/m it'\\''s.done'; fi"), "a sign-in again leaves its marker only when the login ended well")
}

// ============ 7. a switch, through the page's runner, up to the outcome ============
do {
    put(home + "/fakebin/claude", "#!/bin/sh\necho '2.1.99 (Claude Code)'\n")
    try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: home + "/fakebin/claude")
    ClaudeLocator.current = ClaudeLocator.Lookup(candidates: { [home + "/fakebin/claude"] }, npmPrefix: { nil }, shell: { nil }, appCopy: { nil })
    sign("~/.claude", u1)
    // every folder in home before the switch, hidden ones included: the switch may make none (not even a known name)
    func homeDirs() -> Set<String> {
        Set(((try? fm.contentsOfDirectory(atPath: home)) ?? []).filter { var d: ObjCBool = false; return fm.fileExists(atPath: home + "/" + $0, isDirectory: &d) && d.boolValue })
    }
    let dirsBefore = homeDirs()
    let k2 = StandbyAccount(email: u2.email!, seat: u2, id: "k2")
    let main = profile("main", "~/.claude", u1, standby: [k2])
    try! Store.save([main])
    let m = SettingsModel()
    m.accounts = [main]
    let r = m.runner(of: "main")
    opened = []
    r.start(k2)
    check(r.phase == .waiting && opened.count == 1 && opened[0].contains("--email 'ultra-2@example.com'") && opened[0].contains("unset CLAUDE_CONFIG_DIR"),
          "Switch to ultra-2: Claude Code's sign-in opens in Terminal for the profile's folder, the address filled in")
    check(m.waitingSwitches.map(\.step.key) == ["main~k2"], "it waits for the sign-in (the waiting alert's list)")
    check(SwitchWaiting.words(profile: "Main", phase: .waiting).map { !$0.body.contains("@") && !$0.title.contains("ultra") } == true, "the waiting alert names no account")
    r.look(); RunLoop.main.run(until: Date().addingTimeInterval(0.5))
    check(r.phase == .waiting, "the folder still names ultra-1: waiting")
    sign("~/.claude", u2)
    let end = Date().addingTimeInterval(5)
    while r.phase == .waiting, Date() < end { r.look(); RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
    check(r.phase == .reached, "the folder names ultra-2: reached")
    r.reset()
    sign("~/.claude", u1)
    r.start(k2)
    sign("~/.claude", u3)
    let end2 = Date().addingTimeInterval(5)
    while r.phase == .waiting, Date() < end2 { r.look(); RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
    check(r.phase == .other(u3.email!), "the browser signed in as ultra-3: another account, said")
    r.reset(); r.start(k2); r.cancel()
    check(r.phase == .ready && !fm.fileExists(atPath: SwitchRunner.marker(for: "main").path), "Cancel stops waiting; nothing to put back")
    check(((try? fm.contentsOfDirectory(atPath: home)) ?? []).allSatisfy { !$0.hasPrefix(".claude-") || ["claude-ultra-1", "claude-ultra-2", "claude-ultra-3", "claude-work", "claude-linked", "claude-file"].contains(String($0.dropFirst())) }
          && homeDirs().subtracting(dirsBefore).isEmpty,
          "a switch makes no folder (none in home that wasn't there before it, hidden or not: \(homeDirs().subtracting(dirsBefore).sorted()))")
    sign("~/.claude", u1)
}

// ============ 8. claude-transplant's way: the accounts found on this Mac, the Claude app's account, the move ============
do {
    let u5 = seat(5, "ultra-5@example.com"), u6 = seat(6, "ultra-6@example.com")
    // a profile with its own window: sessions under u2, an agent session under u5 naming its address; its folder's backup
    // names u3 (Personal); a transcript names u6's account id; another profile has u4 on standby
    let wd8 = expand("~/Library/Application Support/Claude-acc8")
    put("\(wd8)/claude-code-sessions/\(u2.account)/\(u2.organization!)/local_\(uuid(801)).json", #"{"sessionId":"local_x"}"#)
    put("\(wd8)/local-agent-mode-sessions/\(u5.account)/\(u5.organization!)/r.json", #"{"emailAddress":"ultra-5@example.com","token":"never-read"}"#)
    put("\(wd8)/claude-code-sessions/\(u4.account)/\(u4.organization!)/local_\(uuid(802)).json", "{}")
    put("\(wd8)/claude-code-sessions/not-an-id/\(u2.organization!)/local_\(uuid(803)).json", "{}")
    sign("~/.claude-p8", u1)
    let b = """
    {"oauthAccount":{"accountUuid":"\(u3.account)","organizationUuid":"\(u3.organization!)","emailAddress":"ultra-3@example.com","organizationType":"claude_max","organizationName":"ultra-3's Organization","planDisplayName":"Max"},"accessToken":"never-read"}
    """
    put(expand("~/.claude-p8/backups/.claude.json.backup.1700000000"), b)
    put(expand("~/.claude-p8/projects/-x/\(uuid(804)).jsonl"), #"{"type":"user","accountUuid":"\#(u6.account)"}"# + "\n")
    var p8 = profile("p8", "~/.claude-p8", u1); p8.desktop = .separate; p8.desktopDataDir = wd8
    var o8 = profile("o8", "~/.claude-o8", seat(9, "o9@example.com"), standby: [StandbyAccount(email: u4.email!, seat: u4, id: "o4")])
    o8.claudeWindow = false
    let found = AccountList.find([p8, o8])
    check(found.logins.emails[u5.account] == "ultra-5@example.com" && found.logins.emails[u3.account] == "ultra-3@example.com",
          "addresses from the agent sessions and the folder's backups")
    check(found.logins.orgWords(u3.organization!) == "Personal" && found.logins.plans[u3.account] == "Max", "a personal plan's organisation is Personal; the plan is kept")
    check(found.window["p8"]?.keys.contains(SeatID(u2)) == true && found.window["p8"]?.keys.contains(SeatID(u5)) == true
          && found.window["p8"]?.keys.contains { $0.account == "not-an-id" } == false, "the window's pairs, from both session folders, only real ids")
    check(found.folder["p8"]?.contains(SeatID(u3)) == true && found.folder["p8"]?.contains(SeatID(u1)) == true, "the folder's pairs: its .claude.json and its backups")
    check(found.transcripts["p8"] == [u6.account], "the transcripts' account id")
    var forgetting = p8; forgetting.forgotten = [AccountList.key(u3)]
    let listed = AccountList.adding(found, to: [forgetting, o8], now: t0)
    let sb = listed[0].standby
    check(sb.contains { $0.seat?.same(u2) == true } && sb.contains { $0.seat?.same(u5) == true && $0.email == "ultra-5@example.com" },
          "the window's accounts go on standby, with an address where one is known")
    check(!sb.contains { $0.seat?.account == u3.account }, "a forgotten one doesn't come back")
    check(!sb.contains { $0.seat?.account == u4.account } && !sb.contains { $0.seat?.account == u1.account },
          "never another profile's account, never the one in use")
    check(sb.first { $0.seat?.account == u6.account }.map { $0.seat?.organization == nil && $0.label == "account 00000000" } == true,
          "a transcript's account id alone: listed by its id")
    check(sb.first { $0.seat?.same(u2) == true }?.lastInUse != nil, "last in use: when the window last wrote a session under it")
    check(AccountList.adding(found, to: listed, now: t0) == listed, "found again: nothing added twice")
    check(listed[1] == o8, "the other profile is left as it was")
    check(AccountList.label(Seat(account: u3.account, organization: u3.organization, email: nil), found.logins) == "ultra-3@example.com · Personal"
          && AccountList.label(Seat(account: uuid(77), organization: nil, email: nil), found.logins) == "account 00000000", "labels: address · organisation, or account and 8 characters")
    // cl_kit's sources (stage 9), with sample records under this suite's home: New profile's folders, the ~/.claude
    // profile's records, and the export's scrubber reading wider than both
    let s7 = seat(7, "switch-7@example.com"), s9 = seat(901, "old-only@example.com")
    func record(_ s: Seat) -> String {
        #"{"oauthAccount":{"accountUuid":"\#(s.account)","organizationUuid":"\#(s.organization!)","emailAddress":"\#(s.email!)"}}"#
    }
    put(expand("~/.claude-switch/accounts/sw1/.claude.json"), record(s7))
    put(expand("~/.claudeX/.claude.json"), "{}")
    put(expand("~/.claude.old/.claude.json"), record(s9))
    try? fm.createDirectory(atPath: expand("~/linked-claude"), withIntermediateDirectories: true)
    try? fm.createSymbolicLink(atPath: expand("~/.claude-linkdir"), withDestinationPath: expand("~/linked-claude"))
    let offered = Detect.configFolders().map(\.path)
    check(offered.first == "~/.claude" && !offered.contains("~/.claude-switch") && !offered.contains("~/.claudeX")
          && !offered.contains("~/.claude.old") && offered.contains("~/.claude-linkdir") && offered.contains("~/.claude-p8"),
          "New profile's folders: ~/.claude first, ~/.claude-* (a link to a folder too), never ~/.claude-switch, ~/.claudeX or ~/.claude.old: \(offered)")
    try? fm.moveItem(atPath: expand("~/.claude"), toPath: expand("~/away-claude"))
    check(Detect.configFolders().first?.path == "~/.claude", "…~/.claude first even while it isn't there")
    try? fm.moveItem(atPath: expand("~/away-claude"), toPath: expand("~/.claude"))
    let dflt = profile("dflt", "~/.claude", u1)
    check(AccountList.find([dflt]).folder["dflt"]?.contains(SeatID(s7)) == true,
          "the ~/.claude profile finds claude-transplant's switch records (~/.claude-switch/accounts/*/.claude.json)")
    let scrub = Identities.of(accounts: [])
    check(scrub.emails.contains(s9.email!) && scrub.ids.contains(s9.account.lowercased()) && scrub.emails.contains(s7.email!),
          "an export scrubs an address and id held only in ~/.claude.old/.claude.json (wider than New profile's folders), and the switch records'")
    for p in ["~/.claude-switch", "~/.claudeX", "~/.claude.old", "~/.claude-linkdir", "~/linked-claude"] { try? fm.removeItem(atPath: expand(p)) }
    let tree8 = tree(wd8)
    check(tree(wd8) == tree8 && fm.contents(atPath: "\(wd8)/local-agent-mode-sessions/\(u5.account)/\(u5.organization!)/r.json") != nil, "finding changes nothing")
    // an account found by its id alone is reached by that id
    let idGoal = SwitchRunner.Goal(standby: "x", wantedSeat: Seat(account: u6.account, organization: nil, email: nil), wantedEmail: "", from: u1, started: t0)
    check(SwitchRunner.reached(idGoal, u6) && !SwitchRunner.reached(idGoal, u2), "an account known by its id alone: reached by that id")

    // the Claude app's account (its log, config.json), the active account and every surface reading one record: Checks/surfaces

    // who owns a session now: `claude` processes' command lines and the folder's live registrations
    put(expand("~/.claude-p8/sessions/4242.json"), #"{"pid":4242,"sessionId":"\#(uuid(902))"}"#)
    put(expand("~/.claude-p8/sessions/4343.json"), #"{"pid":4343,"sessionId":"\#(uuid(903))"}"#)
    put(expand("~/.claude-p8/sessions/4444.json"), #"{"pid":1,"sessionId":"\#(uuid(904))"}"#)
    let commands = ["/opt/homebrew/bin/claude --resume \(uuid(901).uppercased())", "/bin/zsh -c claude \(uuid(905))", "claude"]
    let owned = Processes.owned(commands: commands, codeDir: "~/.claude-p8", alive: { $0 == 4242 || $0 == 4444 })
    check(owned == [uuid(901), uuid(902)], "owned: an id on a claude command line, a live registration; not another program's, not a dead or mismatched registration: \(owned.sorted())")
    // the table those lines come from: a `claude` that can't be read (another user's, as with `sudo claude`) means "can't tell"
    let mine = Processes.Entry(pid: 9002, uid: getuid(), ruid: getuid(), name: "claude",
                               launch: Processes.Launch(exe: "/opt/homebrew/bin/claude", args: ["/opt/homebrew/bin/claude", "--resume", uuid(906)], configDir: nil))
    let rootClaude = Processes.Entry(pid: 9001, uid: 0, ruid: 0, name: "claude", launch: nil, hidden: true)
    let rootOther = Processes.Entry(pid: 9003, uid: 0, ruid: 0, name: "launchd", launch: nil)
    let unreadable = Processes.Entry(pid: 9004, uid: nil, ruid: nil, name: "", launch: nil, hidden: true)
    check(Processes.sessionsOwned(codeDir: "~/.claude-p8", table: [mine, rootOther])?.contains(uuid(906)) == true,
          "workers from a table: this user's claude is read, another user's other program isn't needed")
    check(Processes.sessionsOwned(codeDir: "~/.claude-p8", table: [mine, rootClaude]) == nil
          && Processes.sessionsOwned(codeDir: "~/.claude-p8", table: [mine, unreadable]) == nil
          && Processes.sessionsOwned(codeDir: "~/.claude-p8", table: .some(nil)) == nil,
          "workers: another user's claude that can't be read, a process that can't be read at all, no table: can't tell (nil)")
    check(Processes.sessionsOnCommandLines(table: [rootClaude]) == nil && Processes.commandLineNames(uuid(906), table: [mine, rootClaude]) == nil
          && Processes.commandLineNames(uuid(906), table: [mine]) == true && Processes.commandLineNames(uuid(907), table: [mine]) == false,
          "restore's running sessions and the switch's pgrep -f: nil when a claude can't be read; found or not otherwise")
    let held = expand("~/.claude-p8/projects/p/\(uuid(906)).jsonl")
    put(held, "{}\n")
    let later = Date().addingTimeInterval(60)
    check(SwitchEngine.busy(held, cli: uuid(906), now: later, table: [mine, rootClaude]) == "it couldn't be checked whether Claude Code runs it"
          && SwitchEngine.busy(held, cli: uuid(906), now: later, table: [mine]) == "Claude Code runs it"
          && SwitchEngine.busy(held, cli: uuid(907), now: later, table: [mine]) == nil,
          "the switch's pointer: held, and said, when a claude can't be read; held when one runs the session; free otherwise")
    check(Processes.looksLikeClaude("claude") && Processes.looksLikeClaude("2.1.318") && !Processes.looksLikeClaude("claude-helper")
          && !Processes.looksLikeClaude("launchd") && !Processes.looksLikeClaude("1password"),
          "a name that may be Claude Code: claude…, or the native installer's version number")
    // the new-account page: Code tab or terminal by the program as it was started (argv[0], what `ps -o comm` printed)
    let appClaude = home + "/Library/Application Support/Claude/claude-code/2.1.318/claude"
    let tab = Processes.Entry(pid: 9005, uid: getuid(), ruid: getuid(), name: "claude", launch: Processes.Launch(exe: appClaude, args: [appClaude], configDir: "/x/.claude-w"))
    let term = Processes.Entry(pid: 9006, uid: getuid(), ruid: getuid(), name: "claude", launch: Processes.Launch(exe: "/opt/homebrew/bin/claude", args: ["claude"], configDir: nil))
    check(Processes.codeRun(tab) == ClaudeRun(id: 9005, kind: .codeTab, folder: "/x/.claude-w") && Processes.codeRun(term) == ClaudeRun(id: 9006, kind: .terminal, folder: "~/.claude"),
          "new account: the app's claude is a Code tab's, a terminal's by name is a terminal's; the folder, or ~/.claude")
    // a claude whose environment wasn't read: its folder is unknown, never the default folder's (fail closed)
    let unread = Processes.Entry(pid: 9008, uid: getuid(), ruid: getuid(), name: "claude",
                                 launch: Processes.Launch(exe: "/opt/homebrew/bin/claude", args: ["claude", "--resume", uuid(908)], configDir: nil, environmentRead: false))
    let readDefault = Processes.Entry(pid: 9009, uid: getuid(), ruid: getuid(), name: "claude",
                                      launch: Processes.Launch(exe: "/opt/homebrew/bin/claude", args: ["claude"], configDir: nil, environmentRead: true))
    let unreadZsh = Processes.Entry(pid: 9010, uid: getuid(), ruid: getuid(), name: "zsh",
                                    launch: Processes.Launch(exe: "/bin/zsh", args: ["-zsh"], configDir: nil, environmentRead: false))
    let unreadApp = Processes.Entry(pid: 9011, uid: getuid(), ruid: getuid(), name: "Claude",
                                    launch: Processes.Launch(exe: "/Applications/Claude.app/Contents/MacOS/Claude", args: ["/Applications/Claude.app/Contents/MacOS/Claude"], configDir: nil, environmentRead: false))
    check(unread.unknown && !readDefault.unknown && !unreadZsh.unknown && !unreadApp.unknown && !mine.unknown && rootClaude.unknown,
          "unknown: a Claude Code program whose environment wasn't read, or a hidden one; not another program, not the Claude app, not one read")
    check(Processes.codeRuns(codeDir: "~/.claude", table: [unread]) == nil && Processes.codeRuns(codeDir: "~/.claude-p8", table: [unread]) == nil
          && Processes.codeRuns(codeDir: "~/.claude", table: [readDefault, unread]) == true,
          "codeRuns: an env-unread claude is can't tell for the default folder and another one; one read on the default folder still runs")
    check(Processes.codeRuns(codeDir: "~/.claude", table: [readDefault]) == true && Processes.codeRuns(codeDir: "~/.claude-p8", table: [readDefault]) == false
          && Processes.codeRuns(codeDir: "~/.claude-p8", table: [readDefault, unreadZsh, unreadApp]) == false,
          "codeRuns: env read without CLAUDE_CONFIG_DIR stays the default folder's; another program or the Claude app unread changes nothing")
    // its arguments were read: the answers drawn from command lines don't depend on the folder, so they stand
    let ownedUnread = Processes.sessionsOwned(codeDir: "~/.claude-p8", table: [mine, unread])
    check(ownedUnread.map { $0.isSuperset(of: [uuid(906), uuid(908)]) } == true
          && Processes.sessionsOwned(codeDir: "~/.claude", table: [unread])?.contains(uuid(908)) == true,
          "sessionsOwned: an env-unread claude whose arguments were read still gives its ids (\(ownedUnread.map { $0.sorted() } ?? []))")
    check(Processes.commandLines([readDefault, unread]) == ["claude", "claude --resume \(uuid(908))"]
          && Processes.sessionsOnCommandLines(table: [unread]) == [uuid(908)]
          && Processes.commandLineNames(uuid(908), table: [unread]) == true,
          "the command lines, restore's running sessions, the switch's pgrep -f: read as before when only a claude's environment wasn't")
    check(Processes.sessionsOwned(codeDir: "~/.claude-p8", table: [mine, readDefault, unreadZsh])?.contains(uuid(906)) == true,
          "sessionsOwned: unchanged with only env-read claudes (another program's unread environment doesn't matter)")
    let unknownRun = Processes.codeRun(unread), hiddenRun = Processes.codeRun(rootClaude)
    check(unknownRun == ClaudeRun(id: 9008, kind: .terminal, folder: ClaudeRun.unknownFolder) && hiddenRun.folder == ClaudeRun.unknownFolder
          && Processes.codeRun(readDefault).folder == "~/.claude",
          "claudeRuns: an env-unread or unreadable claude shows its folder as unknown, not ~/.claude; one read without CLAUDE_CONFIG_DIR is ~/.claude")
    check(AccountRemoval.runsUsing(profile("rm-d", "~/.claude", nil), [unknownRun]) == [unknownRun]
          && AccountRemoval.runsUsing(profile("rm-w", "~/.claude-p8", nil), [unknownRun]) == [unknownRun]
          && AccountRemoval.runsUsing(profile("rm-w", "~/.claude-p8", nil), [Processes.codeRun(readDefault)]).isEmpty,
          "removal: a claude whose folder is unknown keeps every profile's folders from being deleted; a default-folder one only the default's")
    // the list Remove and Uninstall read: every claude-like process of this user, a native installer's `2.1.318` included
    let native = Processes.Entry(pid: 9013, uid: getuid(), ruid: getuid(), name: "2.1.318",
                                 launch: Processes.Launch(exe: home + "/.local/share/claude/versions/2.1.318", args: ["2.1.318"], configDir: "/x/.claude-n", environmentRead: true))
    let nativeUnread = Processes.Entry(pid: 9014, uid: getuid(), ruid: getuid(), name: "2.1.318",
                                       launch: Processes.Launch(exe: home + "/.local/share/claude/versions/2.1.318", args: ["2.1.318"], configDir: nil, environmentRead: false))
    let codeListed = Processes.codeRunList([native, nativeUnread, readDefault, unreadZsh, unreadApp, rootClaude, rootOther])
    check(codeListed == [ClaudeRun(id: 9013, kind: .terminal, folder: "/x/.claude-n"), ClaudeRun(id: 9014, kind: .terminal, folder: ClaudeRun.unknownFolder),
                         ClaudeRun(id: 9009, kind: .terminal, folder: "~/.claude"), ClaudeRun(id: 9001, kind: .terminal, folder: ClaudeRun.unknownFolder, hidden: true)]
          && nativeUnread.unknown && !native.unknown
          && AccountRemoval.runsUsing(profile("rm-n", "/x/.claude-n", nil), codeListed).map(\.id) == [9013, 9014, 9001],
          "claudeRuns: a native installer's 2.1.318 is listed with its folder (unknown when its environment wasn't read), another user's unreadable claude as unknown; not zsh, the Claude app or another user's other program: \(codeListed)")
    // the diagnostic: counts and yes/no only
    let probe = Processes.probeLines([readDefault, unread, unreadZsh, unreadApp, tab, rootOther])
    check(probe == ["claude-like processes: 3, environment read: 2", "  1: environment read: yes, CLAUDE_CONFIG_DIR: no",
                    "  2: environment read: no, CLAUDE_CONFIG_DIR: no", "  3: environment read: yes, CLAUDE_CONFIG_DIR: yes"]
          && Processes.environmentLine(nil) == "claude-like processes: the process table couldn't be read"
          && Processes.environmentLine([rootClaude]) == "claude-like processes: 1, environment read: 0",
          "the probe: claude-like count, environment read count, then yes/no per process, never a path or value: \(probe)")
    // KERN_PROCARGS2 as the kernel lays it out: argc, the path, NULs to 8 bytes from the path's start, argv, the environment
    func procargs(_ exe: String, _ args: [String], _ env: [String]) -> [UInt8] {
        var raw = [UInt8](repeating: 0, count: 4)
        withUnsafeBytes(of: Int32(args.count)) { b in for k in 0..<4 { raw[k] = b[k] } }
        let path = Array(exe.utf8)
        raw += path + [UInt8](repeating: 0, count: (path.count + 1 + 7) / 8 * 8 - path.count)
        for s in args + env { raw += Array(s.utf8) + [0] }
        return raw + [0]
    }
    let env = ["CLAUDE_CONFIG_DIR=/c", "A=1"]
    let raw = procargs("/x/claude", ["claude", "", "-p"], env)
    check(Processes.parse(raw, size: raw.count) == Processes.Launch(exe: "/x/claude", args: ["claude", "", "-p"], configDir: "/c"),
          "argv by argc exactly, empty ones included; the environment isn't read as arguments")
    let emptyFirst = procargs("/x/claude", ["", "-p"], env), spaceFirst = procargs("/x/claude", [" --resume", uuid(906)], env)
    check(Processes.parse(emptyFirst, size: emptyFirst.count) == nil && Processes.parse(spaceFirst, size: spaceFirst.count) == nil
          && Processes.parse(Array(raw.prefix(24)), size: 24) == nil,
          "an empty or space-led first argument, or arguments cut short: not read (so hidden, never taken for not Claude)")
    // whether the environment was read: an entry after argv named like PATH, HOME…; none (the buffer ends, NULs, only the kernel's
    // own strings) isn't
    let argvOnly = procargs("/x/claude", ["claude", "-p"], [])
    let argvEnd = Array(argvOnly.dropLast())                         // ends right after argv's last NUL
    let argvApple = procargs("/x/claude", ["claude", "-p"], ["ptr_munge=", "main_stack=x", "executable_file=0x1,0x2"])
    let noConfig = procargs("/x/claude", ["claude"], ["PATH=/usr/bin", "HOME=/h"])
    check(Processes.parse(raw, size: raw.count)?.environmentRead == true,
          "env read: argv then CLAUDE_CONFIG_DIR and A=1")
    check(Processes.parse(argvOnly, size: argvOnly.count) == Processes.Launch(exe: "/x/claude", args: ["claude", "-p"], configDir: nil, environmentRead: false)
          && Processes.parse(argvEnd, size: argvEnd.count) == Processes.Launch(exe: "/x/claude", args: ["claude", "-p"], configDir: nil, environmentRead: false)
          && Processes.parse(argvApple, size: argvApple.count)?.environmentRead == false,
          "env not read: argv then an empty entry, the buffer ending after argv, only the kernel's own strings after argv")
    check(Processes.parse(noConfig, size: noConfig.count) == Processes.Launch(exe: "/x/claude", args: ["claude"], configDir: nil, environmentRead: true, home: "/h"),
          "env read without CLAUDE_CONFIG_DIR: read, no folder (the default folder's), its HOME kept")
    // read only on positive evidence (a variable every process has): kernel strings, listed or new, never make it read
    let unlistedOnly = procargs("/x/claude", ["claude"], ["subsystem_root_path=/s"])
    let appleThenNew = procargs("/x/claude", ["claude"], ["executable_path=/x/claude", "subsystem_root_path=/s"])
    let parsedUnlisted = Processes.parse(unlistedOnly, size: unlistedOnly.count)
    check(parsedUnlisted == Processes.Launch(exe: "/x/claude", args: ["claude"], configDir: nil, environmentRead: false)
          && Processes.parse(appleThenNew, size: appleThenNew.count)?.environmentRead == false
          && parsedUnlisted.map { Processes.Entry(pid: 9012, uid: getuid(), ruid: getuid(), name: "claude", launch: $0).unknown } == true,
          "env not read: argv then one unlisted key only, or a listed kernel string then an unlisted one: unknown, never the default folder")
    let envThenApple = procargs("/x/claude", ["claude"], ["PATH=/usr/bin", "CLAUDE_CONFIG_DIR=/c", "ptr_munge=", "main_stack=x", "some_new_key=1"])
    let pathThenKernel = procargs("/x/claude", ["claude"], ["PATH=/usr/bin", "ptr_munge=", "main_stack=x"])
    let pfzThenPath = procargs("/x/claude", ["claude"], ["pfz=1", "PATH=/usr/bin"])
    check(Processes.parse(envThenApple, size: envThenApple.count) == Processes.Launch(exe: "/x/claude", args: ["claude"], configDir: "/c", environmentRead: true)
          && Processes.parse(pathThenKernel, size: pathThenKernel.count) == Processes.Launch(exe: "/x/claude", args: ["claude"], configDir: nil, environmentRead: true)
          && Processes.parse(pfzThenPath, size: pfzThenPath.count)?.environmentRead == true,
          "env read: the environment then kernel strings (no empty entry between); PATH then kernel strings; pfz=1 then PATH")
    // an empty entry inside the environment doesn't end it
    let emptyInside = procargs("/x/claude", ["claude"], ["PATH=/usr/bin", "", "CLAUDE_CONFIG_DIR=/x"])
    check(Processes.parse(emptyInside, size: emptyInside.count) == Processes.Launch(exe: "/x/claude", args: ["claude"], configDir: "/x", environmentRead: true),
          "env read: PATH, an empty entry, CLAUDE_CONFIG_DIR=/x keeps the folder /x")
    // a buffer that cuts an entry off: the folder is unknown (a cut CLAUDE_CONFIG_DIR isn't taken, nor its absence)
    let whole = procargs("/x/claude", ["claude"], ["PATH=/usr/bin", "CLAUDE_CONFIG_DIR=/x/long"])
    let cutValue = Array(whole.dropLast(4))                          // ends inside the value, at "/x/lo", no NUL
    check(Processes.parse(whole, size: whole.count) == Processes.Launch(exe: "/x/claude", args: ["claude"], configDir: "/x/long", environmentRead: true)
          && Processes.parse(cutValue, size: cutValue.count) == Processes.Launch(exe: "/x/claude", args: ["claude"], configDir: nil, environmentRead: false),
          "a CLAUDE_CONFIG_DIR cut off by the buffer's end: not taken, the environment counts as not read (folder unknown)")
    // a variable named like a kernel key before CLAUDE_CONFIG_DIR doesn't hide the folder (else the default folder's: fail open)
    let kernelNamedVar = procargs("/x/claude", ["claude"], ["PATH=/usr/bin", "pfz=1", "CLAUDE_CONFIG_DIR=/x"])
    check(Processes.parse(kernelNamedVar, size: kernelNamedVar.count) == Processes.Launch(exe: "/x/claude", args: ["claude"], configDir: "/x", environmentRead: true),
          "env read: PATH=…, pfz=1, CLAUDE_CONFIG_DIR=/x keeps the folder /x")
    // CLAUDE_CONFIG_DIR set twice: the same value is that folder; different values, or one that names no folder (empty, blank,
    // relative: Claude Code resolves it against its own working folder), are unknown, never the default nor cl_audit's cwd
    func parsed(_ envs: [String]) -> Processes.Launch? { let b = procargs("/x/claude", ["claude"], envs); return Processes.parse(b, size: b.count) }
    let unusable = Processes.Launch(exe: "/x/claude", args: ["claude"], configDir: nil, environmentRead: true, configDirUnusable: true)
    check(parsed(["PATH=/usr/bin", "CLAUDE_CONFIG_DIR=/x/same", "A=1", "CLAUDE_CONFIG_DIR=/x/same"])
          == Processes.Launch(exe: "/x/claude", args: ["claude"], configDir: "/x/same", environmentRead: true),
          "two identical CLAUDE_CONFIG_DIR: that folder, read")
    check(parsed(["PATH=/usr/bin", "CLAUDE_CONFIG_DIR=/x/a", "CLAUDE_CONFIG_DIR=/x/b"]) == unusable
          && parsed(["PATH=/usr/bin", "CLAUDE_CONFIG_DIR=/x/a", "CLAUDE_CONFIG_DIR=/x/b", "CLAUDE_CONFIG_DIR=/x/a"]) == unusable
          && parsed(["PATH=/usr/bin", "CLAUDE_CONFIG_DIR=/x/a", "CLAUDE_CONFIG_DIR="]) == unusable
          && parsed(["PATH=/usr/bin", "CLAUDE_CONFIG_DIR=/x/\u{e9}", "CLAUDE_CONFIG_DIR=/x/e\u{301}"]) == unusable,
          "two different CLAUDE_CONFIG_DIR (the first again last, an empty second, the same text in other bytes): unknown")
    check(parsed(["PATH=/usr/bin", "CLAUDE_CONFIG_DIR="]) == unusable && parsed(["PATH=/usr/bin", "CLAUDE_CONFIG_DIR=   "]) == unusable
          && parsed(["PATH=/usr/bin", "CLAUDE_CONFIG_DIR=rel/dir"]) == unusable && parsed(["PATH=/usr/bin", "CLAUDE_CONFIG_DIR=./x"]) == unusable
          && parsed(["PATH=/usr/bin", "CLAUDE_CONFIG_DIR=~/.claude-w"]) == unusable && parsed(["PATH=/usr/bin", "CLAUDE_CONFIG_DIR= /x"]) == unusable
          && parsed(["CLAUDE_CONFIG_DIR="]) == unusable,
          "an empty, blank, relative, ~-led or space-led CLAUDE_CONFIG_DIR: unknown (the environment still read)")
    check(parsed(["PATH=/usr/bin", "CLAUDE_CONFIG_DIR=/x/abs"]) == Processes.Launch(exe: "/x/claude", args: ["claude"], configDir: "/x/abs", environmentRead: true)
          && parsed(["PATH=/usr/bin"]) == Processes.Launch(exe: "/x/claude", args: ["claude"], configDir: nil, environmentRead: true),
          "an absolute CLAUDE_CONFIG_DIR: that folder; none with the environment read: the default folder's (as before)")
    let cutRel = Array(procargs("/x/claude", ["claude"], ["PATH=/usr/bin", "CLAUDE_CONFIG_DIR=rel/long"]).dropLast(3))
    check(Processes.parse(cutRel, size: cutRel.count) == Processes.Launch(exe: "/x/claude", args: ["claude"], configDir: nil, environmentRead: false),
          "a cut-off CLAUDE_CONFIG_DIR stays as before: not read (unknown)")
    // argc 0: no arguments, the environment read after the padding; a run of NULs between argv and the environment: still read
    let argc0 = procargs("/x/claude", [], ["PATH=/usr/bin", "CLAUDE_CONFIG_DIR=/c"])
    let nulRun = procargs("/x/claude", ["claude", "-p"], ["", "", "", "", "PATH=/usr/bin", "CLAUDE_CONFIG_DIR=/c"])
    let nulRunOnly = procargs("/x/claude", ["claude", "-p"], ["", "", "", "", "ptr_munge="])
    check(Processes.parse(argc0, size: argc0.count) == Processes.Launch(exe: "/x/claude", args: [], configDir: "/c", environmentRead: true)
          && Processes.parse(nulRun, size: nulRun.count) == Processes.Launch(exe: "/x/claude", args: ["claude", "-p"], configDir: "/c", environmentRead: true)
          && Processes.parse(nulRunOnly, size: nulRunOnly.count) == Processes.Launch(exe: "/x/claude", args: ["claude", "-p"], configDir: nil, environmentRead: false),
          "argc 0: no arguments, environment read; NULs between argv and PATH: read, /c; NULs then kernel strings only: not read")
    // on stub tables: a claude with an empty, or two different, CLAUDE_CONFIG_DIR is can't tell for every folder, listed unknown
    let emptyDir = Processes.Entry(pid: 9015, uid: getuid(), ruid: getuid(), name: "claude",
                                   launch: parsed(["PATH=/usr/bin", "CLAUDE_CONFIG_DIR="]))
    let twoDirs = Processes.Entry(pid: 9016, uid: getuid(), ruid: getuid(), name: "claude",
                                  launch: Processes.Launch(exe: "/opt/homebrew/bin/claude", args: ["claude"], configDir: nil, environmentRead: true, configDirUnusable: true))
    let relDir = Processes.Entry(pid: 9017, uid: getuid(), ruid: getuid(), name: "claude",
                                 launch: Processes.Launch(exe: "/opt/homebrew/bin/claude", args: ["claude"], configDir: "rel/dir", environmentRead: true))
    check(emptyDir.launch?.configDirUnusable == true && emptyDir.unknown && twoDirs.unknown && !relDir.unknown,
          "unknown: a claude whose CLAUDE_CONFIG_DIR is empty or set twice differently")
    check([emptyDir, twoDirs].allSatisfy { e in Processes.codeRuns(codeDir: "~/.claude", table: [e]) == nil && Processes.codeRuns(codeDir: "~/.claude-p8", table: [e]) == nil }
          && Processes.codeRuns(codeDir: FileManager.default.currentDirectoryPath, table: [emptyDir]) == nil
          && Processes.codeRuns(codeDir: "~/.claude", table: [readDefault, emptyDir]) == true,
          "codeRuns: an empty or differing CLAUDE_CONFIG_DIR is can't tell for the default folder, another one and cl_audit's cwd")
    check(Processes.codeRuns(codeDir: FileManager.default.currentDirectoryPath + "/rel/dir", table: [relDir]) == nil
          && Processes.codeRuns(codeDir: "~/.claude", table: [relDir]) == nil,
          "codeRuns: a relative configDir in a hand-made table is can't tell, never resolved against cl_audit's cwd")
    let edgeRuns = Processes.codeRunList([emptyDir, twoDirs, native])
    check(edgeRuns == [ClaudeRun(id: 9015, kind: .terminal, folder: ClaudeRun.unknownFolder), ClaudeRun(id: 9016, kind: .terminal, folder: ClaudeRun.unknownFolder),
                       ClaudeRun(id: 9013, kind: .terminal, folder: "/x/.claude-n")]
          && AccountRemoval.runsUsing(profile("rm-d", "~/.claude", nil), edgeRuns).map(\.id) == [9015, 9016]
          && AccountRemoval.runsUsing(profile("rm-w", "~/.claude-p8", nil), edgeRuns).map(\.id) == [9015, 9016],
          "claudeRuns / Removal: an empty or differing CLAUDE_CONFIG_DIR is listed once as unknown and counts against every profile: \(edgeRuns)")
    check(Processes.probeLines([emptyDir, twoDirs]) == ["claude-like processes: 2, environment read: 2", "  1: environment read: yes, CLAUDE_CONFIG_DIR: yes",
                                                         "  2: environment read: yes, CLAUDE_CONFIG_DIR: yes"],
          "the probe: unchanged format; a set but unusable CLAUDE_CONFIG_DIR is present (yes), never its value")
    // the list Remove, Uninstall and New profile read fails closed: no table is "couldn't check", never "nothing runs"
    let rmD = profile("rm-d", "~/.claude", nil), rmW = profile("rm-w", "~/.claude-p8", nil)
    check(Processes.claudeRuns(table: .some(nil)) == nil, "claudeRuns: the process table unreadable is couldn't check (nil), not an empty list")
    let mon = RunsMonitor()
    mon.apply(nil)
    let monFailed = (checked: mon.checked, failed: mon.failed, runs: mon.runs)
    mon.apply([])
    let monEmpty = (checked: mon.checked, failed: mon.failed)
    mon.apply(nil)
    check(!monFailed.checked && monFailed.failed && monFailed.runs.isEmpty && monEmpty.checked && !monEmpty.failed && !mon.checked && mon.failed,
          "RunsMonitor: a look that couldn't read the table isn't checked (failed); one that could is checked; failing again unchecks it")
    check(AccountRemoval.runsBlock(rmW, runs: nil) == "cl_audit couldn't check which Claude is running, so its folders aren't deleted"
          && AccountRemoval.runsBlock(rmW, runs: []) == nil
          && AccountRemoval.runsBlock(rmW, runs: [ClaudeRun(id: 9030, kind: .terminal, folder: "~/.claude-p8")]) == "Close Claude first: it's using these folders",
          "Remove: deleting the folders is blocked, and says so, when which Claude runs couldn't be checked; free with nothing running")
    check(Uninstall.runsBlock([rmD, rmW], config: [rmW.id], window: [], runs: nil) == "cl_audit couldn't check which Claude is running, so no folder is deleted"
          && Uninstall.runsBlock([rmD, rmW], config: [], window: [], runs: nil) == nil
          && Uninstall.runsBlock([rmD, rmW], config: [rmW.id], window: [], runs: []) == nil,
          "Uninstall: deleting folders is blocked, and says so, when which Claude runs couldn't be checked; nothing chosen to delete isn't")
    var runsDraft = NewAccountDraft(); runsDraft.name = "Runsdraft"
    let failedLines = NewAccountSetup.checks(runsDraft, accounts: [rmD], runs: [], checked: false, failed: true).filter { $0.section == .running }
    let closedLines = NewAccountSetup.checks(runsDraft, accounts: [rmD], runs: [], checked: true).filter { $0.section == .running }
    check(failedLines.map(\.text) == ["cl_audit couldn't check which Claude is running, so the Claude window's folder isn't made yet"] && failedLines.allSatisfy(\.blocks)
          && closedLines.map(\.text) == ["The desktop app is closed"] && !closedLines.contains(where: \.blocks),
          "New profile: the Claude window's folder is held by a red line when which Claude runs couldn't be checked, never \"the desktop app is closed\"")
    // not checked yet blocks New profile too ("Checking…", never taken for closed)
    let waitLines = NewAccountSetup.checks(runsDraft, accounts: [rmD], runs: [], checked: false).filter { $0.section == .running }
    check(waitLines.map(\.text) == ["Checking whether the desktop app is open…"] && waitLines.allSatisfy(\.blocks),
          "New profile: before the first look lands, the desktop-app line is Checking… and blocks Create/Connect")
    // a stale look landing after a newer one is dropped: a late "none runs" never overwrites a newer "couldn't check"
    let mon2 = RunsMonitor()
    let g1 = mon2.begin(), g2 = mon2.begin()
    mon2.apply(nil, generation: g2)
    mon2.apply([], generation: g1)
    let afterStale = (checked: mon2.checked, failed: mon2.failed)
    let g3 = mon2.begin()
    mon2.apply([], generation: g3)
    check(!afterStale.checked && afterStale.failed && mon2.checked && !mon2.failed,
          "RunsMonitor: an older look's ok, landing after a newer look's failure, is dropped; the newest look's answer is taken")
    // the click-time look: Remove, Uninstall and New profile decide on a look made at the click, not the monitor's last one
    let pathRun = Processes.Entry(pid: 9031, uid: getuid(), ruid: getuid(), name: "claude",
                                  launch: Processes.Launch(exe: "/opt/homebrew/bin/claude", args: ["claude"], configDir: home + "/.claude-p8", environmentRead: true))
    let freshFailed = Processes.claudeRuns(folders: [rmW.configDir], table: .some(nil), apps: [])
    let freshRun = Processes.claudeRuns(folders: [rmW.configDir], table: [pathRun], apps: [])
    let freshNone = Processes.claudeRuns(folders: [rmW.configDir], table: [], apps: [])
    var tabDraft = runsDraft; tabDraft.name = "Runstab"
    let tabRun = Processes.Entry(pid: 9032, uid: getuid(), ruid: getuid(), name: "claude", launch: Processes.Launch(exe: appClaude, args: [appClaude], configDir: nil, environmentRead: true))
    check(mon.checked == false && freshNone == [] && AccountRemoval.runsBlock(rmW, runs: freshNone) == nil
          && AccountRemoval.runsBlock(rmW, runs: freshFailed) == "cl_audit couldn't check which Claude is running, so its folders aren't deleted"
          && AccountRemoval.runsBlock(rmW, runs: freshRun) == "Close Claude first: it's using these folders",
          "Remove at the click: the table failing now, or a claude on the folder now, keeps the folders; nothing running lets them go")
    check(Uninstall.runsBlock([rmD, rmW], config: [rmW.id], window: [], runs: freshFailed) == "cl_audit couldn't check which Claude is running, so no folder is deleted"
          && Uninstall.runsBlock([rmD, rmW], config: [rmW.id], window: [], runs: freshRun) == "Close Claude first: it's using folders that would be deleted"
          && Uninstall.runsBlock([rmD, rmW], config: [rmW.id], window: [], runs: freshNone) == nil,
          "Uninstall at the click: the table failing now, or a claude on a chosen folder now, keeps every folder")
    check(NewAccountSetup.runsBlock(tabDraft, accounts: [rmD], runs: freshFailed) == "cl_audit couldn't check which Claude is running, so the Claude window's folder isn't made yet"
          && NewAccountSetup.runsBlock(tabDraft, accounts: [rmD], runs: Processes.claudeRuns(table: [tabRun], apps: [])) == "The desktop app is open (0 windows)"
          && NewAccountSetup.runsBlock(tabDraft, accounts: [rmD], runs: freshNone) == nil,
          "New profile at the click: the table failing now, or a Code tab now, holds the Claude window's folder; nothing open lets it go")
    // the click's gate: one look at a time; a cancel (Cancel, Esc, leaving the page) drops the look, so its answer acts on
    // nothing; a second click while one is under way starts no second look (looks answered by `preview`, never this Mac's)
    let savedPreview = RunsMonitor.preview
    RunsMonitor.preview = []
    func settle(_ gate: ClickGate, _ more: Double = 0.3) {
        let end = Date().addingTimeInterval(3)
        while gate.busy, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        RunLoop.main.run(until: Date().addingTimeInterval(more))          // any late answer lands too
    }
    let gateMon = RunsMonitor()
    let twice = ClickGate()
    var removed = 0
    let firstStarted = twice.look(gateMon) { fresh in if AccountRemoval.runsBlock(rmW, runs: fresh) == nil { removed += 1 } }
    let secondStarted = twice.look(gateMon) { fresh in if AccountRemoval.runsBlock(rmW, runs: fresh) == nil { removed += 1 } }
    let busyMeanwhile = twice.busy
    settle(twice)
    check(firstStarted && !secondStarted && busyMeanwhile && !twice.busy && removed == 1,
          "the click's gate: a second click while the look is under way starts nothing; one answer, one removeAccount (\(removed))")
    let cancelled = ClickGate()
    var made = 0
    cancelled.look(gateMon) { _ in made += 1 }
    cancelled.cancel()                                                     // Cancel or Esc mid-look
    settle(cancelled)
    let left = ClickGate()
    left.look(gateMon) { _ in made += 1 }
    left.cancel()                                                          // onDisappear mid-look: the same call
    let afterLeaving = left.look(gateMon) { _ in made += 10 }              // the page opened again, clicked again
    settle(left)
    check(made == 10 && afterLeaving && !cancelled.busy && !left.busy,
          "the click's gate: a look landing after Cancel/Esc or leaving the page deletes or makes nothing; a later click's look still acts once (\(made))")
    RunsMonitor.preview = savedPreview
    // "/" holds every folder
    check(FolderKey.overlaps("/", "~/.claude-p8") && FolderKey.overlaps("~/.claude-p8", "/") && FolderKey.overlaps("/", "/")
          && !FolderKey.overlaps("~/.claude", "~/.claude-p8"),
          "FolderKey.overlaps: \"/\" overlaps any folder; siblings still don't")
    // the Claude app whose arguments couldn't be read: its window folder is unknown, never the standard one
    let apps = Processes.appRuns([(pid: 9040, args: nil), (pid: 9041, args: ["/A/Claude", "--user-data-dir=" + home + "/Library/Application Support/Claude-w"]),
                                  (pid: 9042, args: ["/A/Claude"])])
    var sep = profile("rm-s", "~/.claude-s", nil); sep.desktop = .separate; sep.desktopDataDir = "~/Library/Application Support/Claude-s"
    check(apps == [ClaudeRun(id: 9040, kind: .desktop, folder: ClaudeRun.unknownFolder),
                   ClaudeRun(id: 9041, kind: .desktop, folder: "~/Library/Application Support/Claude-w"),
                   ClaudeRun(id: 9042, kind: .desktop, folder: FolderKey.standardDataDir)]
          && AccountRemoval.runsUsing(sep, apps).map(\.id) == [9040],
          "claudeRuns: a Claude app whose arguments couldn't be read is on an unknown folder, which every own-window profile's check counts: \(apps)")
    // a hidden entry (its facts unreadable): unknown, counted against every profile's folders
    let hiddenListed = Processes.codeRunList([unreadable, readDefault])
    check(hiddenListed == [ClaudeRun(id: 9004, kind: .terminal, folder: ClaudeRun.unknownFolder, hidden: true), ClaudeRun(id: 9009, kind: .terminal, folder: "~/.claude")]
          && AccountRemoval.runsUsing(rmD, hiddenListed).map(\.id) == [9004, 9009] && AccountRemoval.runsUsing(rmW, hiddenListed).map(\.id) == [9004]
          && AccountRemoval.runsBlock(rmW, runs: hiddenListed) != nil,
          "claudeRuns: a process whose facts couldn't be read is listed once as unknown and keeps every profile's folders: \(hiddenListed)")
    // Remove's and Uninstall's lines: an unreadable process says so (it may not be Claude Code at all), never "Terminal session"
    check(hiddenListed.map(\.words) == ["A process cl_audit can't read (it may be Claude Code)", "Terminal session (type /exit) · ~/.claude"]
          && unknownRun.words == "Terminal session (type /exit) · unknown"
          && apps.map(\.words) == ["Claude window · unknown", "Claude window · ~/Library/Application Support/Claude-w", "Claude window · " + FolderKey.standardDataDir],
          "Remove / Uninstall: a hidden process reads \"A process cl_audit can't read\"; a claude whose folder is unknown, and the app's windows, as before")
    // another user's claude (as with `sudo claude`): its folder counts only when it is one of this user's; unread, unknown
    func otherUser(_ pid: pid_t, _ l: Processes.Launch?, hidden: Bool = false) -> Processes.Entry {
        Processes.Entry(pid: pid, uid: 0, ruid: 0, name: "claude", launch: l, hidden: hidden)
    }
    let otherOnProfile = otherUser(9021, Processes.Launch(exe: "/opt/homebrew/bin/claude", args: ["claude"], configDir: home + "/.claude-p8", environmentRead: true, home: "/var/root"))
    let otherHomeMine = otherUser(9022, Processes.Launch(exe: "/opt/homebrew/bin/claude", args: ["claude"], configDir: nil, environmentRead: true, home: home))
    let otherHomeElse = otherUser(9023, Processes.Launch(exe: "/opt/homebrew/bin/claude", args: ["claude"], configDir: nil, environmentRead: true, home: "/var/root"))
    let otherDirElse = otherUser(9024, Processes.Launch(exe: "/opt/homebrew/bin/claude", args: ["claude"], configDir: "/var/root/.claude-x", environmentRead: true, home: home))
    let otherUnread = otherUser(9025, Processes.Launch(exe: "/opt/homebrew/bin/claude", args: ["claude"], configDir: nil, environmentRead: false))
    let otherNoHome = otherUser(9026, Processes.Launch(exe: "/opt/homebrew/bin/claude", args: ["claude"], configDir: nil, environmentRead: true))
    let otherUnusable = otherUser(9027, Processes.Launch(exe: "/opt/homebrew/bin/claude", args: ["claude"], configDir: nil, environmentRead: true, configDirUnusable: true, home: home))
    let otherApp = otherUser(9028, Processes.Launch(exe: "/Applications/Claude.app/Contents/MacOS/Claude", args: ["/Applications/Claude.app/Contents/MacOS/Claude"], configDir: nil, environmentRead: true, home: home))
    let others = Processes.codeRunList([otherOnProfile, otherHomeMine, otherHomeElse, otherDirElse, otherUnread, otherNoHome, otherUnusable, otherApp, rootClaude],
                                       folders: [rmD.configDir, rmW.configDir])
    check(others == [ClaudeRun(id: 9021, kind: .terminal, folder: "~/.claude-p8"), ClaudeRun(id: 9022, kind: .terminal, folder: "~/.claude"),
                     ClaudeRun(id: 9025, kind: .terminal, folder: ClaudeRun.unknownFolder), ClaudeRun(id: 9026, kind: .terminal, folder: ClaudeRun.unknownFolder),
                     ClaudeRun(id: 9027, kind: .terminal, folder: ClaudeRun.unknownFolder), ClaudeRun(id: 9001, kind: .terminal, folder: ClaudeRun.unknownFolder, hidden: true)],
          "another user's claude: on a profile's folder or its HOME this user's, listed with that folder; HOME or folder elsewhere, or the Claude app, not; environment unread, no HOME, an unusable CLAUDE_CONFIG_DIR or unreadable: unknown: \(others)")
    check(AccountRemoval.runsUsing(rmW, others).map(\.id) == [9021, 9025, 9026, 9027, 9001]
          && AccountRemoval.runsUsing(rmD, others).map(\.id) == [9022, 9025, 9026, 9027, 9001]
          && AccountRemoval.runsUsing(rmW, Processes.codeRunList([otherHomeElse, otherDirElse], folders: [rmW.configDir])).isEmpty
          && !others.contains { $0.folder.contains("/var/root") },
          "Remove / Uninstall: another user's claude on a profile's folder keeps that one; elsewhere none; unread every one; its own folder never shown")
    // this user's: unchanged (listed with its folder, a profile's or not)
    check(Processes.codeRunList([native, readDefault], folders: [rmW.configDir]) == [ClaudeRun(id: 9013, kind: .terminal, folder: "/x/.claude-n"), ClaudeRun(id: 9009, kind: .terminal, folder: "~/.claude")],
          "claudeRuns: this user's claude is listed as before, whatever the profiles' folders")
    // HOME read by the CLAUDE_CONFIG_DIR rules
    check(parsed(["PATH=/usr/bin", "HOME=/h"])?.home == "/h" && parsed(["HOME=/h", "PATH=/usr/bin", "HOME=/h"])?.home == "/h"
          && parsed(["PATH=/usr/bin", "HOME=/a", "HOME=/b"])?.home == nil && parsed(["PATH=/usr/bin", "HOME="])?.home == nil
          && parsed(["PATH=/usr/bin", "HOME=rel/h"])?.home == nil && parsed(["PATH=/usr/bin"])?.home == nil,
          "HOME: one absolute path (set again the same) kept; differing, empty, relative or none: nil")
    // the padding rule on real processes: stand-ins (copies of /bin/sleep, never Claude) started at path lengths 7, 8, 15 and
    // 16 ("./" and a name, in their folder), then one with an empty argv[0]; each read back, then killed by its pid
    let standDir = home + "/standin"
    try? fm.createDirectory(atPath: standDir, withIntermediateDirectories: true)
    func spawn(_ path: String, _ argv: [String], env standinEnv: [String] = ["CLAUDE_CONFIG_DIR=/x/standin", "A=1"]) -> pid_t? {
        var fa: posix_spawn_file_actions_t? = nil
        posix_spawn_file_actions_init(&fa)
        defer { posix_spawn_file_actions_destroy(&fa) }
        posix_spawn_file_actions_addchdir_np(&fa, standDir)
        let cargv: [UnsafeMutablePointer<CChar>?] = argv.map { strdup($0) } + [nil]
        let cenv: [UnsafeMutablePointer<CChar>?] = standinEnv.map { strdup($0) } + [nil]
        defer { cargv.forEach { free($0) }; cenv.forEach { free($0) } }
        var pid: pid_t = 0
        return posix_spawn(&pid, path, &fa, nil, cargv, cenv) == 0 ? pid : nil
    }
    func end(_ pid: pid_t) { kill(pid, SIGKILL); var st: Int32 = 0; waitpid(pid, &st, 0) }
    // a copy of /bin/sleep, signed ad hoc: macOS 27 kills a copied system program at its start (SIGKILL) while it keeps
    // Apple's signature
    func standin(_ name: String) {
        try? fm.removeItem(atPath: standDir + "/" + name)
        try? fm.copyItem(atPath: "/bin/sleep", toPath: standDir + "/" + name)
        Processes.run("/usr/bin/codesign", ["-f", "-s", "-", standDir + "/" + name], timeout: 30, grace: 1)
    }
    var standins: [String] = []
    for n in 5...14 {
        let name = String(repeating: "s", count: n)
        standin(name)
        guard let pid = spawn("./" + name, ["standin", "30"]) else { standins.append("\(n + 2): not started"); continue }
        let got = Processes.launch(of: pid)
        end(pid)
        if got != Processes.Launch(exe: "./" + name, args: ["standin", "30"], configDir: "/x/standin") { standins.append("\(n + 2): \(String(describing: got))") }
    }
    check(standins.isEmpty, "a started stand-in reads back exactly at path lengths 7 to 16: \(standins)")
    if let pid = spawn("./sssss", ["", "30"]) {
        let got = Processes.launch(of: pid), entry = Processes.table()?.first { $0.pid == pid }
        end(pid)
        check(got == nil && entry?.hidden == true, "a stand-in with an empty argv[0]: not read, and hidden (\(String(describing: got)))")
    } else { check(false, "the stand-in with an empty argv[0] started") }
    // a stand-in named `claude` (a copy of /bin/sleep, never Claude) on a throwaway folder: its environment is read, and its
    // folder is that one; started with no environment at all, its folder is unknown, never the default one's
    let standinCode = home + "/standin-code"
    standin("claude")
    if let pid = spawn("./claude", ["claude", "30"], env: ["CLAUDE_CONFIG_DIR=" + standinCode, "PATH=/usr/bin:/bin"]) {
        let got = Processes.launch(of: pid), entry = Processes.table()?.first { $0.pid == pid }
        end(pid)
        check(got == Processes.Launch(exe: "./claude", args: ["claude", "30"], configDir: standinCode, environmentRead: true)
              && entry?.unknown == false && entry.map { Processes.codeRuns(codeDir: standinCode, table: [$0]) } == true
              && entry.map { Processes.codeRuns(codeDir: "~/.claude", table: [$0]) } == false,
              "a started claude stand-in with CLAUDE_CONFIG_DIR: environment read, that folder, it runs there and not on ~/.claude (\(String(describing: got)))")
    } else { check(false, "the claude stand-in started") }
    if let pid = spawn("./claude", ["claude", "30"], env: []) {
        let got = Processes.launch(of: pid), entry = Processes.table()?.first { $0.pid == pid }
        end(pid)
        check(got == Processes.Launch(exe: "./claude", args: ["claude", "30"], configDir: nil, environmentRead: false)
              && entry?.unknown == true && entry.map { Processes.codeRuns(codeDir: "~/.claude", table: [$0]) } == .some(nil)
              && entry.map { Processes.codeRuns(codeDir: standinCode, table: [$0]) } == .some(nil)
              && entry.map { Processes.codeRun($0).folder } == ClaudeRun.unknownFolder,
              "a started claude stand-in with no environment: not read, unknown, can't tell for ~/.claude and its folder (\(String(describing: got)))")
    } else { check(false, "the claude stand-in with no environment started") }
    // this Mac's own table reads (it is only read, never signalled): "can't tell" mustn't be the answer every time (a process
    // caught mid-start may be hidden for a moment: up to 3 reads)
    var real = Processes.table()
    for _ in 0..<2 where real?.contains(where: \.hidden) != false { real = Processes.table() }
    check(real != nil && Processes.commandLines(real) != nil && real?.contains { $0.pid == getpid() && $0.launch != nil } == true,
          "the real table reads, cl_audit's own process with its arguments; hidden: \(real?.filter(\.hidden).map(\.name) ?? [])")
}

// ============ 8a. a file operation that fails: no path, no folder under claude-code-sessions, no id in any note or failure ============
// (a folder under claude-code-sessions is named by the account's id and the organisation's: the system's own words for a failed
// move or a folder that can't be made name it, so every note, problem and failure line says it in fixed words instead)
do {
    func hexRun(_ s: String) -> Bool { s.range(of: "[0-9a-fA-F]{8,}", options: .regularExpression) != nil }
    func plain(_ s: String) -> Bool { !s.isEmpty && !hexRun(s) && !s.contains("claude-code-sessions") && !s.contains("/") && !s.contains(home) }
    let fa = seat(981, "fail-a@example.com"), fb = seat(982, "fail-b@example.com")
    let wd = home + "/wd-fail"
    let src = SwitchLedger.scopeDir(wd, SeatID(fa)), dst = SwitchLedger.scopeDir(wd, SeatID(fb))
    let work = URL(fileURLWithPath: home + "/work-fail")
    try? fm.createDirectory(at: work.appendingPathComponent("parked"), withIntermediateDirectories: true)
    let scopes = SessionTransfer.Scopes(dataDir: wd, codeDir: home + "/.claude-fail", from: SeatID(fa), to: SeatID(fb))
    func receipt(_ id: String) -> SwitchReceipt { SwitchReceipt(id: id, profile: "fl", standby: "k", dataDir: wd, from: SeatID(fa), to: SeatID(fb), started: t0) }
    func lock(_ dir: String, _ on: Bool) { try? fm.setAttributes([.posixPermissions: on ? 0o500 : 0o700], ofItemAtPath: dir) }
    let runner = SwitchRunner(profile: "fl", model: SettingsModel())

    // a session that can't be moved (its folder takes nothing away): the problem the receipt keeps and the page draws
    put("\(src)/local_x1.json", #"{"sessionId":"local_x1"}"#)
    var raw = ""
    lock(src, true)
    do { try fm.moveItem(atPath: "\(src)/local_x1.json", toPath: work.path + "/parked/local_x1.json") } catch { raw = "\(error)" }
    var r1 = receipt("fail1")
    var thrown1 = ""
    do { try SessionTransfer.move(scopes, entries: ["local_x1.json"], tasks: 0, record: &r1, work: work, windowClosed: { true }, save: { _ in }) } catch { thrown1 = "\(error)" }
    lock(src, false)
    check(raw.contains(src) && raw.contains(uuid(981)), "8a: the system's own words for the failed move name the folder, with the account's id (what a note used to say): \(raw.prefix(80))")
    check(thrown1.isEmpty && r1.problems.count == 1 && r1.problems[0].hasPrefix("local_x1.json didn't move: ") && plain(r1.problems[0])
          && fm.fileExists(atPath: "\(src)/local_x1.json") && !fm.fileExists(atPath: "\(dst)/local_x1.json"),
          "8a: a session that doesn't move says so in fixed words, no path, no claude-code-sessions, no id, and nothing is left placed: \(r1.problems)")
    runner.preview(.failed(thrown1), goal: nil, note: r1.problems.joined(separator: " "))
    check(runner.moveText.map(plain) == true, "8a: the page's note for it names no folder: \(runner.moveText ?? "nil")")

    // the new account's folder can't be made (a file is where its parent folder should be): the switch stops, nothing moved
    try? fm.removeItem(atPath: "\(wd)/claude-code-sessions/\(fb.account)")
    put("\(wd)/claude-code-sessions/\(fb.account)", "a file")
    var r2 = receipt("fail2")
    var thrown2 = "", why2 = ""
    do { try SessionTransfer.move(scopes, entries: ["local_x1.json"], tasks: 0, record: &r2, work: work, windowClosed: { true }, save: { _ in }) } catch { thrown2 = "\(error)"; why2 = PlainWords.why(error) }
    check(thrown2.hasPrefix("Couldn't make the new account's folder") && thrown2.hasSuffix("Nothing moved.") && plain(thrown2) && plain(why2),
          "8a: a folder that can't be made says so in fixed words, no path, no id: \(thrown2)")
    runner.preview(.failed(why2), goal: nil)
    if case .failed(let shown) = runner.phase { check(plain(runner.said(shown)), "8a: and the page draws it without a folder: \(runner.said(shown))") }
    try? fm.removeItem(atPath: "\(wd)/claude-code-sessions/\(fb.account)")

    // Undo that can't put an original back (the old account's folder takes nothing): fixed words, the original stays parked
    var r3 = receipt("fail3")
    do { try SessionTransfer.move(scopes, entries: ["local_x1.json"], tasks: 0, record: &r3, work: work, windowClosed: { true }, save: { _ in }) } catch { check(false, "8a: the move for the Undo check: \(error)") }
    var thrown3 = ""
    if let step = r3.steps.first {
        lock(src, true)
        do { _ = try SessionTransfer.undo(step, record: &r3) } catch { thrown3 = "\(error)" }
        lock(src, false)
    }
    check(thrown3.contains("couldn't be put back") && plain(thrown3) && fm.fileExists(atPath: work.path + "/parked/local_x1.json"),
          "8a: Undo that can't put a session back says so in fixed words and keeps it parked: \(thrown3)")
    runner.preview(.failed(PlainWords.why(NSError(domain: NSCocoaErrorDomain, code: 513, userInfo: [NSFilePathErrorKey: src]))), goal: nil)
    check({ if case .failed(let w) = runner.phase { return plain(w) && w == "the system refused it (no permission)" }; return false }(),
          "8a: the system's errors become words by their code, whatever path they carry")
    // the words for what a file claims (a backup's or an archive's paths hold the ids as folder names)
    check(PlainWords.noIds("window/\(uuid(981))/\(uuid(982))/local_x.json") == "window/…/…/local_x.json"
          && PlainWords.noSessionPaths("couldn't write \(src)/local_x.json (disk)") == "couldn't write the account's sessions folder (disk)",
          "8a: ids in a quoted path and a path under claude-code-sessions are left out")
    // a system error of another domain (OSStatus, URL) is said by its code too; cl_audit's own keep their words
    check(PlainWords.why(NSError(domain: NSOSStatusErrorDomain, code: -50, userInfo: [NSFilePathErrorKey: src])) == "the system couldn't do it (error -50)"
          && PlainWords.why(URLError(.notConnectedToInternet, userInfo: [NSURLErrorFailingURLStringErrorKey: "file://" + src])) == "the system couldn't do it (error -1009)"
          && PlainWords.why(SwitchError.windowOpen) == "\(SwitchError.windowOpen)",
          "8a: an error of another domain is said by its code, never its text; the app's own keep their words")
    // a receipt saved by 26.11.86 and before keeps the system's raw words (path and ids): said in fixed words when shown
    let oldRaw = "local_x1.json didn't move: \(NSError(domain: NSCocoaErrorDomain, code: 516, userInfo: [NSFilePathErrorKey: src + "/local_x1.json"]))."
    let oldSaid = "The task file wasn't written: You don't have permission to save the file “t.json” in the folder “\(uuid(982))”."
    let shown = PlainWords.stored([oldRaw, oldSaid, "1 session stayed."])
    check(!plain(oldRaw) && plain(shown)
          && shown == "local_x1.json didn't move: the system couldn't do it. The task file wasn't written: You don't have permission to save the file “t.json” in the folder “…”. 1 session stayed.",
          "8a: an older receipt's raw error and a folder named by its id are said without them; a problem this build wrote stays as it is: \(shown)")
}

// ============ 8b. the move inside the one folder: backup, held sessions, tasks with their state, Undo ============
do {
    let wdE = expand("~/Library/Application Support/Claude-move8")
    let src = SwitchLedger.scopeDir(wdE, SeatID(u1)), dst = SwitchLedger.scopeDir(wdE, SeatID(u2))
    let a = "local_\(uuid(811)).json", h = "local_\(uuid(812)).json", tk = "local_\(uuid(813)).json"
    let aBytes = #"{"sessionId":"local_a","cliSessionId":"\#(uuid(821))","error":"old","bridgeSessionIds":["b1"]}"#
    put("\(src)/\(a)", aBytes)
    put("\(src)/\(h)", #"{"sessionId":"local_h","cliSessionId":"\#(uuid(822))"}"#)
    put("\(src)/\(tk)", #"{"sessionId":"local_t","scheduledTaskId":"t1"}"#)
    put("\(src)/scheduled-tasks.json", #"{"scheduledTasks":[{"id":"t1","notifySessionId":"local_t"}],"recordedSkips":{"t1":{"n":2}},"runRetries":{}}"#)
    put("\(dst)/scheduled-tasks.json", #"{"scheduledTasks":[{"id":"t9"}],"runRetries":{"t9":1}}"#)
    put("\(src)/local_oddname.json", "{}")                  // shaped like an entry, not one: left in place, and said
    var e = profile("mv", "~/.claude-mv", u1, standby: [StandbyAccount(email: u2.email!, seat: u2, id: "k2")])
    e.desktop = .separate; e.desktopDataDir = wdE
    let k2 = e.standby[0]
    try! Store.save([e])                    // Undo checks the receipt's folders against the profile's own (SwitchEngine.undoPlaces)
    guard case .success(let p) = SwitchEngine.plan(e, standby: k2, dataDir: wdE, owned: [uuid(822)]) else { check(false, "plan"); exit(1) }
    check(p.move == [a, tk].sorted() && p.held == [h] && p.tasks == 1 && p.moves, "the plan: the free sessions move, the owned one is held, the task goes")
    check(fm.fileExists(atPath: "\(src)/\(a)") && !fm.fileExists(atPath: dst + "/" + a), "planning moves nothing")
    let place = URL(fileURLWithPath: home + "/bk8")
    check((try? SwitchEngine.run(p, windowClosed: { false }, backups: place)) == nil && !fm.fileExists(atPath: dst + "/" + a), "the window open: refused, nothing moved")
    let r = try! SwitchEngine.run(p, windowClosed: { true }, backups: place)
    check(r.held == [h] && r.backup != nil && SessionsBackup.load(profile: "mv", id: r.backup!, place: place)?.kind == .beforeSwitch(r.id), "a backup first, naming the receipt; the held one noted")
    check(p.odd == [.unknownName] && r.leftInPlace == 1 && fm.fileExists(atPath: "\(src)/local_oddname.json") && !fm.fileExists(atPath: "\(dst)/local_oddname.json")
          && SwitchRunner.leftBehind(p) == "Left with \(SwitchRunner.oldMark): 1 file named like a Code-tab session that isn't one (a file not named by an id)."
          && SwitchRunner.stayWords(p)?.contains("Left with") == false,
          "the odd name: left in place, counted in the receipt, said in the runner's leftNote, apart from its other note (\(String(describing: r.leftInPlace)))")
    let moved = (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: dst + "/" + a)))) as? [String: Any]
    check(moved != nil && moved?["error"] == nil && (moved?["bridgeSessionIds"] as? [Any])?.isEmpty == true && moved?["sessionId"] as? String == "local_a",
          "moved without the old account's error keys and Remote Control ids, same id")
    check(!fm.fileExists(atPath: "\(src)/\(a)") && fm.fileExists(atPath: "\(src)/\(h)") && fm.fileExists(atPath: SwitchLedger.root.path + "/\(r.id)/parked/\(a)"),
          "the original parked, never deleted; the held one stays")
    let dt = (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: "\(dst)/scheduled-tasks.json")))) as? [String: Any]
    let st = (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: "\(src)/scheduled-tasks.json")))) as? [String: Any]
    check(((dt?["scheduledTasks"] as? [[String: Any]])?.compactMap { $0["id"] as? String }) == ["t9", "t1"]
          && (dt?["recordedSkips"] as? [String: Any])?["t1"] != nil && (dt?["runRetries"] as? [String: Any])?["t9"] as? Int == 1,
          "the task and its skips joined the new account's, its own kept")
    check((st?["scheduledTasks"] as? [Any])?.isEmpty == true && (st?["recordedSkips"] as? [String: Any])?["t1"] == nil, "the old account keeps no task and no state for it")
    check(SwitchLedger.unfinished(profile: "mv").map(\.id) == [r.id], "not linked yet: unfinished, for Undo")
    let back = try! SwitchEngine.undo(r.id, windowClosed: { true })
    check(back.undone != nil && (try? Data(contentsOf: URL(fileURLWithPath: "\(src)/\(a)"))) == Data(aBytes.utf8) && !fm.fileExists(atPath: dst + "/" + a),
          "Undo: the original back byte for byte, the copy gone")
    let st2 = (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: "\(src)/scheduled-tasks.json")))) as? [String: Any]
    check((st2?["scheduledTasks"] as? [Any])?.count == 1 && SwitchLedger.unfinished(profile: "mv").isEmpty, "Undo: the tasks back, nothing unfinished")
    // linked: the way back is a switch
    guard case .success(let p2) = SwitchEngine.plan(e, standby: k2, dataDir: wdE, owned: []) else { check(false, "plan 2"); exit(1) }
    let r2 = try! SwitchEngine.run(p2, windowClosed: { true }, backups: place)
    SwitchEngine.markLinked(r2.id)
    check(SwitchLedger.store.load(r2.id)?.linked != nil && (try? SwitchEngine.undo(r2.id, windowClosed: { true })) == nil, "linked: not undone")
    check(SwitchLedger.unfinished(profile: "mv").isEmpty, "linked: not unfinished")
    // a target with the same task and other state: the tasks stay, and so do their sessions
    put("\(wdE)/claude-code-sessions/\(u3.account)/\(u3.organization!)/scheduled-tasks.json", #"{"scheduledTasks":[{"id":"t1"}],"recordedSkips":{"t1":{"n":1}}}"#)
    put("\(SwitchLedger.scopeDir(wdE, SeatID(u2)))/scheduled-tasks.json", #"{"scheduledTasks":[{"id":"t1"}],"recordedSkips":{"t1":{"n":9}}}"#)
    var back2 = e; back2.seat = u2; back2.standby = [StandbyAccount(email: u3.email!, seat: u3, id: "k3")]
    guard case .success(let p3) = SwitchEngine.plan(back2, standby: back2.standby[0], dataDir: wdE, owned: []) else { check(false, "plan 3"); exit(1) }
    check(p3.tasks == 0 && p3.held.contains(tk) && p3.move.contains(a), "a task the new account has with other state: the tasks stay, the session of it is held, the rest move")
    check(SwitchEngine.taskProblem(source: SwitchLedger.scopeDir(wdE, SeatID(u2)), target: SwitchLedger.scopeDir(wdE, SeatID(u3)))?.contains("other state") == true,
          "said as a state collision")
    put("\(wdE)/claude-code-sessions/\(uuid(70))/\(uuid(71))/scheduled-tasks.json", "{ not json")
    check(SwitchEngine.taskProblem(source: "\(wdE)/claude-code-sessions/\(uuid(70))/\(uuid(71))", target: dst) == "the old account's scheduled tasks file can't be read", "an unreadable registry stops the tasks (named by whose it is, no file name)")
    // a target with the same task id and another entry (same state): never dropped: both files stay as they are, and so do
    // the task's sessions; the rest of the switch goes on
    let tA = seat(951, "task-a@example.com"), tB = seat(952, "task-b@example.com"), tC = seat(953, "task-c@example.com"), tD = seat(954, "task-d@example.com")
    func taskSwitch(_ id: String, from a: Seat, to b: Seat, srcTask: String, dstTask: String) -> (e: AccountEntry, wd: String, src: String, dst: String) {
        let wd = home + "/wd-\(id)"
        let src = SwitchLedger.scopeDir(wd, SeatID(a)), dst = SwitchLedger.scopeDir(wd, SeatID(b))
        put("\(src)/local_\(uuid(961)).json", #"{"sessionId":"local_free"}"#)
        put("\(src)/local_\(uuid(962)).json", #"{"sessionId":"local_t","scheduledTaskId":"t1"}"#)
        put("\(src)/scheduled-tasks.json", #"{"scheduledTasks":[\#(srcTask)],"recordedSkips":{"t1":{"n":1}}}"#)
        put("\(dst)/scheduled-tasks.json", #"{"scheduledTasks":[\#(dstTask)],"recordedSkips":{"t1":{"n":1}}}"#)
        var e = profile(id, "~/.claude-\(id)", a, standby: [StandbyAccount(email: b.email!, seat: b, id: "kb")])
        e.desktop = .separate; e.desktopDataDir = wd
        return (e, wd, src, dst)
    }
    func bytes(_ path: String) -> Data? { fm.contents(atPath: path) }
    let clash = taskSwitch("tc1", from: tA, to: tB, srcTask: #"{"id":"t1","cron":"0 9 * * *"}"#, dstTask: #"{"id":"t1","cron":"0 10 * * *"}"#)
    check(SwitchEngine.taskProblem(source: clash.src, target: clash.dst) == "the new account has a task with the same id and other settings",
          "the same id with another entry: said as other settings")
    guard case .success(let pc) = SwitchEngine.plan(clash.e, standby: clash.e.standby[0], dataDir: clash.wd, owned: []) else { check(false, "plan clash"); exit(1) }
    check(pc.tasks == 0 && pc.held == ["local_\(uuid(962)).json"] && pc.taskHeld == pc.held && pc.move == ["local_\(uuid(961)).json"] && pc.taskStay?.contains("other settings") == true,
          "the plan: no task moves, the task's session is held, the free one moves, the reason is kept")
    check(SwitchRunner.stayWords(pc)?.contains("scheduled tasks stay") == true && SwitchRunner.stayWords(pc)?.contains("Claude Code is running") == false,
          "the user is told why the tasks stay (not that Claude Code runs the session)")
    let srcBefore = bytes(clash.src + "/scheduled-tasks.json"), dstBefore = bytes(clash.dst + "/scheduled-tasks.json")
    let rc = try! SwitchEngine.run(pc, windowClosed: { true }, backups: URL(fileURLWithPath: home + "/bk-tc1"))
    check(bytes(clash.src + "/scheduled-tasks.json") == srcBefore && bytes(clash.dst + "/scheduled-tasks.json") == dstBefore && srcBefore != nil && dstBefore != nil,
          "the blocked switch leaves both scheduled-tasks.json byte for byte")
    check(rc.tasksMoved == nil && !rc.steps.contains { $0.kind == .tasks }, "…and wrote no task step")
    check(fm.fileExists(atPath: "\(clash.src)/local_\(uuid(962)).json") && !fm.fileExists(atPath: "\(clash.dst)/local_\(uuid(962)).json")
          && fm.fileExists(atPath: "\(clash.dst)/local_\(uuid(961)).json"), "the task's session stays where it is, the free one moved")
    SwitchEngine.markLinked(rc.id)
    // the same entry and state: the task moves, the target keeps its one copy
    let same = taskSwitch("tc2", from: tC, to: tD, srcTask: #"{"id":"t1","cron":"0 9 * * *"}"#, dstTask: #"{"id":"t1","cron":"0 9 * * *"}"#)
    check(SwitchEngine.taskProblem(source: same.src, target: same.dst) == nil, "the same id, the same entry and state: no blocker")
    guard case .success(let ps) = SwitchEngine.plan(same.e, standby: same.e.standby[0], dataDir: same.wd, owned: []) else { check(false, "plan same"); exit(1) }
    check(ps.tasks == 1 && ps.taskStay == nil && ps.held.isEmpty && ps.move.count == 2, "the plan: the task and both sessions go")
    let rs = try! SwitchEngine.run(ps, windowClosed: { true }, backups: URL(fileURLWithPath: home + "/bk-tc2"))
    let sd = (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: same.dst + "/scheduled-tasks.json")))) as? [String: Any]
    let ss = (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: same.src + "/scheduled-tasks.json")))) as? [String: Any]
    check((sd?["scheduledTasks"] as? [[String: Any]])?.compactMap { $0["id"] as? String } == ["t1"] && (ss?["scheduledTasks"] as? [Any])?.isEmpty == true,
          "the identical task: the source emptied, the target has one copy")
    SwitchEngine.markLinked(rs.id)
    // blocked runs: both files byte for byte, every task's session held, nothing of the tasks written
    func blocked(_ c: (e: AccountEntry, wd: String, src: String, dst: String), _ tag: String, held: [String], problem: String) {
        check(SwitchEngine.taskProblem(source: c.src, target: c.dst) == problem, "\(tag): said as \"\(problem)\"")
        guard case .success(let pb) = SwitchEngine.plan(c.e, standby: c.e.standby[0], dataDir: c.wd, owned: []) else { check(false, "plan \(tag)"); exit(1) }
        check(pb.tasks == 0 && pb.held.sorted() == held.sorted() && pb.move == ["local_\(uuid(961)).json"], "\(tag): no task moves, all their sessions are held, the free one moves")
        let before = (bytes(c.src + "/scheduled-tasks.json"), bytes(c.dst + "/scheduled-tasks.json"))
        let rb = try! SwitchEngine.run(pb, windowClosed: { true }, backups: URL(fileURLWithPath: home + "/bk-\(tag)"))
        check(before.0 != nil && before.1 != nil && bytes(c.src + "/scheduled-tasks.json") == before.0 && bytes(c.dst + "/scheduled-tasks.json") == before.1
              && rb.tasksMoved == nil && !rb.steps.contains { $0.kind == .tasks }, "\(tag): both scheduled-tasks.json byte for byte, no task step")
        SwitchEngine.markLinked(rb.id)
    }
    // the target's list has an element that isn't a task: no clash can be seen, so the tasks stay (its own are never overwritten)
    let odd = taskSwitch("tc3", from: tA, to: tB, srcTask: #"{"id":"t1","cron":"0 9 * * *"}"#, dstTask: #"{"id":"t1","cron":"0 10 * * *"},null"#)
    blocked(odd, "tc3", held: ["local_\(uuid(962)).json"], problem: "the new account's scheduled tasks file isn't a list of tasks")
    // several tasks, one of them clashes: none moves, all their sessions are held
    let many = taskSwitch("tc4", from: tA, to: tB, srcTask: #"{"id":"t1","cron":"a"},{"id":"t2","cron":"b"},{"id":"t3","cron":"c"}"#, dstTask: #"{"id":"t2","cron":"b"},{"id":"t3","cron":"other"}"#)
    put("\(many.src)/local_\(uuid(963)).json", #"{"sessionId":"local_t2","scheduledTaskId":"t2"}"#)
    blocked(many, "tc4", held: ["local_\(uuid(962)).json", "local_\(uuid(963)).json"], problem: "the new account has a task with the same id and other settings")
    // another entry and other state: blocked too
    let both = taskSwitch("tc5", from: tA, to: tB, srcTask: #"{"id":"t1","cron":"0 9 * * *"}"#, dstTask: #"{"id":"t1","cron":"0 10 * * *"}"#)
    put("\(both.dst)/scheduled-tasks.json", #"{"scheduledTasks":[{"id":"t1","cron":"0 10 * * *"}],"recordedSkips":{"t1":{"n":9}}}"#)
    blocked(both, "tc5", held: ["local_\(uuid(962)).json"], problem: "the new account has a task with the same id and other settings")
    // what the user reads: the old account by name, and the way out
    let words = SwitchRunner.stayWords(pc) ?? ""
    // (the words are a template: the old account is a marker, filled when the page draws it, so it follows Show emails)
    check(words.contains("stay with \(SwitchRunner.oldMark)") && pc.from.email.map { words.replacingOccurrences(of: SwitchRunner.oldMark, with: $0) }?.contains("stay with task-a") == true
          && words.contains("Remove one of the two, then switch again."), "the words name the old account and say what to do: \(words)")
    // a source with no task says nothing about tasks, whatever the target's file is
    let none = taskSwitch("tc6", from: tA, to: tB, srcTask: "", dstTask: "")
    put("\(none.src)/scheduled-tasks.json", #"{"scheduledTasks":[]}"#)
    put("\(none.dst)/scheduled-tasks.json", "{ not json")
    guard case .success(let pn) = SwitchEngine.plan(none.e, standby: none.e.standby[0], dataDir: none.wd, owned: []) else { check(false, "plan none"); exit(1) }
    check(pn.taskStay == nil && SwitchRunner.stayWords(pn) == nil && pn.tasks == 0, "no task on the old account: no word about tasks")
    // JSON true and 1 are other settings (compared exactly, not as NSDictionary's isEqual, where true == 1)
    let truthy = taskSwitch("tc8", from: tA, to: tB, srcTask: #"{"id":"t1","cron":"x","flag":true}"#, dstTask: #"{"id":"t1","cron":"x","flag":1}"#)
    check(SwitchEngine.taskProblem(source: truthy.src, target: truthy.dst) == "the new account has a task with the same id and other settings",
          "true and 1 are not the same task setting")
    // a paused twin that differs only in its run-time fields (switched off, another notified session, a last run) is the same
    // task: it moves, and the source's copy, the one in use, takes the target's place
    let runTime = taskSwitch("tc9", from: tA, to: tB,
                             srcTask: #"{"id":"t1","cron":"0 9 * * *","enabled":true,"notifySessionId":"local_a"}"#,
                             dstTask: #"{"id":"t0","cron":"1 1 * * *"},{"id":"t1","cron":"0 9 * * *","enabled":false,"notifySessionId":"local_b","lastRunAt":"2026-01-01T00:00:00Z"}"#)
    check(SwitchEngine.taskProblem(source: runTime.src, target: runTime.dst) == nil, "a paused twin differing only in run-time fields: no blocker")
    guard case .success(let pr) = SwitchEngine.plan(runTime.e, standby: runTime.e.standby[0], dataDir: runTime.wd, owned: []) else { check(false, "plan tc9"); exit(1) }
    check(pr.tasks == 1 && pr.taskStay == nil && pr.held.isEmpty, "…the plan moves the task and its session")
    let rr = try! SwitchEngine.run(pr, windowClosed: { true }, backups: URL(fileURLWithPath: home + "/bk-tc9"))
    let rd = ((try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: runTime.dst + "/scheduled-tasks.json")))) as? [String: Any])?["scheduledTasks"] as? [[String: Any]] ?? []
    check(rd.compactMap { $0["id"] as? String } == ["t0", "t1"] && rd[1]["enabled"] as? Bool == true && rd[1]["notifySessionId"] as? String == "local_a",
          "…one t1 in its place, the source's copy (switched on, its own notified session)")
    SwitchEngine.markLinked(rr.id)
    // the same twin switched on: both would run, so it is refused as a twin (removing one of the two settles it)
    let onTwin = taskSwitch("tc10", from: tA, to: tB, srcTask: #"{"id":"t1","cron":"0 9 * * *","enabled":true}"#,
                            dstTask: #"{"id":"t1","cron":"0 9 * * *","enabled":true,"lastRunAt":"2026-01-01T00:00:00Z"}"#)
    check(SwitchEngine.taskProblem(source: onTwin.src, target: onTwin.dst) == "the new account has the same task, switched on", "a twin switched on is refused")
    guard case .success(let po) = SwitchEngine.plan(onTwin.e, standby: onTwin.e.standby[0], dataDir: onTwin.wd, owned: []) else { check(false, "plan tc10"); exit(1) }
    check(po.tasks == 0 && po.taskStayTwin && (SwitchRunner.stayWords(po) ?? "").contains("Remove one of the two, then switch again."),
          "…the way out is picked by the reason, not by its words")
    // paused is JSON false exactly: a twin with enabled 0 or null (or none) isn't paused, so it is refused as switched on
    func twinWords(_ dstEnabled: String) -> String? {
        let parse = { (s: String) in (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any] }
        return TaskRegistry.twinCheck(source: parse(#"{"scheduledTasks":[{"id":"t1","cron":"x","enabled":true}]}"#), sourceThere: true,
                                      target: parse(#"{"scheduledTasks":[{"id":"t1","cron":"x"\#(dstEnabled)}]}"#), targetThere: true)?.words
    }
    let onWords = "the new account has the same task, switched on"
    check(twinWords(#","enabled":false"#) == nil && twinWords(#","enabled":0"#) == onWords && twinWords(#","enabled":1"#) == onWords
          && twinWords(#","enabled":null"#) == onWords && twinWords("") == onWords,
          "a twin is paused only with enabled false: 0, 1, null or none is refused (\(String(describing: twinWords(#","enabled":0"#))))")
    // a task state key that isn't an object, on either side: refused (joined would drop it, or put an object in its place)
    func stateWords(_ src: String, _ dst: String) -> String? {
        let parse = { (s: String) in (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any] }
        return TaskRegistry.twinCheck(source: parse(#"{"scheduledTasks":[{"id":"t1","cron":"x"}]\#(src)}"#), sourceThere: true,
                                      target: parse(#"{"scheduledTasks":[]\#(dst)}"#), targetThere: true)?.words
    }
    check(stateWords("", #","recordedSkips":[]"#) == "the new account's scheduled tasks file has task state that can't be read"
          && stateWords(#","runRetries":7"#, "") == "the old account's scheduled tasks file has task state that can't be read"
          && stateWords(#","recordedSkips":{"t1":{"n":1}}"#, #","runRetries":{}"#) == nil,
          "a task state key that isn't an object is refused on either side; objects move (\(String(describing: stateWords("", #","recordedSkips":[]"#))))")
    check(stateWords(#","recordedSkips":null"#, #","runRetries":null"#) == nil,
          "a task state key that is null holds no state: it counts as absent on either side, not refused")
    // the old account's own file can't be read: said (its tasks count as none), with the general way out
    let broken = taskSwitch("tc11", from: tA, to: tB, srcTask: "", dstTask: #"{"id":"t1","cron":"x"}"#)
    put("\(broken.src)/scheduled-tasks.json", "{ not json")
    guard case .success(let pk) = SwitchEngine.plan(broken.e, standby: broken.e.standby[0], dataDir: broken.wd, owned: []) else { check(false, "plan tc11"); exit(1) }
    let brokenWords = SwitchRunner.stayWords(pk) ?? ""
    check(pk.tasks == 0 && pk.taskStay == "the old account's scheduled tasks file can't be read" && !pk.taskStayTwin
          && brokenWords.contains("Fix that, then switch again."), "a broken source task file is said, with Fix that: \(brokenWords)")
    // the target has one of their ids twice: refused (joined would put the source's task in both places, and the target's
    // second copy would leave the file)
    let dupe = taskSwitch("tc13", from: tA, to: tB, srcTask: #"{"id":"t1","cron":"0 9 * * *"}"#,
                          dstTask: #"{"id":"t1","cron":"0 9 * * *","enabled":false},{"id":"t1","cron":"other"}"#)
    check(SwitchEngine.taskProblem(source: dupe.src, target: dupe.dst) == "two of the new account's scheduled tasks share an id",
          "an id twice in the new account's file: refused")
    // a twin the target gets after the plan: the move checks the bytes it joins before any session moves; both task files
    // stay as they were, the task's session stays with its task, the free one moves, and the switch finishes saying why
    let late = taskSwitch("tc12", from: tA, to: tB, srcTask: #"{"id":"t1","cron":"0 9 * * *"}"#, dstTask: "")
    guard case .success(let pl) = SwitchEngine.plan(late.e, standby: late.e.standby[0], dataDir: late.wd, owned: []) else { check(false, "plan tc12"); exit(1) }
    check(pl.tasks == 1 && pl.move.contains("local_\(uuid(962)).json") && pl.held.isEmpty, "tc12: the plan moves the task and its session")
    put("\(late.dst)/scheduled-tasks.json", #"{"scheduledTasks":[{"id":"t1","cron":"0 10 * * *"}],"recordedSkips":{"t1":{"n":1}}}"#)
    let lateBefore = (bytes(late.src + "/scheduled-tasks.json"), bytes(late.dst + "/scheduled-tasks.json"))
    var lateWhy = ""
    var lateR: SwitchReceipt?
    do { lateR = try SwitchEngine.run(pl, windowClosed: { true }, backups: URL(fileURLWithPath: home + "/bk-tc12")) } catch { lateWhy = "\(error)" }
    check(lateWhy.isEmpty && lateR?.finished != nil, "a twin made after the plan: the switch finishes, not stopped part way (\(lateWhy))")
    check(bytes(late.src + "/scheduled-tasks.json") == lateBefore.0 && bytes(late.dst + "/scheduled-tasks.json") == lateBefore.1
          && lateR?.tasksMoved == nil && lateR?.steps.contains { $0.kind == .tasks } == false,
          "…both scheduled-tasks.json byte for byte, no task step written")
    check(fm.fileExists(atPath: "\(late.src)/local_\(uuid(962)).json") && !fm.fileExists(atPath: "\(late.dst)/local_\(uuid(962)).json")
          && fm.fileExists(atPath: "\(late.dst)/local_\(uuid(961)).json") && !fm.fileExists(atPath: "\(late.src)/local_\(uuid(961)).json"),
          "…the task's session stays with its task, the free one moves")
    check(lateR?.problems.contains { $0.contains("scheduled tasks stay where they were, and so do their sessions") && $0.contains("other settings")
                                     && $0.contains("Remove one of the two") } == true,
          "…and the receipt says why, with the way out: \(lateR?.problems ?? [])")
    if let lateR { SwitchEngine.markLinked(lateR.id) }
    // the old account's task file emptied after the plan: the plan's tasks can't be read now, so every task's session stays
    let gone = taskSwitch("tc14", from: tA, to: tB, srcTask: #"{"id":"t1","cron":"0 9 * * *"}"#, dstTask: "")
    guard case .success(let pg) = SwitchEngine.plan(gone.e, standby: gone.e.standby[0], dataDir: gone.wd, owned: []) else { check(false, "plan tc14"); exit(1) }
    put("\(gone.src)/scheduled-tasks.json", #"{"scheduledTasks":[]}"#)
    let goneR = try? SwitchEngine.run(pg, windowClosed: { true }, backups: URL(fileURLWithPath: home + "/bk-tc14"))
    check(goneR?.finished != nil && goneR?.steps.contains { $0.kind == .tasks } == false
          && fm.fileExists(atPath: "\(gone.src)/local_\(uuid(962)).json") && !fm.fileExists(atPath: "\(gone.dst)/local_\(uuid(962)).json")
          && fm.fileExists(atPath: "\(gone.dst)/local_\(uuid(961)).json")
          && goneR?.problems.contains { $0.contains("changed since the switch was planned") } == true,
          "the old account's task file emptied after the plan: the task's session stays, the free one moves, said: \(goneR?.problems ?? [])")
    if let goneR { SwitchEngine.markLinked(goneR.id) }
    // the data-safety edges, through the test build's seams (SessionTransfer.beforeTaskBackup / afterTaskWrite)
    func taskLeftovers(_ r: SwitchReceipt?) -> [String] {
        guard let r else { return ["no receipt"] }
        return ((try? fm.contentsOfDirectory(atPath: SwitchLedger.root.appendingPathComponent(r.id).path)) ?? []).filter { $0.hasPrefix("scheduled-tasks.") }
    }
    // the new account's task backup fails (a temp is in its way): the tasks stay, nothing of them written, no backup or temp left
    let noBackup = taskSwitch("tc15", from: tA, to: tB, srcTask: #"{"id":"t1","cron":"0 9 * * *"}"#, dstTask: "")
    guard case .success(let pb) = SwitchEngine.plan(noBackup.e, standby: noBackup.e.standby[0], dataDir: noBackup.wd, owned: []) else { check(false, "plan tc15"); exit(1) }
    let nbBefore = (bytes(noBackup.src + "/scheduled-tasks.json"), bytes(noBackup.dst + "/scheduled-tasks.json"))
    SessionTransfer.beforeTaskBackup = { path in
        if path.hasSuffix("scheduled-tasks.target.json") { try? fm.createDirectory(atPath: path + ".tmp", withIntermediateDirectories: false) }
    }
    let nbR = try? SwitchEngine.run(pb, windowClosed: { true }, backups: URL(fileURLWithPath: home + "/bk-tc15"))
    SessionTransfer.beforeTaskBackup = nil
    check(nbR?.finished != nil && nbR?.steps.contains { $0.kind == .tasks } == false && nbR?.tasksMoved == nil
          && bytes(noBackup.src + "/scheduled-tasks.json") == nbBefore.0 && bytes(noBackup.dst + "/scheduled-tasks.json") == nbBefore.1
          && nbBefore.0 != nil && nbBefore.1 != nil,
          "a task backup that fails: the tasks stay, both files byte for byte, no task step written")
    check(taskLeftovers(nbR).isEmpty, "…no task backup or temp left in the switch's folder: \(taskLeftovers(nbR))")
    check(fm.fileExists(atPath: "\(noBackup.src)/local_\(uuid(962)).json") && !fm.fileExists(atPath: "\(noBackup.dst)/local_\(uuid(962)).json")
          && fm.fileExists(atPath: "\(noBackup.dst)/local_\(uuid(961)).json")
          && nbR?.problems.contains { $0.contains("couldn't back up scheduled-tasks.json") && $0.contains("Fix that") } == true,
          "…the task's session stays with it, the free one moves, said: \(nbR?.problems ?? [])")
    if let nbR { SwitchEngine.markLinked(nbR.id) }
    // the source emptied, then the new account's file can't be written and the source can't be put back (both folders made
    // read-only after the first write): the switch stops for Undo, nothing of the sessions moved; Undo puts the old
    // account's file back from the backup byte for byte
    let stuck = taskSwitch("tc16", from: tA, to: tB, srcTask: #"{"id":"t1","cron":"0 9 * * *"}"#, dstTask: "")
    guard case .success(let ps) = SwitchEngine.plan(stuck.e, standby: stuck.e.standby[0], dataDir: stuck.wd, owned: []) else { check(false, "plan tc16"); exit(1) }
    let stBefore = (bytes(stuck.src + "/scheduled-tasks.json"), bytes(stuck.dst + "/scheduled-tasks.json"))
    SessionTransfer.afterTaskWrite = { k in
        if k == 0 { for d in [stuck.src, stuck.dst] { try? fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: d) } }
    }
    var stuckWhy = ""
    do { _ = try SwitchEngine.run(ps, windowClosed: { true }, backups: URL(fileURLWithPath: home + "/bk-tc16")) } catch { stuckWhy = "\(error)" }
    SessionTransfer.afterTaskWrite = nil
    for d in [stuck.src, stuck.dst] { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: d) }
    let stuckR = SwitchLedger.unfinished(profile: "tc16").first
    check(!stuckWhy.isEmpty && stuckWhy.contains("Undo puts them back") && stuckR != nil && stuckR?.finished == nil
          && bytes(stuck.src + "/scheduled-tasks.json") != stBefore.0 && bytes(stuck.dst + "/scheduled-tasks.json") == stBefore.1,
          "the source emptied and not put back: the switch stops for Undo, the new account's file as it was (\(stuckWhy))")
    check(fm.fileExists(atPath: "\(stuck.src)/local_\(uuid(961)).json") && fm.fileExists(atPath: "\(stuck.src)/local_\(uuid(962)).json")
          && stuckR?.moved == 0, "…no session moved (the tasks go first)")
    // Undo checks the receipt's folders against the profile's own (SwitchEngine.undoPlaces): the profile listed meanwhile
    let keepList = Store.load()
    try! Store.save([stuck.e])
    _ = try? SwitchEngine.undo(stuckR?.id ?? "", windowClosed: { true })
    try! Store.save(keepList)
    check(bytes(stuck.src + "/scheduled-tasks.json") == stBefore.0 && stBefore.0 != nil && bytes(stuck.dst + "/scheduled-tasks.json") == stBefore.1
          && SwitchLedger.unfinished(profile: "tc16").isEmpty,
          "…Undo puts the old account's task file back from the backup byte for byte, nothing left unfinished")
    // an entry that can't be read whole (too large here): held like an owned one, but said apart, never "Claude Code is running"
    let big = taskSwitch("tc7", from: tA, to: tB, srcTask: "", dstTask: "")
    put("\(big.src)/scheduled-tasks.json", #"{"scheduledTasks":[]}"#)
    let bigName = "local_\(uuid(964)).json"
    put("\(big.src)/\(bigName)", #"{"sessionId":"local_big","pad":""# + String(repeating: "x", count: SafeRead.entryMax) + #""}"#)
    guard case .success(let pu) = SwitchEngine.plan(big.e, standby: big.e.standby[0], dataDir: big.wd, owned: []) else { check(false, "plan unreadable"); exit(1) }
    let unreadWords = SwitchRunner.stayWords(pu) ?? ""
    check(pu.held == [bigName] && pu.unreadable == [bigName] && pu.move.contains("local_\(uuid(961)).json")
          && unreadWords == SwitchRunner.unreadableWords(1) && !unreadWords.contains("running") && unreadWords.contains("couldn't be read"),
          "an entry too large to read: held, said as unreadable, not as run by Claude Code: \(unreadWords)")
    try? fm.removeItem(atPath: "\(big.src)/\(bigName)")
    // nothing to move: only the sign-in (no receipt, no backup)
    let empty = expand("~/Library/Application Support/Claude-empty8")
    guard case .success(let p4) = SwitchEngine.plan(e, standby: k2, dataDir: empty, owned: []) else { check(false, "plan 4"); exit(1) }
    check(!p4.moves, "no session on the account in use: nothing to move")
    check(SessionsBackup.list(profile: "mv", place: place).count == 2, "a backup per switch that moved something")
}

// ============ 9. the standby accounts' old files, and old switches read only ============
do {
    let d = UserDefaults.standard                 // this program's own domain (run.sh removes its file afterwards)
    d.set("x", forKey: "sbfull.main~k2"); d.set("y", forKey: "keep.me")
    put(SwitchLedger.root.path + "/back/main~k2.json", "{}")
    LegacyCleanup.forgetBackOffers(defaults: d)
    check(d.string(forKey: "sbfull.main~k2") == nil && d.string(forKey: "keep.me") == "y" && !fm.fileExists(atPath: SwitchLedger.root.path + "/back"),
          "\"the other account is back\" goes: its offers and marks, nothing else")
    d.removeObject(forKey: "keep.me")
    // an old switch that stopped half way: read, never a reason to refuse a restore
    var r = SwitchReceipt(id: SwitchLedger.receiptID(t0, "main"), profile: "main", standby: "k2", dataDir: home + "/wd", from: SeatID(u1), to: SeatID(u2), started: t0)
    r.steps = (0..<3).map { _ in SwitchReceipt.Step(kind: .entry, path: "/x", sha: nil, parked: "/p", original: "/o", done: true) }
    r.backup = "b1"
    let dir = SwitchLedger.root.appendingPathComponent(r.id)
    try! fm.createDirectory(at: dir, withIntermediateDirectories: true)
    let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
    try! enc.encode(r).write(to: dir.appendingPathComponent("receipt.json"))
    let receiptBytes = try! Data(contentsOf: dir.appendingPathComponent("receipt.json"))
    check(SwitchLedger.unfinished(profile: "main").map(\.id) == [r.id], "an old switch that stopped half way is still read")
    check(Flows.blocker(profile: "main", for: .restoring) == nil, "…and no longer stops a restore")
    let e = profile("main", "~/.claude", u1, standby: [StandbyAccount(email: u2.email!, seat: u2, id: "k2")])
    let words = SessionsCard.oldSwitchWords(r, for: e)
    check(words.contains("moved 3 of the Claude window's sessions to ultra-2") && words.contains("Undo it") && words.contains("backup"),
          "the Sessions card says where its sessions are, Undo it, and the backup: \(words)")
    check(!SessionsCard.oldSwitchDismissed(r.id), "said until Not now")
    SessionsCard.dismissOldSwitch(r.id)
    check(SessionsCard.oldSwitchDismissed(r.id), "Not now: not said again")
    check((try? Data(contentsOf: dir.appendingPathComponent("receipt.json"))) == receiptBytes, "reading it never writes the receipt")
    try? fm.removeItem(at: dir)
    UserDefaults.standard.removeObject(forKey: "oldSwitchSeen")
}

// ============ 10. review round 1: crafted dates, leftovers, one standby list, the leaving week, the sweep, two writers ============
do {
    // crafted dates in the profiles file: read as nothing, never a trap
    let crafted = """
    {"accounts":[{"id":"cr","name":"Cr","label":"CR","configDir":"~/.claude-cr","standby":[
      {"id":"a","email":"a@example.com","lastInUse":-1e300,"addedAt":1e300,"lastWeekResets":-1e300,"lastWeek":1e308},
      {"id":"b","email":"b@example.com","lastInUse":4e9,"lastWeek":-5},
      {"id":"c","email":"c@example.com","lastInUse":-978307200,"lastWeek":42}]}]}
    """
    let list = (try? JSONDecoder().decode(ConfigFile.self, from: Data(crafted.utf8)))?.accounts ?? []
    let sb = list.first?.standby ?? []
    check(sb.count == 3 && sb.allSatisfy { $0.lastInUse == nil && $0.lastWeekResets == nil } && sb[0].addedAt == nil,
          "crafted dates (±1e300, far ahead, before 2000) are read as none")
    check(sb[0].lastWeek == nil && sb[1].lastWeek == nil && sb[2].lastWeek == 42, "a week that isn't 0…1000 is read as none")
    let words = [Date(timeIntervalSinceReferenceDate: -1e300), Date(timeIntervalSinceReferenceDate: 1e300), .distantPast, .distantFuture]
        .map { AccountBook.ago($0, now: t0) }
    check(words.count == 4 && words[1] == "just now" && words[3] == "just now" && words[0].hasSuffix("weeks ago"), "ago never traps: \(words)")
    var e = profile("cr", "~/.claude-cr", u1, standby: sb)
    e.id = "cr"
    check(SwitchMenu.lines(e, now: t0).count == 3 && CardTray.trays(for: e, now: t0).count == 3, "the menus and the card draw them")

    // the default-profile move's Keep it never lists the old profile's own folder
    var old = profile("old", "~/.claude-old", u2); old.leftoverFolders = ["~/.claude-old-u3", "~/.claude-old"]
    let def = profile("main", "~/.claude", u1)
    check(DefaultProfileRunner.leftovers(of: old, into: def) == ["~/.claude-old-u3"], "Keep it: only the old profile's own leftovers, never its own folder")

    // what a folder holds; one with sessions is never offered for the Trash
    put(expand("~/.claude-withwork/projects/-p/\(uuid(77)).jsonl"), "{}")
    put(expand("~/.claude-withwork/projects/-q/\(uuid(78)).jsonl"), "{}")
    put(expand("~/.claude-withwork/CLAUDE.md"), "# x")
    put(expand("~/.claude-withwork/skills/a/SKILL.md"), "x")
    let all = [def]
    var w = def; w.leftoverFolders = ["~/.claude-withwork"]
    let f = Leftovers.offered(w, among: all).first
    check(f?.inside == Leftovers.Inside(sessions: 2, settings: false, claudeMD: true, other: 1, projects: 2) && f?.trashable == false,
          "a folder's sessions, CLAUDE.md and other items are counted; one with sessions isn't trashable")
    check(Leftovers.line(f!).contains("holds 2 sessions") && Leftovers.line(f!).contains("Finder"), "…and its line says why and offers Finder")
    let before = trashed.count
    check(Leftovers.trash(f!, among: all) != nil && trashed.count == before, "…and Move to Trash refuses it")
    sign("~/.claude-ultra-1", u1)
    let plain = Leftovers.Folder(path: "~/.claude-ultra-1", keychainItem: "k", inside: Leftovers.Inside.of("~/.claude-ultra-1"))
    check(Leftovers.question(plain).detail.hasPrefix("In it: the account record (.claude.json)") && Leftovers.question(plain).detail.contains("isn't in the folder"),
          "the Trash question says what is in the folder, and that the sign-in itself is in the Keychain: \(Leftovers.question(plain).detail.prefix(60))")

    // offerable: only ~/.claude-<name> directly in the home folder, never a profile's window folder
    try? fm.createDirectory(atPath: expand("~/Documents/x"), withIntermediateDirectories: true)
    try? fm.createDirectory(atPath: expand("~/.claude-deep/.claude-inner"), withIntermediateDirectories: true)
    try? fm.createDirectory(atPath: expand("~/.claude-window"), withIntermediateDirectories: true)
    var withWindow = profile("win", "~/.claude-win", u4); withWindow.desktop = .separate; withWindow.desktopDataDir = "~/.claude-window"
    check(!Leftovers.offerable("~/Documents", among: all) && !Leftovers.offerable("~/Documents/x", among: all), "a folder not named ~/.claude-<name> isn't offered")
    check(!Leftovers.offerable("~/.claude-deep/.claude-inner", among: all), "nor one deeper than the home folder")
    check(!Leftovers.offerable("~/.claude-", among: all), "nor the bare prefix")
    check(Leftovers.offerable("~/.claude-window", among: all) && !Leftovers.offerable("~/.claude-window", among: all + [withWindow]),
          "nor a profile's Claude window folder")

    // shared seats: the leaving account stands by here, and another profile's entry for it stays (several standby lists)
    let p1 = profile("p1", "~/.claude-p1", u1)
    let p2 = profile("p2", "~/.claude-p2", u3, standby: [StandbyAccount(email: u1.email!, seat: u1, id: "x1")])
    let noted = FolderRules.noteAccounts([p1, p2], signedIn: { $0 == "~/.claude-p1" ? u2 : ($0 == "~/.claude-p2" ? u3 : nil) }, status: { _ in nil }, now: t0)
    let holders = noted.filter { $0.standby.contains { $0.seat.map { $0.same(u1) } == true } }.map(\.id)
    check(holders == ["p1", "p2"] && noted[1].accountNote == nil, "the leaving account stands by on both lists, nothing said on the other: \(holders)")

    // the leaving account's week, even after another account's numbers took its place
    let me = profile("lw", "~/.claude-lw", u1)
    var a = StatusRecord(state: "ok"); a.loginEmail = u1.email; a.weekly = 88; a.weeklyResets = t0.addingTimeInterval(3600); a.plan = "Max"
    var b = StatusRecord(state: "ok"); b.loginEmail = u2.email; b.weekly = 3
    _ = Store.writeStatus("lw", a)
    check(Store.lastStatus(of: me)?.weekly == 88, "the account's own numbers")
    _ = Store.writeStatus("lw", b)
    check(Store.lastStatus(of: me)?.weekly == 88 && fm.fileExists(atPath: Store.statusFolder.appendingPathComponent("lw.prev").path),
          "another account's numbers took their place: the leaving account's are still found (lw.prev)")
    let after = FolderRules.noteAccounts([me], signedIn: { _ in u2 }, now: t0)[0]
    check(after.standby.first?.lastWeek == 88 && after.standby.first?.plan == "Max", "…and remembered with it when it stands by")

    // Cleanup's sweep: a standby account's old status file and a removed profile's go, nothing else
    for n in ["keep.json", "keep.prev", "keep~k2.json", "gone.json", "gone.prev", "notes.txt"] { put(Store.statusFolder.appendingPathComponent("sweep/" + n).path, "{}") }
    let stale = Cleanup.staleStatus(in: Store.statusFolder.appendingPathComponent("sweep"), ids: ["keep"]).map(\.lastPathComponent).sorted()
    check(stale == ["gone.json", "gone.prev", "keep~k2.json"], "the clean-up sweeps a standby account's and a removed profile's saved numbers only: \(stale)")

    // two writers: the window's stale copy saved over the agent's note heals at the next note
    let base = [profile("tw", "~/.claude-tw", u1)]
    let remote = FolderRules.noteAccounts(base, signedIn: { _ in u2 }, now: t0)          // the agent noted ultra-2
    var local = base; local[0].name = "Tw renamed"                                       // the window renamed it meanwhile
    let merged = SettingsModel.merge(base: base, local: local, remote: remote)
    check(merged[0].name == "Tw renamed", "the window's change wins the merge (its copy still names ultra-1)")
    let healed = FolderRules.noteAccounts(merged, signedIn: { _ in u2 }, now: t0)
    check(healed[0].seat.map { $0.same(u2) } == true && healed[0].standby.map { $0.seat?.account } == [u1.account] && healed[0].name == "Tw renamed",
          "the next note puts the folder's account back, the rename kept, one standby entry")

    // the login script is written for its owner only
    opened = []
    // (New profile's sign-in: the only one that makes its folder)
    _ = ClaudeLogin.openLogin(home + "/fakebin/claude", account: Account(profile("ls", "~/.claude-ls", u1)), email: "ls@example.com", creating: true)
    let script = ClaudeCLI.loginScript(expand("~/.claude-ls"))
    let mode = ((try? fm.attributesOfItem(atPath: script.path))?[.posixPermissions] as? NSNumber)?.intValue
    check(mode == 0o700 && opened.count == 1, "the login script is 0700 (\(String(mode ?? 0, radix: 8))) and only handed to the Terminal stand-in")
    try? fm.removeItem(at: script)

    // a hand-edited profile id never names a marker outside cl_audit's folder
    let mk = SwitchRunner.marker(for: "../../evil")
    check(mk.deletingLastPathComponent().path == Store.folder.path && !mk.lastPathComponent.contains("/"), "the sign-in marker stays in cl_audit's folder")
}

// ============ 11. review round 2: sessions unknown, counted off the main thread, links, the agent's note, the other profile's note ============
do {
    let all = [profile("main", "~/.claude", u1)]
    func folder(_ p: String) -> Leftovers.Folder { Leftovers.offered({ var e = all[0]; e.leftoverFolders = [p]; return e }(), among: all).first! }
    // a projects folder that can't be listed: sessions unknown, never trashable, said so
    put(expand("~/.claude-locked/projects/-p/\(uuid(81)).jsonl"), "{}")
    chmod(expand("~/.claude-locked/projects"), 0o000)
    let locked = folder("~/.claude-locked")
    chmod(expand("~/.claude-locked/projects"), 0o700)
    check(!locked.inside.known && !locked.trashable, "a projects folder that can't be listed: sessions unknown, not trashable")
    check(Leftovers.line(locked).contains("couldn't be counted") && Leftovers.line(locked).contains("Finder"), "…and its line says so and offers Finder")
    check(Leftovers.question(locked).detail.contains("projects (its sessions couldn't be counted)"), "…and the Trash question names projects")
    chmod(expand("~/.claude-locked/projects"), 0o000)
    let before = trashed.count
    check(Leftovers.trash(locked, among: all) != nil && trashed.count == before, "…and Move to Trash refuses it at the click too")
    chmod(expand("~/.claude-locked/projects"), 0o700)
    // projects is a link: never followed
    put(expand("~/elsewhere/-p/\(uuid(82)).jsonl"), "{}")
    try? fm.createDirectory(atPath: expand("~/.claude-plink"), withIntermediateDirectories: true)
    try? fm.createSymbolicLink(atPath: expand("~/.claude-plink/projects"), withDestinationPath: expand("~/elsewhere"))
    let plink = folder("~/.claude-plink")
    check(!plink.inside.known && plink.inside.sessions == 0 && !plink.trashable, "a projects link isn't followed: sessions unknown, not trashable")
    // a project folder that is a link: not looked into either
    put(expand("~/.claude-sublink/projects/-real/notes.txt"), "x")
    try? fm.createSymbolicLink(atPath: expand("~/.claude-sublink/projects/-q"), withDestinationPath: expand("~/elsewhere/-p"))
    check(!folder("~/.claude-sublink").inside.known, "a project folder that is a link: sessions unknown")
    // an empty projects and one with folders but no sessions
    put(expand("~/.claude-nosess/projects/-p/notes.txt"), "x"); put(expand("~/.claude-nosess/projects/-q/notes.txt"), "x")
    let nosess = folder("~/.claude-nosess")
    check(nosess.trashable && Leftovers.question(nosess).detail.contains("projects (2 folders, no sessions)"), "projects with folders but no sessions: trashable, said with its count")
    // the cap: a folder with more names than that is not counted
    for n in 0..<6 { put(expand("~/.claude-big/projects/-p\(n)/x.txt"), "x") }
    check(!Leftovers.Inside.of("~/.claude-big", cap: 4).known && Leftovers.Inside.of("~/.claude-big").known, "more names than the cap: sessions unknown")
    // a leaf swapped for a link between the offer and the click: nothing moves
    try? fm.createDirectory(atPath: expand("~/.claude-swap"), withIntermediateDirectories: true)
    let swap = folder("~/.claude-swap")
    check(swap.trashable, "a plain empty folder is offered for the Trash")
    try? fm.removeItem(atPath: expand("~/.claude-swap"))
    try? fm.createSymbolicLink(atPath: expand("~/.claude-swap"), withDestinationPath: expand("~/elsewhere"))
    check(Leftovers.trash(swap, among: all) != nil && trashed.count == before, "swapped for a link after the offer: refused at the click, nothing moves")
    // not counted yet: never trashable, and says it is looking
    let pending = Leftovers.offered({ var e = all[0]; e.leftoverFolders = ["~/.claude-nosess"]; return e }(), among: all, inside: { _ in nil }).first!
    check(!pending.trashable && Leftovers.line(pending).hasSuffix("Looking at what's in it…"), "not counted yet: not trashable, the line says it is looking")

    // the card's counts: off the main thread, kept until the folder changes, counted again when it appears
    MainActor.assumeIsolated {
        let c = LeftoverCounts()
        check(c.inside("~/.claude-nosess") == nil, "nothing counted yet")
        c.countNow(["~/.claude-nosess"])
        check(c.inside("~/.claude-nosess")?.projects == 2, "counted: kept")
        Thread.sleep(forTimeInterval: 1.1)
        put(expand("~/.claude-nosess/projects/-r/\(uuid(83)).jsonl"), "{}")
        check(c.inside("~/.claude-nosess") == nil, "the projects folder changed: counted again")
        c.refresh(["~/.claude-nosess"])
        let deadline = Date().addingTimeInterval(5)
        while c.inside("~/.claude-nosess") == nil && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        check(c.inside("~/.claude-nosess")?.sessions == 1, "refresh counts off the main thread and publishes it")
    }

    // the agent notes the folder's account under the profiles file's lock, end to end, and the other profile is told
    let n1 = profile("n1", "~/.claude-n1", u1)
    let n2 = profile("n2", "~/.claude-n2", u3, standby: [StandbyAccount(email: u1.email!, id: "r1")])     // remembered by address
    sign("~/.claude-n1", u2); sign("~/.claude-n2", u3)
    try! Store.save([n1, n2])
    AgentDelegate().noteAccounts()
    let after = Store.loadChecked() ?? []
    let a1 = after.first { $0.id == "n1" }, a2 = after.first { $0.id == "n2" }
    check(a1?.seat.map { $0.same(u2) } == true && a1?.standby.contains { $0.seat.map { $0.same(u1) } == true } == true,
          "the agent: n1 follows its folder to ultra-2, ultra-1 stands by on it (saved under the lock)")
    // (shared seats: one account may stand by in several profiles, so n2 keeps its entry for ultra-1 and has nothing to say)
    check(a2?.standby.map(\.email) == [u1.email!] && a2?.accountNote == nil,
          "the remembered entry on n2 stays (ultra-1 stands by on n1 too, shared seats), and n2 says nothing: \(a2?.accountNote?.words ?? "no note")")
    check(a2?.seat.map { $0.same(u3) } == true && a1?.accountNote == nil, "…n2 on its own account, n1 said nothing either")
    let lock = Store.folder.appendingPathComponent("accounts.lock").path
    check(fm.fileExists(atPath: lock), "the profiles file's lock was taken")
    for d in ["~/.claude-n1", "~/.claude-n2"] { sign(d, nil) }
}

// ============ 12. review round 3: bounded reads, links inside the folders, Undo's places and window, linking, the program ============
do {
    // M2: a FIFO or a link to /dev/zero named like a .claude.json, a backup or a transcript returns at once, with nothing
    mkfifo(expand("~/.claude.json.backup.fifo"), 0o600)
    try? fm.createSymbolicLink(atPath: expand("~/.claude-zero"), withDestinationPath: "/dev/zero")
    try? fm.createDirectory(atPath: expand("~/.claude-fifo/projects/-x"), withIntermediateDirectories: true)
    mkfifo(expand("~/.claude-fifo/.claude.json"), 0o600)
    mkfifo(expand("~/.claude-fifo/projects/-x/\(uuid(1201)).jsonl"), 0o600)
    try? fm.createDirectory(atPath: expand("~/.claude-fifo/backups"), withIntermediateDirectories: true)
    try? fm.createSymbolicLink(atPath: expand("~/.claude-fifo/backups/.claude.json.backup.1"), withDestinationPath: "/dev/zero")
    let pf = profile("pf", "~/.claude-fifo", u1)
    var t = Date()
    let foundF = AccountList.find([pf])
    check(Date().timeIntervalSince(t) < 3 && foundF.transcripts["pf"]?.isEmpty == true, "find: a FIFO .claude.json, backup and transcript and a /dev/zero link return at once")
    t = Date()
    _ = AccountList.names(now: Date().addingTimeInterval(3600))
    check(Date().timeIntervalSince(t) < 3, "names: the same")
    t = Date()
    check(Account.signedInSeat(configDir: "~/.claude-fifo") == nil && AccountFacts.of(configDir: "~/.claude-fifo") == nil && Date().timeIntervalSince(t) < 1,
          "signedInSeat and the folder's facts: a FIFO .claude.json is no sign-in, at once")
    t = Date()
    check(SwitchEngine.lastPointer(expand("~/.claude-fifo/projects/-x/\(uuid(1201)).jsonl")) == nil && SwitchEngine.lastPointer("/dev/zero") == nil
          && Date().timeIntervalSince(t) < 1, "the pointer's read: a FIFO transcript and /dev/zero return at once")
    // review r2: a FIFO named usage.json (read on the agent's main-thread tick) returns at once
    mkfifo(expand("~/.claude-fifo/usage.json"), 0o600)
    t = Date()
    check(UsageParser.fromStatusLine(Account(pf)) == nil && Date().timeIntervalSince(t) < 1, "a FIFO usage.json returns at once, no numbers")
    // a status line dated ahead of this clock counts as any other observation does: up to agent-usage's 5 seconds, no further
    do {
        let ahead = profile("pahead", "~/.claude-ahead", u1), now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded())
        try? fm.createDirectory(atPath: expand("~/.claude-ahead"), withIntermediateDirectories: true)
        func week(_ s: TimeInterval) -> Double? {
            let at = Int(now.timeIntervalSince1970 + s), reset = Int(now.timeIntervalSince1970) + 86400
            fm.createFile(atPath: expand("~/.claude-ahead/usage.json"), contents: Data(#"{"seven_day":{"used_percentage":40,"resets_at":\#(reset)},"updated_at":\#(at)}"#.utf8))
            return UsageParser.fromStatusLine(Account(ahead), now: now)?.weekly
        }
        func drawn(_ s: TimeInterval) -> Bool {
            let m = SurfaceSnapshot.Meter(id: "weekly", used: ExactDecimal("40"), observedAt: now.addingTimeInterval(s))
            return !SurfaceSnapshot(asOf: now, maxAge: 900, meters: [m]).degraded(at: now).meters[0].isCleared
        }
        for s in [-60, 0, 4, 5, 6, 30, 59, 61] as [TimeInterval] {
            check((week(s) == 40) == drawn(s) && drawn(s) == (s <= 5), "a status line dated \(Int(s)) s ahead: \(s <= 5 ? "its numbers" : "none"), as a surface's snapshot")
        }
    }
    // a .claude.json larger than the cap: not read, and said as too large, never as signed out
    try? fm.createDirectory(atPath: expand("~/.claude-huge12"), withIntermediateDirectories: true)
    fm.createFile(atPath: expand("~/.claude-huge12/.claude.json"), contents: nil)
    if let h = FileHandle(forWritingAtPath: expand("~/.claude-huge12/.claude.json")) { try? h.truncate(atOffset: UInt64(ClaudeFiles.recordMax + 1)); try? h.close() }
    t = Date()
    let hugeSeat = Account.signedInSeat(configDir: "~/.claude-huge12")
    check(hugeSeat == nil && Account.recordTooLarge(configDir: "~/.claude-huge12") && Date().timeIntervalSince(t) < 1, "a .claude.json over the cap (64 MB) isn't read (at once)")
    let hp = profile("hp", "~/.claude-huge12", u1)
    let hr = AccountResolver.resolve(hp, among: [hp], app: .unknown, code: nil, loginEmail: nil, names: [:], recordTooLarge: true, now: t0)
    var hst = StatusRecord(state: "ok"); hst.resolved = hr
    check(hr.line?.contains("too large to read") == true && AccountView.of(hst).recordTooLarge && !(hr.line ?? "").contains("signed out"),
          "said as too large to read, never as signed out: \(hr.line ?? "-")")
    try? fm.removeItem(atPath: expand("~/.claude-huge12"))
    // a .claude.json read follows a link to a real file (reads follow links), and a changed file is read again
    sign("~/.claude-real12", u2)
    try? fm.createSymbolicLink(atPath: expand("~/.claude-lnk12"), withDestinationPath: expand("~/.claude-real12"))
    check(Account.signedInSeat(configDir: "~/.claude-lnk12")?.same(u2) == true, "a folder that is a link to a real one: read")
    Thread.sleep(forTimeInterval: 0.02); sign("~/.claude-real12", u3)
    check(Account.signedInSeat(configDir: "~/.claude-real12")?.same(u3) == true, "a .claude.json that changed is read again (the parse is kept by its stamp)")
    for p in ["~/.claude.json.backup.fifo", "~/.claude-zero", "~/.claude-fifo", "~/.claude-real12", "~/.claude-lnk12"] { try? fm.removeItem(atPath: expand(p)) }

    // the move's fixture: a profile with its own window folder, one session on ultra-1
    let wd = expand("~/Library/Application Support/Claude-r3")
    let src = SwitchLedger.scopeDir(wd, SeatID(u1)), dst = SwitchLedger.scopeDir(wd, SeatID(u2))
    let s1 = "local_\(uuid(1211)).json", s2 = "local_\(uuid(1212)).json"
    func fixture() {
        try? fm.removeItem(atPath: wd)
        put("\(src)/\(s1)", #"{"sessionId":"local_1"}"#); put("\(src)/\(s2)", #"{"sessionId":"local_2"}"#)
    }
    try? fm.createDirectory(atPath: expand("~/.claude-r3/projects"), withIntermediateDirectories: true)
    var e = profile("r3", "~/.claude-r3", u1, standby: [StandbyAccount(email: u2.email!, seat: u2, id: "k2")])
    e.desktop = .separate; e.desktopDataDir = wd
    try! Store.save([e])
    let place = URL(fileURLWithPath: home + "/bk12")

    // SHOULD 3: a link as a scope folder, or as projects/<p>: refused, and the plan says why
    fixture()
    try? fm.createDirectory(atPath: home + "/elsewhere12", withIntermediateDirectories: true)
    try? fm.createDirectory(atPath: "\(wd)/claude-code-sessions", withIntermediateDirectories: true)
    try? fm.createSymbolicLink(atPath: "\(wd)/claude-code-sessions/\(u2.account)", withDestinationPath: home + "/elsewhere12")
    if case .failure(let why) = SwitchEngine.plan(e, standby: e.standby[0], dataDir: wd, owned: []) {
        check(why.description.contains("isn't a plain folder"), "the new account's scope folder a link: refused, said why")
    } else { check(false, "a link as the scope folder is refused") }
    check(((try? fm.contentsOfDirectory(atPath: home + "/elsewhere12")) ?? []).isEmpty, "nothing written through it")
    try? fm.removeItem(atPath: "\(wd)/claude-code-sessions/\(u2.account)")
    try? fm.createSymbolicLink(atPath: expand("~/.claude-r3/projects/-linked"), withDestinationPath: home + "/elsewhere12")
    if case .failure(let why) = SwitchEngine.plan(e, standby: e.standby[0], dataDir: wd, owned: []) {
        check(why.description.contains("projects/-linked"), "a project folder that is a link: refused, said why")
    } else { check(false, "a link as projects/<p> is refused") }
    try? fm.removeItem(atPath: expand("~/.claude-r3/projects/-linked"))

    // SHOULD 6: a receipt whose step names a place outside the switch's folders: that step is skipped, said
    fixture()
    guard case .success(let p) = SwitchEngine.plan(e, standby: e.standby[0], dataDir: wd, owned: []) else { check(false, "plan r3"); exit(1) }
    var r = try! SwitchEngine.run(p, windowClosed: { true }, backups: place)
    let victim = home + "/victim12.json"
    put(victim, #"{"sessionId":"local_1"}"#)
    r.steps[0].path = victim
    r.steps[0].sha = SwitchLedger.sha(Data(#"{"sessionId":"local_1"}"#.utf8))
    r.steps[1].path = "\(dst)/../../../../../victim12.json"
    try! SwitchLedger.store.save(r)
    let crafted = try! SwitchEngine.undo(r.id, windowClosed: { true })
    check(fm.fileExists(atPath: victim) && crafted.problems.filter { $0.contains("outside this switch's folders") }.count == 2,
          "Undo: a crafted path outside the scope (or climbing out of it) is skipped and named: \(crafted.problems)")
    check(crafted.undone == nil && crafted.partlyUndone != nil && crafted.left?.count == 2 && SwitchLedger.unfinished(profile: "r3").contains { $0.id == r.id },
          "…so it is only partly undone, names what was left, and stays open for another Undo")
    try? fm.removeItem(at: SwitchLedger.root.appendingPathComponent(r.id))      // out of the way of the cases below

    // why a stopped switch may stay open beside a later restore or import: its Undo takes back only what is still exactly as
    // the switch wrote it. A file a restore or import changed (or wrote over) since is left byte for byte, and said.
    fixture()
    guard case .success(let pw) = SwitchEngine.plan(e, standby: e.standby[0], dataDir: wd, owned: []) else { check(false, "plan r3w"); exit(1) }
    let rw = try! SwitchEngine.run(pw, windowClosed: { true }, backups: place)       // moved, never linked: stopped half way, open
    check(SwitchLedger.unfinished(profile: "r3").map(\.id) == [rw.id], "the switch is open (stopped before the sign-in)")
    guard let placed = rw.steps.first(where: { $0.kind == .entry }), let parkedOriginal = placed.parked else { check(false, "an entry step"); exit(1) }
    let changedBytes = Data(#"{"sessionId":"local_1","changedByALaterRestore":true}"#.utf8)
    try! changedBytes.write(to: URL(fileURLWithPath: placed.path))
    let placedName = (placed.path as NSString).lastPathComponent
    let undoneW = try! SwitchEngine.undo(rw.id, windowClosed: { true })
    check(fm.contents(atPath: placed.path) == changedBytes, "stopped switch's Undo: a file changed since it wrote it stays byte for byte as it is now")
    check(undoneW.problems.contains("\(placedName) changed since; left as it is") && undoneW.left?.contains(placedName) == true && undoneW.undone == nil && undoneW.partlyUndone != nil,
          "…and Undo says it left it, and stays open: \(undoneW.problems)")
    check(fm.fileExists(atPath: parkedOriginal), "…its parked original is not moved over it")
    // Leave it as it is after that partial Undo: only what it left where the switch put it counts (the rest is back already). One
    // Code-tab entry left: said in the singular; none left (only a file that isn't an entry): the words for none, never "0 Code-tab sessions"
    if var partial = SwitchLedger.store.load(rw.id), partial.partlyUndone != nil {
        let noEntry = (try? SwitchEngine.leaveAsIs(rw.id)) ?? "threw"
        check(noEntry == "Left as it is: 1 Code-tab session stays under the account the switch went to, the rest under the one it came from.",
              "Leave it as it is after a partial Undo that left one entry: the singular, only what is left there: \(noEntry)")
        partial.leftAsIs = nil; partial.left = ["settings.json"]
        try! SwitchLedger.store.save(partial)
        let none = (try? SwitchEngine.leaveAsIs(rw.id)) ?? "threw"
        check(none == "Left as it is: no Code-tab session stays under the account the switch went to; they're under the one it came from." && !none.contains("0 Code-tab"),
              "Leave it as it is after a partial Undo that left no Code-tab entry: the words for none, never 0 sessions: \(none)")
    } else { check(false, "(the partly undone switch for Leave it as it is is there)") }
    try? fm.removeItem(at: SwitchLedger.root.appendingPathComponent(rw.id))

    // SHOULD 1: the window opening during Undo stops it before the next step
    fixture()
    guard case .success(let p2) = SwitchEngine.plan(e, standby: e.standby[0], dataDir: wd, owned: []) else { check(false, "plan r3b"); exit(1) }
    let r2 = try! SwitchEngine.run(p2, windowClosed: { true }, backups: place)
    var asked = 0
    let opened = (try? SwitchEngine.undo(r2.id, windowClosed: { asked += 1; return asked <= 2 })) == nil
    check(opened && SwitchLedger.store.load(r2.id)?.undone == nil && SwitchLedger.store.load(r2.id)?.problems.contains { $0.contains("opened during Undo") } == true,
          "Undo stops when the window opens mid-run; not marked undone, said")
    let window = Launcher.dataDirKey(of: Account(e))
    check(SwitchMarker.claim(window, profile: "other", standby: "x") && (try? SwitchEngine.undoHolding(r2.id, account: Account(e), windowClosed: { true })) == nil,
          "Undo holds the window like a switch: refused while another run holds it")
    SwitchMarker.release(window, profile: "other", standby: "x")
    let held = try? SwitchEngine.undoHolding(r2.id, account: Account(e), windowClosed: { true })
    check(held?.undone != nil && SwitchMarker.current(window) == nil, "…and runs once it's free, letting the window go after")

    // SHOULD 2: a receipt never linked while the folder reached the account: linked by the noting, and no longer blocking
    fixture()
    guard case .success(let p3) = SwitchEngine.plan(e, standby: e.standby[0], dataDir: wd, owned: []) else { check(false, "plan r3c"); exit(1) }
    let r3 = try! SwitchEngine.run(p3, windowClosed: { true }, backups: place)
    check(SwitchEngine.linkReached([e], signedIn: { _ in u1 }).isEmpty && SwitchLedger.unfinished(profile: "r3").map(\.id) == [r3.id], "still on ultra-1: not linked")
    check(SwitchEngine.linkReached([e], signedIn: { _ in Seat(account: u2.account.uppercased(), organization: u2.organization, email: nil) }) == [r3.id]
          && SwitchLedger.store.load(r3.id)?.linked != nil && SwitchLedger.unfinished(profile: "r3").isEmpty,
          "the folder reached ultra-2 (seen by the agent, not the page): linked, nothing left unfinished")
    var onU2 = e; onU2.seat = u2
    fixture()
    guard case .success(let p4) = SwitchEngine.plan(e, standby: e.standby[0], dataDir: wd, owned: []) else { check(false, "plan r3d"); exit(1) }
    let r4 = try! SwitchEngine.run(p4, windowClosed: { true }, backups: place)
    check(SwitchEngine.linkReached([onU2], signedIn: { _ in nil }) == [r4.id], "the profile's record on ultra-2: linked too")
    // an unfinished one says what the person can do
    fixture()
    guard case .success(let p5) = SwitchEngine.plan(e, standby: e.standby[0], dataDir: wd, owned: []) else { check(false, "plan r3e"); exit(1) }
    _ = try! SwitchEngine.run(p5, windowClosed: { true }, backups: place)
    let m12 = SettingsModel(); m12.accounts = [e]
    let run12 = m12.runner(of: "r3")
    run12.start(e.standby[0])
    if case .failed(let why) = run12.phase {
        check(run12.said(why).contains("Undo it") && run12.said(why).contains("sign in as ultra-2 to finish it") && why.contains("sign in as \(SwitchRunner.toMark) to finish it"), "a switch that stopped half way: Undo it, or sign in to finish it: \(why)")
    } else { check(false, "an unfinished switch is said before a new one") }
    // Leave it as it is: closed as it stands, nothing moved, and no longer holding up the next switch
    let open12 = SwitchLedger.unfinished(profile: "r3")
    let before12 = tree(wd)
    let words12 = (try? SwitchEngine.leaveAsIs(open12.first?.id ?? "")) ?? ""
    check(open12.count == 1 && SwitchLedger.unfinished(profile: "r3").isEmpty && tree(wd) == before12
          && words12.hasPrefix("Left as it is: 2 Code-tab sessions stay under the account the switch went to") && !words12.contains("backup"),
          "Leave it as it is: the receipt closed, nothing moved, what stays where said, nothing promised about the backup: \(words12)")

    // SHOULD 7: the program is the executable's last path component, the path whole even with spaces
    check(Processes.isClaude(home + "/Library/Application Support/Claude/claude-code/2.1.318/claude --resume \(uuid(1220))")
          && Processes.isClaude("claude") && Processes.isClaude("/opt/homebrew/bin/claude -p hi")
          && !Processes.isClaude("/bin/zsh -c claude \(uuid(1220))") && !Processes.isClaude("/usr/bin/vim claude"),
          "claude by its executable's last path component, spaces in the path included; not as another program's argument")
    let command = home + "/Library/Application Support/Claude/claude-code/2.1.318/claude --resume \(uuid(1221))"
    check(Processes.owned(commands: [command], codeDir: "~/.claude-r3", alive: { _ in false }) == [uuid(1221)], "the Claude app's own claude, under a path with a space: its session is owned")
    try? fm.removeItem(atPath: expand("~/.claude-r3"))
}

// ============ 13. B2: one standby entry per account (the shape seen after B's install) ============
do {
    // three accounts across nine (account, organisation) folders of Main's window: P under o1..o4, M under o5, o1, o2,
    // S under o1, o4; S is Work's account in use (S / o3)
    func id(_ n: Int) -> String { uuid(1300 + n) }
    let P = id(1), M = id(2), S = id(3)
    let o1 = id(11), o2 = id(12), o3 = id(13), o4 = id(14), o5 = id(15)
    let wdB = expand("~/Library/Application Support/Claude-b2")
    try? fm.removeItem(atPath: wdB)
    let pairs: [(String, String, Double)] = [(P, o1, -40), (P, o2, -10), (P, o3, -30), (P, o4, -50), (M, o5, -5), (M, o1, -60),
                                             (M, o2, -70), (S, o1, -20), (S, o4, -80)]
    for (a, o, ago) in pairs {
        let f = "\(wdB)/claude-code-sessions/\(a)/\(o)/local_\(id(Int(-ago))).json"
        put(f, "{}")
        try? fm.setAttributes([.modificationDate: t0.addingTimeInterval(ago * 3600)], ofItemAtPath: f)
    }
    // P's own record (a backup of Main's folder) names P under o4: that is its organisation, whatever folder is newest
    put(expand("~/.claude-b2main/backups/.claude.json.backup.1"),
        #"{"oauthAccount":{"accountUuid":"\#(P)","organizationUuid":"\#(o4)","emailAddress":"p@example.com"}}"#)
    var mainB = profile("b2main", "~/.claude-b2main", u1); mainB.desktop = .separate; mainB.desktopDataDir = wdB
    let workB = profile("b2work", "~/.claude-b2work", Seat(account: S, organization: o3, email: "s@example.com"))
    let found = AccountList.find([mainB, workB])
    let added = AccountList.adding(found, to: [mainB, workB], now: t0)
    let sb = added[0].standby
    check(sb.count == 2 && Set(sb.compactMap { $0.seat?.account }) == [P, M], "nine pairs of three accounts: two standby entries on Main (P and M): \(sb.map { $0.seat?.account ?? "-" })")
    check(sb.first { $0.seat?.account == P }?.seat?.organization == o4, "P with its own record's organisation (o4), not its newest folder's")
    check(sb.first { $0.seat?.account == M }?.seat?.organization == o5, "M (no record) with its newest-used folder's organisation (o5)")
    check(!sb.contains { $0.seat?.account == S } && added[1].standby.isEmpty, "S, Work's account in use, nowhere on Main, whatever the organisation")
    check(AccountList.adding(found, to: added, now: t0) == added, "found again: nothing added twice")
    // an entry already there with no organisation yet (a transcript's id alone, an older list): filled in once it is known,
    // by the same rule (its record's, else its newest-used session folder's); "" is not known too (as StandbyTidy reads it)
    var orgless = mainB
    orgless.standby = [StandbyAccount(email: "", seat: Seat(account: P, organization: nil, email: nil), id: "op"),
                       StandbyAccount(email: "", seat: Seat(account: M, organization: nil, email: nil), id: "om")]
    let filled = AccountList.adding(found, to: [orgless, workB], now: t0)[0].standby
    check(filled.map(\.id) == ["op", "om"] && filled[0].seat?.organization == o4 && filled[1].seat?.organization == o5,
          "org-less entries: P gets its record's organisation (o4), M its newest-used folder's (o5); nothing added twice")
    // the saved-key rule (a seat's numbers come only from the source that named it): a record or a window folder isn't the source of the
    // week kept on an org-less entry, so that week is never put on the seat found: the organisation comes, the week goes
    var weekly = mainB
    weekly.standby = [StandbyAccount(email: "", seat: Seat(account: P, organization: nil, email: nil), id: "wp", lastWeek: 80, lastWeekResets: t0)]
    let weekFilled = AccountList.adding(found, to: [weekly, workB], now: t0)[0].standby
    check(weekFilled.first?.seat?.organization == o4 && weekFilled.first?.lastWeek == nil && weekFilled.first?.lastWeekResets == nil,
          "an org-less entry with a last week: its organisation filled in (o4), its week not moved onto that seat")
    var keptWeek = mainB
    keptWeek.standby = [StandbyAccount(email: "", seat: Seat(account: P, organization: o4, email: nil), id: "wk", lastWeek: 80, lastWeekResets: t0)]
    check(AccountList.adding(found, to: [keptWeek, workB], now: t0)[0].standby.first?.lastWeek == 80,
          "…an entry whose seat was known when its week was read keeps it")
    var noneOrg = mainB
    noneOrg.standby = [StandbyAccount(email: "", seat: Seat(account: P, organization: "", email: nil), id: "on"),
                       StandbyAccount(email: "", seat: Seat(account: M, organization: o3, email: nil), id: "ok")]
    let noneFilled = AccountList.adding(found, to: [noneOrg, workB], now: t0)[0].standby
    check(noneFilled.map(\.id) == ["on", "ok"] && noneFilled[0].seat?.organization == o4 && noneFilled[1].seat?.organization == o3,
          "an entry recorded with \"\" is not known either (as StandbyTidy reads it): P gets o4; a known one (M under o3) is left as it is")
    let m13 = SettingsModel(); m13.accounts = added
    let page13 = SwitchFacts(entry: added[0], standby: sb[0], model: m13, runner: m13.runner(of: "b2main"))
    check(!page13.pickList.contains { $0.seat?.account == S } && !SwitchMenu.lines(added[0]).contains { $0.key.contains(S) },
          "S is never a switch target on Main (the Switch page, Switch account ›)")

    // the load-time tidy, per seat (cl_kit 26.11.4: one entry per account and organisation, never the profile's own account
    // in use): Main's file with the nine seats, one of them twice (P under o1), and a leftover folder loads as the nine,
    // the twice-listed seat once with its newer last use; saved once, said once
    var nine = mainB
    // (last uses from a fixed past: a saved date later than now plus a day is dropped when the file is read, AccountBook.sane, and t0
    // is in the future until 2027-01)
    let usedFrom = Date(timeIntervalSince1970: 1_700_000_000)
    nine.standby = pairs.map { (a, o, ago) in
        StandbyAccount(email: "", seat: Seat(account: a, organization: o, email: nil), id: "s\(Int(-ago))", lastInUse: usedFrom.addingTimeInterval(ago * 3600))
    } + [StandbyAccount(email: "", seat: Seat(account: P, organization: o1, email: nil), id: "s45", lastInUse: usedFrom.addingTimeInterval(-45 * 3600))]
    nine.leftoverFolders = ["~/.claude-old-b2"]
    let before13 = try! JSONEncoder().encode(ConfigFile(accounts: [nine, workB]))
    try! before13.write(to: Store.configURL)
    var writes = 0
    Store.announce = { writes += 1 }
    Store.version = "b2-test"
    let pre = Store.folder.appendingPathComponent("accounts.json.pre-b2-test").path
    try? fm.removeItem(atPath: pre)
    let loaded = Store.loadChecked() ?? []
    let mainL = loaded.first { $0.id == "b2main" }
    let pO1 = mainL?.standby.filter { $0.seat?.account == P && $0.seat?.organization == o1 } ?? []
    check(mainL?.standby.count == 9 && pO1.count == 1 && pO1.first?.lastInUse == usedFrom.addingTimeInterval(-40 * 3600)
          && Set(mainL?.standby.compactMap { $0.seat?.account } ?? []) == [P, M, S],
          "per seat: the ten entries load as the nine seats (S's too: Work's account in use stands by here, shared seats), P under o1 once, its newer use: \(mainL?.standby.map { "\($0.seat?.account.suffix(2) ?? "-")/\($0.seat?.organization?.suffix(2) ?? "-")" } ?? [])")
    check(mainL?.leftoverFolders == ["~/.claude-old-b2"] && mainL?.accountNote?.kind == .tidied && writes == 1,
          "leftovers untouched, saved once, the note said: \(mainL?.accountNote?.words ?? "-") (\(writes) writes)")
    check(mainL?.accountNote?.words == "The standby list was tidied. Each account is listed once per plan.", "the note in words")
    _ = Store.loadChecked()
    check(writes == 1, "a second load writes nothing")
    let preData = fm.contents(atPath: pre)
    let preMode = ((try? fm.attributesOfItem(atPath: pre))?[.posixPermissions] as? NSNumber)?.intValue
    check(preData == before13 && preMode == 0o600, "the tidy kept the file as it was in accounts.json.pre-<version>, owner only")
    Store.announce = {}
    Store.version = "dev"
    try? fm.removeItem(atPath: pre)
}

// ============ 14. a flow sees the others' unfinished work on the same profile (Flows.blocker) ============
do {
    let wd14 = expand("~/Library/Application Support/Claude-xf")
    let src14 = SwitchLedger.scopeDir(wd14, SeatID(u1))
    let k14 = StandbyAccount(email: u2.email!, seat: u2, id: "k2")
    try? fm.createDirectory(atPath: expand("~/.claude-xf/projects"), withIntermediateDirectories: true)
    sign("~/.claude-xf", u1)
    var e = profile("xf", "~/.claude-xf", u1, standby: [k14])
    e.desktop = .separate; e.desktopDataDir = wd14
    try! Store.save([e])
    let place14 = URL(fileURLWithPath: home + "/bk14")
    /// Nothing unfinished anywhere, a window folder with one session on the account in use.
    func fresh14() {
        for dir in [SwitchLedger.root, SessionsRestore.root, DefaultProfile.folder] { try? fm.removeItem(at: dir) }
        DefaultProfile.forgetCache()
        try? fm.removeItem(atPath: wd14)
        put("\(src14)/local_\(uuid(1401)).json", #"{"sessionId":"local_1"}"#)
    }
    /// A restore (or an import) that wrote one file and stopped: receipt and journal, as the engine leaves them.
    @discardableResult func stoppedRestore(_ profile: String, imported: Bool = false, when: Date = t0, finished: Date? = nil, undone: Date? = nil) -> SessionsRestore.Receipt {
        var r = SessionsRestore.Receipt(id: SessionsRestore.receiptID(when, profile), profile: profile, dataDir: wd14, codeDir: expand("~/.claude-xf"),
                                        backup: "b14", backupPlace: place14.path, started: when)
        if imported { r.importedFrom = "export.zip" }
        r.finished = finished; r.undone = undone
        try! SessionsRestore.store.save(r)
        put(SessionsRestore.root.appendingPathComponent("\(r.id)/journal.jsonl").path, #"{"op":"intent","kind":"file","path":"/x14","bytes":1}"# + "\n")
        return SessionsRestore.load(r.id)!
    }
    func move14(_ profile: String, old: String? = nil, finished: Date? = nil, undone: Date? = nil, receipt: String? = nil) {
        DefaultProfile.save(DefaultProfile.Record(id: "mv14", kind: .otherFolder, profile: profile, oldProfile: old, created: true, backup: "b14",
                                                  backupPlace: place14.path, started: t0, receipt: receipt, finished: finished, undone: undone))
    }
    /// The Switch page's runner starts a switch to ultra-2: the words it stopped with, nil when it went on (and then it is let go).
    func startedWith() -> String? {
        let m = SettingsModel(); m.accounts = [e]
        let r = m.runner(of: "xf")
        r.start(e.standby[0])
        if case .failed(let why) = r.phase { return r.said(why) }            // (as the page draws it: the account's marker filled)
        let end = Date().addingTimeInterval(8)
        func busy() -> Bool { switch r.phase { case .closing, .moving: return true; default: return false } }
        while busy(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        r.reset()
        return nil
    }

    // a switch that stopped half way never holds a restore, an import or a re-point back (an old one can't be finished or undone)
    fresh14()
    guard case .success(let p) = SwitchEngine.plan(e, standby: e.standby[0], dataDir: wd14, owned: []) else { check(false, "plan xf"); exit(1) }
    let sw = try! SwitchEngine.run(p, windowClosed: { true }, backups: place14)
    check(SwitchLedger.unfinished(profile: "xf").map(\.id) == [sw.id] && Flows.blocker(profile: "xf", for: .restoring) == nil
          && Flows.blocker(profile: "xf", for: .restoring) == nil, "a switch stopped half way: no restore, import or re-point waits for it")
    check(Flows.blocker(profile: "xf", for: .switching) == nil, "…and the switch's own start check leaves its own receipt to the switch page's words")

    // a restore that stopped half way: a restore says what it always said; a switch is now refused, saying which and where
    fresh14()
    let rs = stoppedRestore("xf")
    let own = Flows.blocker(profile: "xf", for: .restoring)
    check(own == "A restore of this profile stopped half way on \(SessionsBackup.dateWords(t0)). Finish it or undo it first.", "restore on restore: the words are as they were: \(own ?? "-")")
    check(Flows.blocker(profile: "xf", except: rs.id, for: .restoring) == nil, "…and finishing or undoing it is the restore itself: allowed")
    check(Flows.blocker(profile: "other", for: .restoring) == nil && Flows.blocker(profile: "other", for: .switching) == nil, "another profile's unfinished restore blocks nothing here")
    var why = startedWith()
    check(why?.contains("A restore of this profile stopped half way on") == true && why?.contains("Finish it or undo it first") == true && why?.contains("the profile's tile in Settings opens its page") == true
          && why?.contains("“Restore stopped”") != true,
          "a switch while a restore of the profile stopped half way: refused, which one and where: \(why ?? "it went on")")
    check(SwitchLedger.unfinished(profile: "xf").isEmpty && (try? SwitchEngine.run(p, windowClosed: { true }, backups: place14)) == nil,
          "…also under the engine's lock (the page's check may be old by then), nothing moved")
    check(tree(src14).contains("local_\(uuid(1401)).json"), "…the session is still where it was")
    // an import says "import"
    fresh14(); stoppedRestore("xf", imported: true)
    why = startedWith()
    check(why?.hasPrefix("An import of this profile stopped half way on") == true, "a stopped import is named an import: \(why ?? "it went on")")
    // finished or undone: no longer in the way
    fresh14(); stoppedRestore("xf", finished: t0)
    check(startedWith()?.contains("stopped half way") != true, "a finished restore doesn't hold a switch back")

    // a move to the default profile that stopped: on either profile it names, a switch is refused; it holds no restore back by itself
    fresh14(); move14("xf")
    why = startedWith()
    check(why?.contains("default profile") == true && why?.contains("stopped half way") == true && why?.contains("in Settings ▸ General") == true
          && why?.contains("“The move stopped”") == true && why?.contains("default profile's page") != true,
          "a switch while this profile's move to the default profile is open: refused, said where: \(why ?? "it went on")")
    check(Flows.blocker(profile: "xf", for: .restoring) == nil, "…the move's own restore is not held back by its record")
    fresh14(); move14("newdefault", old: "xf")
    check(startedWith()?.contains("default profile") == true, "the profile the move came from is refused too")
    fresh14(); move14("xf", finished: t0)
    check(startedWith()?.contains("stopped half way") != true, "a finished move doesn't hold a switch back")
    fresh14(); move14("elsewhere", old: "else2")
    check(startedWith()?.contains("stopped half way") != true, "a move of other profiles doesn't")

    // undone: no longer in the way, a restore or a move
    fresh14(); stoppedRestore("xf", undone: t0)
    check(startedWith()?.contains("stopped half way") != true, "an undone restore doesn't hold a switch back")
    fresh14(); move14("xf", undone: t0)
    check(startedWith()?.contains("stopped half way") != true, "an undone move doesn't")
    // a move whose restore was finished from the Restore page since: the record catches up and holds nothing
    fresh14()
    let rf = stoppedRestore("xf", finished: t0)
    move14("xf", receipt: rf.id)
    check(startedWith()?.contains("stopped half way") != true && DefaultProfile.all().first { $0.id == "mv14" }?.finished != nil,
          "a move whose restore was finished elsewhere: the record catches up, nothing held back")

    // one still running holds cl_audit's lock: said to be under way, not stopped
    fresh14(); stoppedRestore("xf")
    let running = try! Flows.takeLock()
    why = startedWith()
    running.release()
    // (the lock doesn't say who holds it: the words name every flow that takes it, never only "a restore, import or move")
    check(why == "Another backup, export, restore, import, move or switch is under way.", "a restore still running: under way, not stopped half way: \(why ?? "it went on")")

    // the switch's own unfinished receipt: still the switch page's own words, also beside a stopped restore
    fresh14()
    let sw2 = try! SwitchEngine.run(p, windowClosed: { true }, backups: place14)
    check(startedWith()?.contains("sign in as ultra-2 to finish it") == true && SwitchLedger.unfinished(profile: "xf").map(\.id) == [sw2.id], "an earlier switch of the profile: its own words, as before")
    stoppedRestore("xf")
    why = startedWith()
    check(why?.contains("sign in as ultra-2 to finish it") == true && why?.contains("restore") != true, "a stopped switch and a stopped restore: the switch's own words win: \(why ?? "-")")
    fresh14()
}

// ============ 15. receipts 26.11.29 wrote load through SafeFiles' ReceiptStore and save back byte for byte ============
// Checks/accounts/receipts-26.11.29: what 20489f5's own writers left in its check runs (a switch, an import's restore with
// its journal, a re-point, a move import; only the throwaway paths made sample ones) and what its save functions wrote for
// a switch with every step kind, a side files receipt and a default-profile move record. Each is read through its store and
// saved again: the same bytes (so an older cl_audit reads what this one writes), at the same place and mode.
do {
    let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("receipts-26.11.29")
    let kinds = ["switches", "restores", "repoints", "sides", "moves", "default-moves"]
    for k in kinds {
        let dst = Store.folder.appendingPathComponent(k)
        try? fm.removeItem(at: dst)
        try! fm.copyItem(at: fixtures.appendingPathComponent(k), to: dst)
        // every copy 0644 to begin with, so a mode after the save is the store's own doing
        for rel in (fm.enumerator(atPath: dst.path)?.allObjects as? [String]) ?? [] {
            var isDir: ObjCBool = false
            let p = dst.appendingPathComponent(rel).path
            if fm.fileExists(atPath: p, isDirectory: &isDir), !isDir.boolValue { chmod(p, 0o644) }
        }
    }
    DefaultProfile.forgetCache()
    func bytes(_ u: URL) -> Data? { fm.contents(atPath: u.path) }
    func mode(_ u: URL) -> Int { ((try? fm.attributesOfItem(atPath: u.path))?[.posixPermissions] as? NSNumber)?.intValue ?? -1 }
    /// Every receipt of a store: read, encoded and saved again, the same bytes as the file 26.11.29 wrote (`as`: what this
    /// cl_audit writes for those bytes, where it differs on purpose).
    func roundTrip<R: StoredReceipt>(_ store: ReceiptStore<R>, _ what: String, count: Int, mode want: Int? = nil, as now: (Data?) -> Data? = { $0 }) {
        let ids = store.ids()
        check(ids.count == count, "\(what): \(count) old receipts found (\(ids.count))")
        for id in ids {
            let u = store.url(id), old = bytes(u), expected = now(old)
            guard let r = store.load(id) else { check(false, "\(what) \(id): reads"); continue }
            check(r.id == id && (try? store.encoded(r)) == expected, "\(what) \(id): encoded as 26.11.29 encoded it")
            check(mode(u) == 0o644, "\(what) \(id): 0644 before the save")
            try? store.save(r)
            check(bytes(u) == expected && old != nil, "\(what) \(id): saved again byte for byte")
            if let want { check(mode(u) == want, "\(what) \(id): mode \(String(want, radix: 8)) (\(String(mode(u), radix: 8)))") }
        }
    }
    roundTrip(SwitchLedger.store, "switch", count: 2)
    roundTrip(SessionsRestore.store, "restore", count: 1)
    roundTrip(SessionsRepoint.store, "re-point", count: 1)
    roundTrip(SideFiles.store, "side files", count: 1, mode: 0o600)
    /// A move receipt's made profiles are profile records, so it saves them as this cl_audit saves a profile. Since Open Claude
    /// they carry it instead of Click, Opens from and With Dock icon (read once from them: Usage, then Claude with Opens from
    /// on is Open Claude on, its 3 s kept). Since 26.12.1 each also carries Dock icon ▸ Time gone, Mark for a record without
    /// it, which is what the Dock icon drew. Every other byte stays; the keys left out are ones 26.11.29 reads as missing
    /// (its defaults) and the added one it ignores, so it still reads the file.
    func profilesAsSavedNow(_ old: Data?) -> Data? {
        guard let old, let s = String(data: old, encoding: .utf8) else { return nil }
        var out: [String] = []
        for line in s.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if ["\"clickAction\" :", "\"opensFromDock\" :", "\"windowFollowsDock\" :"].contains(where: { t.hasPrefix($0) }) { continue }
            if t.hasPrefix("\"dockRuns\" :") { out.append(String(line.prefix(while: { $0 == " " })) + "\"dockOpensClaude\" : true,") }
            if t.hasPrefix("\"windowDot\" :") { out.append(String(line.prefix(while: { $0 == " " })) + "\"timeGone\" : \"mark\",") }
            // a member left out last: the one before it loses its comma
            if t.hasPrefix("}") || t.hasPrefix("]"), let last = out.last, last.hasSuffix(",") { out[out.count - 1] = String(last.dropLast()) }
            out.append(line)
        }
        return out.joined(separator: "\n").data(using: .utf8)
    }
    let savedMoveBytes = profilesAsSavedNow(bytes(SessionsMove.store.url("20261114-165545-d800")))
    let savedMoveText = savedMoveBytes.map { String(decoding: $0, as: UTF8.self) }
    let savedMoveOK: Bool = savedMoveText.map { text in
        let noLegacy = !text.contains("clickAction") && !text.contains("opensFromDock") && !text.contains("windowFollowsDock")
        let hasOpen = text.components(separatedBy: "\"dockOpensClaude\" : true,").count == 3
        let hasMark = text.components(separatedBy: "\"timeGone\" : \"mark\",").count == 3
        let validJSON = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) != nil
        return noLegacy && hasOpen && hasMark && validJSON
    } ?? false
    check(savedMoveOK,
          "move import: the expected file is JSON with Open Claude and Time gone Mark in both made profiles and no Click, Opens from or With Dock icon")
    roundTrip(SessionsMove.store, "move import", count: 1, mode: 0o600, as: profilesAsSavedNow)
    check(SessionsMove.store.load("20261114-165545-d800")?.made.allSatisfy { $0.entry.dockOpensClaude && $0.entry.peekSeconds == 3 && $0.entry.dockRuns == .atLogin && $0.entry.timeGone == .mark } == true,
          "move import: its made profiles read back with Open Claude on, 3 s, At login and Time gone Mark")
    // Undo takes back a made profile only while the profile here equals the receipt's: one as 26.11.29 made it (the fixture's
    // own entries, with Click and Opens from and no Time gone) still does after this cl_audit saved the receipt again
    let oldMove = bytes(fixtures.appendingPathComponent("moves/20261114-165545-d800/move.json"))
    let oldMade = oldMove.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }?["made"] as? [[String: Any]] ?? []
    let asReceipts = JSONDecoder()
    asReceipts.dateDecodingStrategy = .iso8601      // (a standby account's date, as a receipt writes it)
    let oldProfiles = oldMade.compactMap { made in
        made["entry"].flatMap { try? JSONSerialization.data(withJSONObject: $0) }.flatMap { try? asReceipts.decode(AccountEntry.self, from: $0) }
    }
    check(oldProfiles.count == 2 && oldProfiles.first?.standby.first?.addedAt != nil
          && SessionsMove.store.load("20261114-165545-d800")?.made.map(\.entry) == oldProfiles,
          "move import: the profiles as 26.11.29 made them still equal the saved receipt's, so Undo takes them back")
    roundTrip(DefaultProfile.store, "default-profile move", count: 1)

    // the flows read them as before
    let sw = SwitchLedger.receipts(profile: "main")
    check(sw.count == 1 && sw[0].steps.map(\.kind) == [.entry, .tasks, .pointer] && sw[0].steps[2].ino == 987_654 && sw[0].tasksMoved == 2
          && sw[0].unfinished && SwitchLedger.receipts().count == 2 && SwitchLedger.receipts(profile: "ff").first?.left?.count == 1,
          "switch: old receipts read by the flow (every step kind, a partly undone one)")
    // the receipts are read once and kept while their file is unchanged: a change saved over one is seen at once (a save
    // replaces the file), and one taken away is gone
    var cx = SwitchReceipt(id: SwitchLedger.receiptID(Date(), "cachex"), profile: "cachex", standby: "k", dataDir: "/x",
                           from: sw[0].from, to: sw[0].to, started: Date())
    try! SwitchLedger.store.save(cx)
    let firstRead = SwitchLedger.receipts(profile: "cachex").first?.linked
    cx.linked = Date(timeIntervalSince1970: 1_700_000_000)
    try! SwitchLedger.store.save(cx)
    let secondRead = SwitchLedger.receipts(profile: "cachex").first?.linked
    try? fm.removeItem(at: SwitchLedger.store.folder(cx.id))
    let heldBefore = SwitchLedger.cachedIDs.contains(cx.id)
    let profileRead = SwitchLedger.receipts(profile: "cachex").isEmpty
    let heldAfter = SwitchLedger.cachedIDs.contains(cx.id)
    check(firstRead == nil && secondRead == cx.linked && profileRead && SwitchLedger.receipts().count == 2,
          "the receipts' cache: a change saved over one is read, one taken away is gone")
    check(heldBefore && !heldAfter && SwitchLedger.cachedIDs.contains(sw[0].id),
          "…and a profile's own read lets go of its receipt taken away, not only the whole list's; other profiles' stay (held before \(heldBefore), after \(heldAfter))")
    let rid = "20261114-170329-3175-studio"
    let rs = SessionsRestore.load(rid)
    check(rs?.steps.count == 22 && rs?.steps.allSatisfy { $0.done && $0.settled } == true && rs?.importedFrom == "resume move.dmg"
          && rs?.entriesAdded == 3 && SessionsRestore.headers().map(\.id) == [rid] && SessionsRestore.unfinished().isEmpty,
          "restore: the old journal folds into its 22 steps, done and settled")
    check(SessionsRepoint.store.list().first?.sessions.isEmpty == false && SessionsRepoint.store.list().first?.steps.isEmpty == false, "re-point: read with its sessions and steps")
    check(SideFiles.waiting(profile: "main").first?.trust.first?.allowedTools == ["Read"], "side files: the waiting session read by the flow")
    check(DefaultProfile.all().first?.oldHandled == "standby" && DefaultProfile.unfinished(involving: "home") == nil, "default-profile move: read by the flow")

    // the journal: lines Journal appends are read by the restore's fold (as 26.11.29 reads them), after the old ones
    struct Line: Codable { var op: String; var kind: String?; var path: String; var sha: String?; var bytes: Int64? }
    let first = rs?.steps.first?.path ?? ""
    if let j = SessionsRestore.store.journal(rid, of: Line.self) {
        j.add(Line(op: "intent", kind: "file", path: first + "-new", sha: "ab", bytes: 2), sync: true)
        j.add(Line(op: "done", kind: nil, path: first + "-new", sha: nil, bytes: nil), sync: false)
    }
    let after = SessionsRestore.load(rid)
    check(after?.steps.count == 23 && after?.steps.last?.path == first + "-new" && after?.steps.last?.done == true && after?.steps.last?.kind == .file,
          "journal: new lines appended after the old ones, folded the same way")
    let lines = (try? String(contentsOf: SessionsRestore.store.folder(rid).appendingPathComponent("journal.jsonl"), encoding: .utf8))?.split(separator: "\n") ?? []
    check(lines.count == 68 && mode(SessionsRestore.store.folder(rid).appendingPathComponent("journal.jsonl")) != -1, "journal: one line per event (\(lines.count))")
    for k in kinds { try? fm.removeItem(at: Store.folder.appendingPathComponent(k)) }
    DefaultProfile.forgetCache()
}

// ============ 15b. receipts started in one second go in the order they were made (ReceiptOrder), old ones as before ============
// A receipt's date is saved to the whole second: the store's `firstSavedNs` decides between two of one second, never the
// random part of their names (each id below is chosen so the names' order is another than the order they were made in).
do {
    let kinds = ["switches", "restores", "repoints"]
    for k in kinds { try? fm.removeItem(at: Store.folder.appendingPathComponent(k)) }
    let t = t0                                                     // a whole second: what every receipt reads back
    let plain = JSONDecoder(); plain.dateDecodingStrategy = .iso8601       // what an older cl_audit reads with
    func text(_ u: URL) -> String { (try? String(contentsOf: u, encoding: .utf8)) ?? "" }
    func repoint(_ id: String, _ profile: String, started: Date = t0) -> SessionsRepoint.Receipt {
        var r = SessionsRepoint.Receipt(id: id, profile: profile, codeDir: "/c", dataDir: "/d", restore: nil, started: started)
        r.finished = started
        r.sessions = [SessionsRepoint.Done(session: "s-\(id.suffix(4))", title: nil, from: "/a", to: "/b")]
        return r
    }
    let rp = SessionsRepoint.store

    // three re-points of one profile in one second: the Sessions page's Undo (SessionsRepoint.last) is the third
    let a = "20270101-000000-ffff-ord", b = "20270101-000000-0000-ord", c = "20270101-000000-8888-ord"
    for id in [a, b, c] { try! rp.save(repoint(id, "ord")) }
    check(SessionsRepoint.last(profile: "ord")?.id == c && rp.list { $0.hasSuffix("-ord") }.map(\.id) == [c, b, a],
          "one second: the last re-point is the one made last, the list in the order made (\(rp.list { $0.hasSuffix("-ord") }.map(\.id)))")
    // saved again (a step, Undo): the order stays the one they were made in, not their last save
    var ra = rp.load(a)!; ra.problems = ["x"]; try! rp.save(ra)
    let keyA = text(rp.url(a)).components(separatedBy: "\"firstSavedNs\" : ").dropFirst().first?.prefix(while: \.isNumber) ?? ""
    try! rp.save(ra)
    check(rp.list { $0.hasSuffix("-ord") }.map(\.id) == [c, b, a] && SessionsRepoint.last(profile: "ord")?.id == c && keyA.count >= 18
          && text(rp.url(a)).contains("\"firstSavedNs\" : \(keyA)"), "saved again: the order made, its firstSavedNs carried over (\(keyA))")
    // an older cl_audit reads it: its own decoder, dates to the whole second, the extra key skipped
    let old = (try? Data(contentsOf: rp.url(c))).flatMap { try? plain.decode(SessionsRepoint.Receipt.self, from: $0) }
    check(old == repoint(c, "ord") && text(rp.url(c)).contains("\"started\" : \"\(ISO8601DateFormatter().string(from: t))\""),
          "a new receipt decodes with a plain .iso8601 JSONDecoder (an older cl_audit), its date as before")
    // every run, not by luck: twenty rounds of three with random names, each in the order made
    var rounds = 0
    for n in 0..<20 {
        var ids: [String] = []
        while ids.count < 3 { let id = SwitchLedger.receiptID(t, "rnd\(n)"); if !ids.contains(id) { ids.append(id) } }
        for id in ids { try! rp.save(repoint(id, "rnd\(n)")) }
        if rp.list { $0.hasSuffix("-rnd\(n)") }.map(\.id) == ids.reversed() && SessionsRepoint.last(profile: "rnd\(n)")?.id == ids[2] { rounds += 1 }
    }
    check(rounds == 20, "twenty rounds of three in one second, random names: each in the order made (\(rounds) of 20)")
    var strictly = true, last: Int64 = 0
    for _ in 0..<10_000 { let v = ReceiptOrder.next(); if v <= last { strictly = false }; last = v }
    check(strictly, "ReceiptOrder: strictly increasing within the process")

    // switches (the cached list) and restores (the headers, and with their journals) alike
    let seat = SeatID(account: "acc-1", organization: "")
    let s1 = "20270101-000000-ffff-ordsw", s2 = "20270101-000000-0000-ordsw"
    for id in [s1, s2] { try! SwitchLedger.store.save(SwitchReceipt(id: id, profile: "ordsw", standby: "k", dataDir: "/x", from: seat, to: seat, started: t)) }
    check(SwitchLedger.receipts(profile: "ordsw").map(\.id) == [s2, s1] && SwitchLedger.receipts(profile: "ordsw").first?.id == s2,
          "switches in one second: the newest is the one made last (also read again from the cache)")
    let e1 = "20270101-000000-ffff-ordrs", e2 = "20270101-000000-0000-ordrs"
    for id in [e1, e2] {
        try! SessionsRestore.store.save(SessionsRestore.Receipt(id: id, profile: "ordrs", dataDir: "/d", codeDir: "/c", backup: "20270101-000000-aaaa",
                                                                backupPlace: "/b", target: nil, started: t))
    }
    check(SessionsRestore.receipts().map(\.id) == [e2, e1] && SessionsRestore.headers().map(\.id) == [e2, e1],
          "restores in one second: the newest is the one made last, in receipts() and headers()")

    // old receipts (no firstSavedNs: what earlier versions wrote) load and sort as before, and mixed with new ones
    func writeOld(_ r: SessionsRepoint.Receipt) {
        try! fm.createDirectory(at: rp.folder(r.id), withIntermediateDirectories: true)
        try! rp.encoded(r).write(to: rp.url(r.id))
    }
    let o1 = "20270101-000000-1111-mix", o2 = "20270101-000000-eeee-mix", oLater = "20270101-000001-0000-mix", n1 = "20270101-000000-0000-mix"
    writeOld(repoint(o1, "mix")); writeOld(repoint(o2, "mix")); writeOld(repoint(oLater, "mix", started: t.addingTimeInterval(1)))
    try! rp.save(repoint(n1, "mix"))
    check(!text(rp.url(o1)).contains("firstSavedNs") && text(rp.url(n1)).contains("firstSavedNs"), "an old receipt has no firstSavedNs, a new one has")
    check(rp.list { $0.hasSuffix("-mix") }.map(\.id) == [oLater, n1, o2, o1] && SessionsRepoint.last(profile: "mix")?.id == oLater,
          "mixed: a later second first, then in one second the new one before the old ones, the old ones by name (\(rp.list { $0.hasSuffix("-mix") }.map(\.id)))")
    // an old one saved by this version stays as the old version left it (byte for byte), so its place doesn't change
    let before = try? Data(contentsOf: rp.url(o1))
    try! rp.save(rp.load(o1)!)
    check((try? Data(contentsOf: rp.url(o1))) == before && rp.list { $0.hasSuffix("-mix") }.map(\.id) == [oLater, n1, o2, o1],
          "an old receipt saved again: the same bytes, the same place")
    // an older cl_audit saves a new receipt again (dropping the key): it still reads, sorts with the old ones, and this version
    // doesn't make up a new firstSavedNs for it (it would jump ahead of ones made after it)
    writeOld(rp.load(a)!)
    check(rp.load(a) != nil && rp.list { $0.hasSuffix("-ord") }.map(\.id) == [c, b, a], "a new receipt an older version saved again: still read, in place")
    try! rp.save(rp.load(a)!)
    check(!text(rp.url(a)).contains("firstSavedNs") && rp.list { $0.hasSuffix("-ord") }.map(\.id) == [c, b, a], "…and saved by this version: no new firstSavedNs")
    writeOld(rp.load(c)!)
    check(rp.list { $0.hasSuffix("-ord") }.map(\.id) == [b, a, c] && SessionsRepoint.last(profile: "ord")?.id == b,
          "the newest one saved again by an older version: sorted with the old ones of its second, by name (sane, every run)")

    // a flat store (default-profile moves) alike
    struct T: StoredReceipt { var id: String; var started: Date }
    let flat = ReceiptStore<T>(root: URL(fileURLWithPath: home + "/order-flat"), layout: .flat)
    try? fm.removeItem(at: flat.root)
    for id in ["f9", "f1", "f5"] { try! flat.save(T(id: id, started: t)) }
    check(flat.list().map(\.id) == ["f5", "f1", "f9"], "a flat store: one second, the order made (\(flat.list().map(\.id)))")
    try? fm.removeItem(at: flat.root)

    // the default-profile moves' own list (UUID names: their order said nothing) goes by the order made too: the standing
    // move is the last made, the open one looked at first is the newest (the records kept aside and put back after)
    let movesAside = URL(fileURLWithPath: home + "/order-moves-aside")
    try? fm.removeItem(at: movesAside)
    let hadMoves = (try? fm.moveItem(at: DefaultProfile.folder, to: movesAside)) != nil
    func mv(_ id: String) -> DefaultProfile.Record {
        DefaultProfile.Record(id: id, kind: .otherFolder, profile: "ordp", oldProfile: "ordo", created: true, backup: "b-\(id)",
                              backupPlace: "/x", started: t, receipt: "r-\(id)")
    }
    for id in ["ffffffff-1111-4222-8333-444444444444", "aaaaaaaa-1111-4222-8333-444444444444", "cccccccc-1111-4222-8333-444444444444"] {
        DefaultProfile.save(mv(id))
    }
    DefaultProfile.forgetCache()
    check(DefaultProfile.all().map(\.id.first) == ["f", "a", "c"] && DefaultProfile.standing(profile: "ordp")?.id.first == "c"
          && DefaultProfile.unfinished(involving: "ordp")?.id.first == "c",
          "default-profile moves of one second: all() oldest first in the order made, standing and unfinished the last made (\(DefaultProfile.all().map(\.id.first)))")
    try? fm.removeItem(at: DefaultProfile.folder)
    if hadMoves { try? fm.moveItem(at: movesAside, to: DefaultProfile.folder) }
    DefaultProfile.forgetCache()
    for k in kinds { try? fm.removeItem(at: Store.folder.appendingPathComponent(k)) }
}

// ============ 16. SafeFiles: create-only writes and the one lock ============
do {
    let dir = home + "/safefiles"
    try? fm.removeItem(atPath: dir)
    try! fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let target = dir + "/a.json"
    check(CreateOnly.write(Data("1".utf8), as: target, temp: dir + "/.a.tmp", sync: true) == .created && fm.contents(atPath: target) == Data("1".utf8),
          "create-only: a new file is made")
    check(CreateOnly.write(Data("2".utf8), as: target, temp: dir + "/.a.tmp", sync: false) == .exists && fm.contents(atPath: target) == Data("1".utf8),
          "create-only: never over a file that is there")
    check(((try? fm.contentsOfDirectory(atPath: dir)) ?? []) == ["a.json"], "create-only: no temp file left")
    symlink(dir + "/elsewhere", dir + "/link.json")
    check(CreateOnly.write(Data("3".utf8), as: dir + "/link.json", temp: dir + "/.l.tmp", sync: false) == .exists && !fm.fileExists(atPath: dir + "/elsewhere"),
          "create-only: never through a link")
    check(CreateOnly.open(dir + "/link.json") < 0 && CreateOnly.open(target) < 0, "create-only open: a link or a name that is there is refused")
    let mine = CreateOnly.open(dir + "/b", mode: 0o600)
    var st = stat(); fstat(mine, &st); close(mine)
    check(mine >= 0 && (st.st_mode & 0o777) == 0o600, "create-only open: owner only")
    check(CreateOnly.rename(dir + "/b", to: target) == false && CreateOnly.rename(dir + "/b", to: dir + "/c") && fm.fileExists(atPath: dir + "/c"),
          "rename: only where nothing is")
    let pfd = open(dir, O_RDONLY | O_DIRECTORY)
    fm.createFile(atPath: dir + "/.w-1.tmp", contents: Data())
    CreateOnly.sweep(pfd, names: (try? fm.contentsOfDirectory(atPath: dir)) ?? [], prefix: ".w-")
    close(pfd)
    check(!fm.fileExists(atPath: dir + "/.w-1.tmp") && fm.fileExists(atPath: target), "sweep: only the writer's own temp names")

    // the lock: one holder in this process, a second take refused until it is released; the other tool's lock too
    let lock = FlowLock(path: dir + "/locks/.lock", other: dir + "/other/lock")
    let held = try? lock.take()
    var second: FlowLock.Busy?
    do { _ = try lock.take() } catch let b as FlowLock.Busy { second = b } catch {}
    check(held != nil && second == .held, "lock: a second take is refused while one holds it")
    let otherFD = open(dir + "/other/lock", O_RDWR)
    check(flock(otherFD, LOCK_EX | LOCK_NB) != 0, "lock: the other tool's lock file is held (flock)")
    held?.release()
    check(flock(otherFD, LOCK_EX | LOCK_NB) == 0, "lock: released with it")
    var third: FlowLock.Busy?
    do { _ = try lock.take() } catch let b as FlowLock.Busy { third = b } catch {}
    check(third == .otherHeld, "lock: the other tool holding its lock refuses the take (\(String(describing: third)))")
    flock(otherFD, LOCK_UN); close(otherFD)
    if let again = try? lock.take() { again.release(); check(true, "lock: free again") } else { check(false, "lock: free again") }
    // cl_audit's lock keeps its paths: switches/.lock and claude-transplant's lock
    check(Flows.lock.path == SwitchLedger.root.appendingPathComponent(".lock").path
          && Flows.lock.other == expand("~/Library/Application Support/claude-transplant/lock"), "cl_audit's lock: the same two files as before")
    // another process (claude-transplant takes its lock with /usr/bin/lockf, a flock) can't take the other lock while it is held
    if let held2 = try? lock.take() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/lockf")
        p.arguments = ["-t", "0", dir + "/other/lock", "/usr/bin/true"]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try? p.run(); p.waitUntilExit()
        held2.release()
        check(p.terminationStatus != 0, "lock: another process's lockf on the other lock is refused while it is held (\(p.terminationStatus))")
    } else { check(false, "lock: taken for the second-process check") }
    // a lock file that can't be opened (a folder stands there): .unopenable, and the other tool's: .otherUnopenable
    try? fm.createDirectory(atPath: dir + "/bad/.lock", withIntermediateDirectories: true)
    var bad: FlowLock.Busy?
    do { try FlowLock(path: dir + "/bad/.lock").take().release() } catch let b as FlowLock.Busy { bad = b } catch {}
    try? fm.createDirectory(atPath: dir + "/bad/other", withIntermediateDirectories: true)
    var badOther: FlowLock.Busy?
    do { try FlowLock(path: dir + "/bad/own", other: dir + "/bad/other").take().release() } catch let b as FlowLock.Busy { badOther = b } catch {}
    check(bad == .unopenable && badOther == .otherUnopenable, "lock: a lock file that can't be opened is said so (\(String(describing: bad)), \(String(describing: badOther)))")
    if let again = try? FlowLock(path: dir + "/bad/own").take() { again.release(); check(true, "lock: its own lock let go after the other one failed") }
    else { check(false, "lock: its own lock let go after the other one failed") }

    // the journal: a last line cut short (a crash mid-write) or broken is skipped; the lines before it are read
    struct Ev: Codable, Equatable { var op: String; var path: String }
    let jurl = URL(fileURLWithPath: dir + "/journal.jsonl")
    if let j = Journal<Ev>(jurl) { j.add(Ev(op: "intent", path: "/a"), sync: true); j.add(Ev(op: "done", path: "/a"), sync: false) }
    if let h = FileHandle(forWritingAtPath: jurl.path) { h.seekToEndOfFile(); h.write(Data(#"{"op":"intent","pa"#.utf8)); h.closeFile() }
    check(Journal<Ev>.events(jurl) == [Ev(op: "intent", path: "/a"), Ev(op: "done", path: "/a")], "journal: a truncated last line is skipped")
    if let h = FileHandle(forWritingAtPath: jurl.path) { h.seekToEndOfFile(); h.write(Data("\n\u{0}garbage\n".utf8)); h.closeFile() }
    check(Journal<Ev>.events(jurl)?.count == 2, "journal: a broken line is skipped")
    check(Journal<Ev>.events(URL(fileURLWithPath: dir + "/none.jsonl")) == nil, "journal: none there: nil")
    symlink(jurl.path, dir + "/jlink.jsonl")
    check(Journal<Ev>(URL(fileURLWithPath: dir + "/jlink.jsonl")) == nil, "journal: never opened through a link")

    // bounded reads: a link or a FIFO is refused at once, by readPlain and by a store's capped load
    struct T: StoredReceipt { var id: String; var started: Date }
    let rs = ReceiptStore<T>(root: URL(fileURLWithPath: dir + "/r"), layout: .folders(file: "receipt.json"), readCap: 1 << 20,
                             validID: SessionsRestore.validReceiptID, idMustMatch: true)
    let good = "20270101-000000-aaaa-x", linked = "20270101-000000-bbbb-x", fifo = "20270101-000000-cccc-x"
    try? rs.save(T(id: good, started: t0))
    try? fm.createDirectory(at: rs.folder(linked), withIntermediateDirectories: true)
    try? fm.createDirectory(at: rs.folder(fifo), withIntermediateDirectories: true)
    symlink(rs.url(good).path, rs.url(linked).path)
    mkfifo(rs.url(fifo).path, 0o600)
    let t1 = Date()
    check(rs.load(good)?.id == good && rs.load(linked) == nil && rs.load(fifo) == nil, "store: a capped load refuses a link and a FIFO")
    check(SafeFiles.readPlain(rs.url(good).path, max: 1 << 20) != nil && SafeFiles.readPlain(rs.url(linked).path, max: 1 << 20) == nil
          && SafeFiles.readPlain(rs.url(fifo).path, max: 1 << 20) == nil && SafeFiles.readPlain(rs.url(good).path, max: 2) == nil
          && Date().timeIntervalSince(t1) < 2, "readPlain: a link, a FIFO and a file over the cap are refused, at once")
    // a "../" id is no receipt id: never read, whatever is there
    try? fm.createDirectory(atPath: dir + "/elsewhere/\(good)", withIntermediateDirectories: true)
    try? fm.copyItem(atPath: rs.url(good).path, toPath: dir + "/elsewhere/\(good)/receipt.json")
    check(rs.load("../elsewhere/\(good)") == nil && SessionsRestore.store.load("../restores/x") == nil && SessionsRepoint.store.load("../x") == nil
          && SideFiles.store.load("..") == nil && SessionsMove.store.load("../moves") == nil, "store: a \"../\" id is refused")
    try? fm.removeItem(atPath: dir)
}

// ============ 17. TaskRegistry: the task file's one owner (the twin rule, the same bytes, compare-and-swap) ============
do {
    let dir = home + "/tasks-registry"
    try? fm.removeItem(atPath: dir)
    let src = dir + "/src", dst = dir + "/dst"
    try? fm.createDirectory(atPath: src, withIntermediateDirectories: true)
    try? fm.createDirectory(atPath: dst, withIntermediateDirectories: true)
    let a: [String: Any] = ["id": "nightly-digest", "cronExpression": "0 3 * * *", "displayName": "Nightly / digest", "enabled": true]
    let b: [String: Any] = ["id": "weekly-report", "cronExpression": "0 9 * * 1", "enabled": true]
    let c: [String: Any] = ["id": "kept-here", "cronExpression": "*/10 * * * *", "enabled": false]
    let srcJSON: [String: Any] = ["scheduledTasks": [a, b], "recordedSkips": ["nightly-digest": 2, "other": 1], "runRetries": ["weekly-report": 1]]
    let dstJSON: [String: Any] = ["scheduledTasks": [c, a], "recordedSkips": ["nightly-digest": 2]]
    let srcBytes = try! JSONSerialization.data(withJSONObject: srcJSON), dstBytes = try! JSONSerialization.data(withJSONObject: dstJSON)
    fm.createFile(atPath: TaskRegistry.path(src), contents: srcBytes)
    fm.createFile(atPath: TaskRegistry.path(dst), contents: dstBytes)

    // the twin rule, as the switch said it (SwitchEngine.taskProblem forwards to it)
    check(TaskRegistry.twinProblem(source: src, target: dst) == nil && SwitchEngine.taskProblem(source: src, target: dst) == nil,
          "the same task under the same id, with the same state: no twin problem")
    var other = dstJSON; other["scheduledTasks"] = [c, ["id": "nightly-digest", "cronExpression": "0 4 * * *", "enabled": true]]
    try? fm.createDirectory(atPath: dir + "/twin", withIntermediateDirectories: true)
    fm.createFile(atPath: TaskRegistry.path(dir + "/twin"), contents: try! JSONSerialization.data(withJSONObject: other))
    check(TaskRegistry.twinProblem(source: src, target: dir + "/twin") == "the new account has a task with the same id and other settings",
          "a differing twin is refused")

    // the joined files: the very bytes the switch wrote before TaskRegistry (its algorithm, kept here as it was)
    func before(_ source: [String: Any], _ target: [String: Any]) -> (Data, Data, Int) {
        var source = source, target = target
        let moving = source["scheduledTasks"] as? [[String: Any]] ?? []
        let movingIDs = moving.compactMap { $0["id"] as? String }
        var have = target["scheduledTasks"] as? [[String: Any]] ?? []
        let ids = Set(have.compactMap { $0["id"] as? String })
        have += moving.filter { ($0["id"] as? String).map { !ids.contains($0) } ?? true }
        target["scheduledTasks"] = have
        source["scheduledTasks"] = [[String: Any]]()
        for key in ["recordedSkips", "runRetries"] {
            guard var s = source[key] as? [String: Any] else { continue }
            var t = target[key] as? [String: Any] ?? [:]
            for id in movingIDs { if let v = s.removeValue(forKey: id) { t[id] = v } }
            source[key] = s; target[key] = t
        }
        return (try! JSONSerialization.data(withJSONObject: source, options: [.withoutEscapingSlashes]),
                try! JSONSerialization.data(withJSONObject: target, options: [.withoutEscapingSlashes]), movingIDs.count)
    }
    // compared as parsed JSON: a dictionary's key order isn't fixed from one run to the next, so the bytes may differ in order
    func sameJSON(_ a: Data?, _ b: Data?) -> Bool {
        guard let a, let b, let x = try? JSONSerialization.jsonObject(with: a), let y = try? JSONSerialization.jsonObject(with: b) else { return false }
        return (x as AnyObject).isEqual(y)
    }
    func unescaped(_ d: Data?) -> Bool { d.map { !String(decoding: $0, as: UTF8.self).contains("\\/") } ?? false }
    let old = before(srcJSON, dstJSON)
    let j = TaskRegistry.joined(source: srcJSON, target: dstJSON)
    let js = try? TaskRegistry.encode(j.source), jt = try? TaskRegistry.encode(j.target)
    check(sameJSON(js, old.0) && sameJSON(jt, old.1) && j.moved.count == old.2 && unescaped(js) && unescaped(jt),
          "the joined files are what the switch wrote before (the same JSON, slashes unescaped, state with its tasks)")
    let none = before(srcJSON, ["scheduledTasks": [[String: Any]]()])
    let jn = TaskRegistry.joined(source: srcJSON, target: ["scheduledTasks": [[String: Any]]()])
    let jnt = try? TaskRegistry.encode(jn.target)
    check(sameJSON(jnt, none.1) && unescaped(jnt), "…and into an account with no task file")
    let base = Data(#"{"scheduledTasks":[],"version":2}"#.utf8)
    let pausedOld = try! JSONSerialization.data(withJSONObject: ["scheduledTasks": [a, b].map { t -> [String: Any] in var t = t; t["enabled"] = false; return t },
                                                                 "version": 2], options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    check(TaskRegistry.paused(base: base, tasks: [a, b]) == pausedOld && SessionsRestore.pausedTasks(base: base, tasks: [a, b]) == pausedOld,
          "restore's paused file: the same bytes as before")
    check(TaskRegistry.taskList(srcBytes).count == 2 && SessionsRestore.taskList(srcBytes).count == 2 && TaskRegistry.ids(in: dst) == ["kept-here", "nightly-digest"]
          && TaskRegistry.tasks(in: src).count == 2 && SwitchEngine.tasks(in: src).count == 2, "reading: the list, the ids, the tasks")

    // compare-and-swap: written only while the file is exactly as it was read
    let next = try! TaskRegistry.encode(j.target)
    check(TaskRegistry.swap(next, at: TaskRegistry.path(dst), expected: srcBytes) == .changed && fm.contents(atPath: TaskRegistry.path(dst)) == dstBytes,
          "a file that isn't as it was read: .changed, nothing written")
    check(TaskRegistry.swap(next, at: TaskRegistry.path(dst), expected: dstBytes) == .written && fm.contents(atPath: TaskRegistry.path(dst)) == next,
          "as it was read: written")
    let mode = ((try? fm.attributesOfItem(atPath: TaskRegistry.path(dst)))?[.posixPermissions] as? NSNumber)?.intValue
    check(mode == 0o644, "written over: the file's own mode kept (\(String(mode ?? 0, radix: 8)))")
    let tight = dir + "/tight"
    try? fm.createDirectory(atPath: tight, withIntermediateDirectories: true)
    fm.createFile(atPath: TaskRegistry.path(tight), contents: dstBytes, attributes: [.posixPermissions: 0o600])
    let tightOK = TaskRegistry.swap(next, at: TaskRegistry.path(tight), expected: dstBytes) == .written
    let tightMode = ((try? fm.attributesOfItem(atPath: TaskRegistry.path(tight)))?[.posixPermissions] as? NSNumber)?.intValue
    check(tightOK && tightMode == 0o600, "a 0600 task file stays 0600 (\(String(tightMode ?? 0, radix: 8)))")
    // a temp an earlier stop left beside the file is swept
    fm.createFile(atPath: tight + "/" + TaskRegistry.tempPrefix + "stale.tmp", contents: Data("x".utf8))
    fm.createFile(atPath: tight + "/local_keep.json", contents: Data("{}".utf8))
    TaskRegistry.sweep(tight)
    check(!fm.fileExists(atPath: tight + "/" + TaskRegistry.tempPrefix + "stale.tmp") && fm.fileExists(atPath: tight + "/local_keep.json")
          && TaskRegistry.exists(tight), "sweep: a leftover temp goes, nothing else")
    let fresh = dir + "/fresh"
    try? fm.createDirectory(atPath: fresh, withIntermediateDirectories: true)
    check(TaskRegistry.swap(next, at: TaskRegistry.path(fresh), expected: dstBytes) == .changed && !TaskRegistry.exists(fresh),
          "none there, but one was expected: .changed, nothing made")
    check(TaskRegistry.swap(next, at: TaskRegistry.path(fresh), expected: nil) == .written && fm.contents(atPath: TaskRegistry.path(fresh)) == next,
          "none there and none expected: made")
    check(TaskRegistry.swap(next, at: TaskRegistry.path(fresh), expected: nil) == .changed, "made since (one there, none expected): .changed")
    // never through a link, and nothing else than a plain file is swapped
    let linkDir = dir + "/link"
    try? fm.createDirectory(atPath: linkDir, withIntermediateDirectories: true)
    fm.createFile(atPath: dir + "/elsewhere.json", contents: dstBytes)
    symlink(dir + "/elsewhere.json", TaskRegistry.path(linkDir))
    if case .failed = TaskRegistry.swap(next, at: TaskRegistry.path(linkDir), expected: dstBytes) {
        check(fm.contents(atPath: dir + "/elsewhere.json") == dstBytes, "a link at the name: refused, the file it points to untouched")
    } else { check(false, "a link at the name: refused") }
    let fifoDir = dir + "/fifo"
    try? fm.createDirectory(atPath: fifoDir, withIntermediateDirectories: true)
    mkfifo(TaskRegistry.path(fifoDir), 0o600)
    let t1 = Date()
    if case .failed = TaskRegistry.swap(next, at: TaskRegistry.path(fifoDir), expected: nil) { check(Date().timeIntervalSince(t1) < 2, "a FIFO at the name: refused at once") }
    else { check(false, "a FIFO at the name: refused") }
    // taken away only while unchanged
    check(TaskRegistry.remove(at: TaskRegistry.path(fresh), expected: dstBytes) == .changed && TaskRegistry.exists(fresh), "remove: not as expected, kept")
    check(TaskRegistry.remove(at: TaskRegistry.path(fresh), expected: next) == .written && !TaskRegistry.exists(fresh), "remove: as expected, gone")
    // no temp file is left behind
    let leftovers = ((try? fm.subpathsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".tmp") }
    check(leftovers.isEmpty, "no temp file left: \(leftovers)")
    try? fm.removeItem(atPath: dir)
}

// ============ 18. SessionTransfer: the sessions moved between two accounts' folders, on ClaudeFiles' one lister ============
do {
    struct Record: TransferRecord { var steps: [TransferStep] = []; var problems: [String] = []; var tasksMoved: Int? = nil }
    let base = home + "/transfer"
    try? fm.removeItem(atPath: base)
    let s = SessionTransfer.Scopes(dataDir: base + "/data", codeDir: base + "/code",
                                   from: SeatID(account: uuid(201), organization: uuid(301)), to: SeatID(account: uuid(202), organization: uuid(302)))
    try? fm.createDirectory(atPath: s.sourceDir, withIntermediateDirectories: true)
    try? fm.createDirectory(atPath: s.targetDir, withIntermediateDirectories: true)
    try? fm.createDirectory(atPath: base + "/code/projects", withIntermediateDirectories: true)
    func entry(_ n: Int) -> String { "local_\(uuid(n)).json" }
    for n in 1...4 { put(s.sourceDir + "/" + entry(n), #"{"sessionId":"local_\#(uuid(n))","cliSessionId":"cli-\#(n)"}"#) }
    put(s.targetDir + "/" + entry(2), #"{"sessionId":"already"}"#)                      // the target has that id
    put(s.targetDir + "/deleted_\(uuid(3))", "")                                        // the target deleted that one
    // odd names: not ClaudeFiles' entries, never listed, moved or held
    put(s.sourceDir + "/local_notanid.json", "{}")
    mkfifo(s.sourceDir + "/" + entry(5), 0o600)
    put(base + "/elsewhere.json", "{}")
    symlink(base + "/elsewhere.json", s.sourceDir + "/" + entry(6))
    check(SessionTransfer.entries(s) == (1...4).map(entry), "the source's entries: ClaudeFiles' lister (a non-id name, a FIFO and a link left out): \(SessionTransfer.entries(s))")
    check(SessionTransfer.hasAnything(s), "something to move")
    // ...but counted, so the plan and its done line say what stayed behind
    let odd = SessionTransfer.odd(s)
    check(odd.map(\.rawValue).sorted() == ["link", "notAFile", "unknownName"], "the odd names counted, by kind: \(odd)")
    check(SwitchRunner.leftWords(odd, old: "ann") == "Left with ann: 3 files named like a Code-tab session that aren't one (a link, a file not named by an id, something that isn't a file).",
          "the left-in-place line: \(SwitchRunner.leftWords(odd, old: "ann") ?? "nil")")
    check(SwitchRunner.leftWords([.link], old: "ann") == "Left with ann: 1 file named like a Code-tab session that isn't one (a link).", "one left in place")
    check(SwitchRunner.leftWords([.unknownName, .unknownName], old: "ann") == "Left with ann: 2 files named like a Code-tab session that aren't one (2 files not named by an id).", "two of a kind")
    check(SwitchRunner.leftWords([], old: "ann") == nil, "none left: no line")
    check(SwitchRunner.leftWords([.link], old: "ann", before: true) == "Will stay with ann: 1 file named like a Code-tab session that isn't one (a link).", "before Switch: the future tense")

    // sorted: one moves, one is the target's already, one the target deleted, one a running Claude Code owns (by its cli id)
    let sorted = SessionTransfer.sort(s, owned: ["cli-4"])
    check(sorted.move == [entry(1)] && sorted.already == [entry(2)] && sorted.deleted == [entry(3)] && sorted.held == [entry(4)]
          && sorted.tasks == 0 && sorted.taskStay == nil, "sorted: move, already, deleted, held (\(sorted))")
    check(SessionTransfer.ownedBy([uuid(1).lowercased()], entry: Data("{}".utf8), name: entry(1)), "owned by its own id too")

    // moved: placed, checked, its original parked; written down step by step through the caller's save
    var r = Record(), saves = 0
    let work = URL(fileURLWithPath: base + "/work")
    try? fm.createDirectory(at: work.appendingPathComponent("parked"), withIntermediateDirectories: true)
    do {
        try SessionTransfer.move(s, entries: sorted.move, tasks: 0, record: &r, work: work, windowClosed: { true }, save: { _ in saves += 1 })
    } catch { check(false, "move: \(error)") }
    let placed = s.targetDir + "/" + entry(1)
    check(fm.fileExists(atPath: placed) && !fm.fileExists(atPath: s.sourceDir + "/" + entry(1))
          && fm.fileExists(atPath: work.appendingPathComponent("parked/" + entry(1)).path), "moved: placed in the target, its original parked")
    check(r.steps.count == 1 && r.steps[0].kind == .entry && r.steps[0].done && r.steps[0].path == placed && saves >= 2,
          "one step, written down before and after (\(saves) saves)")
    check(fm.fileExists(atPath: s.sourceDir + "/" + entry(4)) && fm.fileExists(atPath: s.sourceDir + "/local_notanid.json"), "the held one and the odd name stay")

    // the window opening stops it before the next step
    var r2 = Record()
    do { try SessionTransfer.move(s, entries: [entry(3)], tasks: 0, record: &r2, work: work, windowClosed: { false }, save: { _ in }) ; check(false, "window open: stopped") }
    catch { check("\(error)" == "\(SwitchError.windowOpen)" && r2.steps.isEmpty && fm.fileExists(atPath: s.sourceDir + "/" + entry(3)), "the window open: nothing moved") }

    // put back: the placed copy goes, the original comes back
    var left: [String] = []
    for step in r.steps.reversed() { if let n = (try? SessionTransfer.undo(step, record: &r)) ?? nil { left.append(n) } }
    check(left.isEmpty && !fm.fileExists(atPath: placed) && fm.fileExists(atPath: s.sourceDir + "/" + entry(1)), "undone: the session back in the source")
    // a placed copy changed since is left as it is
    var r3 = Record()
    try? SessionTransfer.move(s, entries: [entry(1)], tasks: 0, record: &r3, work: work, windowClosed: { true }, save: { _ in })
    put(placed, #"{"changed":true}"#)
    let stays = (try? SessionTransfer.undo(r3.steps[0], record: &r3)) ?? nil
    check(stays == entry(1) && r3.problems.contains { $0.contains("changed since") }, "a placed copy changed since: left as it is, said so")

    // a link inside the folders: refused before anything
    let linked = SessionTransfer.Scopes(dataDir: base + "/data2", codeDir: base + "/code", from: s.from, to: s.to)
    try? fm.createDirectory(atPath: base + "/data2/claude-code-sessions", withIntermediateDirectories: true)
    symlink(base + "/data/claude-code-sessions/" + uuid(201), base + "/data2/claude-code-sessions/" + uuid(201))
    check(SessionTransfer.linkProblem(linked)?.contains("isn't a plain folder") == true && SessionTransfer.linkProblem(s) == nil,
          "a link inside the folders: refused, said so; plain folders: fine")
    try? fm.removeItem(atPath: base)
}

// ============ 19. shared seats (FolderRules.seatSharers): who else has an account, in use or standing by; a note, never a block ============
do {
    let u5 = seat(5, "ultra-5@example.com")
    let none: (String) -> Seat? = { _ in nil }
    let main = profile("main", "~/.claude-nmain", u4)
    let work = profile("work", "~/.claude-nwork", u1, standby: [StandbyAccount(email: u2.email!, seat: u2, id: "s2"),
                                                                StandbyAccount(email: "ULTRA-3@example.com", id: "s3")])
    let list = [main, work]
    func owner(_ s: Seat?, except: String? = nil) -> (String, Bool)? {
        FolderRules.seatSharers(s, among: list, except: except, signedIn: none).first.map { ($0.profile.id, $0.standby) }
    }
    func owner(_ i: AccountIdentity) -> (String, Bool)? { FolderRules.seatSharers(i, among: list, signedIn: none).first.map { ($0.profile.id, $0.standby) } }
    // a standby of another profile: found, as a standby
    check(owner(u2).map { $0 == ("work", true) } == true, "another profile's standby account, by its ids: that profile's, as a standby")
    check(owner(Seat(account: u2.account.uppercased(), organization: u2.organization!.uppercased(), email: nil)).map { $0 == ("work", true) } == true,
          "…its ids in another case: the same account")
    check(owner(AccountIdentity(account: nil, email: "Ultra-2@example.com", organization: u2.organization, source: .verified)).map { $0 == ("work", true) } == true
          && owner(AccountIdentity(account: nil, email: u2.email, organization: uuid(999), source: .verified)) == nil,
          "…by address (any case) and organisation when one side has no id; the same address in another organisation is another account")
    check(owner(u3).map { $0 == ("work", true) } == true && owner(AccountIdentity(account: nil, email: "ultra-3@example.com", organization: nil, source: .guessed)).map { $0 == ("work", true) } == true,
          "a standby entry remembered by its address only: found by the address, for a sign-in and an address typed")
    // the profiles' own accounts as before; a free account allowed
    check(owner(u1).map { $0 == ("work", false) } == true && owner(u4).map { $0 == ("main", false) } == true, "an account in use: its profile's")
    check(owner(u2, except: "work") == nil && owner(u1, except: "work") == nil, "a profile's own accounts are never another's (except)")
    check(owner(u5) == nil && owner(AccountIdentity(account: nil, email: u5.email, organization: nil, source: .guessed)) == nil && owner(nil) == nil,
          "a free account: no owner")
    let fresh = profile("fresh", "~/.claude-nfresh", nil)
    check(FolderRules.seatSharers(u5, among: [fresh], signedIn: { $0 == fresh.configDir ? u5 : nil }).first.map { ($0.profile.id, $0.standby) == ("fresh", false) } == true,
          "not linked yet: the profile whose folder is signed in to it")
    // several profiles: each once, in the file's order; the note names the first and counts the rest
    let third = profile("third", "~/.claude-nthird", u4)
    let both = FolderRules.seatSharers(u4, among: [main, work, third], signedIn: none)
    check(both.map(\.profile.id) == ["main", "third"] && FolderRules.sharedNote(both) == "This account is also in use in “Main” and one other profile.\nAll of these profiles show the same numbers.",
          "two other profiles on one account: both found, the note short: \(FolderRules.sharedNote(both) ?? "none")")
    // the Switch page, before a switch to an account another profile's Claude window is on: the note, then the sidebar
    var winMain = main; winMain.claudeWindow = true
    var mover = profile("mover", "~/.claude-nmover", u5, standby: [StandbyAccount(email: u4.email!, seat: u4, id: "m4")]); mover.claudeWindow = true
    check(SwitchPage.sharedNote(entry: mover, standby: mover.standby[0], among: [winMain, work, mover])
          == "This account is also in use in “Main”.\nBoth profiles show the same numbers.\nThe Claude window of “Main” is on this account too.\nIt shows the same sidebar, so these sessions show there as well.",
          "the Switch page: a switch to Main's account, both with a Claude window: the note and the one sidebar, one thought per line")
    mover.claudeWindow = false
    check(SwitchPage.sharedNote(entry: mover, standby: mover.standby[0], among: [winMain, work, mover]) == "This account is also in use in “Main”.\nBoth profiles show the same numbers."
          && SwitchPage.sharedNote(entry: mover, standby: StandbyAccount(email: u5.email!, seat: seat(9, "ultra-9@example.com"), id: "m9"), among: [winMain, work, mover]) == nil,
          "…without a Claude window of its own: the note alone; an account no other profile has: nothing")
    // the address route: never refused for another profile's account, the muted note instead (no address in it)
    check(NewAccountSetup.addressNote("ULTRA-2@example.com", among: list, signedIn: none) == "This account also stands by in “Work”.",
          "an address typed that is another profile's standby account: the standby note")
    check(NewAccountSetup.addressNote(u4.email!, among: list, signedIn: none) == "This account is also in use in “Main”.\nBoth profiles show the same numbers."
          && NewAccountSetup.addressNote(u5.email!, among: list, signedIn: none) == nil
          && NewAccountSetup.addressProblem(u4.email!) == nil
          && NewAccountSetup.addressProblem("nope") == "That isn't an email address. Leave it empty to pick the account in the browser.", "an account in use: the in-use note, not refused; a free one: nothing")
    // the New profile Account pop-up: the accounts in use, then each standby seat once, labelled "Plan · Name's standby"
    var mainStandby = main; mainStandby.standby = [StandbyAccount(email: u1.email!, seat: u1, id: "m1")]   // Work's in use: shows once, as Work's
    var workPlans = work; workPlans.standby[0].plan = "ultra"
    let rows = NewAccountSetup.otherAccounts(among: [mainStandby, workPlans], plan: { $0.id == "main" ? "Max" : nil }, expected: { _ in nil })
    check(rows.map(\.email) == [u4.email!, u1.email!, u2.email!, "ULTRA-3@example.com"]
          && rows.map { $0.title.components(separatedBy: "   ").last ?? "" } == ["Max · Main's", "Work's", "Ultra · Work's standby", "Work's standby"],
          "New profile's Account pop-up: in use first, then standby with its label, one row per seat: \(rows.map(\.title))")
    // one address, Personal and Team: two seats, two rows
    let personal = Seat(account: uuid(7), organization: uuid(107), email: "ultra-7@example.com")
    let team = Seat(account: uuid(7), organization: uuid(207), email: "ultra-7@example.com")
    let twoOrgs = profile("two", "~/.claude-ntwo", u5, standby: [StandbyAccount(email: personal.email!, seat: personal, id: "p7", plan: "max"),
                                                                StandbyAccount(email: team.email!, seat: team, id: "t7", plan: "team")])
    let orgRows = NewAccountSetup.otherAccounts(among: [twoOrgs], plan: { _ in nil }, expected: { _ in nil })
    check(orgRows.filter { $0.email == personal.email }.count == 2 && Set(orgRows.map(\.title)).count == orgRows.count,
          "Account pop-up: Personal and Team on one address are two rows, told apart: \(orgRows.map(\.title))")
    // an empty address on a seat counts as none: the folder's for the account in use, the entry's own for a standby one
    let blank = profile("blank", "~/.claude-nblank", Seat(account: uuid(8), organization: uuid(108), email: ""),
                        standby: [StandbyAccount(email: "ultra-9@example.com", seat: Seat(account: uuid(9), organization: uuid(109), email: ""), id: "b9")])
    let blankRows = NewAccountSetup.otherAccounts(among: [blank], plan: { _ in nil }, expected: { $0 == "~/.claude-nblank" ? "ultra-8@example.com" : nil })
    check(blankRows.map(\.email) == ["ultra-8@example.com", "ultra-9@example.com"], "Account pop-up: an empty seat address is none: \(blankRows.map(\.email))")
    // a standby account with no seat (remembered by its address only): a row all the same
    let bare = profile("bare", "~/.claude-nbare", nil, standby: [StandbyAccount(email: "ultra-10@example.com", id: "b10")])
    check(NewAccountSetup.otherAccounts(among: [bare], plan: { _ in nil }, expected: { _ in nil }).map(\.email) == ["ultra-10@example.com"],
          "Account pop-up: a standby account with no seat still has its row")
    // addresses hidden: two standby rows of one profile would read the same, so the later one gets a number, no address
    let hiddenRows = NewAccountSetup.otherAccounts(among: [work], plan: { _ in nil }, expected: { _ in nil }, blur: true)
    check(hiddenRows.count == 3 && Set(hiddenRows.map(\.title)).count == 3 && hiddenRows.last?.title.hasSuffix("Work's standby 2") == true
          && !hiddenRows.contains { $0.title.contains("@") },
          "Account pop-up, addresses hidden: same-reading rows are told apart without an address: \(hiddenRows.map(\.title))")
    // the note's address form: no address and no "hidden address" in it, whatever Show emails says (the field above shows it)
    for n in [NewAccountSetup.addressNote(u4.email!, among: list, signedIn: none), NewAccountSetup.addressNote("ULTRA-2@example.com", among: list, signedIn: none)] {
        check(n.map { !$0.contains("@") && !$0.contains("hidden address") && $0.first?.isUppercase == true } == true, "the note names no address in any form: \(n ?? "none")")
    }
    // the sign-in's line on the Checks card (the folder's .claude.json)
    var d = NewAccountDraft(); d.name = "Draft"; d.source = .existing; d.existingDir = "~/.claude-ndraft"
    func signInLines(_ s: Seat) -> [SetupCheck] {
        sign(d.configDir, nil); sign(d.configDir, s)          // a new file each time (the record is read again when it changed)
        return NewAccountSetup.checks(d, accounts: list, runs: [], checked: true).filter { $0.section == .signIn }
    }
    let standbyLines = signInLines(u2), inUseLines = signInLines(u4), freeLines = signInLines(u5)
    check(standbyLines.map(\.state) == [.ok, .note] && standbyLines.last?.text == "This account also stands by in “Work”." && !standbyLines.contains { $0.blocks },
          "signed in to another profile's standby account: signed in, and the muted standby note (a fact: note, not a passed check), nothing blocks: \(standbyLines.map(\.text))")
    check(inUseLines.map(\.state) == [.ok, .note] && inUseLines.last?.text == "This account is also in use in “Main”.\nBoth profiles show the same numbers."
          && freeLines.map(\.state) == [.ok], "another profile's account in use: the muted in-use note (note), no amber, no red; a free one: fine")
    // Finish links the folder's account whoever else has it (shared seats), in use or standing by
    let installs = SettingsModel.applyInstalls
    SettingsModel.applyInstalls = false
    func finished(_ s: Seat, _ name: String) -> AccountEntry? {
        var f = d; f.name = name
        f.connected = true; f.claudeWindow = false          // folders ready: Finish adds only a profile whose folders are there
        sign(f.configDir, nil); sign(f.configDir, s)
        let m = SettingsModel(); m.accounts = list; m.draft = f
        m.finishNew()
        return m.accounts.first { $0.id == f.id }
    }
    let fStandby = finished(u2, "Draft A"), fByAddress = finished(u3, "Draft B"), fFree = finished(u5, "Draft C")
    check(fStandby?.seat.map { $0.same(u2) } == true && fByAddress?.seat.map { $0.same(u3) } == true && fFree?.seat.map { $0.same(u5) } == true,
          "Finish: another profile's standby account (by its ids, or remembered by its address) is linked too, as a free one is")
    SettingsModel.applyInstalls = installs
    try? fm.removeItem(atPath: expand(d.configDir))
    // an address typed against the profiles' folders, as the address check always did: an unlinked profile's folder signed
    // in to it, a linked account with no address recorded (a move's import) and a record with no account id, each by the
    // address its folder's .claude.json names
    let unlinked = profile("unlinked", "~/.claude-nunlinked", nil)
    let noEmail = profile("noemail", "~/.claude-nnoemail", Seat(account: u5.account, organization: u5.organization, email: nil))
    let idless = profile("idless", "~/.claude-nidless", nil)
    sign(unlinked.configDir, seat(6, "ultra-6@example.com"))
    sign(noEmail.configDir, u5)
    put(expand(idless.configDir) + "/.claude.json", #"{"oauthAccount":{"emailAddress":"ultra-7@example.com"}}"#)
    let folders = [unlinked, noEmail, idless]
    check(NewAccountSetup.addressNote("ULTRA-6@example.com", among: folders) == "This account is also in use in “Unlinked”.\nBoth profiles show the same numbers."
          && NewAccountSetup.addressNote(u5.email!, among: folders) == "This account is also in use in “Noemail”.\nBoth profiles show the same numbers."
          && NewAccountSetup.addressNote("ultra-7@example.com", among: folders) == "This account is also in use in “Idless”.\nBoth profiles show the same numbers.",
          "an address typed: an unlinked profile's signed-in folder, a linked account with no address, a record with no id: found as before, a note")
    check(NewAccountSetup.addressNote("ultra-8@example.com", among: folders) == nil, "…another address: nothing to say")
    for f in folders { try? fm.removeItem(atPath: expand(f.configDir)) }
    // the folder and window rules are unchanged
    check(FolderRules.configOwner("~/.claude-nwork/inside", among: list)?.id == "work" && FolderRules.configOwner("~/.claude-nwork", among: list, except: "work") == nil
          && FolderRules.configOwner("~/.claude-nother", among: list) == nil, "configOwner: a folder inside another profile's, except itself, a free one")
    check(FolderRules.windowOwner(.standard, "", among: list)?.id == "main" && FolderRules.windowOwner(.separate, "~/Library/Application Support/Claude-nfree", among: list) == nil,
          "windowOwner: the usual window is the first profile's that opens it; a free own window has none")
}

// ============ 20. one owner rule everywhere: noteAccounts, isThat, seatTaken, has (AccountIdentity.sameAccount) ============
do {
    // ids with letters, so a case can differ (uuid(n) has none)
    func hexSeat(_ n: Int, _ email: String?, org: String? = nil) -> Seat {
        Seat(account: "00000000-0000-4000-8000-0000000000a\(n)", organization: org ?? "00000000-0000-4000-8000-0000000000b\(n)", email: email)
    }
    func upper(_ s: Seat) -> Seat { Seat(account: s.account.uppercased(), organization: s.organization?.uppercased(), email: s.email?.uppercased()) }
    let h1 = hexSeat(1, "hex-1@example.com"), h2 = hexSeat(2, "hex-2@example.com")
    let otherOrg = hexSeat(1, "hex-1@example.com", org: "00000000-0000-4000-8000-0000000000c1")       // h1's address, another organisation
    let otherID = Seat(account: "00000000-0000-4000-8000-0000000000d1", organization: h1.organization, email: h1.email)   // another id, h1's address
    var dirs: [String: Seat] = [:]
    func note(_ list: [AccountEntry]) -> [AccountEntry] { FolderRules.noteAccounts(list, signedIn: { dirs[$0] }, status: { _ in nil }, now: t0) }
    // noteAccounts: the account in use signed in again with its ids in another case, or with "" for no organisation
    let main = profile("main", "~/.claude-o20main", h1)
    dirs = ["~/.claude-o20main": upper(h1)]
    check(note([main]) == [main], "noteAccounts: the account in use, ids in another case: the same account, nothing moves")
    let noOrg = profile("noorg", "~/.claude-o20noorg", Seat(account: h2.account, organization: nil, email: h2.email))
    dirs = ["~/.claude-o20noorg": Seat(account: h2.account, organization: "", email: h2.email)]
    check(note([noOrg]) == [noOrg], "noteAccounts: no organisation (nil) and an empty one: the same account")
    // the same address in another organisation, or another id: another account, followed
    dirs = ["~/.claude-o20main": otherOrg]
    let moved = note([main])[0]
    check(moved.seat.map { $0.same(otherOrg) } == true && moved.standby.first?.seat.map { $0.same(h1) } == true,
          "noteAccounts: h1's address in another organisation is another account: in use, h1 stands by")
    dirs = ["~/.claude-o20main": otherID]
    check(note([main])[0].seat.map { $0.same(otherID) } == true, "noteAccounts: both ids present but different: another account, never the address")
    // another profile's account in use, ids in another case: taken here too (shared seats), that profile unchanged
    let work = profile("work", "~/.claude-o20work", h2)
    dirs = ["~/.claude-o20main": upper(h2), "~/.claude-o20work": h2]
    let shared = note([main, work])
    check(shared[0].seat.map { $0.sameAccount(h2) } == true && shared[1] == work, "noteAccounts: another profile's account in use, ids in another case: shared, taken here")
    // a standby entry with its ids in another case moves here; one remembered by its address moves by the address
    let w2 = profile("work", "~/.claude-o20work", h1, standby: [StandbyAccount(email: h2.email!, seat: upper(h2), id: "c2")])
    let m2 = profile("main", "~/.claude-o20main", otherID)
    dirs = ["~/.claude-o20main": h2, "~/.claude-o20work": h1]
    let came = note([m2, w2])
    check(came[0].seat.map { $0.same(h2) } == true && came[1].standby.isEmpty && came[1].accountNote?.kind == .left,
          "noteAccounts: another profile's standby entry, ids in another case: it moves here, said on both")
    let wAddr = profile("work", "~/.claude-o20work", h1, standby: [StandbyAccount(email: "HEX-2@example.com", id: "a2")])
    check(note([m2, wAddr])[1].standby.isEmpty, "noteAccounts: one remembered by its address only: found by the address")
    // a standby entry with the same address in another organisation, or another id: another account, it stays
    let wOrg = profile("work", "~/.claude-o20work", h2, standby: [StandbyAccount(email: h1.email!, seat: otherOrg, id: "o1")])
    let mOrg = profile("main", "~/.claude-o20main", otherID)
    dirs = ["~/.claude-o20main": h1, "~/.claude-o20work": h2]
    let kept = note([mOrg, wOrg])
    check(kept[0].seat.map { $0.same(h1) } == true && kept[1].standby.map(\.id) == ["o1"] && kept[1].accountNote == nil,
          "noteAccounts: another profile's standby with the same address in another organisation (or another id) stays there")
    // isThat
    check(FolderRules.isThat(h1, StandbyAccount(email: "", seat: upper(h1), id: "x")) && FolderRules.isThat(h1, StandbyAccount(email: "Hex-1@example.com", id: "y"))
          && !FolderRules.isThat(h1, StandbyAccount(email: h1.email!, seat: otherOrg, id: "z")) && !FolderRules.isThat(h1, StandbyAccount(email: h1.email!, seat: otherID, id: "w"))
          && FolderRules.isThat(Seat(account: h2.account, organization: "", email: nil), StandbyAccount(email: "", seat: Seat(account: h2.account, organization: nil), id: "v")),
          "isThat: ids in any case, an address only by the address, another organisation or id never by the address, nil and \"\" one")
    // has
    let holder = profile("holder", "~/.claude-o20holder", h2, standby: [StandbyAccount(email: "HEX-1@example.com", id: "s1")])
    let byID = profile("byid", "~/.claude-o20byid", h1)
    check(holder.has(upper(h2)) && holder.has(h1) && holder.has(otherID) && !byID.has(otherID) && !byID.has(otherOrg) && !holder.has(hexSeat(3, nil)) && !holder.has(nil),
          "has: in use (ids in any case); a standby remembered by its address only by the address, whatever the id; another id or organisation "
          + "with the address of one known by its ids, or a free one: no")
    // shared seats: two profiles not linked yet on one account are both linked to it (no "left out" any more)
    let fresh = profile("fresh", "~/.claude-o20fresh", nil)
    let early = profile("early", "~/.claude-o20early", nil)
    dirs = [early.configDir: h1, fresh.configDir: upper(h1)]
    let bothLinked = note([early, fresh])
    check(bothLinked.allSatisfy { $0.seat.map { $0.sameAccount(h1) } == true }, "noteAccounts: two profiles not linked yet on one account: both linked to it")
    // the agent's one read per shared seat (SharedReads): a reading taken for a seat is reused by another reader on it
    SharedReads.last = [:]
    let read = Usage(fiveHour: 40, weekly: 10, fetchedAt: t0, source: "Anthropic")
    SharedReads.note(read, owner: h1.account, organization: h1.organization)
    check(SharedReads.reuse(owner: upper(h1).account, organization: h1.organization, folder: upper(h1), have: nil, within: 300, now: t0.addingTimeInterval(60)) == read,
          "one read per shared seat: another reader on the same seat (ids in another case) takes it within its interval")
    check(SharedReads.reuse(owner: h1.account, organization: h1.organization, folder: h1, have: nil, within: 300, now: t0.addingTimeInterval(400)) == nil
          && SharedReads.reuse(owner: h1.account, organization: h1.organization, folder: h1, have: t0, within: 300, now: t0.addingTimeInterval(60)) == nil
          && SharedReads.reuse(owner: h1.account, organization: h1.organization, folder: otherID, have: nil, within: 300, now: t0.addingTimeInterval(60)) == nil
          && SharedReads.reuse(owner: h1.account, organization: "00000000-0000-4000-8000-0000000000c1", folder: otherOrg, have: nil, within: 300, now: t0.addingTimeInterval(60)) == nil
          && SharedReads.reuse(owner: nil, organization: nil, folder: h1, have: nil, within: 300, now: t0.addingTimeInterval(60)) == nil
          && SharedReads.reuse(owner: h1.account, organization: h1.organization, folder: Seat(account: h1.account, organization: nil, email: h1.email),
                               have: nil, within: 300, now: t0.addingTimeInterval(60)) == nil,
          "…never past its interval, never one it has already, never across a switch (another folder seat), another organisation "
          + "(a folder with none recorded included), or an owner not confirmed")
    // …and its alerts: the ledger (SharedReads.mayAlert, pure). A profile whose own switch and level said yes alerts unless
    // another profile on the seat already sent that slot in that window; only the one that alerts claims it
    let seatA = SharedReads.key(h1.account, h1.organization), stamp = "1800000000"
    let ledger: [String: (mark: String, by: String)] = [seatA + "#n80.5h": (stamp, "a1")]
    check(!SharedReads.mayAlert(ledger, seat: seatA, slot: "n80.5h", mark: stamp, by: "a2")
          && !SharedReads.mayAlert(ledger, seat: seatA, slot: "n80.5h", mark: "1800000030", by: "a2"),
          "ledger: another profile already alerted this level in this window (its reset within 10 minutes): no second alert")
    check(SharedReads.mayAlert(ledger, seat: seatA, slot: "n90.5h", mark: stamp, by: "a2") && SharedReads.mayAlert(ledger, seat: seatA, slot: "f.5h", mark: stamp, by: "a2")
          && SharedReads.mayAlert(ledger, seat: seatA, slot: "n80.wk", mark: stamp, by: "a2"),
          "ledger: another level (its own threshold), full, or the other limit: it alerts (never silenced by a profile with another level)")
    check(SharedReads.mayAlert(ledger, seat: seatA, slot: "n80.5h", mark: "1800018000", by: "a2") && SharedReads.mayAlert(ledger, seat: seatA, slot: "n80.5h", mark: stamp, by: "a1")
          && SharedReads.mayAlert(ledger, seat: nil, slot: "n80.5h", mark: stamp, by: "a2"),
          "ledger: the next window, the profile's own entry, or a seat not confirmed: it alerts")
    // a personal seat never silences a Team seat of the same login (the organisation is in the key, strictly)
    check(SharedReads.mayAlert(ledger, seat: SharedReads.key(h1.account, ""), slot: "n80.5h", mark: stamp, by: "a2")
          && SharedReads.mayAlert(ledger, seat: SharedReads.key(h1.account, "00000000-0000-4000-8000-0000000000c1"), slot: "n80.5h", mark: stamp, by: "a2"),
          "ledger: the same account id in another organisation, or with none, is another seat: it alerts")
    // claim and release: only a profile that alerts claims; one that couldn't be shown lets another send it
    SharedReads.alerted = [:]
    check(SharedReads.claim(seat: seatA, slot: "f.wk", mark: stamp, by: "a3") && !SharedReads.claim(seat: seatA, slot: "f.wk", mark: stamp, by: "a2"),
          "claim: the first profile that alerts takes the slot; the next one on the seat doesn't alert")
    SharedReads.release(seat: seatA, slot: "f.wk", mark: stamp, by: "a3")
    check(SharedReads.claim(seat: seatA, slot: "f.wk", mark: stamp, by: "a2"), "release: an alert that wasn't shown frees the slot for another profile")
    // after a restart (the ledger empty, A's own mark kept): A skips at its mark and notes it, so B doesn't post it again
    SharedReads.alerted = [:]
    SharedReads.noteSent(seat: seatA, slot: "n80.5h", mark: stamp, by: "a1")
    check(!SharedReads.claim(seat: seatA, slot: "n80.5h", mark: "1800000020", by: "a2") && SharedReads.claim(seat: seatA, slot: "n80.5h", mark: stamp, by: "a1"),
          "after a restart: what A sent before (its own mark) is in the ledger, so B doesn't post it; A itself still may")
    SharedReads.noteSent(seat: seatA, slot: "f.wk", mark: stamp, by: "a3")
    SharedReads.noteSent(seat: seatA, slot: "f.wk", mark: stamp, by: "a2")
    check(SharedReads.alerted[seatA + "#f.wk"]?.by == "a3" && SharedReads.mayAlert(SharedReads.alerted, seat: nil, slot: "f.wk", mark: stamp, by: "a2"),
          "noteSent: another profile's note in the same window stays its own; a seat not known keeps nothing")
    // the "back" slot's joined mark ("r1-r2"): each reset within 10 minutes is the same window, a second's wobble included
    let back: [String: (mark: String, by: String)] = [seatA + "#back": ("1800000000-1800086400", "a1")]
    check(!SharedReads.mayAlert(back, seat: seatA, slot: "back", mark: "1800000001-1800086399", by: "a2")
          && SharedReads.mayAlert(back, seat: seatA, slot: "back", mark: "1800018000-1800086400", by: "a2")
          && SharedReads.mayAlert(back, seat: seatA, slot: "back", mark: "1800000000", by: "a2")
          && SharedReads.sameWindow("?", "?") && !SharedReads.sameWindow("?", "1800000000")
          && SharedReads.sameWindow("day-20000", "day-20000"),
          "the back slot's joined mark: compared reset by reset (a second's wobble is one window); another reset, or one reset alone: another")
    SharedReads.alerted = [:]
    SharedReads.last = [:]
    // the default-profile move: the old profile's account is kept as a standby account only when the default profile hasn't
    // that seat (the one owner rule, then StandbyTidy.merge: one entry per seat, never the account in use). Its id in another
    // organisation is another seat: kept
    let h2Org = Seat(account: h2.account, organization: "00000000-0000-4000-8000-0000000000c2", email: h2.email)
    let def = profile("def", "~/.claude-o20def", h2, standby: [StandbyAccount(email: "HEX-1@example.com", id: "d1")])
    check(!DefaultProfileRunner.mayKeep(h1, on: def) && !DefaultProfileRunner.mayKeep(upper(h2), on: def) && DefaultProfileRunner.mayKeep(h2Org, on: def)
          && DefaultProfileRunner.mayKeep(hexSeat(3, "hex-3@example.com"), on: def),
          "canKeepOldAsStandby: not one the default has on standby by its address, nor its account in use (any case); its id in another organisation (another seat) or a free one: yes")
    // …and its standby merge, as StandbyTidy keeps the list: per seat, an address-only entry by its address, never the account in use
    let e3 = hexSeat(3, "hex-3@example.com")
    let def2 = profile("def2", "~/.claude-o20def2", h2, standby: [StandbyAccount(email: h1.email!, seat: h1, id: "e1")])
    let oldList = [StandbyAccount(email: h1.email!, seat: otherOrg, id: "q1"), StandbyAccount(email: h2.email!, seat: h2Org, id: "q2"),
                   StandbyAccount(email: "HEX-1@example.com", id: "q3"), StandbyAccount(email: e3.email!, seat: e3, id: "q4"),
                   StandbyAccount(email: e3.email!, seat: upper(e3), id: "q5")]
    let merged = DefaultProfileRunner.merged(oldList, into: def2)
    var after = def2; after.standby = merged
    check(merged.map(\.id) == ["e1", "q1", "q2", "q4"] && !StandbyTidy.apply([after], now: t0).changed,
          "the standby merge per seat: h1 and the account in use in another organisation go in (other seats), h1 by its address doesn't, hex-3 twice (any case) once; the next tidy changes nothing: \(merged.map(\.id))")
}

// ============ 21. ClaudeWindow / WindowHold: a window found, closed by identity, reopened (stand-in processes) ============
do {
    var stand: [String: [Process]] = [:]                       // window key -> its stand-in "instances"
    var opened: [String] = []
    func standIn(ignoringTerm: Bool = false) -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        // One that ignores TERM says so once the trap is set (SIG_IGN survives the exec): a TERM sent before that would kill the
        // shell, and the stand-in would "close" when it must not.
        let ready = Pipe()
        p.arguments = ["-c", ignoringTerm ? "trap '' TERM; echo ready; exec sleep 30" : "exec sleep 30"]
        if ignoringTerm { p.standardOutput = ready }
        try? p.run()
        if ignoringTerm { _ = ready.fileHandleForReading.availableData }
        return p
    }
    func spin(_ s: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    func waitFor(_ s: TimeInterval, _ ok: () -> Bool) { let end = Date().addingTimeInterval(s); while !ok() && Date() < end { spin(0.05) } }
    ClaudeWindow.seams = ClaudeWindow.Seams(
        find: { a in (stand[Launcher.dataDirKey(of: a)] ?? []).filter(\.isRunning).map { .init(pid: $0.processIdentifier, started: Processes.startTime(of: $0.processIdentifier)) } },
        quit: { pid in kill(pid, SIGTERM) },
        open: { a, _ in opened.append(Launcher.dataDirKey(of: a)) },
        isRunning: ClaudeWindow.Seams.real.isRunning)
    WindowHold.every = 0.05; WindowHold.stallAfter = 1; WindowHold.lateCloseFor = 2
    var e = profile("wh", "~/.claude-wh", u1)
    e.desktop = .separate; e.desktopDataDir = expand("~/Library/Application Support/Claude-wh")
    let key = Launcher.dataDirKey(of: Account(e))

    // closed by identity, then reopened when the flow ends
    stand[key] = [standIn()]
    let h = WindowHold(e, profile: "wh", run: "switch-k2")
    check(h.claim() && SwitchMarker.blocks(Account(e)), "a hold marks the window: no opener starts it meanwhile")
    var closed = false, stalled = false
    h.close(closed: { closed = true }, stalled: { stalled = true })
    waitFor(3) { closed || stalled }
    check(closed && !stalled && h.closedByUs && h.isClosed, "close: asked to quit, watched until the instance is gone")
    h.finish()
    check(opened == [key] && !SwitchMarker.blocks(Account(e)), "finish: the mark goes, then the window it closed opens again")
    h.finish()
    check(opened == [key], "finish twice: reopened once")

    // already closed: nothing to reopen
    opened = []
    let h2 = WindowHold(e, profile: "wh", run: "restore-1")
    var closed2 = false
    _ = h2.claim()
    h2.close(closed: { closed2 = true }, stalled: {})
    h2.finish()
    check(closed2 && !h2.closedByUs && opened.isEmpty, "a window that was already closed: done at once, never opened by the hold")

    // a window that won't close (it asks about work under way): stalled, the mark let go, nothing reopened
    stand[key] = [standIn(ignoringTerm: true)]
    let h3 = WindowHold(e, profile: "wh", run: "switch-k2")
    _ = h3.claim()
    var stalled3 = false, closed3 = false
    h3.close(closed: { closed3 = true }, stalled: { stalled3 = true })
    waitFor(3) { stalled3 || closed3 }
    h3.finish()
    check(stalled3 && !closed3 && !SwitchMarker.blocks(Account(e)) && opened.isEmpty, "a window that won't close: stalled after the limit, the mark let go, nothing reopened")
    stand[key]?.forEach { kill($0.processIdentifier, SIGKILL) }
    waitFor(2) { !ClaudeWindow.isOpen(Account(e)) }

    // the profile without its Claude window: a window it closed isn't reopened
    var noWin = e; noWin.claudeWindow = false
    stand[key] = [standIn()]
    let h4 = WindowHold(noWin, profile: "wh", run: "switch-k2")
    _ = h4.claim()
    var closed4 = false
    h4.close(closed: { closed4 = true }, stalled: {})
    waitFor(3) { closed4 }
    h4.finish()
    check(closed4 && opened.isEmpty, "Claude window off for the profile: closed, never reopened")

    // cancelled while it closes: watched a little, reopened if it closes then
    stand[key] = [standIn(ignoringTerm: true)]
    let h5 = WindowHold(e, profile: "wh", run: "restore-2")
    _ = h5.claim()
    h5.close(closed: {}, stalled: {})
    spin(0.2)
    check(h5.cancelClosing() && h5.isWatching && !SwitchMarker.blocks(Account(e)), "cancel while closing: the mark goes, a late close is watched for")
    stand[key]?.forEach { kill($0.processIdentifier, SIGKILL) }           // it closes by its own answer, later
    waitFor(2) { !opened.isEmpty }
    check(opened == [key] && !h5.isWatching, "…and it closed later: opened again")
    opened = []
    stand[key] = [standIn(ignoringTerm: true)]
    let h6 = WindowHold(e, profile: "wh", run: "restore-3")
    _ = h6.claim()
    h6.close(closed: {}, stalled: {})
    spin(0.2)
    _ = h6.cancelClosing()
    waitFor(3) { !h6.isWatching }
    check(opened.isEmpty, "…and it never closed: the watch ends, nothing opened")
    stand[key]?.forEach { kill($0.processIdentifier, SIGKILL) }

    // identity: a new instance of the same window (another start) isn't the one asked to quit, and keeps it open
    let first = standIn(), second = standIn(ignoringTerm: true)
    stand[key] = [first]
    let asked = ClaudeWindow.quit(Account(e))
    waitFor(2) { !first.isRunning }
    stand[key] = [second]
    check(asked.count == 1 && !ClaudeWindow.closed(asked, Account(e)), "a new instance of the window started since: not closed")
    kill(second.processIdentifier, SIGKILL)
    waitFor(2) { !second.isRunning }
    check(ClaudeWindow.closed(asked, Account(e)), "…and once it's gone too: closed")
    // a pid given to another process isn't the instance asked (start time differs)
    check(!ClaudeWindow.Seams.real.isRunning(ClaudeWindow.Instance(pid: getpid(), started: (Processes.startTime(of: getpid()) ?? 0) - 100)),
          "a pid running with another start time isn't the instance asked to quit")

    // a second run on a held window is refused
    let h7 = WindowHold(e, profile: "wh", run: "switch-k2"), h8 = WindowHold(e, profile: "wh", run: "restore-9")
    check(h7.claim() && !h8.claim(), "another run on a held window: refused")
    h7.finish()

    // a switch through the page's runner: the window it closed stays closed while the moved sessions aren't linked (said on
    // the page), and opens again once the switch is settled: by Undo, or by reaching the account
    var winOpened: [String] = []
    ClaudeWindow.seams.open = { a, _ in winOpened.append(Launcher.dataDirKey(of: a)) }
    SwitchEngine.settled = { ClaudeWindow.afterSwitch($0, activate: false) }
    WindowHold.stallAfter = 10
    let wdS = expand("~/Library/Application Support/Claude-swwin")
    put("\(wdS)/claude-code-sessions/\(u1.account)/\(u1.organization!)/local_\(uuid(901)).json", #"{"sessionId":"local_\#(uuid(901))"}"#)
    sign("~/.claude-swwin", u1)
    // an archived session of the profile's folder (Claude Code 2.1.326's archive record beside its transcript)
    let archivedS = expand("~/.claude-swwin/projects/-sw/\(uuid(901))/archived.json")
    let archivedBody = #"{"archived":true,"at":"2026-11-18T09:00:00.000Z","by":"user"}"#
    put(expand("~/.claude-swwin/projects/-sw/\(uuid(901)).jsonl"), #"{"type":"user","cwd":"/sw","sessionId":"\#(uuid(901))"}"# + "\n")
    put(archivedS, archivedBody)
    let kS = StandbyAccount(email: u2.email!, seat: u2, id: "k2")
    var sw = profile("swwin", "~/.claude-swwin", u1, standby: [kS])
    sw.desktop = .separate; sw.desktopDataDir = wdS
    try! Store.save([sw])
    let mS = SettingsModel()
    mS.accounts = [sw]
    let keyS = Launcher.dataDirKey(of: Account(sw))
    stand[keyS] = [standIn()]
    let rS = mS.runner(of: "swwin")
    func failed(_ r: SwitchRunner) -> Bool { if case .failed = r.phase { return true }; return false }
    rS.start(kS)
    waitFor(15) { rS.phase == .waiting || failed(rS) }
    check(rS.phase == .waiting && rS.receipt?.closedWindow == true && !ClaudeWindow.isOpen(Account(sw)) && winOpened.isEmpty,
          "a switch that moves: the window closed for it, the receipt says so: \(rS.phase)")
    check((try? String(contentsOfFile: archivedS, encoding: .utf8)) == archivedBody
          && (try? String(contentsOfFile: expand("~/.claude-swwin/projects/-sw/\(uuid(901)).jsonl"), encoding: .utf8)) == #"{"type":"user","cwd":"/sw","sessionId":"\#(uuid(901))"}"# + "\n",
          "…the profile's archived session stays archived: a switch moves the window's entries only, its transcripts and their folders stay where they are")
    sign("~/.claude-swwin", u3)
    waitFor(5) { rS.look(); return rS.phase != .waiting }
    spin(0.3)
    check(rS.phase == .other(u3.email!) && rS.windowText == SwitchRunner.windowStaysClosed("ultra-2") && rS.windowNote == SwitchRunner.windowStaysClosed(SwitchRunner.toMark)
          && winOpened.isEmpty && !SwitchMarker.blocks(Account(sw)),
          "another account signed in: the moved sessions aren't linked, so the window stays closed, and the page says why: \(rS.windowText ?? "nil")")
    check(SwitchEngine.keepsClosed(Account(sw))?.id == rS.receipt?.id, "…and no opener starts it meanwhile (Launcher.openClaude asks keepsClosed)")
    rS.reset()                                                           // (a click on the window opens this page afresh)
    check(rS.failedStep == .notStarted && rS.canUndo && rS.windowText == SwitchRunner.windowStaysClosed("ultra-2"),
          "the page opened afresh shows the switch that holds the window closed, with its Undo and why")
    // the stopped switch's failure text and the window's line name the account by a marker, said when drawn: built shown, then
    // the setting goes off, the same runner read again holds nothing of the address
    if case .failed(let stoppedWhy) = rS.phase {
        let said1 = [rS.said(stoppedWhy), rS.windowText ?? ""]
        check(said1.allSatisfy { $0.contains("sign in as ultra-2") } && !stoppedWhy.contains("ultra-2") && !(rS.windowNote ?? "").contains("ultra-2"),
              "a stopped switch (showStopped): its text keeps a marker, not the address, and says the account while shown: \(said1)")
        AddressPrivacy.shared.apply(blur: true)
        let said2 = [rS.said(stoppedWhy), rS.windowText ?? ""]
        check(said2.allSatisfy { $0.contains("sign in as hidden address") && !$0.contains("ultra") },
              "…and with Show emails off since, the same runner reads \"hidden address\": \(said2)")
        AddressPrivacy.shared.apply(blur: false)
    } else {
        check(false, "the page opened afresh holds a stopped switch: \(rS.phase)")
    }
    // the receipt's account isn't one of the profile's (it came off the standby list): its account, never the target's or the goal's
    // address (those belong to another switch)
    let swWith = mS.accounts
    var swNoStandby = sw; swNoStandby.standby = []
    mS.accounts = [swNoStandby]
    rS.reset()
    if case .failed(let stoppedWhy) = rS.phase {
        let said3 = [rS.said(stoppedWhy), rS.windowText ?? ""]
        check(said3.allSatisfy { $0.contains("sign in as its account") && !$0.contains("ultra") && !$0.contains("hidden address") } && rS.stoppedTo == nil,
              "a stopped switch whose account isn't the profile's: \"its account\", not the target's address (shown) and not \"hidden address\": \(said3)")
        AddressPrivacy.shared.apply(blur: true)
        let said4 = [rS.said(stoppedWhy), rS.windowText ?? ""]
        check(said4.allSatisfy { $0.contains("sign in as its account") && !$0.contains("ultra") && !$0.contains("hidden address") },
              "…and the same with Show emails off: \(said4)")
        AddressPrivacy.shared.apply(blur: false)
    } else {
        check(false, "the page opened afresh holds a stopped switch (its account off the list): \(rS.phase)")
    }
    mS.accounts = swWith
    rS.reset()
    rS.undo()
    waitFor(15) { rS.phase == .undone && !winOpened.isEmpty }
    spin(0.3)
    check(rS.phase == .undone && winOpened == [keyS] && rS.windowNote == SwitchRunner.windowOpenAgain && SwitchEngine.keepsClosed(Account(sw)) == nil,
          "Undo: the switch is settled (after its mark went), the window it closed opens again, once: \(winOpened)")

    // linked by the agent (or the app) before the runner's own look: no reopen while the runner holds the window, then once
    winOpened = []
    sign("~/.claude-swwin", u1)
    rS.reset()
    check(rS.windowNote == nil && rS.phase == .ready, "a new switch's page: no window line left from the last one")
    stand[keyS] = [standIn()]
    rS.start(kS)
    waitFor(15) { rS.phase == .waiting || failed(rS) }
    if let id = rS.receipt?.id { SwitchEngine.markLinked(id) }
    spin(0.8)
    let heldBack = winOpened.isEmpty
    sign("~/.claude-swwin", u2)
    waitFor(5) { rS.look(); return rS.phase != .waiting }
    waitFor(3) { !winOpened.isEmpty }
    spin(0.6)
    check(heldBack && rS.phase == .reached && rS.receipt?.linked != nil && winOpened == [keyS] && rS.windowNote == SwitchRunner.windowOpenAgain,
          "linked before the runner saw it: held back while the switch holds the window, then opened once: \(heldBack) \(winOpened)")
    SwitchEngine.settled(rS.receipt!)                                  // a second process settling it too: never a second open
    spin(0.6)
    check(winOpened == [keyS], "the app and the agent both settling it: opened once")

    // Leave it as it is (the Sessions card) settles it too
    winOpened = []
    put("\(wdS)/claude-code-sessions/\(u1.account)/\(u1.organization!)/local_\(uuid(902)).json", #"{"sessionId":"local_\#(uuid(902))"}"#)
    sign("~/.claude-swwin", u1)
    rS.reset()
    stand[keyS] = [standIn()]
    rS.start(kS)
    waitFor(15) { rS.phase == .waiting || failed(rS) }
    let closedForIt = rS.receipt?.closedWindow == true
    sign("~/.claude-swwin", u3)
    waitFor(5) { rS.look(); return rS.phase != .waiting }
    spin(0.3)
    let stayed = winOpened.isEmpty
    if let id = rS.receipt?.id { _ = try? SwitchEngine.leaveAsIs(id) }
    waitFor(3) { !winOpened.isEmpty }
    check(closedForIt && stayed && winOpened == [keyS], "Leave it as it is: settled, the window it closed opens again")

    // Cancel while the window closes: nothing moved; it closes later by its own answer, and opens again
    winOpened = []
    put("\(wdS)/claude-code-sessions/\(u1.account)/\(u1.organization!)/local_\(uuid(903)).json", #"{"sessionId":"local_\#(uuid(903))"}"#)
    sign("~/.claude-swwin", u1)
    rS.reset()
    stand[keyS] = [standIn(ignoringTerm: true)]
    rS.start(kS)
    waitFor(3) { rS.phase == .closing }
    rS.cancel()
    check(rS.phase == .ready && rS.windowNote == SwitchRunner.windowLateClose, "Cancel while it closes: said that it opens again if it closes")
    stand[keyS]?.forEach { kill($0.processIdentifier, SIGKILL) }
    waitFor(3) { !winOpened.isEmpty }
    check(winOpened == [keyS] && rS.windowNote == nil, "…it closed later: opened again, the line gone")

    // a window that stalled (asking about work under way), then closed by that answer: Try again counts it as this switch's
    winOpened = []
    WindowHold.stallAfter = 1
    rS.reset()
    stand[keyS] = [standIn(ignoringTerm: true)]
    rS.start(kS)
    waitFor(4) { failed(rS) }
    let stalledFirst = rS.failedStep == .closing
    stand[keyS]?.forEach { kill($0.processIdentifier, SIGKILL) }
    waitFor(2) { !ClaudeWindow.isOpen(Account(sw)) }
    rS.retry()
    waitFor(15) { rS.phase == .waiting || failed(rS) }
    check(stalledFirst && rS.phase == .waiting && rS.receipt?.closedWindow == true,
          "stalled, closed by its own answer, Try again: the receipt says this switch closed it (it opens again when settled)")
    rS.cancel()
    if let id = rS.receipt?.id { _ = try? SwitchEngine.leaveAsIs(id) }
    waitFor(3) { !winOpened.isEmpty }
    check(winOpened == [keyS], "…and settled: opened again")
    SwitchEngine.settled = { _ in }
    ClaudeWindow.seams = .real
    WindowHold.every = 0.5; WindowHold.stallAfter = 45; WindowHold.lateCloseFor = 60
}

// ============ 22. a restore and the default-profile move hold their windows through WindowHold (stand-in processes) ============
do {
    var stand: [String: [Process]] = [:]                       // window key -> its stand-in "instances"
    var winOpened: [String] = []
    func standIn(ignoringTerm: Bool = false) -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        let ready = Pipe()
        p.arguments = ["-c", ignoringTerm ? "trap '' TERM; echo ready; exec sleep 30" : "exec sleep 30"]
        if ignoringTerm { p.standardOutput = ready }
        try? p.run()
        if ignoringTerm { _ = ready.fileHandleForReading.availableData }
        return p
    }
    func spin(_ s: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    func waitFor(_ s: TimeInterval, _ ok: () -> Bool) { let end = Date().addingTimeInterval(s); while !ok() && Date() < end { spin(0.05) } }
    ClaudeWindow.seams = ClaudeWindow.Seams(
        find: { a in (stand[Launcher.dataDirKey(of: a)] ?? []).filter(\.isRunning).map { .init(pid: $0.processIdentifier, started: Processes.startTime(of: $0.processIdentifier)) } },
        quit: { pid in kill(pid, SIGTERM) },
        open: { a, _ in winOpened.append(Launcher.dataDirKey(of: a)) },
        isRunning: ClaudeWindow.Seams.real.isRunning)
    WindowHold.every = 0.05; WindowHold.stallAfter = 10; WindowHold.lateCloseFor = 3
    let installs = SettingsModel.applyInstalls
    SettingsModel.applyInstalls = false
    let place = BackupPrefs.placeURL
    func entry(_ dataDir: String, _ s: Seat, _ n: Int) -> String { "\(dataDir)/claude-code-sessions/\(s.account)/\(s.organization!)/local_\(uuid(n)).json" }

    // ---- a restore that writes in the window: closed for it, opened again at the end
    let wdR = expand("~/Library/Application Support/Claude-rwin")
    sign("~/.claude-rwin", u1)
    var rw = profile("rwin", "~/.claude-rwin", u1)
    rw.desktop = .separate; rw.desktopDataDir = wdR
    try! Store.save([rw])
    let mR = SettingsModel()
    mR.accounts = [rw]
    let keyR = Launcher.dataDirKey(of: Account(rw))
    func restoreOnce(_ n: Int, closedFor: Bool = false) -> RestoreRunner {
        put(entry(wdR, u1, n), #"{"sessionId":"local_\#(uuid(n))"}"#)
        let b = try! SessionsBackup.make(SessionsBackup.Source(rw), kind: .manual, window: true, transcripts: false, place: place)
        try? fm.removeItem(atPath: entry(wdR, u1, n))
        let r = mR.restoreRunner(RestoreKey(profile: "rwin", backup: b.id, place: place.path))
        r.refresh()
        waitFor(10) { r.plan != nil }
        if closedFor { r.windowClosedForThis() }
        return r
    }
    func ended(_ r: RestoreRunner) -> Bool {
        switch r.phase { case .done, .failed, .stopped, .sidebar: return true; default: return false }
    }
    stand[keyR] = [standIn()]
    let r1 = restoreOnce(951)
    check(r1.plan?.windowNeeded == true && r1.needsWindow, "a restore of a window entry needs the window closed: \(String(describing: r1.plan?.count))")
    r1.start()
    waitFor(15) { ended(r1) }
    check(r1.phase == .done && fm.fileExists(atPath: entry(wdR, u1, 951)) && winOpened == [keyR] && !SwitchMarker.blocks(Account(rw)),
          "restore: the window closed for it (WindowHold), the entry back, the mark gone, the window opened again: \(r1.phase) \(winOpened)")

    // the window already closed: nothing to reopen …
    winOpened = []
    let r2 = restoreOnce(952)
    r2.start()
    waitFor(15) { ended(r2) }
    check(r2.phase == .done && winOpened.isEmpty, "restore with the window already closed: never opened by the restore: \(winOpened)")
    // … unless the default-profile move closed it for this restore
    let r3 = restoreOnce(953, closedFor: true)
    r3.start()
    waitFor(15) { ended(r3) }
    check(r3.phase == .done && winOpened == [keyR], "restore with the window the default move closed for it: opened again at the end: \(winOpened)")
    // … and when another run held the window at the first Start, the handed-over window is still this restore's to reopen
    winOpened = []
    let r3b = restoreOnce(956, closedFor: true)
    check(SwitchMarker.claim(keyR, profile: "rwin", standby: "switch-other"), "(another run marks the window)")
    r3b.start()
    check(r3b.phase == .ready && r3b.note?.hasPrefix("Another switch or restore") == true && winOpened.isEmpty,
          "restore: another run holds the window: refused, nothing opened: \(r3b.phase)")
    SwitchMarker.release(keyR, profile: "rwin", standby: "switch-other")
    r3b.start()
    waitFor(15) { ended(r3b) }
    check(r3b.phase == .done && winOpened == [keyR], "…Start again once it's free: the window the default move closed still opens again at the end: \(winOpened)")

    // the Restore page's window line after an Undo (RestoreRunner.undoClosesWindow, which RestorePage reads before the receipt's own
    // steps): set true when this Undo closes the window (window files among what it put back, a re-point or shared files), false when it
    // goes ahead with the window as it is; nil before any Undo. A restore of a window entry, its window open again: Undo closes it
    check(r1.undoClosesWindow == nil, "(before any Undo the runner doesn't say: nil)")
    winOpened = []
    stand[keyR] = [standIn()]
    r1.undo()
    waitFor(15) { r1.phase == .undone || r1.note != nil }
    check(r1.phase == .undone && r1.undoClosesWindow == true && !fm.fileExists(atPath: entry(wdR, u1, 951)),
          "Undo of a restore that wrote a window entry: the window closed for it (undoClosesWindow true), the entry gone: \(r1.phase) \(r1.note ?? "")")
    stand[keyR]?.forEach { kill($0.processIdentifier, SIGKILL) }
    waitFor(3) { !ClaudeWindow.isOpen(Account(rw)) }
    // a restore of a transcript only (no window file, no re-point, no shared file): Undo goes ahead with the window as it is: false
    stand[keyR] = [standIn()]
    let codeFile = expand("~/.claude-rwin/projects/-x-code-only/\(uuid(960)).jsonl")
    put(codeFile, #"{"type":"summary"}"# + "\n")
    let keepRunning = SessionsRestore.runningSessions
    SessionsRestore.runningSessions = { [] }          // (no Claude Code session runs here: the machine's own process list isn't asked)
    let bCode = try! SessionsBackup.make(SessionsBackup.Source(rw), kind: .manual, window: false, transcripts: true, place: place)
    try? fm.removeItem(atPath: codeFile)
    let rCode = mR.restoreRunner(RestoreKey(profile: "rwin", backup: bCode.id, place: place.path))
    rCode.refresh()
    waitFor(10) { rCode.plan != nil }
    check(rCode.plan?.windowNeeded == false && (rCode.plan?.count ?? 0) > 0, "(the transcript-only restore needs no window: \(String(describing: rCode.plan?.windowNeeded)), \(rCode.plan?.count ?? -1) entries)")
    rCode.start()
    waitFor(15) { ended(rCode) }
    check(rCode.phase == .done && fm.fileExists(atPath: codeFile) && rCode.receipt?.windowTouched == false, "(the transcript-only restore ran: \(rCode.phase))")
    // (a transcript written a moment ago is left as a running session's own, so it is aged first, as a restore from an earlier day is)
    try? fm.setAttributes([.modificationDate: Date().addingTimeInterval(-86400)], ofItemAtPath: codeFile)
    rCode.undo()
    waitFor(15) { rCode.phase == .undone || rCode.note != nil }
    check(rCode.phase == .undone && rCode.undoClosesWindow == false && !fm.fileExists(atPath: codeFile) && ClaudeWindow.isOpen(Account(rw)),
          "Undo of a restore with no window file, re-point or shared file: the window is not touched (undoClosesWindow false, still open): \(rCode.phase) \(rCode.note ?? "")")
    SessionsRestore.runningSessions = keepRunning
    stand[keyR]?.forEach { kill($0.processIdentifier, SIGKILL) }
    waitFor(3) { !ClaudeWindow.isOpen(Account(rw)) }
    winOpened = []

    // Cancel while it closes: the window was asked to quit; it closes by its own answer later and opens again
    winOpened = []
    stand[keyR] = [standIn(ignoringTerm: true)]
    let r4 = restoreOnce(954)
    r4.start()
    waitFor(3) { r4.phase == .closing }
    r4.cancel()
    check(r4.phase == .ready && r4.note == RestoreRunner.cancelledNote && !SwitchMarker.blocks(Account(rw)),
          "restore: Cancel while it closes: back to the preview, the mark gone, said it opens again if it closes: \(r4.phase)")
    stand[keyR]?.forEach { kill($0.processIdentifier, SIGKILL) }
    waitFor(3) { !winOpened.isEmpty }
    check(winOpened == [keyR] && r4.note == nil, "…it closed later: opened again, the line gone: \(winOpened)")

    // a window that won't close: stalled, nothing written, nothing reopened; it closes by that answer, and the next try counts it
    winOpened = []
    WindowHold.stallAfter = 1
    stand[keyR] = [standIn(ignoringTerm: true)]
    let r5 = restoreOnce(955)
    r5.start()
    waitFor(4) { r5.phase == .ready && r5.note != nil }
    check(r5.phase == .ready && r5.receipt == nil && !fm.fileExists(atPath: entry(wdR, u1, 955)) && winOpened.isEmpty,
          "restore: the window didn't close: nothing written, nothing opened: \(r5.phase)")
    stand[keyR]?.forEach { kill($0.processIdentifier, SIGKILL) }
    waitFor(2) { !ClaudeWindow.isOpen(Account(rw)) }
    r5.start()
    waitFor(15) { ended(r5) }
    check(r5.phase == .done && winOpened == [keyR], "…closed by its own answer, Start again: the restore opens it again at the end: \(winOpened)")
    WindowHold.stallAfter = 10

    // ---- the default-profile move (a window-only profile on ~/.claude): both windows close; only the usual one opens again
    let wdD = expand("~/Library/Application Support/Claude-dmwin")
    var usualProbe = profile("probe", "~/.claude", nil)
    usualProbe.desktop = .standard
    let keyU = Launcher.dataDirKey(of: Account(usualProbe))
    func oldProfile(_ id: String) -> AccountEntry {
        var o = profile(id, "~/.claude", u4)
        o.desktop = .separate; o.desktopDataDir = wdD
        return o
    }
    let keyO = Launcher.dataDirKey(of: Account(oldProfile("dm")))
    put(entry(wdD, u4, 961), #"{"sessionId":"local_\#(uuid(961))"}"#)
    func failedD(_ r: DefaultProfileRunner) -> Bool { if case .failed = r.phase { return true }; return false }

    let o1 = oldProfile("dm")
    try! Store.save([o1])
    let mD = SettingsModel()
    mD.accounts = [o1]
    if let s1 = DefaultProfile.situation(mD.accounts), s1.kind == .windowOnly {
        // Cancel while the windows close: nothing moved; the old window (closed) opens again at once, the usual one (still
        // asking) once it closes by its own answer
        winOpened = []
        stand[keyU] = [standIn(ignoringTerm: true)]
        stand[keyO] = [standIn()]
        let dC = DefaultProfileRunner(situation: s1, model: mD)
        dC.start()
        waitFor(3) { dC.phase == .closing && !ClaudeWindow.isOpen(Account(o1)) }
        dC.cancel()
        check(dC.phase == .ready && dC.record == nil && !SwitchMarker.blocks(Account(o1)) && !SwitchMarker.blocks(Account(usualProbe)),
              "default move: Cancel while they close: nothing moved, both marks gone: \(dC.phase)")
        // (the old window opens again at once, or through the late-close watch when the hold hadn't seen it close yet)
        waitFor(3) { winOpened.contains(keyO) }
        check(winOpened == [keyO], "…the closed old window opened again, the usual one (still asking) not: \(winOpened)")
        stand[keyU]?.forEach { kill($0.processIdentifier, SIGKILL) }
        waitFor(3) { winOpened.count == 2 }
        check(winOpened == [keyO, keyU], "…the usual window closed later by its own answer: opened again too: \(winOpened)")

        // a window that won't close: nothing moved; the old window this move closed opens again, the usual one (still open) never
        WindowHold.stallAfter = 1
        winOpened = []
        stand[keyU] = [standIn(ignoringTerm: true)]
        stand[keyO] = [standIn()]
        let d1 = DefaultProfileRunner(situation: s1, model: mD)
        d1.start()
        waitFor(5) { d1.phase == .ready && d1.note != nil }
        check(d1.phase == .ready && d1.record == nil && winOpened == [keyO] && !SwitchMarker.blocks(Account(o1)) && !SwitchMarker.blocks(Account(usualProbe)),
              "default move: a window didn't close: nothing moved, both marks gone, the old window it closed opened again: \(d1.phase) \(winOpened)")
        stand[keyU]?.forEach { kill($0.processIdentifier, SIGKILL) }      // the usual window closes by its own answer
        waitFor(2) { !ClaudeWindow.isOpen(Account(usualProbe)) }
        spin(0.3)
        check(winOpened == [keyO], "…the stalled usual window closing later is not reopened by that try: \(winOpened)")
        WindowHold.stallAfter = 10

        // the restore starts but fails before writing anything (another flow holds cl_audit's lock): the move is taken back,
        // and each window it closed opens again: the usual one by the restore, the old profile's own one by the move
        winOpened = []
        stand[keyU] = [standIn()]
        stand[keyO] = [standIn()]
        let dF = DefaultProfileRunner(situation: s1, model: mD)
        dF.start()
        // the lock is taken between the restore's counted plan (published on the main thread) and its start (the move's tick,
        // also there): a fine step, so neither runs first unseen, and the plan was counted with the lock free
        let endF = Date().addingTimeInterval(15)
        while dF.inner?.plan == nil && !failedD(dF) && Date() < endF { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
        let planClean = dF.inner?.plan != nil && dF.inner?.notYet == nil && dF.inner?.phase == .ready
        let lockHeld = try? Flows.takeLock()
        waitFor(15) { failedD(dF) || dF.phase == .done }
        lockHeld?.release()
        waitFor(3) { winOpened.count == 2 }
        let restoreFailed: Bool = { if case .failed? = dF.inner?.phase { return true }; return false }()
        check(planClean && lockHeld != nil && failedD(dF) && restoreFailed && dF.inner?.receipt == nil && mD.accounts.first?.desktop == .separate
              && !ClaudeWindow.isOpen(Account(o1)) && Set(winOpened) == [keyU, keyO] && winOpened.count == 2,
              "default move: the restore itself failed before writing: the profile back on its own window, both windows it closed opened again (once each): \(dF.phase) \(String(describing: dF.inner?.phase)) \(winOpened)")
        for k in [keyU, keyO] { stand[k]?.forEach { if $0.isRunning { kill($0.processIdentifier, SIGKILL) } }; stand[k] = [] }

        // Start again, the move itself: the old window closes for it, the usual one counts as closed by the first try; when it
        // ends only the usual window opens again, the old one stays closed
        winOpened = []
        stand[keyO] = [standIn()]
        d1.start()
        waitFor(30) { d1.phase == .done || failedD(d1) }
        check(d1.phase == .done && !d1.nothingToMove && !ClaudeWindow.isOpen(Account(o1)) && fm.fileExists(atPath: entry(expand(FolderKey.standardDataDir), u4, 961)),
              "default move: the old window closed, the entry moved into the usual window's data: \(d1.phase) \(String(describing: d1.inner?.phase))")
        waitFor(3) { !winOpened.isEmpty }
        spin(0.5)
        check(winOpened == [keyU], "…only the usual window opened again (once, the stalled first try counted), never the old profile's own window: \(winOpened)")

        // a move whose restore really stops part way (the usual window opens after its first file): the page stays at .moving,
        // but nothing runs, so the card's Leave it as it is closes it in this session (DefaultProfile.leaveAsIs)
        let wdD2 = expand("~/Library/Application Support/Claude-dmwin2")
        var o2 = profile("dm2", "~/.claude", u4)
        o2.desktop = .separate; o2.desktopDataDir = wdD2
        for k in 971...973 { put(entry(wdD2, u4, k), #"{"sessionId":"local_\#(uuid(k))"}"#) }
        try! Store.save([o2])
        let mS = SettingsModel()
        mS.accounts = [o2]
        let usualDir = expand(FolderKey.standardDataDir)
        let opener = standIn()
        let findBefore = ClaudeWindow.seams.find
        ClaudeWindow.seams.find = { a in
            // the usual window "opens" once the first of these entries is back: the restore stops before the next
            if Launcher.dataDirKey(of: a) == keyU, (971...973).contains(where: { fm.fileExists(atPath: entry(usualDir, u4, $0)) }) {
                return [.init(pid: opener.processIdentifier, started: Processes.startTime(of: opener.processIdentifier))]
            }
            return findBefore(a)
        }
        if let s2 = DefaultProfile.situation(mS.accounts), s2.kind == .windowOnly {
            let dS = DefaultProfileRunner(situation: s2, model: mS)
            mS.defaultProfile = dS
            dS.start()
            let innerStopped: () -> Bool = { if case .stopped? = dS.inner?.phase { return true }; return false }
            waitFor(30) { innerStopped() || failedD(dS) || dS.phase == .done }
            ClaudeWindow.seams.find = findBefore
            let rid = dS.record?.id ?? ""
            let back = dS.inner?.receipt?.back ?? -1
            check(innerStopped() && dS.phase == .moving && dS.isRunning && !dS.underWay && (1...2).contains(back) && DefaultProfile.unfinished()?.id == rid && !rid.isEmpty,
                  "default move stopped part way: its restore stopped after its first entry (\(back) back), the page still at moving but nothing under way: \(dS.phase) \(String(describing: dS.inner?.phase))")
            let profilesBefore = mS.accounts.map { "\($0.id) \($0.desktop) \($0.desktopDataDir)" }
            let usualBefore = (try? fm.contentsOfDirectory(atPath: (entry(usualDir, u4, 971) as NSString).deletingLastPathComponent))?.sorted() ?? []
            mS.defaultMoveLeft(rid)
            DefaultProfile.forgetCache()
            let rec = DefaultProfile.all().first { $0.id == rid }
            let rc = rec?.receipt.flatMap(SessionsRestore.load)
            check(mS.message == "Left as it is: what the move did stays as it is; nothing is undone." && rec?.leftAsIs != nil && rc?.leftAsIs != nil
                  && DefaultProfile.unfinished() == nil && Flows.blocker(profile: "dm2", for: .switching) == nil && dS.inner?.phase == .left,
                  "…Leave it as it is from the card in that session: the move and its restore closed, nothing held up, its page left: \(mS.message)")
            check(mS.accounts.map { "\($0.id) \($0.desktop) \($0.desktopDataDir)" } == profilesBefore && mS.accounts.first?.desktop == .standard
                  && ((try? fm.contentsOfDirectory(atPath: (entry(usualDir, u4, 971) as NSString).deletingLastPathComponent))?.sorted() ?? []) == usualBefore,
                  "…the profile's window kind stays as the move left it, and the usual window's entries as they were")
        } else {
            ClaudeWindow.seams.find = findBefore
            check(false, "the stopped default move: a window-only situation: \(String(describing: DefaultProfile.situation(mS.accounts)?.kind))")
        }
        opener.terminate()
        for k in [keyU, keyO] { stand[k]?.forEach { if $0.isRunning { kill($0.processIdentifier, SIGKILL) } }; stand[k] = [] }
        try? fm.removeItem(at: DefaultProfile.folder); DefaultProfile.forgetCache()
        try! Store.save(mD.accounts)
    } else {
        check(false, "the default move: a window-only situation: \(String(describing: DefaultProfile.situation(mD.accounts)?.kind))")
    }

    // ---- Cancel on a new profile: only the window started on the window folder it made quits, never the usual one
    stand[keyU] = [standIn()]
    // (New profile's order: Sign in's Claude Code folder, then the window step's folder after its look)
    var dA = NewAccountDraft(); dA.name = "Discard"
    try! NewAccountSetup.createCode(&dA)
    _ = NewAccountSetup.windowStepLook(&dA, accounts: [], runs: [])
    guard let ownA = NewAccountSetup.ownWindow(dA), let madeA = dA.createdDataDir else { check(false, "a new profile's window folder is made"); exit(1) }
    let keyA = Launcher.dataDirKey(of: ownA)
    stand[keyA] = [standIn()]
    let dataA = expand(madeA)
    check(keyA != keyU && NewAccountSetup.discardSummary(dA).lowercased().contains("quits its claude window"), "a new profile: its own window, said in Cancel's summary: \(NewAccountSetup.discardSummary(dA))")
    // the order: each look that finds the window gone records whether its folder was still there then
    let findBefore = ClaudeWindow.seams.find
    var goneWhileThere: [Bool] = []
    var watchDir = dataA
    ClaudeWindow.seams.find = { a in
        let found = findBefore(a)
        if found.isEmpty, Launcher.dataDirKey(of: a) != keyU { goneWhileThere.append(fm.fileExists(atPath: watchDir)) }
        return found
    }
    dA.name = "Renamed since"                                                           // (the window goes by the folder it made)
    let doneA = NewAccountSetup.discard(dA, claude: nil)
    let seenA = goneWhileThere                                              // (before this check's own looks)
    check(doneA && !ClaudeWindow.isOpen(ownA) && ClaudeWindow.isOpen(Account(usualProbe)) && !fm.fileExists(atPath: dataA) && !fm.fileExists(atPath: expand("~/.claude-discard")),
          "Cancel: the window on the folder it made quit (by that folder, whatever the name says), its folders gone, the usual Claude window left running")
    check(seenA.last == true, "…its quit was confirmed while its folder was still there: the folders go only after: \(seenA)")

    // a window that doesn't quit in time (asking about work under way): nothing removed, Cancel can be pressed again
    NewAccountSetup.discardWait = 1
    var dE = NewAccountDraft(); dE.name = "Busy"
    try! NewAccountSetup.createOrConnect(&dE)
    guard let ownE = NewAccountSetup.ownWindow(dE), let madeE = dE.createdDataDir else { check(false, "a busy profile's window folder is made"); exit(1) }
    stand[Launcher.dataDirKey(of: ownE)] = [standIn(ignoringTerm: true)]
    watchDir = expand(madeE)
    check(!NewAccountSetup.discard(dE, claude: nil) && ClaudeWindow.isOpen(ownE) && fm.fileExists(atPath: expand(madeE)) && fm.fileExists(atPath: expand("~/.claude-busy")),
          "Cancel: its window didn't quit in time: false, its folders kept (never deleted under it)")
    stand[Launcher.dataDirKey(of: ownE)]?.forEach { kill($0.processIdentifier, SIGKILL) }
    waitFor(2) { !ClaudeWindow.isOpen(ownE) }
    goneWhileThere = []
    check(NewAccountSetup.discard(dE, claude: nil) && !fm.fileExists(atPath: expand(madeE)) && !fm.fileExists(atPath: expand("~/.claude-busy")) && goneWhileThere.first == true,
          "…quit by its own answer, Cancel again: its folders go now: \(goneWhileThere)")
    NewAccountSetup.discardWait = 4
    // an existing Claude Code folder connected: its window still quits before the window folder it made goes
    try? fm.createDirectory(atPath: expand("~/.claude-dexist"), withIntermediateDirectories: true)
    var dB = NewAccountDraft(); dB.name = "Dexist"; dB.source = .existing; dB.existingDir = "~/.claude-dexist"
    try! NewAccountSetup.createCode(&dB)
    check(dB.connected && dB.createdConfigDir == nil && dB.createdDataDir == nil && !fm.fileExists(atPath: expand(dB.dataDir))
          && NewAccountSetup.windowStepDue(dB) && !dB.locked,
          "an existing folder connected (createCode): connected only, no window folder, the window step due, nothing locked (another choice can replace it)")
    _ = NewAccountSetup.windowStepLook(&dB, accounts: [], runs: [])
    guard let ownB = NewAccountSetup.ownWindow(dB) else { check(false, "the connected profile's window folder is made"); exit(1) }
    stand[Launcher.dataDirKey(of: ownB)] = [standIn()]
    watchDir = expand(dB.createdDataDir ?? "")
    goneWhileThere = []
    NewAccountSetup.discard(dB, claude: nil)
    let seenB = goneWhileThere
    check(dB.createdConfigDir == nil && !ClaudeWindow.isOpen(ownB) && ClaudeWindow.isOpen(Account(usualProbe)) && fm.fileExists(atPath: expand("~/.claude-dexist"))
          && !fm.fileExists(atPath: watchDir) && seenB.last == true,
          "Cancel after connecting an existing folder: its window quit too, before the window folder it made went (before, it kept running on a deleted folder); the Claude Code folder kept, the usual window running: \(seenB)")
    ClaudeWindow.seams.find = findBefore
    // no window folder of its own (the window off), or one that names the usual app's data: no window to quit
    var dC = NewAccountDraft(); dC.name = "Nowin"; dC.claudeWindow = false
    try! NewAccountSetup.createOrConnect(&dC)
    var dD = NewAccountDraft(); dD.name = "Forged"; dD.createdDataDir = FolderKey.standardDataDir
    check(dC.createdDataDir == nil && NewAccountSetup.ownWindow(dC) == nil && NewAccountSetup.ownWindow(dD) == nil,
          "no window folder made, or the usual app's: Cancel quits no window")
    NewAccountSetup.discard(dC, claude: nil)
    check(ClaudeWindow.isOpen(Account(usualProbe)), "…the usual Claude window still running")

    // a new separate-window folder with the Claude window off: ready once the Claude Code folder is there (no window folder is
    // made for it, so none is waited for); Create then goes on to sign-in, and never stops silently
    var dN = NewAccountDraft(); dN.name = "Nowinready"; dN.claudeWindow = false
    check(dN.window == .separate && !NewAccountSetup.foldersReady(dN) && !(NewAccountSetup.notReadyWhy(dN) ?? "").isEmpty,
          "window off, folder not made yet: not ready, and the reason is said: \(NewAccountSetup.notReadyWhy(dN) ?? "nil")")
    try! NewAccountSetup.createOrConnect(&dN)
    check(NewAccountSetup.foldersReady(dN) && NewAccountSetup.notReadyWhy(dN) == nil && dN.createdDataDir == nil && !fm.fileExists(atPath: expand(dN.dataDir)),
          "window off, Claude Code folder made: ready without a window folder")
    check(NewAccountSetup.linksReady(dN) && NewAccountSetup.signedInEmail(dN) == nil && !NewAccountSetup.checks(dN, accounts: [], runs: [], checked: true).contains { $0.blocks },
          "…the next step is signing in (folders done, not signed in, nothing blocks), not Create again")
    check(NewAccountSetup.lockedNote(dN).contains("Cancel and clean up"), "…Name and Folder say Cancel and clean up starts over (the Claude window switch isn't locked)")
    check(!NewAccountSetup.needsDesktop(dN) && !NewAccountSetup.windowStepDue(dN) && NewAccountSetup.desktopSignIn(dN) == .notChecked
          && !NewAccountSetup.checks(dN, accounts: [], runs: [], checked: false).contains { $0.section == .running },
          "…window off: no window sign-in step and no desktop-app look")
    // the Claude window turned on after the Claude Code folder: the window step's own look comes before its folder
    NewAccountSetup.windowOn(&dN)
    check(dN.claudeWindow && NewAccountSetup.windowStepDue(dN) && !NewAccountSetup.foldersReady(dN) && NewAccountSetup.needsDesktop(dN)
          && dN.createdDataDir == nil && !fm.fileExists(atPath: expand(dN.dataDir)),
          "window on after the Claude Code folder: its step due, the folders follow the switch (not ready), the window sign-in is a step again, and turning it on made no folder")
    check(NewAccountSetup.checks(dN, accounts: [], runs: [], checked: false).contains { $0.section == .running && $0.blocks },
          "…its desktop-app line waits for a look (never taken for closed before one)")
    let openApp = [ClaudeRun(id: 9901, kind: .desktop, folder: FolderKey.standardDataDir)]
    let heldOpen = NewAccountSetup.windowStepLook(&dN, accounts: [], runs: openApp)
    let heldNone = NewAccountSetup.windowStepLook(&dN, accounts: [], runs: nil)
    check(heldOpen?.hasPrefix("The desktop app is open") == true && heldNone == NewAccountSetup.failedWords && dN.createdDataDir == nil && !fm.fileExists(atPath: expand(dN.dataDir)),
          "…a look finding the desktop app open, or one that couldn't check, holds its folder: \(heldOpen ?? "nil") / \(heldNone ?? "nil")")
    check(NewAccountSetup.windowStepLook(&dN, accounts: [], runs: []) == nil && dN.createdDataDir == dN.dataDir && fm.fileExists(atPath: expand(dN.dataDir))
          && NewAccountSetup.foldersReady(dN) && !NewAccountSetup.windowStepDue(dN),
          "…a look finding it closed: the folder is made (makeWindowFolder) and recorded, and the folders are ready")
    // turned off again: the window this setup started on the folder it made quits first, then only that folder goes
    if let ownN = NewAccountSetup.ownWindow(dN) {
        stand[Launcher.dataDirKey(of: ownN)] = [standIn()]
        let offN = NewAccountSetup.windowOff(dN)
        check(offN == .off(quit: true) && !ClaudeWindow.isOpen(ownN) && !fm.fileExists(atPath: expand(dN.dataDir)) && fm.fileExists(atPath: expand(dN.configDir))
              && ClaudeWindow.isOpen(Account(usualProbe)),
              "window off after it was set up: its window quit first, the folder it made gone, the Claude Code folder and the usual window left: \(offN)")
        NewAccountSetup.turnedOff(&dN)
        check(!dN.claudeWindow && dN.createdDataDir == nil && NewAccountSetup.foldersReady(dN) && !NewAccountSetup.needsDesktop(dN)
              && NewAccountSetup.ownWindow(dN) == nil, "…the draft: no window, nothing of the window left for Cancel, the folders ready without it")
    } else { check(false, "window on after the Claude Code folder: its folder is this setup's own window folder") }
    NewAccountSetup.discard(dN, claude: nil)
    // New profile's order: Sign in makes the Claude Code folder alone (createCode), whether or not the desktop app is open
    // (it never writes that folder); the window's folder is the Claude window step's, after its own look
    var dS = NewAccountDraft(); dS.name = "Signfirst"
    let openNow = [ClaudeRun(id: 9902, kind: .desktop, folder: FolderKey.standardDataDir)]
    check(!NewAccountSetup.checks(dS, accounts: [], runs: openNow, checked: true).contains { $0.blocks && $0.section != .running },
          "Sign in first: the desktop app open holds nothing but the window's folder")
    try! NewAccountSetup.createCode(&dS)
    check(fm.fileExists(atPath: expand(dS.configDir)) && dS.createdConfigDir == dS.configDir && dS.createdDataDir == nil && !fm.fileExists(atPath: expand(dS.dataDir))
          && NewAccountSetup.windowStepDue(dS) && !NewAccountSetup.foldersReady(dS),
          "…createCode makes the Claude Code folder alone: the window step is due, the profile not ready yet")
    check(NewAccountSetup.windowStepLook(&dS, accounts: [], runs: openNow)?.hasPrefix("The desktop app is open") == true && dS.createdDataDir == nil
          && !dS.continueAnyway,
          "…the window step's look holds the window's folder while the desktop app is open, and leaves no Continue anyway behind")
    // the window turned on again asks about the desktop app again, whatever an earlier Continue anyway said
    var again = dS; again.continueAnyway = true
    NewAccountSetup.windowOn(&again)
    check(again.claudeWindow && !again.continueAnyway, "windowOn: Continue anyway is reset")
    // the gates the page and the model share: the name first, then the red lines; where a sign-in may run; Create
    var gate = NewAccountDraft()
    check(NewAccountSetup.signInWait(gate, accounts: []) == "Name the profile first.", "no name: Sign in waits for the name")
    gate.name = "Main"
    let mainEntry = AccountEntry(id: "main", name: "Main", label: "MAIN", configDir: "~/.claude-mainx")
    check(NewAccountSetup.signInWait(gate, accounts: [mainEntry]) == "Fix the red lines first." && NewAccountSetup.signInWait(gate, accounts: []) == nil,
          "a name clash: Sign in waits for the red line; a free name: it can go")
    let unnamedNext = NewAccountSetup.forSignIn(NewAccountDraft(), email: "")
    check(NewAccountSetup.signInWait(unnamedNext, accounts: []) != nil && !unnamedNext.started && !fm.fileExists(atPath: expand(unnamedNext.newConfigDir)),
          "no name: the sign-in's draft waits, and nothing is made")
    check(NewAccountSetup.signInAllowed(NewAccountDraft()), "nothing made: a sign-in may run (in a new folder)")
    try? fm.createDirectory(atPath: expand("~/.claude-gatesigned"), withIntermediateDirectories: true)
    sign("~/.claude-gatesigned", u2)
    var signedConn = NewAccountDraft(); signedConn.name = "Gatesigned"; signedConn.source = .existing; signedConn.existingDir = "~/.claude-gatesigned"
    try! NewAccountSetup.createCode(&signedConn)
    let toNew = NewAccountSetup.forSignIn(signedConn, email: "")
    check(toNew.source == .new && !toNew.connected && NewAccountSetup.signInAllowed(signedConn),
          "a connected folder that's signed in, nothing made: a sign-in from Account goes to a new folder, never into it")
    _ = NewAccountSetup.windowStepLook(&signedConn, accounts: [], runs: [])
    check(signedConn.locked && !NewAccountSetup.signInAllowed(signedConn),
          "…once its window's folder is made: no sign-in in the connected folder, ever (it is used as it is)")
    NewAccountSetup.discard(signedConn, claude: nil)
    try? fm.createDirectory(atPath: expand("~/.claude-gateempty"), withIntermediateDirectories: true)
    var emptyConn = NewAccountDraft(); emptyConn.name = "Gateempty"; emptyConn.source = .existing; emptyConn.existingDir = "~/.claude-gateempty"
    try! NewAccountSetup.createCode(&emptyConn)
    _ = NewAccountSetup.windowStepLook(&emptyConn, accounts: [], runs: [])
    let stays = NewAccountSetup.forSignIn(emptyConn, email: "")
    check(NewAccountSetup.emptyConnected(emptyConn) && NewAccountSetup.signInAllowed(emptyConn) && stays.source == .existing && stays.connected,
          "a connected folder with no account yet: its first sign-in runs there")
    NewAccountSetup.discard(emptyConn, claude: nil)
    try? fm.removeItem(atPath: expand("~/.claude-gatesigned")); try? fm.removeItem(atPath: expand("~/.claude-gateempty"))
    // Create's gate (the page's key and SettingsModel.finishNew): ready folders, no red line, nothing under way
    var fin = NewAccountDraft(); fin.name = "Gatefin"; fin.claudeWindow = false
    check(!NewAccountSetup.canFinish(fin, accounts: [], discarding: false, windowBusy: false), "Create: not before the Claude Code folder")
    try! NewAccountSetup.createCode(&fin)
    check(NewAccountSetup.canFinish(fin, accounts: [], discarding: false, windowBusy: false)
          && !NewAccountSetup.canFinish(fin, accounts: [], discarding: true, windowBusy: false)
          && !NewAccountSetup.canFinish(fin, accounts: [], discarding: false, windowBusy: true),
          "Create: its folders ready, it can; not while Cancel or the window switch removes something")
    var finRunning = fin; finRunning.signInRunning = true
    let gatefinEntry = AccountEntry(id: "gf", name: "Gatefin", label: "GF", configDir: "~/.claude-gfother")
    check(!NewAccountSetup.canFinish(finRunning, accounts: [], discarding: false, windowBusy: false)
          && !NewAccountSetup.canFinish(fin, accounts: [gatefinEntry], discarding: false, windowBusy: false),
          "Create: not while a sign-in runs, nor with a red line (the name taken)")
    var finWin = fin; NewAccountSetup.windowOn(&finWin)
    check(!NewAccountSetup.canFinish(finWin, accounts: [], discarding: false, windowBusy: false), "Create: with the window on, not before its folder")
    NewAccountSetup.discard(fin, claude: nil)
    // On this Mac's menu bar icon: on from New profile's page (startNew), off for first run's and the default profile's
    // drafts; a new profile's look is Two bars, Levels, its label, Countdown, while MenuBarLook's own default keeps no label
    let mb: NewAccountDraft = { var d = NewAccountDraft(); d.name = "Mbar"; return d }()
    let mbLook = mb.entry.menuBarLook
    check(!mb.entry.menuBar && mbLook.label && mbLook.style == .bars && mbLook.colours == .levels && mbLook.whenFull == .countdown
          && !MenuBarLook().label,
          "a new profile's menu bar look: Two bars, Levels, its label, Countdown (MenuBarLook's own default unchanged), the icon off unless asked")
    // startNew's own draft (not a hand-set one): the page starts with the icon on, and the profile it makes gets it
    let mbModel = SettingsModel(); mbModel.accounts = []
    mbModel.startNew()
    check(mbModel.draft?.menuBar == true && mbModel.draft?.entry.menuBar == true && mbModel.draft?.entry.menuBarLook.label == true,
          "New profile's page starts with the menu bar icon on, and the profile gets it with its label")
    mbModel.draft = nil
    // the default profile's offer makes its profile with no menu bar icon (first run's: Checks/firstrun)
    if case .success(let made) = DefaultProfileRunner.makeDefaultProfile(from: AccountEntry(id: "olddp", name: "Olddp", label: "OLD", configDir: "~/.claude-olddp"),
                                                                       among: [], seat: u1) {
        check(!made.menuBar, "the default profile's offer: no menu bar icon")
    } else { check(false, "the default profile's offer makes its profile") }
    // a new folder that was already there (not made by this setup) is never "ready": a red line holds Sign in, and nothing
    // is made in it
    try? fm.createDirectory(atPath: expand("~/.claude-preexist"), withIntermediateDirectories: true)
    var pre = NewAccountDraft(); pre.name = "Preexist"
    let preNext = NewAccountSetup.forSignIn(pre, email: "")
    check(!NewAccountSetup.codeReady(pre) && !NewAccountSetup.foldersReady(pre) && !NewAccountSetup.windowStepDue(pre)
          && NewAccountSetup.signInWait(pre, accounts: []) == "Fix the red lines first."
          && NewAccountSetup.signInWait(preNext, accounts: []) == "Fix the red lines first." && preNext.createdConfigDir == nil,
          "a new folder already there: not ready, Sign in waits for its red line, nothing made in it")
    pre.claudeWindow = false
    check(!NewAccountSetup.canFinish(pre, accounts: [], discarding: false, windowBusy: false), "…and Create can't take it")
    try? fm.removeItem(atPath: expand("~/.claude-preexist"))
    // Continue anyway: the look made with it makes the window's folder while the desktop app is open, and keeps the answer
    var dCA = NewAccountDraft(); dCA.name = "Anyway"
    try! NewAccountSetup.createCode(&dCA)
    check(NewAccountSetup.windowStepLook(&dCA, accounts: [], runs: openNow, anyway: true) == nil && dCA.createdDataDir == dCA.dataDir
          && fm.fileExists(atPath: expand(dCA.dataDir)) && dCA.continueAnyway,
          "Continue anyway: the window's folder is made with the desktop app open, and recorded for Cancel")
    check(NewAccountSetup.discard(dCA, claude: nil) && !fm.fileExists(atPath: expand(dCA.dataDir)) && !fm.fileExists(atPath: expand(dCA.configDir)),
          "…Cancel then removes both folders it made")
    // another folder before anything is made (the Folder pop-up, a found account, a sign-in to a new folder): what the last
    // folder's sign-in left goes with it, so neither a waiting sign-in nor its end sticks to the new folder
    var repl = NewAccountDraft(); repl.name = "Repl"; repl.source = .existing; repl.existingDir = "~/.claude-replx"; repl.connected = true
    repl.signInAsked = Date(); repl.signInRunning = true; repl.seatAtAsk = u2; repl.continueAnyway = true
    NewAccountSetup.replaceFolder(&repl, existing: "~/.claude-reply")
    check(repl.source == .existing && repl.existingDir == "~/.claude-reply" && !repl.connected && repl.signInAsked == nil && !repl.signInRunning
          && repl.seatAtAsk == nil && repl.signInSaid == nil && !repl.continueAnyway && !NewAccountSetup.waiting(repl),
          "another existing folder chosen: unconnected, and no sign-in waiting, ended or asked about from the last one")
    repl.signInAsked = Date(); repl.signInRunning = true
    NewAccountSetup.replaceFolder(&repl, existing: nil)
    check(repl.source == .new && repl.existingDir == nil && repl.signInAsked == nil && !repl.signInRunning, "a new folder chosen: the same")
    var viaSignIn = NewAccountDraft(); viaSignIn.name = "Viasign"; viaSignIn.source = .existing; viaSignIn.existingDir = "~/.claude-gatesigned2"
    viaSignIn.connected = true; viaSignIn.signInAsked = Date(); viaSignIn.continueAnyway = true
    try? fm.createDirectory(atPath: expand("~/.claude-gatesigned2"), withIntermediateDirectories: true)
    sign("~/.claude-gatesigned2", u3)
    let viaNew = NewAccountSetup.forSignIn(viaSignIn, email: "")
    check(viaNew.source == .new && viaNew.signInAsked == nil && !viaNew.continueAnyway, "a sign-in to a new folder: the connected folder's sign-in state goes too")
    try? fm.removeItem(atPath: expand("~/.claude-gatesigned2"))
    // the name emptied after a folder was connected: a red line, so Create can't add a profile with no name
    try? fm.createDirectory(atPath: expand("~/.claude-noname"), withIntermediateDirectories: true)
    sign("~/.claude-noname", u4)
    var noName = NewAccountDraft(); noName.name = "Noname"; noName.claudeWindow = false; noName.source = .existing; noName.existingDir = "~/.claude-noname"
    try! NewAccountSetup.createCode(&noName)
    check(NewAccountSetup.canFinish(noName, accounts: [], discarding: false, windowBusy: false), "connected, named: Create can")
    noName.name = "  "
    check(!NewAccountSetup.canFinish(noName, accounts: [], discarding: false, windowBusy: false)
          && NewAccountSetup.checks(noName, accounts: [], runs: [], checked: true).contains { $0.section == .account && $0.state == .bad },
          "…its name emptied: a red line, and Create can't")
    check(NewAccountSetup.checks(NewAccountDraft(), accounts: [], runs: [], checked: true).contains { $0.section == .account && $0.state == .wait && !$0.blocks },
          "no name yet, nothing made: a grey hint, not a red line")
    check(NewAccountSetup.discardSummary(noName) == "~/.claude-noname stays as it is, signed in." && NewAccountSetup.discard(noName, claude: nil)
          && fm.fileExists(atPath: expand("~/.claude-noname")),
          "Cancel with a connected folder: said to stay as it is, signed in, and it does: \(NewAccountSetup.discardSummary(noName))")
    // a connected folder whose only account is an unconfirmed sign-in's guess: its retry stays there, and Cancel doesn't
    // call it signed in
    noName.name = "Noname"
    noName.signInSaid = SignInSaid(.unverified(SignedInAccount(email: u4.email!, origin: .record)), configDir: noName.configDir, follows: false)
    check(noName.unconfirmed && NewAccountSetup.emptyConnected(noName) && NewAccountSetup.forSignIn(noName, email: "").source == .existing
          && NewAccountSetup.keptWords(noName) == "~/.claude-noname stays as it is",
          "an unconfirmed first sign-in in a connected folder: the retry runs there, and it isn't called signed in")
    try? fm.removeItem(atPath: expand("~/.claude-noname"))
    // the address row's Sign in on a connected, signed-in folder goes to a new folder: when that folder is in the way (it
    // exists already), the row says so itself, never a silent press
    try? fm.createDirectory(atPath: expand("~/.claude-rowsigned"), withIntermediateDirectories: true)
    sign("~/.claude-rowsigned", u1)
    var row = NewAccountDraft(); row.name = "Rowclash"; row.source = .existing; row.existingDir = "~/.claude-rowsigned"
    try! NewAccountSetup.createCode(&row)
    check(NewAccountSetup.addressWait(row, accounts: []) == nil, "the address row on a connected folder: its new folder is free, Sign in can go")
    try? fm.createDirectory(atPath: expand(row.newConfigDir), withIntermediateDirectories: true)
    let rowWhy = NewAccountSetup.addressWait(row, accounts: [])
    check(rowWhy?.hasPrefix(row.newConfigDir + " already exists") == true && NewAccountSetup.signInWait(row, accounts: []) == nil,
          "…its new folder already there: the row says that folder is in the way (the connected one itself holds nothing): \(rowWhy ?? "nil")")
    var rowUnnamed = row; rowUnnamed.name = ""
    check(NewAccountSetup.addressWait(rowUnnamed, accounts: []) == "Name the profile first.", "…no name: the row waits for the name, nothing is made")
    try? fm.removeItem(atPath: expand(row.newConfigDir)); try? fm.removeItem(atPath: expand("~/.claude-rowsigned"))
    check(NewAccountSetup.discardSummary(dS).contains("~/.claude-signfirst") && !NewAccountSetup.discardSummary(dS).contains("desktop data folder"),
          "…Cancel's summary names the Claude Code folder and no window folder: \(NewAccountSetup.discardSummary(dS))")
    check(NewAccountSetup.discard(dS, claude: nil) && !fm.fileExists(atPath: expand(dS.configDir)) && !fm.fileExists(atPath: expand(dS.dataDir)),
          "…Cancel after Sign in's folder alone: the Claude Code folder goes, no window folder to remove")
    // a window this setup didn't start (its folder was there before) is never quit: the switch stays on, its folder kept
    var dX = NewAccountDraft(); dX.name = "Notours"
    try? fm.createDirectory(atPath: expand(dX.dataDir), withIntermediateDirectories: true)
    try! NewAccountSetup.createOrConnect(&dX)
    let theirs = Account(dX.entry), keyX = Launcher.dataDirKey(of: theirs)
    stand[keyX] = [standIn()]
    check(dX.createdDataDir == nil && NewAccountSetup.windowOff(dX) == .kept(NewAccountSetup.notOurWindow) && ClaudeWindow.isOpen(theirs) && fm.fileExists(atPath: expand(dX.dataDir)),
          "window off with a window this setup didn't start open: the switch stays on, that window not quit, its folder kept")
    stand[keyX]?.forEach { kill($0.processIdentifier, SIGKILL) }
    waitFor(2) { !ClaudeWindow.isOpen(theirs) }
    check(NewAccountSetup.windowOff(dX) == .off(quit: false) && fm.fileExists(atPath: expand(dX.dataDir)),
          "…closed meanwhile: it goes off, and the folder this setup didn't make stays")
    NewAccountSetup.discard(dX, claude: nil)
    try? fm.removeItem(atPath: expand(dX.dataDir))
    // the same with the window on: the window folder is still needed
    var dW = NewAccountDraft(); dW.name = "Winready"
    try! NewAccountSetup.createOrConnect(&dW)
    check(NewAccountSetup.foldersReady(dW), "window on, both folders made: ready")
    try? fm.removeItem(atPath: expand(dW.dataDir))
    check(!NewAccountSetup.foldersReady(dW) && NewAccountSetup.notReadyWhy(dW)?.contains(dW.dataDir) == true, "window on, its data folder missing: not ready, and the reason names it")
    NewAccountSetup.discard(dW, claude: nil)

    // the window opened again while Cancel signs out (the sign-out takes a moment): its folders stay, Cancel again removes them
    var dF = NewAccountDraft(); dF.name = "Reopen"
    try! NewAccountSetup.createOrConnect(&dF)
    sign(dF.configDir, u2)
    guard let ownF = NewAccountSetup.ownWindow(dF), let madeF = dF.createdDataDir else { check(false, "the reopen profile's window folder is made"); exit(1) }
    let keyF = Launcher.dataDirKey(of: ownF)
    stand[keyF] = [standIn()]
    var signOuts = 0
    ClaudeCLI.logoutSeam = { _, _ in signOuts += 1; if signOuts == 1 { stand[keyF] = [standIn()] }; return true }
    check(!NewAccountSetup.discard(dF, claude: "/usr/bin/true") && signOuts == 1 && ClaudeWindow.isOpen(ownF)
          && fm.fileExists(atPath: expand(madeF)) && fm.fileExists(atPath: expand(dF.configDir)),
          "Cancel: the window opened again during the sign-out: false, its folders kept (never deleted under it)")
    check(NewAccountSetup.discard(dF, claude: "/usr/bin/true") && !ClaudeWindow.isOpen(ownF) && !fm.fileExists(atPath: expand(madeF)) && !fm.fileExists(atPath: expand(dF.configDir)),
          "…Cancel again: it quits, and its folders go now")
    ClaudeCLI.logoutSeam = nil

    // ---- the finish line through the real SwitchRunner: Claude Code's folder is on ben already (a switch made elsewhere)
    // while the Claude app is still on ann, signed in to ann's Team organisation. Switch to Claude Code's own account
    // (codeTarget) closes the window, moves the app's sessions from the app's own scope (SwitchOffer.appLogin: ann's Team
    // organisation, never the standby entry's last one) to ben's, opens no sign-in (no Terminal script) and is reached at
    // once; the receipt is the finish line's, finished and linked, and the window it closed opens again
    let annF = seat(46, "ann-finish@example.com"), benF = seat(47, "ben-finish@example.com")
    let annTeam = Seat(account: annF.account, organization: uuid(246), email: annF.email)
    let wdFL = expand("~/Library/Application Support/Claude-finl")
    sign("~/.claude-finl", benF)
    var fl = profile("finl", "~/.claude-finl", benF, standby: [StandbyAccount(email: annF.email!, seat: annF, id: "ka")])
    fl.desktop = .separate; fl.desktopDataDir = wdFL; fl.claudeWindow = true
    try! Store.save([fl])
    let mFL = SettingsModel()
    mFL.accounts = [fl]
    let keepAppLogin = SwitchOffer.appLogin, keepSettled = SwitchEngine.settled
    SwitchOffer.appLogin = { _ in AppSignIn.Login(account: annTeam.account, org: annTeam.organization, state: .known, source: "log", at: Date()) }
    SwitchEngine.settled = { ClaudeWindow.afterSwitch($0, activate: false) }
    var flRec = StatusRecord(state: "ok"); flRec.loginEmail = benF.email; flRec.weekly = 12
    // (the reading with its account and organisation ids, so Claude Code's seat is known: the finish line's target is that seat)
    flRec.resolved = AccountResolver.resolve(fl, among: [fl], app: SwitchOffer.appLogin(fl), code: benF, loginEmail: benF.email,
                                             loginAccount: benF.account, loginOrganization: benF.organization, names: [:])
    _ = Store.writeStatus(fl.id, flRec)
    put(entry(wdFL, annTeam, 971), #"{"sessionId":"local_\#(uuid(971))"}"#)     // the app's own scope: moves
    put(entry(wdFL, annF, 972), #"{"sessionId":"local_\#(uuid(972))"}"#)        // the standby entry's last scope: never read
    let keyFL = Launcher.dataDirKey(of: Account(fl))
    stand[keyFL] = [standIn()]
    winOpened = []
    let scriptsBefore = opened.count
    if let flTarget = fl.codeTarget(AccountView.of(flRec)) {
        let rFL = mFL.runner(of: "finl")
        rFL.start(flTarget)
        waitFor(15) { rFL.phase != .closing && rFL.phase != .moving }
        waitFor(5) { winOpened.contains(keyFL) }
        let rc = rFL.receipt
        check(rFL.phase == .reached && opened.count == scriptsBefore && Account.signedInSeat(configDir: fl.configDir)?.same(benF) == true,
              "finish line: reached at once, no sign-in opened (no Terminal script), the folder still on ben: \(rFL.phase) \(rFL.failedStep.map { "\($0)" } ?? "")")
        check(!fm.fileExists(atPath: entry(wdFL, annTeam, 971)) && fm.fileExists(atPath: entry(wdFL, benF, 971))
              && fm.fileExists(atPath: entry(wdFL, annF, 972)) && !fm.fileExists(atPath: entry(wdFL, benF, 972)),
              "finish line: the session moved from the Claude app's own scope (ann's Team organisation) to ben's; the standby entry's last scope untouched")
        check(rc?.finishLine == true && rc?.finished != nil && rc?.linked != nil && rc?.from == SeatID(annTeam) && rc?.closedWindow == true,
              "finish line: its receipt is the finish line's, from the app's seat, finished and linked: \(String(describing: rc?.from))")
        check(winOpened == [keyFL] && !SwitchMarker.blocks(Account(fl)), "finish line: the window closed for the move opened again once linked: \(winOpened)")
    } else { check(false, "finish line: Claude Code's own account is a target (codeTarget)") }
    SwitchOffer.appLogin = keepAppLogin; SwitchEngine.settled = keepSettled
    Store.removeStatus(fl.id)

    SettingsModel.applyInstalls = installs
    ClaudeWindow.seams = .real
    WindowHold.every = 0.5; WindowHold.stallAfter = 45; WindowHold.lateCloseFor = 60
    for (_, ps) in stand { ps.forEach { if $0.isRunning { kill($0.processIdentifier, SIGKILL) } } }
}

// ============ 23. SignInFiles: a watched folder deleted and made again, or not there at first, is watched again ============
do {
    SignInFiles.retryEvery = 0.2
    var changes = 0
    let w = SignInFiles(onChange: { changes += 1 })
    let a = expand("~/watch-a"), late = expand("~/watch-late")
    try? fm.removeItem(atPath: a); try? fm.removeItem(atPath: late)
    try? fm.createDirectory(atPath: a, withIntermediateDirectories: true)
    func spin(_ s: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    func until(_ s: TimeInterval, _ ok: () -> Bool) { let end = Date().addingTimeInterval(s); while !ok() && Date() < end { spin(0.05) } }
    w.watch(folders: [a, late])
    check(w.watching == [a], "a folder there is watched; one not there yet isn't (looked for again)")
    put(a + "/.claude.json", "{}")
    until(3) { changes > 0 }
    check(changes >= 1, "a file written in a watched folder: a change (\(changes))")
    // deleted and made again: let go at once, watched again by its path, and a write in the new one is seen
    try? fm.removeItem(atPath: a)
    until(3) { !w.watching.contains(a) }
    check(!w.watching.contains(a), "the folder deleted: its watch let go")
    try? fm.createDirectory(atPath: a, withIntermediateDirectories: true)
    until(3) { w.watching.contains(a) }
    check(w.watching.contains(a), "…made again: watched again by its path")
    spin(1.3); changes = 0
    put(a + "/.claude.json", #"{"x":1}"#)
    until(3) { changes > 0 }
    check(changes >= 1, "…and a write in the new folder is seen (\(changes))")
    // not there at first: watched once it comes, and its coming is a change
    spin(1.3); changes = 0
    try? fm.createDirectory(atPath: late, withIntermediateDirectories: true)
    until(3) { w.watching.contains(late) && changes > 0 }
    check(w.watching == [a, late] && changes >= 1, "a folder not there at first: watched once it comes, as a change (\(changes))")
    // moved away: let go, the path looked for again
    try? fm.moveItem(atPath: late, toPath: late + "-moved")
    until(3) { !w.watching.contains(late) }
    check(w.watching == [a], "a watched folder moved away: let go, its path looked for again")
    w.watch(folders: [])
    check(w.watching.isEmpty, "watching nothing: every watch closed")
    try? fm.removeItem(atPath: a); try? fm.removeItem(atPath: late + "-moved")
    SignInFiles.retryEvery = 5
}

// ── Dock icon ▸ Open Claude: the Click, Opens from and With Dock icon of 26.12.x and earlier, read once ──
do {
    func entry(_ extra: String) -> AccountEntry? {
        let json = #"{"id":"oc","name":"OC","label":"OC","configDir":"~/.claude-oc""# + (extra.isEmpty ? "" : "," + extra) + "}"
        return try? JSONDecoder().decode(AccountEntry.self, from: Data(json.utf8))
    }
    let cases: [(String, Bool, String)] = [
        ("", true, "nothing stored: on (the default)"),
        (#""clickAction":"peekThenOpen""#, true, "Click ▸ Usage, then Claude: on"),
        (#""clickAction":"open","peekSeconds":0.5"#, true, "Click ▸ Open Claude: on"),
        (#""clickAction":"details""#, false, "Click ▸ Details panel: off"),
        (#""clickAction":"peekThenOpen","opensFromDock":false"#, false, "Opens from ▸ Only when asked with Usage, then Claude: off"),
        (#""clickAction":"open","opensFromDock":false"#, false, "Only when asked with Open Claude: off"),
        (#""clickAction":"details","opensFromDock":true"#, false, "Dock click too with Details panel: off"),
        (#""opensFromDock":false"#, false, "Only when asked, no click stored: off"),
        (#""clickAction":"peekThenOpen","windowFollowsDock":false"#, true, "With Dock icon off while Click opened Claude: on (it now quits with the icon)"),
        (#""clickAction":"details","windowFollowsDock":true"#, false, "With Dock icon on with Details panel: off (Click decides)"),
        (#""clickShowsDetails":true"#, false, "older still, the click showed details: off"),
        (#""clickShowsDetails":false"#, true, "older still, the click opened Claude: on"),
        (#""clickAction":"someday""#, true, "a click this version doesn't know: on (the default), the profile still read"),
        (#""dockOpensClaude":false,"clickAction":"peekThenOpen""#, false, "Open Claude stored: it wins over an old click"),
        (#""dockOpensClaude":true,"opensFromDock":false"#, true, "…and over an old Opens from"),
    ]
    for (extra, want, what) in cases {
        let e = entry(extra)
        check(e?.dockOpensClaude == want && e?.runs.windowFollowsDock == want,
              "Open Claude from an older file: \(what) (got \(String(describing: e?.dockOpensClaude)))")
    }
    // Usage shows for: Click ▸ Open Claude (Claude straight away) is Open Claude with none; the others keep their duration
    check(entry(#""clickAction":"open","peekSeconds":0.5"#)?.peekSeconds == PeekDuration.none && entry(#""clickAction":"open","peekSeconds":0.5"#)?.openClaudeOnWords == "at once"
          && entry(#""clickAction":"open","peekSeconds":0.5"#)?.dockClickOpensAtOnce == true
          && entry(#""clickShowsDetails":false,"peekSeconds":2"#)?.peekSeconds == PeekDuration.none,
          "Click ▸ Open Claude (and the older click that opened Claude): Open Claude on, Usage shows for ▸ none (at once)")
    check(entry(#""clickAction":"peekThenOpen","peekSeconds":0.5"#)?.peekSeconds == 0.5 && entry(#""clickAction":"details","peekSeconds":2"#)?.peekSeconds == 2
          && entry(#""clickAction":"open","opensFromDock":false,"peekSeconds":0.5"#)?.peekSeconds == 0.5
          && entry(#""dockOpensClaude":true,"clickAction":"open","peekSeconds":0.5"#)?.peekSeconds == 0.5 && entry("")?.peekSeconds == 3,
          "Usage shows for kept: Usage, then Claude, Details panel, Only when asked, and any file with Open Claude stored")
    // Dock app runs: kept, With Claude as it was, also without a Claude window (shown and run as When you start it there,
    // With Claude again once the window is back on)
    check(entry(#""dockRuns":"whenStarted","clickAction":"details""#)?.dockRuns == .whenStarted && entry(#""dockRuns":"withWindow""#)?.dockRuns == .withWindow
          && entry(#""dockRuns":"atLogin","claudeWindow":false"#)?.dockRuns == .atLogin
          && entry(#""dockRuns":"withWindow","claudeWindow":false"#)?.dockRuns == .withWindow,
          "Dock app runs kept as saved, With Claude also without a Claude window")
    if var e = entry(#""dockRuns":"withWindow","claudeWindow":false"#), let d = try? JSONEncoder().encode(e),
       let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
        check(o["dockRuns"] as? String == "withWindow" && AccountSettings.runsShown(e) == .whenStarted && !e.runs.withWindow && !e.runs.atLogin,
              "…written as withWindow; without the window it shows as When you start it, and runs only when started")
        e.claudeWindow = true
        check(AccountSettings.runsShown(e) == .withWindow && e.runs.withWindow, "…the window back on: With Claude again")
    } else { check(false, "Dock app runs: an entry encoded") }
    // Open Claude on: a click opens the window after the usage, and the window opens and quits with the Dock icon; only
    // with a Dock icon and a Claude window
    check(entry("")?.dockClickOpensWindow == true && entry(#""claudeWindow":false"#)?.dockClickOpensWindow == false
          && entry(#""clickAction":"details""#)?.dockClickOpensWindow == false,
          "a Dock click opens the window only with Open Claude on and a Claude window")
    check(entry(#""iconHidden":true"#)?.runs.windowFollowsDock == false && entry(#""claudeWindow":false"#)?.runs.windowFollowsDock == false,
          "the window opens and quits with the Dock icon only with a Dock icon and a Claude window")
    // written: Open Claude only, never the old keys; read back the same
    if let e = entry(#""clickAction":"details","opensFromDock":true,"windowFollowsDock":true"#), let d = try? JSONEncoder().encode(e),
       let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
        check(o["dockOpensClaude"] as? Bool == false && o["clickAction"] == nil && o["opensFromDock"] == nil && o["windowFollowsDock"] == nil
              && o["clickShowsDetails"] == nil && (try? JSONDecoder().decode(AccountEntry.self, from: d))?.dockOpensClaude == false,
              "the profiles file is written with Open Claude alone, and read back the same")
    } else { check(false, "Open Claude: an entry encoded") }
    check(SessionsMove.carried.contains("dockOpensClaude") && !SessionsMove.carried.contains("clickAction") && !SessionsMove.carried.contains("opensFromDock")
          && !SessionsMove.carried.contains("windowFollowsDock") && SessionsMove.carriedBefore == ["clickAction", "opensFromDock"],
          "a move carries Open Claude, and reads an older move's Click and Opens from (never writes them)")
}

// ============ 30. no lock, no change: accounts.lock and dock.lock fail closed ============
/// Another holder of a lock file (a flock through a descriptor of its own, as another process has it), let go of by `free`.
func holding(_ path: String) -> (free: () -> Void, had: Bool) {
    let fd = open(path, O_RDWR | O_CREAT, 0o600)
    let had = fd >= 0 && flock(fd, LOCK_EX | LOCK_NB) == 0
    return ({ flock(fd, LOCK_UN); close(fd) }, had)
}
do {
    check(Store.lockWait == 10 && DockWriter.lockWait == 60, "a change waits 10 s for the profiles file's lock and 60 s for the Dock's")
    let config = Store.configURL.path, lock = Store.folder.appendingPathComponent("accounts.lock").path
    let one = profile("lk", "~/.claude-lk", nil)
    try? fm.removeItem(atPath: config)
    try! Store.save([one])
    let bytes = fm.contents(atPath: config)
    var renamed = one; renamed.name = "Renamed"
    func refused() -> (why: FileLock.Refused?, asked: Bool) {
        var asked = false
        do { try Store.edit { _ in asked = true; return [renamed] }; return (nil, asked) } catch { return (error as? FileLock.Refused, asked) }
    }
    let waits = (Store.lockWait, DockWriter.lockWait)
    Store.lockWait = 0.3; DockWriter.lockWait = 0.3
    let other = holding(lock), from = Date()
    var r = refused()
    let took = Date().timeIntervalSince(from)
    check(other.had && r.why == .held && !r.asked && took >= 0.3 && took < 3, "accounts.lock held all the while: the change is refused after the wait, never made without it (\(took))")
    check(!Store.update("lk") { $0.iconHidden = true } && fm.contents(atPath: config) == bytes, "…update says so, and the file is byte for byte as it was")
    check(PlainWords.why(FileLock.Refused.held).contains("nothing was written"), "…in words for the window")
    DispatchQueue.global().asyncAfter(deadline: .now() + 0.4) { other.free() }
    Store.lockWait = 5
    check(Store.update("lk") { $0.name = "Later" } && Store.load().first?.name == "Later", "let go of within the wait: the change is made")
    Store.lockWait = 0.3
    let later = fm.contents(atPath: config)
    // a link, a folder or a pipe in the lock file's place
    let target = Store.folder.appendingPathComponent("elsewhere").path
    put(target, "theirs")
    for (what, make) in [("a link", { try! fm.createSymbolicLink(atPath: lock, withDestinationPath: target) }),
                         ("a link to nothing", { try! fm.createSymbolicLink(atPath: lock, withDestinationPath: target + "-none") }),
                         ("a folder", { try! fm.createDirectory(atPath: lock, withIntermediateDirectories: false) }),
                         ("a pipe", { mkfifo(lock, 0o600) })] as [(String, () -> Void)] {
        try? fm.removeItem(atPath: lock); make()
        r = refused()
        check(r.why == .unopenable && !r.asked && fm.contents(atPath: config) == later, "accounts.lock is \(what): refused at once, nothing written")
    }
    check(fm.contents(atPath: target) == Data("theirs".utf8) && !fm.fileExists(atPath: target + "-none"), "…and nothing behind a link is touched or made")
    try? fm.removeItem(atPath: lock); try? fm.removeItem(atPath: target)
    check(refused().why == nil && Store.load().first?.name == "Renamed", "a plain lock file again: the change is made")

    // the Dock's writer, on a stand-in
    let real = (DockWriter.backend, DockWriter.lockURL)
    let dockLock = Store.folder.appendingPathComponent("lk/dock.lock")
    var lists: DockWriter.Lists? = DockWriter.Lists(pinned: [DockManager.tile(URL(fileURLWithPath: "/Applications/Other.app"))], recent: [])
    var reads = 0, writes = 0
    DockWriter.lockURL = dockLock
    DockWriter.backend = DockWriter.Backend(read: { reads += 1; return lists }, write: { lists = $0; writes += 1 }, restart: {})
    func pin() -> Bool { DockWriter.updateNow("check") { $0.pinned = DockManager.pinned($0.pinned, URL(fileURLWithPath: "/Applications/Mine.app"), after: "") } }
    try? fm.createDirectory(at: dockLock.deletingLastPathComponent(), withIntermediateDirectories: true)
    let writer = holding(dockLock.path)
    check(writer.had && !pin() && reads == 0 && writes == 0, "dock.lock held all the while: false, the Dock neither read nor written")
    writer.free()
    try? fm.removeItem(at: dockLock); try! fm.createSymbolicLink(atPath: dockLock.path, withDestinationPath: target)
    check(!pin() && reads == 0 && writes == 0 && !fm.fileExists(atPath: target), "dock.lock is a link: the same")
    try? fm.removeItem(at: dockLock)
    let kept = lists
    lists = nil
    check(!pin() && writes == 0, "the Dock's lists can't be read: nothing is written over them")
    lists = kept
    check(pin() && writes == 1 && lists?.pinned.count == 2, "free and readable: pinned, with what was there")
    (DockWriter.backend, DockWriter.lockURL) = real
    (Store.lockWait, DockWriter.lockWait) = waits
    try? fm.removeItem(atPath: config)
}

// ============ 31. one entry that can't be read hides and loses no other ============
do {
    func entry(_ extra: String) -> AccountEntry? { try? JSONDecoder().decode(AccountEntry.self, from: Data(#"{"id":"p","name":"P"\#(extra)}"#.utf8)) }
    let plain = entry("")
    for key in ["style", "color", "frame", "accent", "panelDesign", "dockRuns"] {
        for odd in [#""from-the-future""#, "7", "null", "{}", "[]", "true"] {
            check(plain != nil && entry(#","\#(key)":\#(odd)"#) == plain, "\(key) \(odd): its default, and the profile as it is")
        }
    }
    let known = entry(#","style":"rings","color":"teal","frame":"blue","accent":"pink","dockRuns":"whenStarted""#)
    check(known?.style == .rings && known?.color == .teal && known?.frame == .blue && known?.accent == .pink && known?.dockRuns == .whenStarted, "known values are read as ever")
    check(entry(#","dockRuns":"odd","openAtLogin":false"#)?.dockRuns == .whenStarted, "an unknown Dock app runs beside the old setting: the old setting's answer")

    // a newer cl_audit's entry between two of ours
    let config = Store.configURL, future = #"{"id":"next","name":"Next","notify":{"level":[1,2.5,null,true]},"big":9007199254740993,"fresh":"ü"}"#
    func write(_ entries: [String]) { put(config.path, #"{"accounts":["# + entries.joined(separator: ",") + "]}") }
    func raw() -> [JSONValue] {
        guard case .array(let a)? = fm.contents(atPath: config.path).flatMap(JSONValue.parse)?["accounts"] else { return [] }
        return a
    }
    let a = #"{"id":"a","name":"A","configDir":"~/.claude-a"}"#, b = #"{"id":"b","name":"B","configDir":"~/.claude-b","style":"holo"}"#
    write([a, future, b])
    check(Store.load().map(\.id) == ["a", "b"] && Store.loadRaw()?.count == 2, "the profiles that can be read are there, one with an unknown style too")
    check(Store.unreadIDs() == ["next"] && Store.loadWhole() == nil && !Store.isGone("next") && !Store.isGone("a"), "…the other is known not to be read, and isn't taken for a removed one")
    check(StorageWork.profiles() == nil, "…nor are its backups for a removed profile's")
    check(Store.update("a") { $0.name = "A2" } && raw().count == 3 && raw()[1] == JSONValue.parse(Data(future.utf8)) && Store.load().first?.name == "A2",
          "another profile saved: the entry is written back in its place, all of it as it was")
    try! Store.edit { $0.filter { $0.id != "a" } }
    check(raw().compactMap { $0["id"]?.string }.sorted() == ["b", "next"] && raw().contains(JSONValue.parse(Data(future.utf8))!), "a profile removed: still there")
    let bytes = fm.contents(atPath: config.path)
    do { try Store.edit { $0 + [profile("next", "~/.claude-next", nil)] }; check(false, "a second profile with its id") }
    catch { check(error as? Store.Refused == .idTaken("next") && fm.contents(atPath: config.path) == bytes, "no new profile takes its id: refused, the file as it was") }
    check(Store.newID(from: "next", taken: ["b"] + Store.unreadIDs()) == "next-2", "…and a new one's id goes round it")
    let real = DockWriter.backend
    DockWriter.backend = DockWriter.Backend(read: { nil }, write: { _ in }, restart: {})
    let record = Store.statusFolder.appendingPathComponent("next.json").path
    put(record, "{}")
    check(Cleanup.run("check").isEmpty && fm.fileExists(atPath: record), "the clean-up leaves everything while an entry can't be read")
    DockWriter.backend = real
    write([a, b])
    check(Store.isGone("next") && !Store.isGone("a") && StorageWork.profiles() == ["a", "b"], "the entry really gone from the file: a removed profile")
    try? fm.removeItem(atPath: record)
    // what can't be read at all is never written over
    for (what, text) in [("not JSON", "{\"accounts\":[" + a), ("no list", #"{"accounts":7}"#), ("no accounts", "{}"), ("a bare list", "[\(a)]"), ("no entry that reads", #"{"accounts":[\#(future),{"name":"no id"}]}"#)] {
        put(config.path, text)
        check(Store.loadRaw() == nil && (try? Store.save([profile("a", "~/.claude-a", nil)])) == nil && !Store.update("a") { $0.name = "x" }
              && fm.contents(atPath: config.path) == Data(text.utf8) && !Store.isGone("a"), "\(what): unreadable, and left byte for byte")
    }
    try? fm.removeItem(at: config)
}

// ============ 32. Usage in the Dock follows the Dock only when an icon was dragged out ============
do {
    let all = ["Ann", "Ben", "Cleo"].map { AccountEntry(id: $0.lowercased(), name: $0, label: $0.uppercased(), configDir: "~/.claude-\($0.lowercased())") }
    let ids = Set(all.map(\.id)), other = DockManager.tile(URL(fileURLWithPath: "/Applications/Other.app"))
    func dock(_ names: String...) -> [[String: Any]] { [other] + all.filter { names.contains($0.id) }.map { DockManager.tile(Installer.appURL($0)) } }
    /// What a run of looks changes, look by look: "-ann" off, "+ann" on.
    func looks(_ pins: [[[String: Any]]?], _ list: [AccountEntry] = all, settled: Set<String> = ids) -> [String] {
        var f = DockFollow()
        return pins.map { p in f.look(list, settled: settled, pins: p).map { ($0.hidden ? "-" : "+") + $0.id }.joined(separator: " ") }
    }
    let full = dock("ann", "ben", "cleo"), noAnn = dock("ben", "cleo"), noBen = dock("ann", "cleo")
    check(looks([full, full]) == ["", ""], "every icon in the Dock: nothing changes")
    check(looks([full, noAnn, noAnn]) == ["", "", "-ann"], "one icon dragged out: off at the second look, not the first")
    check(looks([noAnn, full, noAnn]) == ["", "", ""], "gone for one look only: never")
    check(looks([noAnn, noBen, noBen]) == ["", "", "-ben"], "another one gone at the next look: its own two looks")
    check(looks([nil, nil, nil]) == ["", "", ""], "a Dock that can't be read: never, however often")
    check(looks([noAnn, nil, noAnn, noAnn]) == ["", "", "", "-ann"], "…and a look that couldn't read it starts the two over")
    check(looks([[], [], []]) == ["", "", ""] && looks([[], [], []], [all[0]]) == ["", "", ""], "an empty Dock: never, a single profile's icon included")
    check(looks([[other], [other], [other]]) == ["", "", ""], "every icon gone at once: never")
    check(looks([dock("cleo"), dock("cleo"), dock("cleo")]) == ["", "", ""], "two of three gone at once: never")
    check(looks([noAnn, dock("cleo"), noAnn, noAnn]) == ["", "", "", "-ann"], "a second one gone meanwhile starts the two over")
    check(looks([[other], [other]], [all[0]]) == ["", "-ann"], "the only profile's icon, dragged out of a Dock with other apps: off")
    check(looks([noAnn, noAnn], settled: ["ben", "cleo"]) == ["", ""], "an icon cl_audit is moving itself: not taken for a drag")
    check(looks([dock("cleo"), dock("cleo")], settled: ["ann", "cleo"]) == ["", ""], "…but it counts towards several gone at once")
    var off = all; off[0].iconHidden = true
    check(looks([full], off) == ["+ann"] && looks([noAnn, noAnn], off) == ["", ""], "kept in the Dock by hand: on at once; off and out of it: as it should be")
    var why = DockFollow()
    _ = why.look(all, settled: ids, pins: nil); check(why.held == .unreadable, "why, for the log: it can't be read")
    _ = why.look(all, settled: ids, pins: []); check(why.held == .empty, "…it is empty")
    _ = why.look(all, settled: ids, pins: [other]); check(why.held == .several(3), "…several are gone")
    _ = why.look(all, settled: ids, pins: full); check(why.held == nil, "…nothing")

    // any run of looks: a switch goes off only after two looks in a row at a Dock that reads, isn't empty and lacks that one icon alone
    var seed: UInt64 = 20_261_225, wrong = 0, offs = 0
    func roll(_ n: UInt64) -> UInt64 { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return (seed >> 33) % n }
    for _ in 0..<2000 {
        var f = DockFollow(), alone: [String?] = []
        for _ in 0..<8 {
            let gone = Set(all.map(\.id).filter { _ in roll(4) == 0 })
            let pins: [[String: Any]]? = roll(8) == 0 ? nil : roll(8) == 0 ? [] : [other] + all.filter { !gone.contains($0.id) }.map { DockManager.tile(Installer.appURL($0)) }
            alone.append(pins?.isEmpty == false && gone.count == 1 ? gone.first : nil)
            let went = f.look(all, settled: ids, pins: pins).filter(\.hidden).map(\.id)
            let last = alone.last!, want = alone.count > 1 && last != nil && alone[alone.count - 2] == last ? [last!] : []
            offs += went.count
            if went != want { wrong += 1 }
        }
    }
    check(wrong == 0 && offs > 100, "2000 runs of looks: exactly those switches go off (\(wrong) wrong, \(offs) off)")

    // the list itself: one that can't be read is not an empty one
    let real = DockManager.readPins, ann = Installer.appURL(all[0])
    DockManager.readPins = { nil }
    check(DockManager.pins() == nil && DockManager.pinState(ann) == nil && !DockManager.isPinned(ann) && DockManager.place(of: ann) == nil
          && !DockManager.tidy(accounts: all) && !DockManager.status(accounts: all, prefs: .shared).tidy, "a Dock that can't be read: not known, nothing arranged")
    DockManager.readPins = { [] }
    check(DockManager.pins()?.isEmpty == true && DockManager.pinState(ann) == false, "an empty one: read, and the icon isn't in it")
    DockManager.readPins = { full }
    check(DockManager.pinState(ann) == true && DockManager.place(of: ann) != nil, "in it: pinned, with its place")
    DockManager.readPins = real
    // a listed profile's icon app pinned from a non-canonical path is still ours, and a corrupt profiles file fails closed in status
    do {
        let prefs = DockPrefs.shared
        let savedPrefs = (prefs.icons, prefs.claude)
        let savedPins = DockManager.readPins
        let copyDir = URL(fileURLWithPath: home + "/NonCanonicalDock")
        let copyApp = copyDir.appendingPathComponent("cl_audit Ann Copy.app")
        defer {
            (prefs.icons, prefs.claude) = savedPrefs
            DockManager.readPins = savedPins
            try? fm.removeItem(at: copyDir)
            try? fm.removeItem(at: Store.configURL)
        }
        try? fm.removeItem(at: copyDir)
        try! fm.createDirectory(at: copyApp.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        (["CFBundleIdentifier": "\(Installer.managerID).ann", "UsageAccountID": "ann"] as NSDictionary)
            .write(to: copyApp.appendingPathComponent("Contents/Info.plist"), atomically: true)
        try! Store.save([all[0]])
        prefs.icons = .together; prefs.claude = .leave
        let tiles = [other, DockManager.tile(copyApp)]
        let planned = DockManager.plan(tiles, accounts: [all[0]], prefs: prefs)
        check(!planned.compactMap(DockManager.path).contains(DockManager.key(copyApp)),
              "plan treats a listed profile's non-canonical icon app as ours")
        check(DockManager.managedMarks(tiles, accounts: [all[0]]).contains(1),
              "managedMarks marks a listed profile's non-canonical icon app as ours")
        check(!DockManager.iconsInOrder(tiles, accounts: [all[0]], exists: { _ in false }),
              "iconsInOrder flags a listed profile's non-canonical icon app as out of order")

        DockManager.readPins = { [other] }
        put(Store.configURL.path, "{corrupt")
        let bad = DockManager.status(accounts: [all[0]], prefs: prefs)
        check(!bad.tidy && bad.text == "The profiles file can't be read",
              "corrupt profiles file fails closed in DockManager.status")
    }
    // (the agent's look, by its text: the icon apps are in /Applications, where no check writes)
    let src = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/Rules.swift")
    let rules = (try? String(contentsOf: src, encoding: .utf8)) ?? ""
    check(rules.contains("follow.look(installed, settled: Set(settled.map(\\.id)), pins: DockManager.pins())")
          && rules.contains("guard Store.update(id, { $0.iconHidden = hidden }) else { continue }"), "the agent goes by it, and takes no app away when the switch couldn't be saved")
}

// ============ 33. DockWriter post-restart empty-list refusal, DockFollow quarantine & multi-op batching ============
do {
    let real = (DockWriter.backend, DockWriter.lockURL, DockWriter.lockWait, DockWriter.inline)
    let dockLock = Store.folder.appendingPathComponent("batch/dock.lock")
    defer {
        (DockWriter.backend, DockWriter.lockURL, DockWriter.lockWait, DockWriter.inline) = real
        try? fm.removeItem(at: dockLock.deletingLastPathComponent())
    }
    try? fm.createDirectory(at: dockLock.deletingLastPathComponent(), withIntermediateDirectories: true)
    DockWriter.lockURL = dockLock
    DockWriter.lockWait = 0.5
    DockWriter.inline = true

    func stampedTile(_ url: URL, guid: Int, bundleID: String? = nil) -> [String: Any] {
        var t = DockManager.tile(url)
        t["GUID"] = guid
        if let bundleID, var data = t["tile-data"] as? [String: Any] {
            data["bundle-identifier"] = bundleID
            t["tile-data"] = data
        }
        return t
    }

    let otherURL = URL(fileURLWithPath: "/Applications/Other.app")
    let appA = URL(fileURLWithPath: "/Applications/cl_audit A.app")
    let appB = URL(fileURLWithPath: "/Applications/cl_audit B.app")
    let appC = URL(fileURLWithPath: "/Applications/cl_audit C.app")

    // 33a. post-restart empty-list refusal protects third-party pins (pin, unpin, renew, tries == 1)
    do {
        var lists = DockWriter.Lists(pinned: [stampedTile(otherURL, guid: 10)], recent: [])
        var writes = 0, restarts = 0, lastWritten: DockWriter.Lists?
        DockWriter.backend = DockWriter.Backend(
            read: { lists },
            write: { lastWritten = $0; lists = $0; writes += 1 },
            restart: { restarts += 1; lists = DockWriter.Lists(pinned: [], recent: []) }
        )
        let ok = DockWriter.updateNow("pin-reset") { $0.pinned = DockManager.pinned($0.pinned, appA, after: "") }
        check(!ok && writes == 1 && restarts == 1 && lastWritten?.pinned.compactMap(DockManager.path).contains(DockManager.key(otherURL)) == true,
              "DockWriter refuses to rewrite over an empty Dock after a pin restart (ok=\(ok), writes=\(writes), restarts=\(restarts))")
    }
    do {
        var lists = DockWriter.Lists(pinned: [stampedTile(otherURL, guid: 10), stampedTile(appA, guid: 11)], recent: [])
        var writes = 0, restarts = 0
        DockWriter.backend = DockWriter.Backend(
            read: { lists },
            write: { lists = $0; writes += 1 },
            restart: { restarts += 1; lists = DockWriter.Lists(pinned: [], recent: []) }
        )
        let ok = DockWriter.updateNow("unpin-reset") { l in l.pinned.removeAll { DockManager.path($0) == DockManager.key(appA) } }
        check(!ok && writes == 1 && restarts == 1,
              "DockWriter rejects an empty post-restart Dock on unpin when other pins were written (ok=\(ok), writes=\(writes), restarts=\(restarts))")
    }
    do {
        var lists = DockWriter.Lists(pinned: [stampedTile(otherURL, guid: 10), stampedTile(appA, guid: 11, bundleID: "local.usage-n-uf.dock.a")], recent: [])
        var writes = 0, restarts = 0
        DockWriter.backend = DockWriter.Backend(
            read: { lists },
            write: { lists = $0; writes += 1 },
            restart: { restarts += 1; lists = DockWriter.Lists(pinned: [], recent: []) }
        )
        let ok = DockWriter.applyBatch("renew-reset", operations: [.renew(bundleID: "local.usage-n-uf.dock.a", path: appA.path, revision: 1)])
        check(!ok && writes == 1 && restarts == 1,
              "DockWriter.applyBatch rejects an empty post-restart Dock on renew (ok=\(ok), writes=\(writes), restarts=\(restarts))")
    }
    do {
        var lists = DockWriter.Lists(pinned: [stampedTile(otherURL, guid: 10), stampedTile(appA, guid: 11)], recent: [])
        var writes = 0
        DockWriter.backend = DockWriter.Backend(
            read: { lists },
            write: { lists = $0; writes += 1 },
            restart: { lists = DockWriter.Lists(pinned: [], recent: []) }
        )
        let ok = DockWriter.updateNow("unpin-reset-one-try", { l in l.pinned.removeAll { DockManager.path($0) == DockManager.key(appA) } }, tries: 1)
        check(!ok && writes == 1, "DockWriter rejects an empty post-restart Dock even on the final verification read (tries: 1)")
    }
    // Legitimate empty list (unpinning the last pin: hadPins == true, wrotePins == false) still succeeds
    do {
        var lists = DockWriter.Lists(pinned: [stampedTile(appA, guid: 11)], recent: [])
        var writes = 0, restarts = 0
        DockWriter.backend = DockWriter.Backend(
            read: { lists },
            write: { lists = $0; writes += 1 },
            restart: { restarts += 1 }
        )
        let ok = DockWriter.applyBatch("unpin-last", operations: [.unpin(bundleID: nil, path: appA.path)])
        check(ok && writes == 1 && restarts == 1 && lists.pinned.isEmpty,
              "DockWriter allows an empty post-restart Dock when the batch intentionally unpinned the last pin")
    }
    // Legitimate retry from an initially empty Dock (hadPins == false, wrotePins == true) still retries and succeeds
    do {
        var lists = DockWriter.Lists(pinned: [], recent: [])
        var writes = 0, restarts = 0
        DockWriter.backend = DockWriter.Backend(
            read: { lists },
            write: { lists = $0; writes += 1 },
            restart: {
                restarts += 1
                if restarts == 1 { lists = DockWriter.Lists(pinned: [], recent: []) }
            }
        )
        let ok = DockWriter.applyBatch("pin-from-empty", operations: [.pin(bundleID: nil, path: appA.path, afterPath: nil)])
        check(ok && writes == 2 && restarts == 2 && lists.pinned.compactMap(DockManager.path) == [DockManager.key(appA)],
              "DockWriter retries normally when the Dock started empty and dropped the first pin")
    }

    // 33b. Multi-op single-restart batching via DockWriter.applyBatch / DockBatchPlanner
    do {
        var nextGUID = 200
        var lists = DockWriter.Lists(
            pinned: [
                stampedTile(otherURL, guid: 100),
                stampedTile(appA, guid: 101, bundleID: "local.usage-n-uf.dock.a"),
                stampedTile(appB, guid: 102, bundleID: "local.usage-n-uf.dock.b"),
            ],
            recent: [
                stampedTile(appB, guid: 103, bundleID: "local.usage-n-uf.dock.b"),
                stampedTile(otherURL, guid: 104),
            ]
        )
        var writes = 0, restarts = 0
        DockWriter.backend = DockWriter.Backend(
            read: { lists },
            write: { written in
                writes += 1
                // Simulate macOS Dock stamping a new GUID on any fresh tile that doesn't already carry one.
                let stampedPinned = written.pinned.map { tile -> [String: Any] in
                    if tile["GUID"] != nil { return tile }
                    var copy = tile
                    nextGUID += 1
                    copy["GUID"] = nextGUID
                    return copy
                }
                lists = DockWriter.Lists(pinned: stampedPinned, recent: written.recent)
            },
            restart: { restarts += 1 }
        )
        let ops: [DockBatchOperation] = [
            .pin(bundleID: "local.usage-n-uf.dock.c", path: appC.path, afterPath: otherURL.path),
            .unpin(bundleID: "local.usage-n-uf.dock.b", path: appB.path),
            .renew(bundleID: "local.usage-n-uf.dock.a", path: appA.path, revision: 1),
        ]
        let ok = DockWriter.applyBatch("multi-op-batch", operations: ops)
        let pinnedPaths = lists.pinned.compactMap(DockManager.path)
        let recentPaths = lists.recent.compactMap(DockManager.path)
        let otherGUID = lists.pinned.first?["GUID"] as? Int
        let renewedAGUID = lists.pinned.last?["GUID"] as? Int
        check(ok && writes == 1 && restarts == 1,
              "multi-op pin+unpin+renew batch uses <= 1 write and <= 1 restart (ok=\(ok), writes=\(writes), restarts=\(restarts))")
        check(pinnedPaths == [DockManager.key(otherURL), DockManager.key(appC), DockManager.key(appA)],
              "multi-op batch puts C after Other, drops B, and keeps A in place: \(pinnedPaths)")
        check(recentPaths == [DockManager.key(otherURL)],
              "multi-op batch unpins B from recent apps while keeping Other: \(recentPaths)")
        check(otherGUID == 100 && renewedAGUID != nil && renewedAGUID != 101,
              "multi-op batch preserves untouched third-party tile metadata and renews A (otherGUID=\(String(describing: otherGUID)), aGUID=\(String(describing: renewedAGUID)))")

        // Already-satisfied pin/unpin batch performs 0 writes and 0 restarts
        let noopOps: [DockBatchOperation] = [
            .pin(bundleID: "local.usage-n-uf.dock.c", path: appC.path, afterPath: otherURL.path),
            .unpin(bundleID: "local.usage-n-uf.dock.b", path: appB.path),
        ]
        let noopOK = DockWriter.applyBatch("multi-op-noop", operations: noopOps)
        check(noopOK && writes == 1 && restarts == 1,
              "already-satisfied batch performs 0 writes and 0 restarts (writes=\(writes), restarts=\(restarts))")
    }

    // 33c. DockFollow backed by DockVanishQuarantine (unreadable, empty, several, 2-look vanish, bundle-ID presence)
    do {
        let ann = AccountEntry(id: "ann", name: "Ann", label: "ANN", configDir: "~/.claude-ann")
        let ben = AccountEntry(id: "ben", name: "Ben", label: "BEN", configDir: "~/.claude-ben")
        let both = [ann, ben]
        let settled = Set(both.map(\.id))
        let otherTile = DockManager.tile(otherURL)
        let benTile = DockManager.tile(Installer.appURL(ben))
        let renamedAnnTile = stampedTile(URL(fileURLWithPath: "/Applications/cl_audit Ann Old.app"), guid: 301, bundleID: Installer.bundleID(ann))

        var follow = DockFollow()
        check(follow.look(both, settled: settled, pins: nil).isEmpty && follow.held == .unreadable,
              "DockFollow quarantine: unreadable list sets held == .unreadable")
        check(follow.look(both, settled: settled, pins: []).isEmpty && follow.held == .empty,
              "DockFollow quarantine: empty list sets held == .empty")
        check(follow.look(both, settled: settled, pins: [otherTile]).isEmpty && follow.held == .several(2),
              "DockFollow quarantine: several icons missing sets held == .several(2)")
        check(follow.look(both, settled: settled, pins: [otherTile, renamedAnnTile, benTile]).isEmpty && follow.held == nil,
              "DockFollow quarantine: tile matched by bundle-identifier at a renamed path is recognized as present")
        let look1 = follow.look(both, settled: settled, pins: [otherTile, benTile])
        let look2 = follow.look(both, settled: settled, pins: [otherTile, benTile])
        check(look1.isEmpty && follow.held == nil && look2.count == 1 && look2[0].id == "ann" && look2[0].hidden,
              "DockFollow quarantine: single missing icon confirms removal on the second consecutive look")
    }

    // 33d. Lexical normalization in DockManager.path / DockManager.key matches DockPath.key without symlink resolution
    do {
        let nonExistentTmp = URL(fileURLWithPath: "/tmp/nonexistent-dock-check/./Sub/../MyApp.app/")
        let tileTmp = DockManager.tile(nonExistentTmp)
        let expected = DockPath.key("/tmp/nonexistent-dock-check/MyApp.app")
        check(DockManager.key(nonExistentTmp) == expected && DockManager.path(tileTmp) == expected && expected == "tmp/nonexistent-dock-check/myapp.app",
              "DockManager.key and DockManager.path use lexical normalization matching DockPath.key without resolving /tmp symlink (\(DockManager.key(nonExistentTmp)))")
    }

    // 33e. Several icons at once: DockManager.pinBatch / unpinBatch are one write and one restart
    do {
        let bundles = dockLock.deletingLastPathComponent().appendingPathComponent("apps")
        /// An app folder that says whose Dock icon it is (no bundle id: no preference of its own is written).
        func iconApp(_ name: String, id: String) -> URL {
            let app = bundles.appendingPathComponent("cl_audit \(name).app")
            try! fm.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
            (["UsageAccountID": id] as NSDictionary).write(to: app.appendingPathComponent("Contents/Info.plist"), atomically: true)
            return app
        }
        var lists = DockWriter.Lists(pinned: [], recent: [])
        var writes = 0, restarts = 0
        DockWriter.backend = DockWriter.Backend(read: { lists }, write: { lists = $0; writes += 1 }, restart: { restarts += 1 })
        func count(from pinned: [[String: Any]], recent: [[String: Any]] = []) {
            lists = DockWriter.Lists(pinned: pinned, recent: recent); writes = 0; restarts = 0
        }
        let seated = iconApp("Seated", id: "seated")
        let third = URL(fileURLWithPath: "/Applications/Third.app")

        // B is given before the neighbour it remembers, which is pinned in the same batch
        count(from: [stampedTile(otherURL, guid: 10), stampedTile(seated, guid: 11), stampedTile(third, guid: 12)])
        DockManager.pinBatch([.init(app: appB, after: appA.path), .init(app: appA, after: nil), .init(app: appC, after: nil)], wait: 0)
        let order = lists.pinned.compactMap(DockManager.path)
        check(writes == 1 && restarts == 1, "pinBatch of three apps is one write and one restart (writes=\(writes), restarts=\(restarts))")
        check(order == [otherURL, seated, appA, appB, appC, third].map(DockManager.key),
              "pinBatch chains a neighbour from the same batch and puts the rest after the other icons: \(order)")
        check(lists.pinned.first?["GUID"] as? Int == 10 && lists.pinned.last?["GUID"] as? Int == 12,
              "pinBatch leaves third-party tiles as they were")

        // an app that names itself as its neighbour is no pending neighbour of its own: it goes after the other icons
        count(from: [stampedTile(otherURL, guid: 10), stampedTile(seated, guid: 11), stampedTile(third, guid: 12)])
        DockManager.pinBatch([.init(app: appA, after: appA.path)], wait: 0)
        let selfOrder = lists.pinned.compactMap(DockManager.path)
        check(selfOrder == [otherURL, seated, appA, third].map(DockManager.key),
              "pinBatch doesn't pin an app after itself: \(selfOrder)")

        let flipped = iconApp("Flipped", id: "flipped")
        var switched = AccountEntry(id: "flipped", name: "Flipped", label: "FLIP", configDir: "~/.claude-flipped")
        try! Store.save([switched])
        let requests = [appA, flipped, appC].map { DockManager.PinRequest(app: $0, after: nil) }
        switched.iconHidden = true
        try! Store.save([switched])          // turned off before the batch runs
        count(from: [stampedTile(otherURL, guid: 10)])
        DockManager.pinBatch(requests, wait: 0)
        let kept = lists.pinned.compactMap(DockManager.path)
        check(writes == 1 && restarts == 1 && kept == [otherURL, appA, appC].map(DockManager.key),
              "pinBatch leaves out an app no longer wanted and pins the others in one write: \(kept)")
        try? fm.removeItem(at: Store.configURL)

        count(from: [stampedTile(otherURL, guid: 10), stampedTile(appA, guid: 11), stampedTile(appB, guid: 12), stampedTile(third, guid: 13)],
              recent: [stampedTile(appC, guid: 14), stampedTile(otherURL, guid: 15), stampedTile(appA, guid: 16)])
        var told = 0
        DockManager.unpinBatch([appA, appB, appC]) { told += 1 }
        let left = lists.pinned.compactMap(DockManager.path), recent = lists.recent.compactMap(DockManager.path)
        check(writes == 1 && restarts == 1 && told == 1, "unpinBatch of three apps is one write and one restart (writes=\(writes), restarts=\(restarts))")
        check(left == [otherURL, third].map(DockManager.key) && recent == [DockManager.key(otherURL)],
              "unpinBatch takes all three out of the pins and the recent apps: \(left), \(recent)")
        check(lists.pinned.compactMap { $0["GUID"] as? Int } == [10, 13] && lists.recent.first?["GUID"] as? Int == 15,
              "unpinBatch leaves third-party tiles as they were")
    }
}

print("checks: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
