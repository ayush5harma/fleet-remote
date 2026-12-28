import Foundation
import Testing

@testable import FleetRemoteKit

/// The colours are read from the app's asset catalogue, so that the numbers
/// tested are the numbers shipped.
struct ThemeTests {
    struct Look: CustomTestStringConvertible, Sendable {
        var dark: Bool
        var highContrast: Bool
        var testDescription: String { "\(dark ? "dark" : "light")\(highContrast ? ", increased contrast" : "")" }
        static let all = [false, true].flatMap { dark in [false, true].map { Look(dark: dark, highContrast: $0) } }
    }

    /// The system's surfaces the app puts text on: the grouped background and
    /// the rows on it.
    private static func surfaces(_ look: Look) -> [UInt32] {
        look.dark ? [0x000000, 0x1C1C1E, 0x2C2C2E] : [0xF2F2F7, 0xFFFFFF]
    }

    @Test(arguments: Look.all)
    func colouredTextReadsOnTheSystemSurfaces(_ look: Look) throws {
        for name in ["AccentColor", "NeedsYou", "Highlight"] {
            let color = try Self.asset(name, look)
            for surface in Self.surfaces(look) {
                #expect(Self.contrast(color, surface) >= 4.5, "\(name) on \(String(surface, radix: 16))")
            }
        }
    }

    /// The inbox and the approvals stand on the app's own green black.
    @Test(arguments: Look.all)
    func textReadsOnTheAppsGrounds(_ look: Look) throws {
        for surface in try ["Ground", "Card", "CardRaised"].map({ try Self.asset($0, look) }) {
            for name in ["AccentColor", "NeedsYou", "Highlight"] {
                #expect(Self.contrast(try Self.asset(name, look), surface) >= 4.5, "\(name) on \(String(surface, radix: 16))")
            }
        }
    }

    @Test(arguments: Look.all)
    func whiteReadsOnTheAccentFill(_ look: Look) throws {
        #expect(Self.contrast(0xFFFFFF, try Self.asset("AccentFill", look)) >= 4.5)
    }

    @Test(arguments: Look.all)
    func terminalColoursReadOnTheirGround(_ look: Look) throws {
        let ground = try Self.asset("TerminalGround", look)
        #expect(Self.contrast(try Self.asset("TerminalText", look), ground) >= 7)
        let palette = look.dark ? TerminalPalette.dark : TerminalPalette.light
        #expect(palette.colors.count == 16)
        // Black on the dark ground is a background, not a colour for words.
        for (number, color) in palette.colors.enumerated() where !(look.dark && number == 0) {
            #expect(Self.contrast(color, ground) >= 4.5, "ANSI \(number)")
        }
    }

    // MARK: WCAG 2.2

    private static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        func luminance(_ color: UInt32) -> Double {
            let parts = [16, 8, 0].map { shift in
                let c = Double(color >> shift & 255) / 255
                return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]
        }
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    private struct ColorSet: Decodable {
        struct Entry: Decodable {
            struct Appearance: Decodable { var value: String }
            struct Value: Decodable { var components: [String: String] }
            var appearances: [Appearance]?
            var color: Value
        }
        var colors: [Entry]
    }

    private static func asset(_ name: String, _ look: Look) throws -> UInt32 {
        let file = URL(filePath: #filePath).appending(
            path: "../../../../App/Assets.xcassets/\(name).colorset/Contents.json"
        ).standardizedFileURL
        let set = try JSONDecoder().decode(ColorSet.self, from: Data(contentsOf: file))
        let wanted = Set([look.dark ? "dark" : nil, look.highContrast ? "high" : nil].compactMap { $0 })
        let entry = try #require(set.colors.first { Set(($0.appearances ?? []).map(\.value)) == wanted })
        return try ["red", "green", "blue"].reduce(0) { sum, part in
            let text = try #require(entry.color.components[part])
            return sum << 8 | (try #require(UInt32(text.dropFirst(2), radix: 16)))
        }
    }
}
