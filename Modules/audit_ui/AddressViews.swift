// audit_ui · an account's address wherever a view shows one: what counts as an address, the address as a value, in a pop-up's well, and
// in a field. The setting ("Show emails") is the app's, handed in as the kit's AddressPrivacy and followed while it changes.
import AddressPrivacy
import CLUI
import SwiftUI

public enum AddressRule {
    /// Whether a piece of text is something to hide: an address, an account id (AddressText.needsHiding), or the label of an
    /// account whose address isn't known, "account 1a2b3c4d" (an id prefix: it names the account as an address does).
    public static func hides(_ text: String) -> Bool {
        if AddressText.needsHiding(text) { return true }
        let tag = "account "
        return text.hasPrefix(tag) && AddressText.isAccountID(String(text.dropFirst(tag.count)))
    }
}

/// A value in a view that is the REAL address of an account (or an account id) when AddressRule.hides says so, and plain
/// text otherwise ("Choose an account", "signed in"). An address is drawn through AddressPrivacy: one fixed blurred stand-in
/// while emails are hidden (as wide as itself whatever the address: `reserve`, false only inline in flowing text), the
/// address only after a click on it (or when Show emails is on), and read as "hidden address". The font, weight, colour and
/// line limit are the caller's; `size` is the font size, for the blur's radius. A click on it shows it and does nothing else
/// (the row around it keeps its action for a click beside it); `clickable` false, in the label of a pop-up Menu (a click
/// there opens the menu): no click, so it stays hidden.
public struct AccountValue: View {
    let text: String
    var size: CGFloat
    var reserve: Bool
    public var clickable: Bool
    /// A test override of the setting.
    var blur: Bool?
    @ObservedObject private var privacy: AddressPrivacy

    public init(text: String, size: CGFloat = 12.5, reserve: Bool = true, clickable: Bool = true, blur: Bool? = nil, privacy: AddressPrivacy) {
        self.text = text; self.size = size; self.reserve = reserve; self.clickable = clickable; self.blur = blur
        self._privacy = ObservedObject(wrappedValue: privacy)
    }

    /// Hidden: BlurredAddress (its room is the stand-in's, a revealed address cut at its tail to it). Shown: plain text, so
    /// the caller's truncation (a card's middle cut) applies.
    public var body: some View {
        if AddressRule.hides(text) && (blur ?? privacy.blur) {
            BlurredAddress(address: text, size: size, reserve: reserve, clickable: clickable, blur: blur)
        } else {
            Text(text)
        }
    }
}

extension MenuWell {
    /// The well with a REAL address (or an account id) as its value: while addresses are hidden it is drawn as AddressPrivacy's
    /// blurred stand-in and read as "hidden address"; the other views of the well, its status sign, stay readable. `text` is
    /// then ignored. The well is always a pop-up Menu's label, where a click opens the menu: the stand-in takes no click
    /// (`clickable: false`), so the address stays hidden there (it shows where it can be clicked: AccountValue).
    public init(text: String, mono: Bool = false, tint: Color? = nil, icon: String? = nil, fill: Bool = false,
                truncation: Text.TruncationMode = .tail, address: String?) {
        self.init(text: text, mono: mono, tint: tint, icon: icon, fill: fill, truncation: truncation,
                  standIn: address.map { AnyView(BlurredAddress(address: $0, size: 12, clickable: false)) })
    }
}

/// A WellField for an address (signing in to another account): with Show emails off, an address in it is drawn as the one
/// stand-in (BlurredAddress) whenever the field isn't being typed in. The stand-in has hit testing off (cl_ui's WellField),
/// so a click goes through to the field, which takes the focus and shows what is typed: the stand-in takes no click itself
/// (`clickable: false`).
public struct AddressWellField: View {
    let placeholder: String
    @Binding var text: String
    var onSubmit: () -> Void = {}
    var onCancel: () -> Void = {}
    @ObservedObject private var privacy: AddressPrivacy

    public init(placeholder: String, text: Binding<String>, onSubmit: @escaping () -> Void = {}, onCancel: @escaping () -> Void = {}, privacy: AddressPrivacy) {
        self.placeholder = placeholder; self._text = text; self.onSubmit = onSubmit; self.onCancel = onCancel
        self._privacy = ObservedObject(wrappedValue: privacy)
    }

    public var body: some View {
        WellField(placeholder: placeholder, text: $text, onSubmit: onSubmit, onCancel: onCancel, standIn: { t in
            privacy.blur && AddressRule.hides(t) ? AnyView(BlurredAddress(address: t, size: 12, clickable: false)) : nil
        })
    }
}
