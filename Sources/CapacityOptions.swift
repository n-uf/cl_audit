// CapacityOptions: the choices the person makes about "Capacity across accounts", each a plain word with its title. The model (Capacity,
// which names them Capacity.ComparedPlan, .Placement and .MenuBarItem) and what is kept of them (CapacityPrefs) both stand on these; they
// know neither.

import Foundation

/// The plan whose full week is 100%. A plan's size is its weekly multiple of Pro's week (Ultra 10×, Max 5×, Pro 1×;
/// see `Capacity.weeklyMultiple(tierNumber:)` for the sources and the old "Max 20x" name).
enum CapacityComparedPlan: String, Codable, CaseIterable, Equatable {
    case ultra, max, pro

    var weeklyMultiple: Double { self == .ultra ? 10 : self == .max ? 5 : 1 }
    var title: String { self == .ultra ? "Ultra" : self == .max ? "Max" : "Pro" }
}

/// Where the Dashboard shows the capacity card (the next stage draws it).
enum CapacityPlacement: String, Codable, CaseIterable, Equatable {
    case top, firstCard, aboveHistory, topStrip, off

    /// As Settings ▸ General ▸ Capacity words it.
    var title: String {
        switch self {
        case .top: return "Top of the Dashboard"
        case .firstCard: return "First card"
        case .aboveHistory: return "Above usage history"
        case .topStrip: return "Top panel"
        case .off: return "Off"
        }
    }
}

/// When the menu bar item (the total and the next reset) shows.
enum CapacityMenuBarItem: String, Codable, CaseIterable, Equatable {
    case always, whenLow, off

    var title: String {
        switch self {
        case .always: return "Always"
        case .whenLow: return "Only when little is left"
        case .off: return "Off"
        }
    }
}
