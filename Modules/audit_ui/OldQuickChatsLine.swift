// audit_ui · Settings ▸ General ▸ Backups: one quiet line while old quick chats from cl_audit are left, with Show in Finder and
// Move to Trash. Nothing when none are. The app looks for them and moves them (Sources/OldQuickChats.swift).
import CLUI
import SwiftUI

/// What is left: the line's words, and the folders its keys are about with the chats in them.
public struct OldQuickChatsLeft: Equatable {
    public let words: String
    public let folders: [URL]
    public let chats: Int
    public init(words: String, folders: [URL], chats: Int) { self.words = words; self.folders = folders; self.chats = chats }
}

public struct OldQuickChatsLine: View {
    let look: () async -> OldQuickChatsLeft?
    let show: (OldQuickChatsLeft) -> Void
    /// Asks first; what is left after it.
    let trash: (OldQuickChatsLeft) -> OldQuickChatsLeft?
    @State private var left: OldQuickChatsLeft?
    @Environment(\.face) private var face

    public init(look: @escaping () async -> OldQuickChatsLeft?, show: @escaping (OldQuickChatsLeft) -> Void,
                trash: @escaping (OldQuickChatsLeft) -> OldQuickChatsLeft?) {
        self.look = look; self.show = show; self.trash = trash
    }

    public var body: some View {
        Group {
            if let left {
                HStack(spacing: 8) {
                    Text(left.words).font(.system(size: 11)).foregroundStyle(face.muted)
                        .help("cl_audit's own quick chat is gone.\ncl_quick is the quick chat now.\nThese are the chats the old one kept.")
                    Spacer(minLength: 6)
                    Button("Show in Finder") { show(left) }
                    Button("Move to Trash") { self.left = trash(left) }
                }
                .buttonStyle(PillButtonStyle(tint: nil, compact: true))
            }
        }
        .task { left = await look() }
    }
}
