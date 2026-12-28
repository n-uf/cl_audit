// CapacityGathering: what the agent works out about capacity, once, for everything it draws: the Capacity widget's file
// (CapacityWidgetWriter) and the menu bar item with its menus (CapacityBarItem). The writer gathers the profiles' values off the main
// thread, works the model out at now and at the moments ahead (CapacityWidgetBuilder.models: each reset, each reading turning old, the
// quiet quarter-hours) and hands the result here; whoever draws asks for the model in force at its own `now`, with no new reading and no
// new sum. Nothing is read or worked out here: a box with a clock's question on it (main thread only).
//
// The models are as old as the writer's last run, which is at most an hour (it makes its file again at least that often) and is made
// again at once when a reading is saved, the profiles change, the Mac wakes or the capacity or billing choices change (the writer looks at
// most every 20 seconds). They cover three hours ahead and every reset and every reading turning old for eight days
// (CapacityWidgetBuilder.moments).
//
// What is kept is smaller than what the writer worked with: a line's history is only what the card's chart reads of a model after it is
// made (`trimmed`), so the many models don't each hold a full copy of every account's readings.

import Foundation

@preconcurrency @MainActor
final class CapacityGathering {
    private(set) var made: [Capacity.Model]?
    /// Asked after each new result lands (the item draws it).
    var onMade: (() -> Void)?

    func publish(_ models: [Capacity.Model]) {
        made = models.map(Self.trimmed)
        onMade?()
    }

    /// The model in force at `now`: the newest made at or before it (the first one when `now` is before them all: a clock set back).
    func model(at now: Date) -> Capacity.Model? { Self.model(in: made ?? [], at: now) }

    nonisolated static func model(in models: [Capacity.Model], at now: Date) -> Capacity.Model? {
        models.last(where: { $0.at <= now }) ?? models.first
    }

    /// The model with each line's history cut to what CapacityCardBuilder reads of a finished model: the first and the newest reading that
    /// carries a week (where the chart's solid line starts, and how old the newest is). The pace and the timeline were worked out from the
    /// whole history when the model was made, and are in the model.
    nonisolated static func trimmed(_ m: Capacity.Model) -> Capacity.Model {
        var m = m
        for i in m.lines.indices {
            let h = m.lines[i].history
            guard h.count > 2 else { continue }
            let weekly = h.filter { $0.week != nil }
            m.lines[i].history = weekly.count > 1 ? [weekly[0], weekly[weekly.count - 1]] : weekly
        }
        return m
    }
}
