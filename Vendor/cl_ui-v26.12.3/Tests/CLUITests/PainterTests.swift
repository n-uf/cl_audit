// The painters: the badge and the meter drawn into a CGContext without SwiftUI. In every face and contrast: the right colours in the right
// places, the same picture every time, on every thread and either way up, nothing outside its room, and the picture CLUI's view gives.

import CLUI
import CLUIAudit
@testable import CLUITokens
import SwiftUI
import XCTest

/// A bitmap to paint on, twice as sharp as its points, read by points from its top left.
private struct Canvas {
    static let scale = 2
    let ctx: CGContext
    let width: Int, height: Int

    /// `flipped`: y runs down, as in a flipped view.
    init(_ w: Int, _ h: Int, flipped: Bool = false, on ground: TokenColor? = nil) {
        width = w * Self.scale; height = h * Self.scale
        ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: CGFloat(Self.scale), y: CGFloat(Self.scale))
        if flipped { ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1) }
        if let ground { ctx.setFillColor(ground.cgColor); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h)) }
    }

    var bytes: [UInt8] { Array(UnsafeRawBufferPointer(start: ctx.data!, count: width * height * 4)) }

    func at(_ x: CGFloat, _ y: CGFloat) -> TokenColor {
        let p = ctx.data!.assumingMemoryBound(to: UInt8.self) + (Int(y * CGFloat(Self.scale)) * width + Int(x * CGFloat(Self.scale))) * 4
        let a = Double(p[3]) / 255
        return a == 0 ? .clear : TokenColor(red: Double(p[0]) / 255 / a, green: Double(p[1]) / 255 / a, blue: Double(p[2]) / 255 / a, alpha: a)
    }

    /// The box of every pixel painted at all, in pixels from the top left; nil: none.
    var painted: CGRect? {
        let b = bytes
        var x0 = width, y0 = height, x1 = -1, y1 = -1
        for y in 0..<height { for x in 0..<width where b[(y * width + x) * 4 + 3] > 0 { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) } }
        return x1 < 0 ? nil : CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)
    }
}

/// How far two pictures of one size are apart: the mean of their bytes, and the most.
private func apart(_ a: [UInt8], _ b: [UInt8]) -> (mean: Double, most: Int) {
    guard a.count == b.count, !a.isEmpty else { return (255, 255) }
    var sum = 0, most = 0
    for (x, y) in zip(a, b) { let d = abs(Int(x) - Int(y)); sum += d; most = max(most, d) }
    return (Double(sum) / Double(a.count), most)
}

private func near(_ a: TokenColor, _ b: TokenColor, _ slack: Double = 0.02) -> Bool {
    let x = a.inSRGB, y = b.inSRGB
    return abs(x.red - y.red) <= slack && abs(x.green - y.green) <= slack && abs(x.blue - y.blue) <= slack && abs(x.alpha - y.alpha) <= slack
}

private let looks = Face.allCases.flatMap { f in [false, true].map { FaceTheme.of(f, highContrast: $0) } }
private func said(_ t: FaceTheme) -> String { "\(t.face.rawValue), contrast \(t.highContrast)" }

final class PainterTests: XCTestCase {
    // MARK: The badge

    private static let tint = TokenColor.hex(0x6366f1), pip = IdentityProviderPip(label: "First", tint: .hex(0x14b8a6), glyph: "bolt")
    /// Every style, on and off, with a marker and without.
    private static let badges: [IdentityBadgeSpec] = IdentityBadgeStyle.allCases.flatMap { style in [true, false].flatMap { on in [nil, pip].map { pip in
        IdentityBadgeSpec(name: "Work laptop", style: style, tint: tint, symbol: "terminal", providerPip: pip, enabled: on)
    } } }
    private static func what(_ t: FaceTheme, _ s: IdentityBadgeSpec) -> String { "\(said(t)), \(s.style), on \(s.enabled), marker \(s.providerPip != nil)" }

    /// A badge of 20 pt, 10 pt in from the top left of a canvas of 40.
    private static func badge(_ s: IdentityBadgeSpec, _ t: FaceTheme, flipped: Bool = false) -> Canvas {
        let c = Canvas(40, 40, flipped: flipped)
        IdentityBadgePainter.draw(s, theme: t, in: c.ctx, rect: CGRect(x: 10, y: 10, width: 20, height: 20), flipped: flipped)
        return c
    }

