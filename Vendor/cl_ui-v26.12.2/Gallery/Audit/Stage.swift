// The stage: puts a view in a window that is never shown, the way an app's offscreen renders do, and reads it: its picture, its cut
// labels, where its labels are, and what a screen reader finds in it.
//
// Built two ways: by SwiftPM as the module CLUIAudit (Tests), and by scripts/gallery.sh together with Gallery/Bench/main.swift.

import AppKit
import cl_ui
import SwiftUI

/// One look of a view: a face, its contrast, the state its controls are in, and how wide it is.
public struct Variant: Hashable, Sendable, CustomStringConvertible {
    public var face: Face
    public var highContrast: Bool
    public var state: CLControlState
    public var width: CGFloat
    public init(face: Face = .std, highContrast: Bool = false, state: CLControlState = .idle, width: CGFloat = 460) {
        self.face = face; self.highContrast = highContrast; self.state = state; self.width = width
    }
    public var description: String { "\(face.rawValue)-\(highContrast ? "contrast" : "normal")-\(state.rawValue)-\(Int(width))" }

    public static let widths: [CGFloat] = [460, 372, 340, 320]
    /// Every face, in both contrasts, in every state, at every width.
    public static let all: [Variant] = Face.allCases.flatMap { f in [false, true].flatMap { hc in CLControlState.allCases.flatMap { s in
        widths.map { Variant(face: f, highContrast: hc, state: s, width: $0) } } } }
}

@MainActor public final class Stage {
    public let window: NSWindow
    public let host: NSHostingView<AnyView>
    public private(set) var cut: [CutLabel] = []
    public private(set) var frames: [LabelFrame] = []

    /// SwiftUI builds what a screen reader sees only once one has asked for it: this is how VoiceOver asks.
    private static let wake: Void = {
        NSApplication.shared.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: true as NSNumber, with: "AXEnhancedUserInterface")
    }()

    public init<V: View>(_ view: V, _ v: Variant) {
        Self.wake
        host = NSHostingView(rootView: AnyView(EmptyView()))
        host.frame = NSRect(x: 0, y: 0, width: v.width, height: 100)
        window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = v.face.appearance
        window.contentView = host
        host.rootView = AnyView(
            view.frame(width: v.width, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                .collectingCutLabels(edges: true) { [weak self] in self?.cut = $0 }
                .collectingLabelFrames { [weak self] in self?.frames = $0 }
                .background(ChassisBackground())
                .controlState(v.state)
                .face(v.face, highContrast: v.highContrast))
        host.layoutSubtreeIfNeeded()
        host.setFrameSize(NSSize(width: v.width, height: max(host.fittingSize.height, 10)))
        window.setContentSize(host.frame.size)
        settle()
    }

    /// Lets SwiftUI finish what it has begun.
    public func settle(_ seconds: Double = 0.02) {
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        host.layoutSubtreeIfNeeded()
    }

    public func png() -> Data? {
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }

    // MARK: What a screen reader finds

    public struct Element {
        public let object: NSObject
        public let role: String
        public let label: String
        public let value: String
        public let selected: Bool
    }

    /// Everything a screen reader stops at, in order.
    public var elements: [Element] {
        var out: [Element] = []
        func text(_ v: Any?) -> String { (v as? String) ?? (v as? NSNumber)?.stringValue ?? (v as? NSAttributedString)?.string ?? "" }
        func read(_ o: NSObject, _ name: String) -> Any? {
            o.responds(to: NSSelectorFromString(name)) ? o.value(forKey: name) : nil
        }
        func walk(_ x: Any) {
            guard let o = x as? NSObject else { return }
            let role = (read(o, "accessibilityRole") as? String) ?? ""
            let title = text(read(o, "accessibilityTitle")), label = text(read(o, "accessibilityLabel"))
            // (a group with a name is one thing with words of its own, a meter or a badge; one without is only what holds others)
            if o !== host, !role.isEmpty, !["AXGroup", "AXUnknown"].contains(role) || !(title + label).isEmpty {
                out.append(Element(object: o, role: role, label: label.isEmpty ? title : label, value: text(read(o, "accessibilityValue")),
                                   selected: (read(o, "isAccessibilitySelected") as? NSNumber)?.boolValue ?? false))
            }
            for c in (read(o, "accessibilityChildren") as? [Any]) ?? [] { walk(c) }
        }
        walk(host)
        return out
    }
}
