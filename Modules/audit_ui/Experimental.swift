// audit_ui · Experimental: the warning every page of a flow that moves sessions or accounts carries first (account switching, import,
// restoring a backup, export and Move to another Mac, making the default profile). Those flows are still unstable and can
// lose data; they are here to help with testing only. Always shown, never dismissed, and it changes nothing they do.
// Each flow's final button opens a consent sheet first (ExperimentalConsent): Cancel leaves everything as it was; Continue,
// with its box ticked, has the app note it (consent.log, Sources/Experimental.swift) and then starts the run as before.
import AppKit
import CLUI
import SwiftUI

/// The amber caution panel at the top of such a page: the warning triangle, the title in bold, the body muted.
public struct ExperimentalPanel: View {
    /// The flow, as the body's first words: "Account switching", "Export and Move to another Mac".
    let flow: String
    /// The flow names more than one thing ("… are still unstable").
    var plural = false
    @Environment(\.face) private var face

    public init(flow: String, plural: Bool = false) { self.flow = flow; self.plural = plural }

    static let title = "Experimental: may lose data"
    static func body(_ flow: String, plural: Bool = false) -> String {
        "\(flow) \(plural ? "are" : "is") still unstable and can lose data. Don't use it on anything you can't afford to lose. It's here to help with testing only."
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 13)).foregroundStyle(face.caution)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(Self.title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(face.text)
                Text(Self.body(flow, plural: plural)).font(.system(size: 11.5)).foregroundStyle(face.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(face.caution.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(face.caution.opacity(0.45), lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

// MARK: consent before it runs

/// A risky run waiting for consent: the flow's final button makes one instead of starting, and the run starts only from
/// Continue on the consent sheet (with its box ticked). Asked every time; nothing is remembered.
public struct ConsentRequest: Identifiable {
    public let id = UUID()
    public let flow: String
    public var plural: Bool
    let run: () -> Void

    public init(flow: String, plural: Bool = false, run: @escaping () -> Void) { self.flow = flow; self.plural = plural; self.run = run }

    /// Continue: only with the box ticked. The consent is noted first (`note`, with the flow's name), then the run starts (its own start
    /// path, as the button had it). Returns whether it ran.
    @discardableResult
    public func proceed(understood: Bool, note: (_ flow: String) -> Void) -> Bool {
        guard understood else { return false }
        note(flow)
        run()
        return true
    }
}

/// The sheet before a risky run: what can go wrong, the licence's No Liability, a box to tick, Cancel (Return and Esc) and
/// Continue (only with the box ticked).
public struct ExperimentalConsent: View {
    let flow: String
    var plural = false
    /// Opens the licence.
    let readLicense: () -> Void
    let onCancel: () -> Void
    /// Continue, with the box's state as it was clicked (the request checks it again).
    let onContinue: (_ understood: Bool) -> Void
    @State var understood = false
    @Environment(\.face) private var face

    public init(flow: String, plural: Bool = false, readLicense: @escaping () -> Void, onCancel: @escaping () -> Void,
                onContinue: @escaping (_ understood: Bool) -> Void, understood: Bool = false) {
        self.flow = flow; self.plural = plural; self.readLicense = readLicense; self.onCancel = onCancel; self.onContinue = onContinue
        self._understood = State(initialValue: understood)
    }

    static let title = "Experimental feature: risk of data loss"
    static let box = "I understand the risk and use this feature at my own risk."

    public static func paragraphs(_ flow: String, plural: Bool = false) -> [String] {
        [ "\(flow) \(plural ? "are" : "is") experimental. \(plural ? "They are" : "It is") still unstable and may lose or damage data, such as sessions, transcripts, settings or sign-ins, and Undo may not bring everything back.",
          "Use \(plural ? "them" : "it") only for testing, never on anything you can't afford to lose. Before you go on, make your own copy of anything you need.",
          "cl_audit is provided as is, without warranty of any kind. As far as the law allows, its authors aren't liable for any loss or damage that comes from using it (PolyForm Perimeter License 1.0.1, No Liability)." ]
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 15)).foregroundStyle(face.caution)
                Text(Self.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(face.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Self.paragraphs(flow, plural: plural), id: \.self) { p in
                Text(p).font(.system(size: 12)).foregroundStyle(face.muted).fixedSize(horizontal: false, vertical: true)
            }
            Button("Read the license", action: readLicense)
                .buttonStyle(.link).font(.system(size: 12))
            Toggle(Self.box, isOn: $understood).toggleStyle(.checkbox).font(.system(size: 12)).foregroundStyle(face.text)
            HStack(spacing: 10) {
                Spacer()
                // Esc cancels too (a key with no face of its own)
                Button("", action: onCancel).keyboardShortcut(.cancelAction).frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
                Button("Cancel", action: onCancel).keyboardShortcut(.defaultAction)
                    .buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                Button("Continue") { onContinue(understood) }.disabled(!understood)
                    .buttonStyle(.pill(FaceTheme.ledAmber, compact: true)).fixedSize()
            }
        }
        .padding(18)
        .background(ChassisBackground())
    }
}

/// What the consent sheet needs of the app: the face it opens in, the licence, and where a consent is noted.
public struct ConsentApp {
    let face: () -> Face
    let readLicense: () -> Void
    let note: (_ flow: String) -> Void
    public init(face: @escaping () -> Face, readLicense: @escaping () -> Void, note: @escaping (_ flow: String) -> Void) {
        self.face = face; self.readLicense = readLicense; self.note = note
    }
}

extension View {
    /// The consent sheet for `request` (nil: none): Cancel drops it and nothing runs; Continue (the box ticked) has it noted
    /// and runs it.
    public func experimentalConsent(_ request: Binding<ConsentRequest?>, app: ConsentApp, width: CGFloat = 460) -> some View {
        sheet(item: request) { r in
            ConsentSheet(request: r, app: app, width: width, close: { request.wrappedValue = nil })
                .face(app.face())
        }
    }
}

/// The sheet around the view (its box is the view's own state, off each time it opens).
private struct ConsentSheet: View {
    let request: ConsentRequest
    let app: ConsentApp
    let width: CGFloat
    let close: () -> Void

    var body: some View {
        ExperimentalConsent(flow: request.flow, plural: request.plural, readLicense: app.readLicense,
                            onCancel: close,
                            onContinue: { ticked in close(); request.proceed(understood: ticked, note: app.note) })
            .frame(width: width)
    }
}
