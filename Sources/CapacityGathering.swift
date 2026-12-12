// CapacityGathering: what the agent works out about capacity, once, for everything it draws: the Capacity widget's file
// (CapacityWidgetWriter) and the menu bar item with its menus (CapacityBarItem). The writer gathers the profiles' values off the main
// thread, works the model out at now and at the moments ahead (CapacityWidgetBuilder.models: each reset, each reading turning old, the
// quiet quarter-hours) and hands the result here; whoever draws asks for the model in force at its own `now`, with no new reading and no
// new sum. Nothing is read or worked out here: a box with a clock's question on it (main thread only).
//
// The models are as old as the writer's last run, which is at most an hour (it makes its file again at least that often) and is made
// again at once when a reading is saved, the profiles change, the Mac wakes or the capacity or billing choices change. They cover three
// hours ahead and every reset and every reading turning old for eight days (CapacityWidgetBuilder.moments).

import Foundation

final class CapacityGathering {
    /// One run's result: the model at the run's moment and at the moments after it, and the prefs they were made with.
    struct Made {
        let models: [Capacity.Model]
        let prefs: CapacityPrefs
    }

    private(set) var made: Made?
    /// Asked after each new result lands (the item draws it).
    var onMade: (() -> Void)?

    func publish(_ models: [Capacity.Model], prefs: CapacityPrefs) {
        made = Made(models: models, prefs: prefs)
        onMade?()
    }

    /// The model in force at `now`: the newest made at or before it (the first one when `now` is before them all: a clock set back).
    func model(at now: Date) -> Capacity.Model? { Self.model(in: made?.models ?? [], at: now) }

    static func model(in models: [Capacity.Model], at now: Date) -> Capacity.Model? {
        models.last(where: { $0.at <= now }) ?? models.first
    }
}