    func testABadgeIsPaintedInItsColoursAndItsRoom() throws {
        for t in looks { for s in Self.badges {
            let c = Self.badge(s, t), l = IdentityBadgeLayout(s, theme: t), what = Self.what(t, s)
            XCTAssertEqual(l.side, 20)
            // (the square exactly; the marker 4 pt and its line 1 pt over it, to the right and down)
            let over = s.providerPip == nil ? 0 : 10
            XCTAssertEqual(IdentityBadgePainter.overhang(l) * 2, CGFloat(over))
            XCTAssertEqual(c.painted, CGRect(x: 20, y: 20, width: 40 + over, height: 40 + over), what)
            XCTAssertTrue(near(c.at(20, 10.25), l.outline), "\(what): its line is \(c.at(20, 10.25)), not \(l.outline)")
            if let band = l.band { XCTAssertTrue(near(c.at(20, 11 + l.bandWidth / 2), band), "\(what): its ring") }
            XCTAssertTrue(near(c.at(20, 13.6), l.fill), "\(what): its fill is \(c.at(20, 13.6)), not \(l.fill)")
            // the mark, in its ink, about the middle: as far to the left as to the right, as far up as down (a symbol's own shape decides that)
            var ink: [(x: CGFloat, y: CGFloat)] = []
            for x in stride(from: CGFloat(12.75), to: 27, by: 0.5) { for y in stride(from: CGFloat(13.25), to: 24, by: 0.5) where l.pip == nil && near(c.at(x, y), l.ink, 0.12) { ink.append((x, y)) } }
            if l.pip == nil {
                XCTAssertGreaterThan(ink.count, 12, "\(what): nothing in its ink")
                if case .letters = l.mark {
                    XCTAssertEqual((ink.map(\.x).min()! + ink.map(\.x).max()!) / 2, 20, accuracy: 0.8, what); XCTAssertEqual((ink.map(\.y).min()! + ink.map(\.y).max()!) / 2, 20, accuracy: 0.8, what)
                }
            }
            if let p = l.pip {
                // its line at the lower edge, then its fill
                XCTAssertTrue(near(c.at(34 - p.side / 2, 34.25), p.halo, 0.06), "\(what): the marker's line is \(c.at(34 - p.side / 2, 34.25)), not \(p.halo)")
                XCTAssertTrue(near(c.at(34 - p.side / 2, 33.25), p.fill, 0.06), "\(what): the marker's fill is \(c.at(34 - p.side / 2, 33.25)), not \(p.fill)")
            }
        } }
    }

    func testABadgeIsTheSamePictureEveryTimeOnEveryThreadAndEitherWayUp() {
        for t in looks { for s in Self.badges {
            let first = Self.badge(s, t).bytes, upsideDown = Self.badge(s, t, flipped: true).bytes
            XCTAssertEqual(Self.badge(s, t).bytes, first, Self.what(t, s))
            let d = apart(first, upsideDown)
            XCTAssertLessThan(d.mean, 0.1, "\(Self.what(t, s)): either way up")
        } }
        let here = Self.badges.map { Self.badge($0, .std).bytes }, lock = NSLock()
        nonisolated(unsafe) var others = 0
        DispatchQueue.concurrentPerform(iterations: 16) { _ in
            let same = Self.badges.map { Self.badge($0, .std).bytes } == here
            lock.withLock { if !same { others += 1 } }
        }
        XCTAssertEqual(others, 0)
        // and each is another picture than the rest (`.usageTile` with no picture is the letters)
        XCTAssertEqual(Set(here).count, here.count - 4)
    }

    /// The badge a window shows and the painted one are one picture.
    @MainActor func testABadgeIsPaintedAsItsViewDrawsIt() throws {
        for t in looks { for s in Self.badges {
            let c = Self.badge(s, t)
            let d = apart(c.bytes, try Self.drawn(IdentityBadgeView(s), t))
            // (the soft edges of letters and symbols are the two renderers' own; a badge with other letters is further off)
            XCTAssertLessThan(d.mean, 3, Self.what(t, s))
        } }
        let other = IdentityBadgeSpec(name: "Home", tint: Self.tint)
        XCTAssertGreaterThan(apart(Self.badge(Self.badges[0], .std).bytes, try Self.drawn(IdentityBadgeView(other), .std)).mean, 3.5, "the check can tell badges apart")
    }

