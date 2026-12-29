// The tokens: values other code compares against, and the rules of the scales.

import AppKit
import CLUIAudit
@testable import CLUITokens
import XCTest

final class TokenTests: XCTestCase {
    /// Without Increased Contrast too: every ink of words, on the worst of what it is printed on (WCAG AA).
    @MainActor func testEveryInkOfWordsReachesAAOnEveryFace() {
        for f in Face.allCases { XCTAssertEqual(Audits.wordContrast(f), []) }
    }

    func testTheSolidInkIsBlackOrWhiteWhicheverReadsBest() {
        XCTAssertEqual(TokenColor.solidInk(on: .white), .black)
        XCTAssertEqual(TokenColor.solidInk(on: .black), .white)
        // the accent palette's indigos and purples: white falls short of 4.5:1 on each, black does not
        for fill in [TokenColor.hex(0x6366f1), .hex(0x8b5cf6), .hex(0xa855f7)] {
            XCTAssertEqual(TokenColor.solidInk(on: fill), .black, "\(fill)")
            XCTAssertGreaterThanOrEqual(TokenColor.black.contrast(on: fill), 4.5, "\(fill)")
            XCTAssertLessThan(TokenColor.white.contrast(on: fill), 4.5, "\(fill)")
        }
        // and the deep ones take white
        for fill in [TokenColor.hex(0x4f46e5), .hex(0x6d28d9), .hex(0x3f3f46)] { XCTAssertEqual(TokenColor.solidInk(on: fill), .white, "\(fill)") }
        // whatever the fill, the ink picked is at 4.5:1 or more
        let steps = stride(from: UInt32(0), through: 255, by: 15)
        for r in steps { for g in steps { for b in steps {
            let fill = TokenColor.hex(r << 16 | g << 8 | b)
            XCTAssertGreaterThanOrEqual(TokenColor.solidInk(on: fill).contrast(on: fill), 4.5, "\(fill)")
        } } }
    }

    func testLevelColoursAreTheOnesTheAppsDrawWith() {
        XCTAssertEqual(LevelInk.green, NSColor(srgbRed: 0x22/255, green: 0xc5/255, blue: 0x5e/255, alpha: 1))
        XCTAssertEqual(LevelInk.crimson, NSColor(displayP3Red: 0xeb/255, green: 0x44/255, blue: 0x5b/255, alpha: 1))
        XCTAssertEqual(LevelPalette.nsColor(.green, role: .tile), NSColor(srgbRed: 0x16/255, green: 0xa3/255, blue: 0x4a/255, alpha: 1))
        XCTAssertEqual(LevelPalette.nsColor(.crimson, role: .tile), NSColor(displayP3Red: 0xd6/255, green: 0x30/255, blue: 0x4f/255, alpha: 1))
        for t in LevelTone.allCases { XCTAssertEqual(LevelInk.color(t), LevelPalette.nsColor(t)) }
    }

    func testContrastIsWCAGs() {
        XCTAssertEqual(TokenColor.white.contrast(on: .black), 21, accuracy: 0.001)
        XCTAssertEqual(TokenColor.hex(0x767676).contrast(on: .white), 4.54, accuracy: 0.01)
        XCTAssertEqual(TokenColor.white(0.5).over(.black).red, 0.5, accuracy: 0.001)
        // Display P3 as AppKit converts it
        let ours = TokenColor.p3(0xeb445b).inSRGB, apples = TokenColor(LevelInk.crimson)
        XCTAssertEqual(ours.luminance, apples.luminance, accuracy: 0.01)
    }

    func testReduceMotionStopsEveryMovement() {
        for m in MotionScale.allCases {
            XCTAssertNil(MotionScale.animation(m, reduceMotion: true))
            XCTAssertNotNil(MotionScale.animation(m, reduceMotion: false))
        }
    }

