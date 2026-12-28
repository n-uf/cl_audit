// The chosen face: a preference of cl_audit's own, beside the look in cl_ui (picked in Settings ▸ General ▸ Face).

import AppKit
import CLUI
import Combine

/// The chosen face, app-wide, kept with the other preferences.
@preconcurrency @MainActor
final class FacePrefs: ObservableObject {
    static let shared = FacePrefs()
    private let d = UserDefaults.standard
    /// The cl_audit window, so a light face also gives it the light appearance (sheets, menus, popovers).
    weak var window: NSWindow? { didSet { apply() } }

    @Published var face: Face { didSet { d.set(face.rawValue, forKey: "face"); apply() } }

    private init() { face = Face(rawValue: d.string(forKey: "face") ?? "") ?? .std }

    func apply() { window?.appearance = face.appearance }
}