    /// A view 10 pt in from the top left of a canvas of `w × h`, drawn into a fresh `Canvas`.
    @MainActor private static func drawnCanvas<V: View>(_ view: V, _ t: FaceTheme, _ w: Int = 40, _ h: Int = 40) throws -> Canvas {
        let r = ImageRenderer(content: view.padding(10).frame(width: CGFloat(w), height: CGFloat(h), alignment: .topLeading).face(t.face, highContrast: t.highContrast))
        r.scale = CGFloat(Canvas.scale)
        let c = Canvas(w, h)
        c.ctx.draw(try XCTUnwrap(r.cgImage), in: CGRect(x: 0, y: 0, width: w, height: h))
        return c
    }

    /// A view 10 pt in from the top left of a canvas of 40, as bytes.
    @MainActor private static func drawn<V: View>(_ view: V, _ t: FaceTheme, _ w: Int = 40, _ h: Int = 40) throws -> [UInt8] {
        try drawnCanvas(view, t, w, h).bytes
    }

    /// A Dock tile's is 64 pt and more: everything grows with it, the marker too.
    func testABadgeGrowsWithItsPlace() {
        let s = IdentityBadgeSpec(name: "Work", tint: Self.tint, providerPip: Self.pip), l = IdentityBadgeLayout(s, theme: .std), c = Canvas(100, 100)
        // (a wide place: the square is in its middle)
        IdentityBadgePainter.draw(l, in: c.ctx, rect: CGRect(x: 0, y: 30, width: 80, height: 60))
        XCTAssertEqual(c.painted, CGRect(x: 20, y: 20, width: 150, height: 150))
        XCTAssertTrue(near(c.at(40, 14), l.fill)); XCTAssertTrue(near(c.at(40, 11), l.outline))
    }

    func testABadgeLeavesTheContextAsItWasAndDrawsNothingWhereThereIsNoRoom() {
        let s = Self.badges[1], c = Canvas(40, 40)
        c.ctx.textMatrix = CGAffineTransform(scaleX: 2, y: 3)
        let place = c.ctx.ctm
        IdentityBadgePainter.draw(s, theme: .std, in: c.ctx, rect: CGRect(x: 10, y: 10, width: 20, height: 20))
        XCTAssertEqual(c.ctx.ctm, place); XCTAssertEqual(c.ctx.textMatrix, CGAffineTransform(scaleX: 2, y: 3))
        let empty = Canvas(40, 40), nan = CGFloat.nan, inf = CGFloat.infinity
        for r in [CGRect.zero, .null, .infinite,
                  CGRect(x: 5, y: 5, width: 0, height: 20), CGRect(x: 5, y: 5, width: 20, height: 0),
                  CGRect(x: nan, y: 10, width: 20, height: 20), CGRect(x: 10, y: nan, width: 20, height: 20),
                  CGRect(x: 10, y: 10, width: nan, height: 20), CGRect(x: 10, y: 10, width: 20, height: nan),
                  CGRect(x: inf, y: 10, width: 20, height: 20), CGRect(x: -inf, y: 10, width: 20, height: 20),
                  CGRect(x: 10, y: inf, width: 20, height: 20), CGRect(x: 10, y: 10, width: inf, height: 20),
                  CGRect(x: 10, y: 10, width: 20, height: inf), CGRect(x: 10, y: 10, width: -inf, height: 20)] {
            IdentityBadgePainter.draw(s, theme: .std, in: empty.ctx, rect: r)
        }
        XCTAssertNil(empty.painted)
        // a rect with negative width or height standardizes to the same square
        for flipped in [false, true] {
            let expected = Self.badge(s, .std, flipped: flipped).bytes
            for r in [CGRect(x: 30, y: 30, width: -20, height: -20), CGRect(x: 30, y: 10, width: -20, height: 20), CGRect(x: 10, y: 30, width: 20, height: -20)] {
                let negative = Canvas(40, 40, flipped: flipped)
                IdentityBadgePainter.draw(s, theme: .std, in: negative.ctx, rect: r, flipped: flipped)
                XCTAssertEqual(negative.bytes, expected, "flipped \(flipped), \(r)")
            }
        }
        // an alpha the context has falls on the whole badge at once
        let faded = Canvas(40, 40)
        faded.ctx.setAlpha(0.5)
        IdentityBadgePainter.draw(s, theme: .std, in: faded.ctx, rect: CGRect(x: 10, y: 10, width: 20, height: 20))
        XCTAssertEqual(faded.at(20, 13).alpha, 0.5, accuracy: 0.01); XCTAssertEqual(faded.at(27, 27).alpha, 0.5, accuracy: 0.01)
    }

