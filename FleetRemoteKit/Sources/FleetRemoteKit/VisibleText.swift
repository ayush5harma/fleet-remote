import Foundation

/// Text that a stranger may have written, cut into what can be shown as it is
/// and what cannot: characters that hide, move or reorder others would let a
/// command look like another one, so they are named instead of drawn.
public struct VisibleText: Hashable, Sendable {
    public enum Run: Hashable, Sendable {
        case plain(String)
        /// Stands for one character that is there and would not show.
        case mark(String)
    }

    public enum Spaces: Sendable {
        /// Every one: where a space that belongs to an argument must not look
        /// like the gap between two.
        case all
        /// At either end, and those that follow another.
        case easilyMissed
        /// None, where spaces only lay a screen out.
        case never
    }

    public private(set) var runs: [Run] = []
    /// Named in place of being drawn. In order, each once.
    public private(set) var hidden: [Unicode.Scalar] = []
    /// How many places they stand in.
    public private(set) var hiddenCount = 0
    /// Drawn, but outside plain ASCII, where many characters look like others.
    public private(set) var unusual: [Unicode.Scalar] = []

    public init(_ text: String, marking spaces: Spaces = .easilyMissed) {
        let scalars = Array(text.unicodeScalars)
        var plain = String.UnicodeScalarView()
        var accents = 0
        var seen: Set<Unicode.Scalar> = []
        func isSpace(_ index: Int) -> Bool { scalars.indices.contains(index) && scalars[index] == " " }

        for (index, scalar) in scalars.enumerated() {
            let mark: String?
            if scalar == " " {
                let missed = index == 0 || index == scalars.count - 1 || isSpace(index - 1) || isSpace(index + 1)
                mark = spaces == .all || spaces == .easilyMissed && missed ? "\u{2423}" : nil
            } else {
                accents = scalar.isAccent ? accents + 1 : 0
                // Piled up, they cover the lines above and below.
                let hides = scalar.wouldNotShow || accents > 3
                mark = hides ? "\u{27E8}\(scalar.code)\u{27E9}" : nil
                // An accent can be both, by where it stands.
                if hides {
                    hiddenCount += 1
                    if !hidden.contains(scalar) { hidden.append(scalar) }
                } else if !scalar.isASCII, seen.insert(scalar).inserted {
                    unusual.append(scalar)
                }
            }
            if let mark {
                if !plain.isEmpty { runs.append(.plain(String(plain))) }
                plain = String.UnicodeScalarView()
                runs.append(.mark(mark))
            } else {
                plain.append(scalar)
            }
        }
        if !plain.isEmpty { runs.append(.plain(String(plain))) }
    }

    /// The whole of it as one line, for a place without styles.
    public var flat: String {
        runs.map { run in
            switch run {
            case .plain(let text), .mark(let text): text
            }
        }.joined()
    }
}

extension Unicode.Scalar {
    /// `U+202E`.
    var code: String {
        let hex = String(value, radix: 16, uppercase: true)
        return "U+" + String(repeating: "0", count: max(4 - hex.count, 0)) + hex
    }

    /// `U+202E right-to-left override`.
    public var described: String {
        guard let name = properties.nameAlias ?? properties.name else { return code }
        return "\(code) \(name.lowercased())"
    }

    fileprivate var isAccent: Bool {
        properties.generalCategory == .nonspacingMark || properties.generalCategory == .enclosingMark
    }

    fileprivate var wouldNotShow: Bool {
        switch properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .surrogate, .unassigned: return true
        case .spaceSeparator: return self != " "
        default: return properties.isDefaultIgnorableCodePoint || Self.blank.contains { $0.contains(value) }
        }
    }

    /// What the Mac's module escapes and the categories above do not cover:
    /// fillers and the empty braille cell, which are letters and symbols to
    /// Unicode and nothing to the eye. docs/phone-approval.md in fleet.
    private static let blank: [ClosedRange<UInt32>] = [
        0x115F...0x1160, 0x17B4...0x17B5, 0x2800...0x2800, 0x3164...0x3164, 0xFFA0...0xFFA0,
    ]
}
