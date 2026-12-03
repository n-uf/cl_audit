// The chosen face: a preference of cl_audit's own, beside the look in Faces.swift.

import AppKit
import cl_ui
import SwiftUI

/// The chosen face, app-wide, kept with the other preferences.
final class FacePrefs: ObservableObject {
    static let shared = FacePrefs()
    private let d = UserDefaults.standard
    /// The cl_audit window, so a light face also gives it the light appearance (sheets, menus, popovers).
    weak var window: NSWindow? { didSet { apply() } }

    @Published var face: Face { didSet { d.set(face.rawValue, forKey: "face"); apply() } }

    private init() { face = Face(rawValue: d.string(forKey: "face") ?? "") ?? .std }

    func apply() { window?.appearance = face.appearance }
}

/// Settings ▸ General ▸ Face: the face picker on the app's preference.
struct FacePrefsPicker: View {
    @ObservedObject private var prefs = FacePrefs.shared
    var body: some View { FacePicker(chosen: $prefs.face) }
}