    /// The app's own picture: in the square, cut to its corners, and faded nearly grey on a badge that is off.
    func testABadgeShowsTheAppsPicture() {
        for flipped in [false, true] {
            func picture(on: Bool) -> Canvas {
                let c = Canvas(40, 40, flipped: flipped), s = IdentityBadgeSpec(name: "Work", style: .usageTile, tint: Self.tint, enabled: on)
                IdentityBadgePainter.draw(s, theme: .std, in: c.ctx, rect: CGRect(x: 10, y: 10, width: 20, height: 20), flipped: flipped) { ctx, r in
                    XCTAssertEqual(r, CGRect(x: 10, y: 10, width: 20, height: 20))
                    ctx.setFillColor(TokenColor.hex(0xff0000).cgColor); ctx.fill(r.insetBy(dx: -5, dy: -5))
                }
                return c
            }
            let on = picture(on: true), off = picture(on: false)
            XCTAssertEqual(on.painted, CGRect(x: 20, y: 20, width: 40, height: 40)); XCTAssertEqual(off.painted, on.painted)
            XCTAssertTrue(near(on.at(20, 20), .hex(0xff0000))); XCTAssertEqual(on.at(10.2, 10.2).alpha, 0)
            let c = off.at(20, 20)
            XCTAssertLessThan(c.red - c.green, 0.3, "\(c)"); XCTAssertEqual(c.alpha, 1, accuracy: 0.01)
        }
    }

