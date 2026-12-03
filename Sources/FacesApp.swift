// cl_audit's side of the look in Faces.swift: its usage levels as the look's tones, and its addresses as the wells' stand-ins
// (the look itself names neither ProfileCore nor AddressPrivacy).

import AddressPrivacy
import ProfileCore
import cl_ui
import SwiftUI

extension LevelTone {
    /// ProfileCore's level as the look draws it.
    init(_ level: Level) {
        switch level {
        case .none: self = .grey
        case .green: self = .green
        case .amber: self = .amber
        case .red: self = .red
        case .crimson: self = .crimson
        }
    }
}

extension FaceTheme {
    /// A usage level's colour for text: Painter's, a little darker on the light Silver plate.
    func levelColor(_ p: Double?) -> Color { levelColor(LevelTone(Level.of(p))) }
}

extension MenuWell {
    /// The well with a REAL address (or an account id) as its value: while addresses are hidden it is drawn as AddressPrivacy's
    /// blurred stand-in (the address only while the pointer is on it) and read as "hidden address"; the other views of the
    /// well, its status sign, stay readable. `text` is then ignored.
    init(text: String, mono: Bool = false, tint: Color? = nil, icon: String? = nil, fill: Bool = false,
         truncation: Text.TruncationMode = .tail, address: String?) {
        self.init(text: text, mono: mono, tint: tint, icon: icon, fill: fill, truncation: truncation,
                  standIn: address.map { AnyView(BlurredAddress(address: $0, size: 12)) })
    }
}

/// A WellField for an address (signing in to another account): with Show emails off, an address in it is drawn as the one
/// stand-in (BlurredAddress) whenever the field isn't being typed in.
struct AddressWellField: View {
    let placeholder: String
    @Binding var text: String
    var onSubmit: () -> Void = {}
    var onCancel: () -> Void = {}
    @ObservedObject private var privacy = AddressPrivacy.shared

    var body: some View {
        WellField(placeholder: placeholder, text: $text, onSubmit: onSubmit, onCancel: onCancel, standIn: { t in
            privacy.blur && AddressSettings.hides(t) ? AnyView(BlurredAddress(address: t, size: 12)) : nil
        })
    }
}
