// The word on a newer cl_audit (Sources/Updates.swift, over cl_kit's UpdateChecker): when it asks and when it never does, which release is
// told of and which page a click opens, off, how it is let go of, and that nothing it does outlives an uninstall. GitHub's own replies and
// the kit's rules for them are checked in cl_kit's suites.
//
// Runs only with HOME and CFFIXED_USER_HOME = .../Checks/.work/updates/home (Checks/run.sh sets and guards it). GitHub is a stand-in here
// (`Fake`), with a clock the checks move; no request is made, and no browser opened.
import AppKit
import AppLifecycle
@testable import audit_ui
import Foundation
import os
@testable import UsageDockChecks

setbuf(stdout, nil)
Store.announce = {}; Store.announceStatus = { _ in }
let home = NSHomeDirectory()
guard home.hasSuffix("/Checks/.work/updates/home") else { print("refusing: HOME is \(home)"); exit(2) }
guard Store.folder.path.hasPrefix(home) else { print("refusing: the data folder is outside the throwaway home"); exit(2) }
var passed = 0, failed = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { passed += 1 } else { failed += 1; print("FAIL (line \(line)): \(what)") }
}
let fm = FileManager.default
/// Lets the main thread take what was sent to it, until `ok` or a few seconds.
@discardableResult func pump(_ seconds: TimeInterval = 5, until ok: () -> Bool = { false }) -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end { if ok() { return true }; RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    return ok()
}

/// GitHub's stand-in: what it answers, what it was asked, and what time it is.
struct Fake: Sendable {
    struct State: Sendable {
        var answer = UpdateChecker.Answer.none, asked: [UpdateChecker.Repository] = [], clock = Date(timeIntervalSince1970: 1_800_000_000)
        /// How long it takes to answer, and whether the one asking gave up meanwhile.
        var takes: TimeInterval = 0, dropped = 0
    }
    let state = OSAllocatedUnfairLock(initialState: State())
    init(_ tag: String? = nil, page: String? = nil) { if let tag { state.withLock { $0.answer = .release(tag: tag, page: page) } } }
    var requests: Int { state.withLock { $0.asked.count } }
    func later(_ s: TimeInterval) { state.withLock { $0.clock += s } }
    func make(_ current: String = "26.12.1", file: URL? = nil, isOn: Bool = true, gate: LifecycleGate = LifecycleGate(), keep: @escaping (Bool) -> Void = { _ in },
              browser: @escaping (URL) -> Void = { _ in check(false, "nothing opens the browser here") }) -> AppUpdates {
        AppUpdates(current: current, file: file, isOn: isOn, gate: gate, keep: keep, ask: { [state] r in
            let (takes, answer) = state.withLock { $0.asked.append(r); return ($0.takes, $0.answer) }
            if takes > 0 { do { try await Task.sleep(nanoseconds: UInt64(takes * 1e9)) } catch { state.withLock { $0.dropped += 1 }; return .offline } }
            return answer
        }, now: { [state] in state.withLock { $0.clock } }, browser: browser)
    }
}
let folder = Store.folder, file = AppUpdates.file, day: TimeInterval = 24 * 3600
let releases = "https://github.com/n-uf/cl_audit/releases"
func fresh() { try? fm.removeItem(at: folder); try! fm.createDirectory(at: folder, withIntermediateDirectories: true) }

// MARK: 1. what is newer
check(AppUpdates.repository.owner == "n-uf" && AppUpdates.repository.name == "cl_audit" && AppUpdates.repository.page.absoluteString == releases + "/latest", "it is cl_audit's own repository")
for (tag, current, newer) in [("v26.12.2", "26.12.1", true), ("26.12.2", "26.12.1", true), ("v26.12.10", "26.12.9", true), ("v27.1.0", "26.12.31", true), ("v26.12.1", "26.12.1", false),
                              ("v26.12.0", "26.12.1", false), ("v26.11.99", "26.12.1", false), ("v26.12.9", "26.12.10", false), ("v26.12.2-rc1", "26.12.1", false), ("nightly", "26.12.1", false),
                              ("v26.12", "26.12.1", false), ("", "26.12.1", false), ("v26.12.2", "?", false)] {
    let u = Fake(tag).make(current)
    u.start(firstAfter: 0)
    pump(newer ? 5 : 0.15) { u.available != nil }
    check((u.available != nil) == newer && u.available?.version == (newer ? ReleaseVersion.shown(tag) : nil), "\(tag.isEmpty ? "no tag" : tag) on \(current): \(newer ? "told of" : "nothing") (\(u.available?.version ?? "-"))")
}