    func testABadgesImageHasRoomForItsMarkerAndWords() {
        let bareSpec = IdentityBadgeSpec(name: "Work", tint: Self.tint)
        let bare = IdentityBadgePainter.image(bareSpec, theme: .std)
        XCTAssertEqual(bare.size, NSSize(width: 20, height: 20)); XCTAssertEqual(bare.accessibilityDescription, "Work"); XCTAssertFalse(bare.isTemplate)
        let markedSpec = IdentityBadgeSpec(name: "Work", tint: Self.tint, providerPip: Self.pip)
        let marked = IdentityBadgePainter.image(markedSpec, theme: .std, scale: 1.2)
        XCTAssertEqual(marked.size, NSSize(width: 29, height: 29)); XCTAssertEqual(marked.alignmentRect, NSRect(x: 0, y: 5, width: 24, height: 24))
        XCTAssertEqual(marked.accessibilityDescription, "Work, First")
        // the image, drawn, is the badge (but for the soft edges of its letters)
        let c = Canvas(40, 40)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c.ctx, flipped: false)
        bare.draw(in: NSRect(x: 10, y: 10, width: 20, height: 20))
        NSGraphicsContext.restoreGraphicsState()
        XCTAssertLessThan(apart(c.bytes, Self.badge(bareSpec, .std).bytes).mean, 1.5)
        // and with its bolt marker at scale, drawn, it matches the painter and fills the marker's overhang
        let drawnMarked = Canvas(49, 49)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: drawnMarked.ctx, flipped: false)
        marked.draw(in: NSRect(x: 10, y: 10, width: 29, height: 29))
        NSGraphicsContext.restoreGraphicsState()
        let refMarked = Canvas(49, 49)
        IdentityBadgePainter.draw(IdentityBadgeLayout(markedSpec, theme: .std, scale: 1.2), in: refMarked.ctx, rect: CGRect(x: 10, y: 15, width: 24, height: 24))
        XCTAssertEqual(drawnMarked.painted, CGRect(x: 20, y: 20, width: 58, height: 58))
        XCTAssertLessThan(apart(drawnMarked.bytes, refMarked.bytes).mean, 1.5)
        // the bolt symbol in the marker renders distinctly from a letter marker
        let letterPip = IdentityProviderPip(label: "First", tint: Self.pip.tint)
        let letterMarked = Canvas(49, 49)
        IdentityBadgePainter.draw(IdentityBadgeLayout(IdentityBadgeSpec(name: "Work", tint: Self.tint, providerPip: letterPip), theme: .std, scale: 1.2),
                                  in: letterMarked.ctx, rect: CGRect(x: 10, y: 15, width: 24, height: 24))
        XCTAssertGreaterThan(apart(drawnMarked.bytes, letterMarked.bytes).most, 40)
    }

    /// The corners are SwiftUI's continuous ones, drawn without it.
    func testTheCornersAreTheSystemsContinuousOnes() {
        for (side, radius) in [(CGFloat(20), CGFloat(5)), (30, 8), (18, 4.5), (60, 16)] {
            let r = CGRect(x: 2, y: 2, width: side, height: side)
            func filled(_ p: CGPath) -> [UInt8] { let c = Canvas(70, 70); c.ctx.addPath(p); c.ctx.fillPath(); return c.bytes }
            let ours = filled(ContinuousCorners.path(in: r, radius: radius)), systems = filled(RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: r).cgPath)
            XCTAssertLessThanOrEqual(apart(ours, systems).most, 6, "\(side), \(radius)")
            XCTAssertGreaterThan(apart(filled(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)), systems).most, 6, "the check can tell round corners")
        }
        XCTAssertEqual(ContinuousCorners.path(in: CGRect(x: 0, y: 0, width: 10, height: 10), radius: 50).boundingBoxOfPath, CGRect(x: 0, y: 0, width: 10, height: 10))
    }

    // MARK: The meter

    /// A bar of 100 × 8 pt, 10 pt in on a canvas of 120 × 28.
    private static let bar = CGRect(x: 10, y: 10, width: 100, height: 8)
    private static func meter(_ v: UsageMeterValue, _ t: FaceTheme, segments: Int? = nil, pace: MeterPainter.Pace? = nil, flipped: Bool = false, on ground: TokenColor? = nil) -> Canvas {
        let c = Canvas(120, 28, flipped: flipped, on: ground)
        MeterPainter.draw(v, theme: t, in: c.ctx, rect: bar, segments: segments, pace: pace, flipped: flipped)
        return c
    }
    private static func value(_ p: Double? = 50, _ tone: LevelTone = .green, stale: Bool = false, elapsed: Double? = nil) -> UsageMeterValue {
        UsageMeterValue(name: "Week", percent: p, tone: tone, stale: stale, elapsed: elapsed)
    }
    private static let room = CGRect(x: 20, y: 20, width: 200, height: 16)

    func testAMeterIsPaintedInItsColoursAndItsRoom() {
        for t in looks { for tone in LevelTone.allCases {
            let c = Self.meter(Self.value(50, tone), t), what = "\(said(t)), \(tone)", lit = t.highContrast ? t.ink.level(tone) : LevelPalette.color(tone)
            XCTAssertEqual(c.painted, Self.room, what)
            // full at its right end (weaker at its left, but for crimson and in Increased Contrast), and nothing lit past it
            XCTAssertTrue(near(c.at(56, 14), lit, 0.03), "\(what): \(c.at(56, 14)), not \(lit)")
            XCTAssertEqual(c.at(14, 14).alpha > 0.99, tone == .crimson || t.highContrast, what)
            XCTAssertTrue(near(c.at(80, 14), t.ink.segOff, 0.03), "\(what): the track is \(c.at(80, 14)), not \(t.ink.segOff)")
            if t.highContrast { XCTAssertGreaterThan(c.at(80, 10.25).alpha, c.at(80, 14).alpha + 0.2, "\(what): its outline") }
        } }
    }

    func testAMeterFillsAsFarAsItsNumber() {
        for t in looks {
            let none = Self.meter(Self.value(nil), t).bytes
            for x in [0, -5, Double.nan, .infinity] { XCTAssertEqual(Self.meter(Self.value(x, elapsed: x == 0 ? nil : .nan), t).bytes, none, "\(said(t)), \(x)") }
            // anything above none is there to see, and past the end is the end
            XCTAssertNotEqual(Self.meter(Self.value(0.4), t).bytes, none)
            XCTAssertEqual(Self.meter(Self.value(140), t).bytes, Self.meter(Self.value(100), t).bytes)
            let n = 10, lamps = Self.meter(Self.value(50), t, segments: n), green = t.highContrast ? t.ink.level(.green) : LevelPalette.color(.green)
            XCTAssertEqual(lamps.painted, Self.room)
            for i in 0..<n { XCTAssertEqual(near(lamps.at(10 + 10.3 * CGFloat(i) + 3.6, 14), green, 0.1), i < 5, "\(said(t)), lamp \(i)") }
            // between two lamps there is nothing; more lamps than there is room for are one bar
            XCTAssertEqual(lamps.at(18.9, 14).alpha, 0, said(t))
            XCTAssertEqual(Self.meter(Self.value(50), t, segments: 60).bytes, Self.meter(Self.value(50), t).bytes)
        }
        let toned = Canvas(120, 28)
        MeterPainter.draw(Self.value(100), theme: .std, in: toned.ctx, rect: Self.bar, segments: 10, segmentTone: { $0 > 80 ? .red : .green })
        XCTAssertTrue(near(toned.at(14, 14), LevelPalette.color(.green))); XCTAssertTrue(near(toned.at(106, 14), LevelPalette.color(.red)))
    }

    func testOldNumbersAreHatchedAndCarryNoLevel() {
        for t in looks { for n in [nil, 10] {
            let c = Self.meter(Self.value(60, .red, stale: true), t, segments: n), h = HatchSpec.stale(light: t.light, highContrast: t.highContrast)
            var stripes = 0, ground = 0
            for x in stride(from: CGFloat(14), to: 60, by: 0.5) { if near(c.at(x, 14), h.stripe) { stripes += 1 }; if near(c.at(x, 14), h.ground) { ground += 1 } }
            XCTAssertGreaterThan(stripes, 10, said(t)); XCTAssertGreaterThan(ground, 10, said(t))
            XCTAssertEqual(c.bytes, Self.meter(Self.value(60, .green, stale: true), t, segments: n).bytes, "\(said(t)): the level shows")
            XCTAssertEqual(c.painted, Self.room)
        } }
    }

    func testTheTicksStandWhereTheirNumbersAre() {
        XCTAssertEqual(MeterPainter.overhang(forBar: 8), 2.75)
        for t in looks {
            let c = Self.meter(Self.value(80, elapsed: 40), t), plain = Self.meter(Self.value(80), t)
            XCTAssertTrue(near(c.at(50, 14), Self.over(.white(t.highContrast ? 1 : 0.9), plain.at(50, 14)), 0.03), "\(said(t)): \(c.at(50, 14))")
            // proud of the bar, by no more than it says, and nowhere else
            XCTAssertGreaterThan(c.at(50, 8.5).alpha, 0.85, said(t))
            XCTAssertEqual(c.painted, CGRect(x: 20, y: 14, width: 200, height: 28), said(t))
            XCTAssertTrue(near(c.at(47, 14), plain.at(47, 14)), said(t)); XCTAssertTrue(near(c.at(53, 14), plain.at(53, 14)), said(t))
            // at both ends the tick's dark edge stays horizontally within the bar, while keeping its vertical overhang
            for elapsed in [0.0, 100.0] { for flipped in [false, true] {
                let end = Self.meter(Self.value(50, elapsed: elapsed), t, flipped: flipped)
                XCTAssertEqual(end.painted, CGRect(x: 20, y: 14, width: 200, height: 28), "\(said(t)), elapsed \(elapsed), flipped \(flipped)")
                XCTAssertEqual(end.at(9.5, 14).alpha, 0, "\(said(t)), left of bar at \(elapsed)")
                XCTAssertEqual(end.at(110.5, 14).alpha, 0, "\(said(t)), right of bar at \(elapsed)")
            } }

            let ahead = Self.meter(Self.value(30), t, pace: .init(projected: 60, over: false)), over = Self.meter(Self.value(30), t, pace: .init(projected: 180, over: true))
            XCTAssertEqual(ahead.painted, Self.room, "\(said(t)): the pace stays in the bar")
            XCTAssertGreaterThan(apart(ahead.bytes, Self.meter(Self.value(30), t).bytes).most, 60, said(t))
            XCTAssertTrue(near(over.at(108.9, 14), t.highContrast ? t.ink.levelRed : LevelPalette.color(.red), 0.03), "\(said(t)): at the end, red: \(over.at(108.9, 14))")
            // no number, no tick
            XCTAssertEqual(Self.meter(Self.value(30), t, pace: .init(projected: .nan, over: true)).bytes, Self.meter(Self.value(30), t).bytes)
        }
    }
    private static func over(_ a: TokenColor, _ b: TokenColor) -> TokenColor { a.over(b.over(.black)) }

    func testAMeterIsTheSamePictureEveryTimeOnEveryThreadAndEitherWayUp() {
        let values = [Self.value(38, .amber, elapsed: 60), Self.value(96, .crimson), Self.value(50, .red, stale: true, elapsed: 20)]
        @Sendable func all(_ t: FaceTheme, flipped: Bool = false) -> [[UInt8]] {
            values.flatMap { v in [nil, 12].map { Self.meter(v, t, segments: $0, pace: .init(projected: 70, over: false), flipped: flipped).bytes } }
        }
        for t in looks {
            let first = all(t)
            XCTAssertEqual(all(t), first, said(t)); XCTAssertEqual(Set(first).count, first.count, said(t))
            for (a, b) in zip(first, all(t, flipped: true)) { XCTAssertLessThan(apart(a, b).mean, 0.1, "\(said(t)): either way up") }
            let lock = NSLock()
            nonisolated(unsafe) var others = 0
            DispatchQueue.concurrentPerform(iterations: 8) { _ in let same = all(t) == first; lock.withLock { if !same { others += 1 } } }
            XCTAssertEqual(others, 0, said(t))
        }
    }

    /// The meter a window shows, without its glow, and the painted one are one picture on the plate they lie on.
    @MainActor func testAMeterIsPaintedAsItsViewDrawsIt() throws {
        for t in looks { for v in [Self.value(62, .amber, elapsed: 40), Self.value(96, .crimson), Self.value(62, .green, stale: true)] { for n in [nil, 12] {
            let plate = t.module.stops[0].color
            let view = UsageMeterBar(v, style: n.map { .segments($0) } ?? .solid, height: 8, glow: false).frame(width: 100).padding(10).background(plate.color).padding(-10)
            let d = apart(Self.meter(v, t, segments: n, on: plate).bytes, try Self.drawn(view, t, 120, 28))
            XCTAssertLessThan(d.mean, 2.5, "\(said(t)), \(v), \(n ?? 0)")
        } } }
    }

    /// At `elapsed = 0` and `elapsed = 100`, SwiftUI's `ElapsedTick` clips horizontally to the bar's `[0, width]` bounds while keeping
    /// its vertical overhang above and below the bar, matching `MeterPainter` across all faces and High Contrast.
    @MainActor func testUsageMeterBarElapsedTickClipsHorizontallyAtEnds() throws {
        let barMinX = Int(Self.room.minX), barMaxX = Int(Self.room.maxX)
        let barMinY = Self.room.minY, barMaxY = Self.room.maxY
        for t in looks {
            let plate = t.module.stops[0].color
            for n in [nil, 12] {
                let style: UsageMeterBar.Style = n.map { .segments($0) } ?? .solid
                let mid = UsageMeterBar(Self.value(50, .green, elapsed: 50), style: style, height: 8, glow: false).frame(width: 100)
                let midPainted = try XCTUnwrap(try Self.drawnCanvas(mid, t, 120, 28).painted, "\(said(t)), mid, segments \(n ?? 0)")
                let noTick = UsageMeterBar(Self.value(50, .green, elapsed: nil), style: style, height: 8, glow: false).frame(width: 100)
                let baseCanvas = try Self.drawnCanvas(noTick, t, 120, 28)
                for elapsed in [0.0, 100.0] {
                    let tickX: CGFloat = elapsed == 0 ? 10.75 : 109.25
                    let tickPx = elapsed == 0 ? 21 : 218
                    let what = "\(said(t)), elapsed \(elapsed), segments \(n ?? 0)"
                    let v = Self.value(50, .green, elapsed: elapsed)
                    let bare = UsageMeterBar(v, style: style, height: 8, glow: false).frame(width: 100)
                    let canvas = try Self.drawnCanvas(bare, t, 120, 28)
                    let painted = try XCTUnwrap(canvas.painted, what)
                    // zero tick paint leaks left of the bar (x < barMinX) or right of the bar (x >= barMaxX)
                    let b = canvas.bytes, base = baseCanvas.bytes
                    for y in 0..<canvas.height {
                        for x in 0..<barMinX {
                            let i = (y * canvas.width + x) * 4
                            XCTAssertEqual(Array(b[i..<(i + 4)]), Array(base[i..<(i + 4)]), "\(what): tick leaked left at (\(x), \(y))")
                        }
                        for x in barMaxX..<canvas.width {
                            let i = (y * canvas.width + x) * 4
                            XCTAssertEqual(Array(b[i..<(i + 4)]), Array(base[i..<(i + 4)]), "\(what): tick leaked right at (\(x), \(y))")
                        }
                    }
                    // vertical tick overhang (body, stroke, shadow) matches an unclipped mid-bar tick
                    XCTAssertLessThan(painted.minY, barMinY, "\(what): top overhang clipped (\(painted))")
                    XCTAssertGreaterThan(painted.maxY, barMaxY, "\(what): bottom overhang clipped (\(painted))")
                    XCTAssertEqual(painted.minY, midPainted.minY, "\(what): top vertical extent trimmed vs mid tick")
                    XCTAssertEqual(painted.maxY, midPainted.maxY, "\(what): bottom vertical extent trimmed vs mid tick")
                    XCTAssertGreaterThan(canvas.at(tickX, 8.5).alpha, 0.85, "\(what): top tick pixel missing")
                    XCTAssertGreaterThan(canvas.at(tickX, 19.5).alpha, 0.85, "\(what): bottom tick pixel missing")
                    // parity with MeterPainter: whole-frame mean plus direct per-channel tick-pixel checks on the plate
                    let onPlate = bare.padding(10).background(plate.color).padding(-10)
                    let paintedBytes = Self.meter(v, t, segments: n, on: plate).bytes
                    let viewBytes = try Self.drawn(onPlate, t, 120, 28)
                    let d = apart(paintedBytes, viewBytes)
                    XCTAssertLessThan(d.mean, 2.5, "\(what): diverged from MeterPainter (mean \(d.mean))")
                    for py in [17, 28, 39] {
                        let i = (py * canvas.width + tickPx) * 4
                        for c in 0..<4 {
                            XCTAssertLessThanOrEqual(
                                abs(Int(viewBytes[i + c]) - Int(paintedBytes[i + c])),
                                24,
                                "\(what): tick pixel (\(tickPx), \(py)) channel \(c) diverged (\(viewBytes[i + c]) vs \(paintedBytes[i + c]))"
                            )
                        }
                    }
                }
            }
        }
    }

    func testAMeterLeavesTheContextAsItWasAndDrawsNothingWhereThereIsNoRoom() {
        let c = Canvas(120, 28), place = c.ctx.ctm, v = Self.value(50, elapsed: 50)
        MeterPainter.draw(v, theme: .std, in: c.ctx, rect: Self.bar, pace: .init(projected: 1, over: true))
        XCTAssertEqual(c.ctx.ctm, place)
        let empty = Canvas(120, 28), nan = CGFloat.nan, inf = CGFloat.infinity
        for r in [CGRect.zero, .null, .infinite,
                  CGRect(x: 5, y: 5, width: 0, height: 8), CGRect(x: 5, y: 5, width: 100, height: 0),
                  CGRect(x: nan, y: 10, width: 100, height: 8), CGRect(x: 10, y: nan, width: 100, height: 8),
                  CGRect(x: 10, y: 10, width: nan, height: 8), CGRect(x: 10, y: 10, width: 100, height: nan),
                  CGRect(x: inf, y: 10, width: 100, height: 8), CGRect(x: -inf, y: 10, width: 100, height: 8),
                  CGRect(x: 10, y: inf, width: 100, height: 8), CGRect(x: 10, y: 10, width: inf, height: 8),
                  CGRect(x: 10, y: 10, width: 100, height: inf), CGRect(x: 10, y: 10, width: -inf, height: 8)] {
            MeterPainter.draw(v, theme: .std, in: empty.ctx, rect: r, pace: .init(projected: 50, over: false))
        }
        XCTAssertNil(empty.painted)
        // a rect with negative width or height standardizes to the same bar
        for flipped in [false, true] {
            let pace = MeterPainter.Pace(projected: 75, over: false)
            let expected = Self.meter(v, .std, pace: pace, flipped: flipped).bytes
            for r in [CGRect(x: 110, y: 18, width: -100, height: -8), CGRect(x: 110, y: 10, width: -100, height: 8), CGRect(x: 10, y: 18, width: 100, height: -8)] {
                let negative = Canvas(120, 28, flipped: flipped)
                MeterPainter.draw(v, theme: .std, in: negative.ctx, rect: r, pace: pace, flipped: flipped)
                XCTAssertEqual(negative.bytes, expected, "flipped \(flipped), \(r)")
            }
        }
        // non-positive segment counts light nothing
        for count in [0, -1, -12, Int.min] {
            XCTAssertEqual(Self.value(50).lit(of: count), 0, "count \(count)")
            XCTAssertEqual(Self.value(100).lit(of: count), 0, "count \(count)")
            XCTAssertEqual(Self.value(0).lit(of: count), 0, "count \(count)")
        }
        XCTAssertEqual(Self.value(100).lit(of: Int.max), Int.max)
        // (a bar narrower than it is high, and one lower than a line: a trap in a path would end the test here)
        for t in looks { for r in [CGRect(x: 5, y: 5, width: 3, height: 8), CGRect(x: 5, y: 5, width: 40, height: 0.5), CGRect(x: 5, y: 5, width: 0.4, height: 0.4)] { for n in [nil, 0, -2, 1, 3] {
            MeterPainter.draw(v, theme: t, in: empty.ctx, rect: r, segments: n, pace: .init(projected: 50, over: false))
        } } }
        XCTAssertNotNil(empty.painted)
    }
}
