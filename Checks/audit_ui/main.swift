// The audit_ui suite: the screens module (Modules/audit_ui/) compiled against alone, without the app's sources. A screen that
// takes only values is checked and rendered here, which is the quick loop for screens as they move into the module; for now
// the module holds Feed, so this checks its rule (assigning an equal value publishes nothing).
//   Checks/run.sh audit_ui
import Combine
import Foundation
@testable import audit_ui

var failures = 0
func check(_ ok: Bool, _ what: String) {
    print((ok ? "PASS " : "FAIL ") + what)
    if !ok { failures += 1 }
}

struct Sample: Equatable { var name: String; var percent: Int }

let feed = Feed(Sample(name: "a", percent: 10))
var published = 0
let sub = feed.objectWillChange.sink { _ in published += 1 }

check(feed.value == Sample(name: "a", percent: 10), "a feed holds the value it was made with")
feed.value = Sample(name: "a", percent: 10)
check(published == 0, "assigning an equal value publishes nothing")
feed.value = Sample(name: "a", percent: 11)
check(published == 1 && feed.value.percent == 11, "assigning a different value publishes once and keeps it")
feed.value = Sample(name: "a", percent: 11)
check(published == 1, "assigning the same value again publishes nothing more")
sub.cancel()

print(failures == 0 ? "audit_ui: all passed" : "audit_ui: \(failures) FAILED")
exit(failures == 0 ? 0 : 1)