// MARK: 2. asked once a day, kept between launches, off and on
fresh()
do {
    let page = releases + "/tag/v26.12.2", a = Fake("v26.12.2", page: page)
    var kept: [Bool] = [], opened: [URL] = []
    let u = a.make(file: file, keep: { kept.append($0) }, browser: { opened.append($0) })
    u.openPage()
    check(u.available == nil && a.requests == 0 && !fm.fileExists(atPath: file.path) && opened.isEmpty, "before it starts: nothing known, asked, written or opened")
    var changes = 0
    let watch = u.objectWillChange.sink { changes += 1 }
    u.start(firstAfter: 0); u.start(firstAfter: 0)
    check(pump { u.available != nil } && u.available?.version == "26.12.2" && changes == 1, "a newer release is told of, and the page hears of it")
    check(a.state.withLock { $0.asked } == [AppUpdates.repository], "…after one request, to cl_audit's repository")
    u.openPage()
    check(opened.map(\.absoluteString) == [page], "a click opens its page on GitHub, and that is all it does")
    check((((try? JSONSerialization.jsonObject(with: Data(contentsOf: file))) as? [String: Any])?.keys.sorted() ?? []) == ["lastCheck", "latest", "page"], "kept: when it asked, the version and its page")

    changes = 0
    u.isOn = false
    check(u.available == nil && kept == [false] && changes == 1, "off: nothing is told of, at once, and the choice is kept")
    u.openPage()
    check(opened.count == 1, "…and nothing opens")
    u.isOn = false
    check(kept == [false] && changes == 1, "off again: no change")
    a.later(3 * day)
    pump(0.2)
    check(a.requests == 1, "off for days: nothing is asked")
    a.later(-3 * day)
    u.isOn = true
    pump(0.2)
    check(u.available?.version == "26.12.2" && kept == [false, true] && a.requests == 1, "on again the same day: it is told of again, with no request")
    u.isOn = false; a.later(day); a.state.withLock { $0.answer = .release(tag: "v26.12.3", page: nil) }
    u.isOn = true
    check(pump { u.available?.version == "26.12.3" } && a.requests == 2, "on again a day later: asked at once")
    check(u.available?.page == AppUpdates.repository.page, "a release with no page of its own: the releases page")
    watch.cancel(); u.stop()

    let next = a.make(file: file)
    next.start(firstAfter: 0)
    check(pump { next.available?.version == "26.12.3" }, "the next launch knows it")
    pump(0.15)
    check(a.requests == 2, "…and asks nothing more that day")
    next.stop()
    let updated = a.make("26.12.3", file: file)
    updated.start(firstAfter: 60); pump(0.15)
    check(updated.available == nil, "once updated, the word goes by itself")
    updated.stop()
    for (what, answer) in [("no network", UpdateChecker.Answer.offline), ("GitHub's limit", .notNow)] {
        a.later(2 * day); a.state.withLock { $0.answer = answer }
        let v = a.make(file: file), was = a.requests
        v.start(firstAfter: 0)
        check(pump { a.requests == was + 1 } && pump { v.available?.version == "26.12.3" }, "\(what): what was known stays")
        v.stop()
    }
    a.later(2 * day); a.state.withLock { $0.answer = .none }
    let gone = a.make(file: file); gone.start(firstAfter: 0)
    let was = a.requests
    check(pump { a.requests == was + 1 } && pump { gone.available == nil }, "the release taken back: nothing is told of")
    gone.stop()
}

// MARK: 3. off from the start
fresh()
do {
    let a = Fake("v26.12.2"), u = a.make(file: file, isOn: false)
    u.start(firstAfter: 0)
    pump(0.3)
    a.later(5 * day)
    pump(0.2)
    check(a.requests == 0 && u.available == nil && !fm.fileExists(atPath: file.path), "off: no request at all, nothing told of, nothing written")
    u.stop()
}

