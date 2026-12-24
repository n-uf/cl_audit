// The picker of faces: a small picture of each over its key.

import AppKit
import SwiftUI

/// A small picture of a face: its chassis, a key, a display window and a meter.
struct FacePicture: View {
    let face: Face
    @Environment(\.face) private var around
    var body: some View {
        let t = FaceTheme.of(face, highContrast: around.highContrast)
        ZStack(alignment: .topLeading) {
            RaisedShape(finish: Finish(stops: t.module.stops, grain: t.module.grain, hi: t.module.hi, lo: t.module.lo, ring: t.module.ring), radius: 4)
            HStack(spacing: 6) {
                RaisedShape(finish: t.key, radius: 2).frame(width: 30, height: 11)
                DisplayGlass(radius: 2).frame(height: 11)
            }
            .padding(.horizontal, 8).padding(.top, 8)
            HStack(spacing: 2) {
                ForEach(0..<10, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 1).fill(i < 5 ? t.levelGreen : i < 6 ? t.levelAmber : t.segOff)
                }
            }
            .frame(height: 5).padding(.horizontal, 8).frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 8)
        }
        .frame(height: 44)
        .environment(\.face, t)
        .accessibilityHidden(true)
    }
}

/// Settings ▸ General ▸ Face: a picture of each face over its key; the chosen one latched. `chosen` is the app's.
public struct FacePicker: View {
    @Binding public var chosen: Face
    @Environment(\.face) private var face

    public init(chosen: Binding<Face>) {
        self._chosen = chosen
    }

    public var body: some View {
        HStack(spacing: 8) {
            ForEach(Face.allCases) { f in
                let on = chosen == f
                Button { chosen = f } label: {
                    VStack(spacing: 7) {
                        FacePicture(face: f)
                        KeyLook(kind: .page, latched: on, height: 22, hPad: 12) { Text(f.title) }
                    }
                    .padding(.horizontal, 7).padding(.top, 7).padding(.bottom, 4)
                    .background { if on { WellShape(well: face.win, radius: 6) } }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableKey(radius: 6))
                .help(f == .silver ? "Silver: a light face; the window takes the Mac's light appearance" : "\(f.title) face")
                .accessibilityLabel("\(f.title) face")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}
