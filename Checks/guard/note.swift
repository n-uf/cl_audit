// The self-test's probe for notices between programs (make-guard.sh). `note check GUARD ALLOWS` listens under made-up
// names, then has three copies of itself post: one inside the GUARD profile (must not be heard), one inside the ALLOWS
// profile (must be heard: the exception) and one outside (must be heard: the listener works). The outside one posts last,
// so once it is heard an earlier one would have been.
import Foundation

let center = DistributedNotificationCenter.default()
let arguments = CommandLine.arguments
func spin(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

if arguments.count == 3, arguments[1] == "post" {
    center.postNotificationName(Notification.Name(arguments[2]), object: nil, userInfo: nil, deliverImmediately: true)
    spin(0.2)
    exit(0)
}
guard arguments.count == 4, arguments[1] == "check" else { print("usage: note check GUARD.sb ALLOWS.sb"); exit(64) }

let prefix = "local.cl_audit.guard-selftest.note.\(UUID().uuidString)."
var heard = Set<String>()
let observers = ["inside", "allowed", "outside"].map { who in
    center.addObserver(forName: Notification.Name(prefix + who), object: nil, queue: .main) { _ in heard.insert(who) }
}
spin(0.2)

/// A copy of this program posting `who`, inside `profile` when there is one. Whether it ran to its end.
func post(_ who: String, _ profile: String?) -> Bool {
    let p = Process(), me = URL(fileURLWithPath: arguments[0]).path
    p.executableURL = URL(fileURLWithPath: profile == nil ? me : "/usr/bin/sandbox-exec")
    p.arguments = (profile.map { ["-f", $0, me] } ?? []) + ["post", prefix + who]
    guard (try? p.run()) != nil else { return false }
    p.waitUntilExit()
    return p.terminationStatus == 0
}

let ran = [post("inside", arguments[2]), post("allowed", arguments[3]), post("outside", nil)]
let until = Date().addingTimeInterval(5)
while !heard.contains("outside"), Date() < until { spin(0.05) }
spin(0.2)
_ = observers

var bad = false
func say(_ ok: Bool, _ good: String, _ wrong: String) { print(ok ? "ok: " + good : "BAD: " + wrong); if !ok { bad = true } }
say(ran.allSatisfy { $0 }, "notices: the three posting programs ran", "NOT PROVEN: a posting program didn't run")
say(heard.contains("outside"), "notices: one posted outside is heard (the listener works)", "NOT PROVEN: notices (one posted outside isn't heard)")
say(!heard.contains("inside"), "blocked: a notice to other programs", "NOT BLOCKED: a notice to other programs")
say(heard.contains("allowed"), "exception reader-notice: its notice is heard", "exception reader-notice: its notice is not heard")
exit(bad ? 1 : 0)