// MARK: 4. which page a click may open: this repository's releases on github.com, whatever the reply says
for bad in ["http://github.com/n-uf/cl_audit/releases/tag/v26.12.2", "https://github.com.example.com/n-uf/cl_audit/releases/tag/v26.12.2", "https://example.com/n-uf/cl_audit/releases/tag/v26.12.2",
            "https://github.com/someone/cl_audit/releases/tag/v26.12.2", "https://github.com/n-uf/cl_audit/releases/../../../login", "https://github.com/n-uf/cl_audit/releases/%2e%2e/%2e%2e/x",
            "https://user\("")@github.com/n-uf/cl_audit/releases/tag/v26.12.2", "https://github.com:444/n-uf/cl_audit/releases/tag/v26.12.2", "https://github.com/n-uf/cl_audit/issues/1",
            "file:///Applications/Calculator.app", "cl-audit://dashboard", "javascript:alert(1)", "not a page", ""] {
    var opened: [URL] = []
    let u = Fake("v26.12.2", page: bad).make(browser: { opened.append($0) })
    u.start(firstAfter: 0); pump { u.available != nil }
    u.openPage()
    check(opened == [AppUpdates.repository.page], "\(bad.isEmpty ? "an empty page" : bad): the releases page opens instead (\(opened))")
}

// MARK: 5. let go of
do {
    weak var idle: AppUpdates?, busy: AppUpdates?
    let gate = LifecycleGate(), slow = Fake("v26.12.2")
    slow.state.withLock { $0.takes = 30 }
    do {
        let a = Fake().make(gate: gate), b = slow.make(gate: gate)
        a.start(firstAfter: 600); b.start(firstAfter: 0)
        check(pump { slow.requests == 1 }, "(one waits for its time, one for GitHub)")
        idle = a; busy = b
    }
    check(pump { idle == nil && busy == nil }, "held by nobody: both go, though neither was stopped")
    check(pump { slow.state.withLock { $0.dropped } == 1 }, "…and the request under way is given up")
    let from = Date()
    Uninstall.waited { await gate.drain() }
    check(Date().timeIntervalSince(from) < 2, "…so the gate has nothing of theirs to wait for")
    // turned on, and gone before the answer
    let late = Fake("v26.12.2")
    weak var on: AppUpdates?
    do {
        let c = late.make(isOn: false); c.start(firstAfter: 600)
        late.state.withLock { $0.takes = 30 }
        c.isOn = true
        check(pump { late.requests == 1 }, "(turned on: asked)")
        on = c
    }
    check(pump { on == nil && late.state.withLock { $0.dropped } == 1 }, "one that was just turned on goes the same way")
    // turned off while the one asked for by turning it on is under way
    let off = Fake("v26.12.2"), d = off.make(isOn: false)
    d.start(firstAfter: 600)
    off.state.withLock { $0.takes = 30 }
    d.isOn = true
    check(pump { off.requests == 1 }, "(turned on: asked)")
    d.isOn = false
    check(pump { off.state.withLock { $0.dropped } == 1 }, "turned off: the request under way is given up at once")
    d.stop()
}

// MARK: 5b. a check given up by turning it off brings nothing, though it is on again by the time it would
fresh()
do {
    // off and on while GitHub is asked: what was known stays
    let a = Fake("v26.12.2"), u = a.make(file: file)
    u.start(firstAfter: 0)
    check(pump { u.available?.version == "26.12.2" }, "(one is known)")
    u.isOn = false; a.later(day); a.state.withLock { $0.takes = 30; $0.answer = .release(tag: "v26.12.3", page: nil) }
    u.isOn = true
    check(pump { a.requests == 2 }, "(turned on: asked)")
    u.isOn = false; u.isOn = true
    check(pump { a.state.withLock { $0.dropped } == 1 }, "(the one under way is given up)")
    pump(0.3)
    check(u.available?.version == "26.12.2", "off and on while asking: what was known stays (\(u.available?.version ?? "-"))")
    u.stop()

    // its answer already on the way to the main thread: the main thread is held (no pump) while it gets there
    a.state.withLock { $0.takes = 0 }
    let v = a.make(file: file, isOn: false)
    v.start(firstAfter: 600)
    pump(0.2)
    var changes = 0
    let watch = v.objectWillChange.sink { changes += 1 }
    v.isOn = true
    Thread.sleep(forTimeInterval: 0.3)
    v.isOn = false
    changes = 0
    pump(0.3)
    check(changes == 0, "turned off before the answer is taken: it is dropped (\(changes) changes)")
    v.isOn = true
    Thread.sleep(forTimeInterval: 0.3)
    v.isOn = false; a.later(day)
    v.isOn = true
    Thread.sleep(forTimeInterval: 0.3)
    changes = 0
    check(pump { v.available?.version == "26.12.3" }, "on again a day later: the newer one is told of")
    pump(0.2)
    check(changes == 1 && v.available?.version == "26.12.3", "…and the one given up neither goes before it nor over it (\(changes) changes)")
    watch.cancel(); v.stop()
}