    func testTypeGrowsWithinItsBounds() {
        for t in TypeScale.allCases {
            XCTAssertEqual(t.scaled(by: 1), t.size)
            XCTAssertEqual(t.scaled(by: 10), t.most)
            XCTAssertEqual(t.scaled(by: 0.1), t.least)
            XCTAssertGreaterThanOrEqual(t.least, 9)
        }
        XCTAssertEqual(SpaceScale.all, [2, 4, 6, 10, 14, 20])
        XCTAssertEqual(RadiusScale.all, RadiusScale.all.sorted())
    }

    func testStripesCoverHalfAndRunAt45Degrees() throws {
        let spec = HatchSpec.stale(light: false), n = 80
        let ctx = try XCTUnwrap(CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        spec.fill(CGPath(rect: CGRect(x: 0, y: 0, width: n, height: n), transform: nil), in: ctx)
        let px = try XCTUnwrap(ctx.data).bindMemory(to: UInt8.self, capacity: n * n * 4)
        func red(_ x: Int, _ y: Int) -> Int { Int(px[(y * n + x) * 4]) }
        var sum = 0
        for y in 0..<n { for x in 0..<n { sum += red(x, y) } }
        XCTAssertEqual(Double(sum) / Double(n * n), Double(0xa3 + 0x5e) / 2, accuracy: 2)   // (as much stripe as ground, soft edges and all)
        // memory's rows go down the picture: one row down is one step back along a 45° stripe
        for (x, y) in [(20, 20), (33, 41), (50, 12)] { XCTAssertEqual(red(x, y), red(x - 5, y + 5), accuracy: 3); XCTAssertEqual(red(x, y), red(x + 8, y), accuracy: 3) }
        // outside its shape it draws nothing
        ctx.clear(CGRect(x: 0, y: 0, width: n, height: n))
        spec.fill(CGPath(ellipseIn: CGRect(x: 20, y: 20, width: 40, height: 40), transform: nil), in: ctx)
        XCTAssertEqual(px[3], 0)
    }

    /// Every view holds a copy: a theme with its tokens inline made the library's code five times larger.
    func testAFaceIsSmallToCopyAndACopyIsItsOwn() {
        // a reference to the tokens, and three small fields
        XCTAssertLessThanOrEqual(MemoryLayout<FaceTheme>.size, 16)
        var t = FaceTheme.of(.std)
        t.ink.text = .hex(0x123456)
        t.moduleRadius = 3
        XCTAssertNotEqual(t, .std)
        XCTAssertEqual(FaceTheme.of(.std).ink.text, .hex(0xececee))
        XCTAssertEqual(FaceTheme.of(.std).moduleRadius, 10)
    }

    func testOnlyIncreasedContrastChangesAFace() {
        for f in Face.allCases {
            XCTAssertEqual(FaceTheme.of(f), f.theme)
            XCTAssertNotEqual(FaceTheme.of(f), FaceTheme.of(f, highContrast: true))
        }
    }

    // MARK: The identity badge

    private static let looks = Face.allCases.flatMap { f in [false, true].map { FaceTheme.of(f, highContrast: $0) } }

    /// Every style, accent, face and contrast, as it is and muted, and the marker in the same colours.
    @MainActor func testABadgeIsReadInEveryColourOnEveryFace() {
        XCTAssertEqual(Samples.accents.count, 10)
        // (and any other colour: the lightest, the darkest and one that is half clear)
        for t in Self.looks { for c in Samples.accents + [.white, .black, .hex(0x6366f1, 0.5)] { for style in IdentityBadgeStyle.allCases { for on in [true, false] {
            let spec = IdentityBadgeSpec(name: "Work", style: style, tint: c, symbol: "globe", providerPip: IdentityProviderPip(label: "First", tint: c), enabled: on)
            let l = IdentityBadgeLayout(spec, theme: t), what = "\(t.face), contrast \(t.highContrast), \(style), \(c), on \(on)"
            XCTAssertGreaterThanOrEqual(l.ink.contrast(on: l.fill), 4.5, what)
            XCTAssertEqual([l.fill, l.ink, l.outline, l.band ?? .black].map(\.alpha), [1, 1, 1, 1], what)
            guard let pip = l.pip else { XCTFail("no marker: \(what)"); continue }
            XCTAssertGreaterThanOrEqual(pip.ink.contrast(on: pip.fill), 4.5, what)
            XCTAssertEqual([pip.fill, pip.ink, pip.halo].map(\.alpha), [1, 1, 1], what)
        } } } }
        // the indigo and the violet take black, on every face
        for t in Self.looks { for c in [TokenColor.hex(0x6366f1), .hex(0x8b5cf6)] {
            XCTAssertEqual(IdentityBadgeLayout(IdentityBadgeSpec(name: "Work", tint: c), theme: t).ink, .hex(0x000000))
        } }
    }

    func testABadgesLettersAreTheNamesOwn() {
        for (name, letters) in [("Personal", "PE"), ("Work laptop", "WL"), ("one two three four", "OTT"), ("x", "X"), ("Team 7", "T7"), ("Ann's mac", "AM"), ("  spaced  ", "SP"),
                                ("jane.doe@example.com", "JD"), ("Work @ home", "WH"), ("@handle", "HA"), ("élan", "ÉL"), ("ß", "SS"), ("", "?"), ("🔥", "?"), ("@", "?")] {
            XCTAssertEqual(IdentityMonogram.derived(from: name), letters, name)
        }
        func letters(_ chosen: String?) -> String { IdentityBadgeSpec(name: "Personal", tint: .black, monogram: chosen).letters }
        XCTAssertEqual([letters(nil), letters("me"), letters("a-b-c-d"), letters(" "), letters("🔥")], ["PE", "ME", "ABC", "PE", "PE"])
    }

    func testABadgeShowsWhatItsStyleAsksForAndLettersWhereItCant() {
        func mark(_ style: IdentityBadgeStyle, _ symbol: String? = nil, tile: Bool = false) -> IdentityBadgeLayout.Mark {
            IdentityBadgeLayout(IdentityBadgeSpec(name: "Work", style: style, tint: .black, symbol: symbol), theme: .std, hasTile: tile).mark
        }
        XCTAssertEqual(IdentityBadgeSpec(name: "Work", tint: .black).style, .monogram)
        XCTAssertEqual(mark(.monogram, "house", tile: true), .letters("WO")); XCTAssertEqual(mark(.ring), .letters("WO"))
        XCTAssertEqual(mark(.emblem, "house"), .symbol("house"))
        for other in [nil, "", "trash", "house "] { XCTAssertEqual(mark(.emblem, other), .letters("WO")) }
        XCTAssertEqual(mark(.usageTile, tile: true), .tile); XCTAssertEqual(mark(.usageTile), .letters("WO"))
    }

    func testTheCuratedSymbolsAreSixteenAndInTheSystem() {
        XCTAssertEqual(IdentityBadgeSymbols.all, ["briefcase", "house", "terminal", "sparkles", "bolt", "testtube.2", "globe", "building.2", "wrench", "cpu", "star", "flame",
                                                  "shield", "leaf", "cube", "paperplane"])
        for s in IdentityBadgeSymbols.all { XCTAssertNotNil(NSImage(systemSymbolName: s, accessibilityDescription: nil), s) }
        // (one that came with macOS 14)
        XCTAssertNil(IdentityBadgeSymbols.validated("flask")); XCTAssertNil(IdentityBadgeSymbols.validated(nil))
    }

    func testAProvidersMarkerIsThereOnlyWithTwoProviders() {
        let pip = IdentityProviderPip(label: "First", tint: .hex(0x14b8a6))
        XCTAssertEqual([0, 1, 2, 3].map { pip.shown(providers: $0) }, [nil, nil, pip, pip])
        XCTAssertNil(IdentityBadgeLayout(IdentityBadgeSpec(name: "Work", tint: .black), theme: .std).pip)
        func mark(_ glyph: String?) -> IdentityBadgeLayout.Mark { IdentityProviderPip(label: "First", tint: .black, glyph: glyph).mark }
        XCTAssertEqual([mark(nil), mark("sparkles"), mark("x"), mark("trash"), mark("")], [.letters("F"), .symbol("sparkles"), .letters("X"), .letters("T"), .letters("F")])
        XCTAssertEqual(IdentityBadgeSpec(name: "Work", tint: .black, providerPip: pip).spoken, "Work, First")
        XCTAssertEqual(IdentityBadgeSpec(name: "Work", tint: .black).spoken, "Work")
    }

    /// A provider with no name to say leaves no comma behind, and one with room round it none of the room.
    func testABadgeSaysAProviderOnlyWhereItHasAName() {
        func spoken(_ name: String, _ provider: String) -> String { IdentityBadgeSpec(name: name, tint: .black, providerPip: IdentityProviderPip(label: provider, tint: .black)).spoken }
        for blank in ["", " ", "  \t", "\n", "\u{00A0}"] { XCTAssertEqual(spoken("Work", blank), "Work") }
        XCTAssertEqual(spoken(" Work ", " First\n"), "Work, First")
        XCTAssertEqual(spoken(" ", " First "), "?, First")
    }

    /// CoreText measures the letters as AppKit draws them, and a layout made on any thread is the one made on this.
    func testABadgesLayoutIsTheSameOnEveryThread() {
        for s in ["W", "WL", "WWW", "ÉL", "T7", "?"] {
            let appKits = (s as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 100, weight: .bold)]).width
            XCTAssertEqual(BadgeLetters.width(BadgeLetters.line(s, font: BadgeLetters.font(100))), appKits, accuracy: 0.1, s)
        }
        let specs = IdentityBadgeStyle.allCases.flatMap { style in ["Work laptop", "Wide W Words"].map { IdentityBadgeSpec(name: $0, style: style, tint: .hex(0x6366f1), symbol: "cube") } }
        let here = specs.map { IdentityBadgeLayout($0, theme: .std) }, lock = NSLock()
        nonisolated(unsafe) var others = 0
        DispatchQueue.concurrentPerform(iterations: 64) { _ in
            let same = specs.map { IdentityBadgeLayout($0, theme: .std) } == here
            lock.withLock { if !same { others += 1 } }
        }
        XCTAssertEqual(others, 0)
    }

    func testABadgeGrowsWithTheTextWithinItsBounds() {
        XCTAssertEqual(IdentityBadgeSize.allCases.map(\.side), [18, 20, 22])
        for s in IdentityBadgeSize.allCases {
            XCTAssertEqual(s.scaled(by: 1), s.side); XCTAssertEqual(s.scaled(by: 10), s.most); XCTAssertEqual(s.scaled(by: 0.1), 18)
            // the widest letters stay inside
            for style in [IdentityBadgeStyle.monogram, .ring] { for scale in [CGFloat(1), 1.2, 10] {
                let l = IdentityBadgeLayout(IdentityBadgeSpec(name: "W", style: style, tint: .black, monogram: "WWW", size: s), theme: .std, scale: scale)
                let wide = ("WWW" as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: l.markSize, weight: .bold)]).width
                XCTAssertLessThanOrEqual(wide, l.side - 2 * l.bandWidth - 2, "\(s), \(style), \(scale)")
            } }
        }
    }

    func testABadgeIsKeptAsJSON() throws {
        let spec = IdentityBadgeSpec(name: "Work", style: .emblem, tint: .p3(0xeb445b, 0.5), monogram: "W", symbol: "house", size: .large,
                                     providerPip: IdentityProviderPip(label: "First", tint: .hex(0x14b8a6), glyph: "bolt"), enabled: false)
        XCTAssertEqual(try JSONDecoder().decode(IdentityBadgeSpec.self, from: JSONEncoder().encode(spec)), spec)
    }
}
