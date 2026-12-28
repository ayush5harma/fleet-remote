/// Which controls stand in which row under the terminal, decided by the room
/// there is and by nothing else: no device, idiom or orientation.
public struct ControlsLayout: Equatable, Sendable {
    public enum Item: Sendable { case panes, replies, keys, message }

    /// Top to bottom. The last row is the one the thumb is on.
    public let rows: [[Item]]
    /// The title bar gives its height to the terminal. The row then needs its
    /// own way to put the keyboard down.
    public let hidesTopBar: Bool
    /// The keys are folded away, and a button beside the message brings them.
    public let offersKeys: Bool
    /// There is height for the keys in two rows, each key in sight.
    public let keysInTwoRows: Bool
    /// Where the controls stop growing, or nil where the sides are needed.
    public let widest: Double?

    /// Under this there is the room of a phone on its side: with four rows of
    /// controls the terminal had 5 lines on an iPhone, and none at the largest
    /// text with the keyboard up.
    static let shortHeight = 500.0
    /// Six answers at 44 points, the buttons of the message row and a message
    /// field still wide enough to read.
    static let oneRowWidth = 640.0
    /// The pane bar and six answers side by side.
    static let pairedWidth = 560.0
    /// Under the fold there is room for a message row and one above it.
    static let leastUnderFold = 140.0

    /// A low window, or one the keyboard leaves low: an iPad mini on its side
    /// is 744 points high, and typing left its terminal 62 of them. `covered`
    /// is what the keyboard takes of the height. A column as narrow as a phone
    /// held upright keeps its rows while typing, which hold the answers.
    /// A height of 0 is one not measured yet, not a low window.
    public static func isShort(_ height: Double, covered: Double = 0, width: Double = 0) -> Bool {
        guard height > 0 else { return false }
        return height < shortHeight || (covered > 0 && height - covered < shortHeight && width >= pairedWidth)
    }

    public init(
        width: Double, height: Double, covered: Double = 0, keyboardIsUp: Bool, isNarrow: Bool, composing: Bool, needsYou: Bool,
        hasPanes: Bool, keysWanted: Bool
    ) {
        let isShort = Self.isShort(height, covered: covered, width: width)
        hidesTopBar = isShort && keyboardIsUp
        keysInTwoRows = !isShort
        widest = isShort ? nil : 620
        var rows: [[Item]] = []
        if hidesTopBar {
            var row: [Item] = [composing ? .message : .keys]
            var above: [[Item]] = []
            if composing, needsYou {
                if width >= Self.oneRowWidth {
                    row.insert(.replies, at: 0)
                } else if height >= Self.shortHeight {
                    // Only the keyboard makes this one low (iPhone Duo's inner
                    // screen), and it has the room for the answers above.
                    above = [[.replies]]
                }
            }
            rows = above + [row]
            offersKeys = false
        } else if isShort {
            var upper: [Item] = []
            var last: [Item] = [composing ? .message : .keys]
            if composing, keysWanted {
                upper = [.keys]
                // Asking for the keys must not take the answers away.
                if needsYou, width >= Self.oneRowWidth { last.insert(.replies, at: 0) }
            } else {
                if needsYou { upper.append(.replies) }
                if hasPanes, upper.isEmpty || width >= Self.pairedWidth { upper.insert(.panes, at: 0) }
            }
            if !upper.isEmpty { rows.append(upper) }
            rows.append(last)
            offersKeys = composing
        } else {
            offersKeys = composing
            let keysAreOut = composing && keysWanted
            // With the keyboard up a phone has no room to spare, and the
            // message has its pane already. Keys asked for take the panes'
            // place.
            if hasPanes, !(keyboardIsUp && isNarrow), !keysAreOut { rows.append([.panes]) }
            if needsYou { rows.append([.replies]) }
            // Without the message field the keys are how one types, and stay.
            if !composing || keysWanted { rows.append([.keys]) }
            if composing { rows.append([.message]) }
        }
        self.rows = rows
    }

    /// The height to give the controls so that they begin under a fold lying
    /// across the screen, with the terminal above it. Nil where the lower half
    /// is too small for them, as under a keyboard.
    public static func heightUnderFold(top: Double, bottom: Double, in height: Double) -> Double? {
        guard top > 0, height - bottom >= leastUnderFold else { return nil }
        return height - top
    }
}
