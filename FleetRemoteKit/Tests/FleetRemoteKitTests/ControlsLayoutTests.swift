import Testing

@testable import FleetRemoteKit

/// The sizes are of real windows: a phone upright and on its side, a small
/// phone on its side, a wide window, a narrow short one.
struct ControlsLayoutTests {
    private func layout(
        width: Double = 402, height: Double = 874, keyboardIsUp: Bool = false, composing: Bool = true,
        needsYou: Bool = true, hasPanes: Bool = true, keysWanted: Bool = false, isNarrow: Bool = true,
        covered: Double = 0
    ) -> ControlsLayout {
        ControlsLayout(
            width: width, height: height, covered: covered, keyboardIsUp: keyboardIsUp, isNarrow: isNarrow, composing: composing,
            needsYou: needsYou, hasPanes: hasPanes, keysWanted: keysWanted)
    }

    @Test func aTallWindowStacksTheRows() {
        #expect(layout().rows == [[.panes], [.replies], [.message]])
        // The keys, asked for, take the panes' place.
        #expect(layout(keysWanted: true).rows == [[.replies], [.keys], [.message]])
        // They stay folded until then, whether or not something waits.
        #expect(layout(needsYou: false).rows == [[.panes], [.message]])
        #expect(layout(needsYou: false).offersKeys)
        #expect(layout(needsYou: false, keysWanted: true).rows == [[.keys], [.message]])
        #expect(layout(composing: false).rows == [[.panes], [.replies], [.keys]])
        #expect(layout().keysInTwoRows)
        #expect(!layout(width: 750, height: 402).keysInTwoRows)
        #expect(!layout(keyboardIsUp: true).hidesTopBar)
        #expect(layout().widest == 620)
    }

    @Test func aHeightNotMeasuredYetIsNotALowWindow() {
        #expect(layout(height: 0, keyboardIsUp: true) == layout(keyboardIsUp: true))
    }

    @Test func aPhoneWithItsKeyboardUpLeavesThePanesOut() {
        #expect(layout(keyboardIsUp: true).rows == [[.replies], [.message]])
        // A wide column has the room for them.
        #expect(layout(width: 700, height: 1000, keyboardIsUp: true, isNarrow: false).rows.first == [.panes])
    }

    @Test(arguments: [(874.0, 402.0), (667.0, 375.0), (956.0, 440.0)])
    func aShortWindowWithTheKeyboardUpHasOneRow(width: Double, height: Double) {
        let typing = layout(width: width, height: height, keyboardIsUp: true)
        #expect(typing.rows == [[.replies, .message]])
        #expect(typing.hidesTopBar)
        #expect(!typing.offersKeys)
        #expect(typing.widest == nil)
        // The mode button has the keys.
        #expect(layout(width: width, height: height, keyboardIsUp: true, composing: false).rows == [[.keys]])
    }

    @Test func aShortNarrowWindowLeavesTheAnswersToItsKeyboard() {
        #expect(layout(width: 420, height: 440, keyboardIsUp: true).rows == [[.message]])
    }

    @Test(arguments: [true, false])
    func aShortWindowNeverHasMoreThanTwoRows(composing: Bool) {
        for needsYou in [true, false] {
            for hasPanes in [true, false] {
                for keysWanted in [true, false] {
                    let rows = layout(
                        width: 750, height: 402, composing: composing, needsYou: needsYou, hasPanes: hasPanes,
                        keysWanted: keysWanted
                    ).rows
                    #expect(rows.count <= 2)
                    #expect(rows.last?.last == (composing ? .message : .keys))
                }
            }
        }
    }

    @Test func aShortWindowSharesOneRowBetweenPanesAndAnswersAndTheKeysTakeItWhenAsked() {
        #expect(layout(width: 750, height: 402).rows == [[.panes, .replies], [.message]])
        #expect(layout(width: 750, height: 402).offersKeys)
        #expect(layout(width: 750, height: 402, keysWanted: true).rows == [[.keys], [.replies, .message]])
        #expect(layout(width: 420, height: 440, keysWanted: true).rows == [[.keys], [.message]])
        #expect(layout(width: 420, height: 440).rows == [[.replies], [.message]])
        #expect(layout(width: 750, height: 402, needsYou: false, hasPanes: false).rows == [[.message]])
    }

    @Test func aWindowItsKeyboardLeavesLowIsShortWhereItIsWide() {
        // An iPad mini on its side, its column beside the sidebar.
        let mini = layout(width: 787, height: 744, keyboardIsUp: true, isNarrow: false, covered: 370)
        #expect(mini.rows == [[.replies, .message]])
        #expect(mini.hidesTopBar)
        // Upright it has the room, and so has it with no keyboard.
        #expect(!layout(width: 432, height: 1133, keyboardIsUp: true, isNarrow: false, covered: 282).hidesTopBar)
        #expect(layout(width: 787, height: 744).widest == 620)
        // A small phone held upright is low under its keyboard and keeps the
        // answers, for which one row is too narrow.
        #expect(layout(width: 375, height: 667, keyboardIsUp: true, covered: 260).rows == [[.replies], [.message]])
        // Too narrow for one row, the answers keep a row of their own: iPhone
        // Duo's inner screen, beside its sidebar.
        let duo = layout(width: 620, height: 669, keyboardIsUp: true, isNarrow: false, covered: 270)
        #expect(duo.rows == [[.replies], [.message]])
        #expect(duo.hidesTopBar)
    }

    @Test func aFoldAcrossTheScreenPutsTheControlsUnderIt() {
        // The controls take everything from the top of the fold down.
        #expect(ControlsLayout.heightUnderFold(top: 455, bottom: 495, in: 951) == 496)
        // With the keyboard over the lower half there is nothing to move to.
        #expect(ControlsLayout.heightUnderFold(top: 455, bottom: 495, in: 560) == nil)
        #expect(ControlsLayout.heightUnderFold(top: 0, bottom: 40, in: 951) == nil)
    }
}
