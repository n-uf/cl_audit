// AccountSupport: how a profiles file is read where it may hold what this version doesn't know: a list element by element (Lossy), and what
// earlier versions kept for a standby account (LegacyStandbyFolder).

import Foundation

/// What 26.11.13 and earlier kept for a standby account besides what it still keeps: the folder its own sign-in was kept
/// in. Read once, when the profiles file is read, to list that folder as left over (AccountEntry.leftoverFolders).
struct LegacyStandbyFolder: Decodable { var configDir: String? }

/// One element of a list read on its own: nil when it can't be read, so the rest of the list still is.
struct Lossy<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}
