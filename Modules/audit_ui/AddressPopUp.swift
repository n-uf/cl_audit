// audit_ui · an address's pop-up: a title that is a Menu, whose address can still be clicked while it is hidden.
import AddressPrivacy
import cl_ui
import SwiftUI

/// A title that opens a pop-up Menu (an account box's address with its ⌃⌄), drawn so a hidden address can be shown.
///
/// A click on a pop-up Menu's label always opens the menu, so an address in the label could never be clicked to show it
/// (BlurredAddress there is `clickable: false`). While the title is a hidden address the address therefore sits OUTSIDE the
/// Menu, as `head` (a clickable address: a click shows it and opens nothing), and only the arrows are the Menu's label, with a
/// hit area of about 20 × 20 pt that takes no room: the title looks and measures as it does with the whole title as the
/// label (the same spacing, the chevron in the same place, the same height). When the title is not a hidden address (Show
/// emails on, or words like "not signed in yet") the whole title stays the Menu's label: `whole`.
///
/// `hides`: the title is an address or an account id (the app's rule, AddressSettings.hides); it is hidden while the
/// setting hides addresses too (`privacy`, observed here so a change of the setting swaps the two forms; `blur`: a test
/// override of it). `head` is the title without its arrows (spacing 5 pt to them); `whole` is the title with them.
public struct AddressPopUp<Head: View, Whole: View, Items: View>: View {
    @ObservedObject private var privacy: AddressPrivacy
    let hides: Bool
    let blur: Bool?
    let arrowsLabel: String
    let head: Head
    let whole: Whole
    let items: Items
    @Environment(\.face) private var face

    public init(privacy: AddressPrivacy, hides: Bool, blur: Bool? = nil, arrowsLabel: String = "Account menu",
                @ViewBuilder head: () -> Head, @ViewBuilder whole: () -> Whole, @ViewBuilder items: () -> Items) {
        self._privacy = ObservedObject(wrappedValue: privacy)
        self.hides = hides; self.blur = blur; self.arrowsLabel = arrowsLabel
        self.head = head(); self.whole = whole(); self.items = items()
    }

    /// Whether the title is a hidden address now: the address is outside the Menu, and only its arrows open it.
    public var hidden: Bool { hides && (blur ?? privacy.blur) }

    /// How far the arrows' hit area reaches past the chevron on each side (top, left, bottom, right): about 20 × 20 pt in all.
    /// Only the hit area: it is taken back out of the layout (see `arrows`).
    private var reach: EdgeInsets { EdgeInsets(top: 5, leading: 5, bottom: 5, trailing: 8) }

    public var body: some View {
        if hidden {
            HStack(spacing: 5) {
                head
                arrows
            }
            .fixedSize(horizontal: false, vertical: true)
        } else {
            Menu { items } label: { whole }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The Menu whose label is the arrows alone. The label is padded out to the hit area, and the padding is taken straight
    /// back off outside the Menu (negative), so the layout holds the chevron and nothing more: the row does not grow, and the
    /// chevron stays where it is with the whole title as the label.
    private var arrows: some View {
        let r = reach
        return Menu { items } label: {
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(face.muted)
                .padding(r)
                .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .padding(EdgeInsets(top: -r.top, leading: -r.leading, bottom: -r.bottom, trailing: -r.trailing))
        .accessibilityLabel(arrowsLabel)
    }
}
