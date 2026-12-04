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

// the pace tick: where it sits and when it is red
check(PaceTick.position(61) == 0.61 && PaceTick.position(130) == 1 && PaceTick.position(-5) == 0, "the pace tick sits at the projected percent, held inside the bar")
check(PaceTick.position(99.9) < 1 && PaceTick.position(100) == 1, "the pace tick reaches the end of the bar at 100%")

// the jump's drivers: shares as whole percents, never past 0…100
check(LimitDriversView.percent(0.62) == "62%" && LimitDriversView.percent(1.4) == "100%" && LimitDriversView.percent(-1) == "0%", "a driver's share reads as a whole percent")

print(failures == 0 ? "audit_ui: all passed" : "audit_ui: \(failures) FAILED")
exit(failures == 0 ? 0 : 1)