// MARK: 6. an uninstall
do {
    // while GitHub is asked: the gate gives the request up, waits for its end, and the folder that goes next isn't made again
    fresh()
    let gate = LifecycleGate(), a = Fake("v26.12.2")
    a.state.withLock { $0.takes = 30 }
    let u = a.make(file: file, gate: gate)
    u.start(firstAfter: 0)
    check(pump { a.requests == 1 } && fm.fileExists(atPath: file.path), "a request is under way, and that it was made is written down")
    let from = Date()
    Uninstall.waited { await gate.drain() }
    check(Date().timeIntervalSince(from) < 5 && a.state.withLock { $0.dropped } == 1, "Uninstall stops the writers: the request is given up")
    try! fm.removeItem(at: folder)
    u.isOn = false; a.later(2 * day); u.isOn = true
    u.stop(); u.start(firstAfter: 0)
    let v = a.make(file: file, gate: gate); v.start(firstAfter: 0)
    pump(0.4)
    check(a.requests == 1 && !fm.fileExists(atPath: folder.path) && v.available == nil, "after it nothing is asked, by a new one either, and the folder stays gone")
    // the folder taken away by another process (the agent cleans up after an app in the Trash), the gate open: asked, and not made again
    let b = Fake("v26.12.2"), w = b.make(file: file)
    w.start(firstAfter: 0)
    check(pump { w.available != nil } && b.requests == 1 && !fm.fileExists(atPath: folder.path), "a folder that isn't there is never made")
    w.stop()
}

// MARK: 7. the app's own, and what Settings says
do {
    fresh()
    AppUpdates.shared.start(firstAfter: 0)
    pump(0.3)
    check(AppUpdates.shared.available == nil && !fm.fileExists(atPath: file.path), "a check build's own asks nobody and keeps nothing")
    let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources")
    let naming = ((try? fm.contentsOfDirectory(atPath: sources.path)) ?? []).filter { ((try? String(contentsOf: sources.appendingPathComponent($0), encoding: .utf8)) ?? "").contains("UpdateChecker.github") }
    let text = (try? String(contentsOf: sources.appendingPathComponent("Updates.swift"), encoding: .utf8)) ?? ""
    let release = text.components(separatedBy: "#else").dropFirst().first?.components(separatedBy: "#endif").first ?? ""
    check(naming == ["Updates.swift"] && text.components(separatedBy: "UpdateChecker.github").count == 2 && release.contains("UpdateChecker.github"), "GitHub itself is named once in the app, where no check build has it (\(naming))")

    let keep = AppUpdates.shared
    defer { AppUpdates.shared = keep }
    var opened: [URL] = []
    let a = Fake("v26.12.2")
    AppUpdates.shared = a.make(browser: { opened.append($0) })
    let page = DashboardSettings()
    check(page.read.about().newer == NewerRelease(asks: true, version: nil), "About: on, and none seen")
    var drawn = 0
    let watch = page.live.objectWillChange.sink { drawn += 1 }
    AppUpdates.shared.start(firstAfter: 0)
    check(pump { page.read.about().newer.version == "26.12.2" } && drawn == 1, "one comes out: About says so without being asked")
    page.actions.openRelease()
    check(opened == [AppUpdates.repository.page], "its key opens the page")
    let status = SettingsStatus(model: SettingsModel())
    DashboardSettings.versionPreview = ("26.12.1", "7")
    check(status.live.value.text == "26.12.1" && status.live.value.dim == "· 26.12.2 is out" && status.live.value.help.contains("General ▸ About"), "the Settings display at rest says it too (\(status.live.value.dim ?? "-"))")
    page.actions.setUpdates(false)
    check(page.read.about().newer == NewerRelease(asks: false, version: nil) && status.live.value.dim == "· build 7", "the switch off: both go back to what they were")
    DashboardSettings.versionPreview = nil
    watch.cancel()
}

print(failed == 0 ? "updates: \(passed) checks passed" : "updates: \(failed) FAILED, \(passed) passed")
exit(failed == 0 ? 0 : 1)
