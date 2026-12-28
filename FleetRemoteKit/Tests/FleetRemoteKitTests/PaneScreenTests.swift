import Testing

@testable import FleetRemoteKit

struct PaneScreenTests {
    private func screen(_ text: String) -> PaneScreen { PaneScreen(raw: Array(text.utf8)) }
    private func shown(_ screen: PaneScreen) -> [String] { screen.lines.map(\.text) }
    private let rule = String(repeating: "─", count: 40)

    @Test func theQuestionAndItsAnswersAreShownWithoutWhatCameBefore() {
        let screen = screen(
            "Release 2.4\n\n  [x] Run the tests\n\nApprove the plan before I tag it?\n\n  1. Yes\n  2. No\n\n$ \n\n\n")
        #expect(shown(screen) == ["Approve the plan before I tag it?", "  1. Yes", "  2. No"])
        #expect(screen.lines.map(\.isQuestion) == [true, false, false])
        #expect(screen.isWhole)
    }

    @Test func aDialogUnderARuleIsShownWithItsCommand() {
        let screen = screen(
            "Some earlier words?\n\n\(rule)\n Bash command\n\n   rm -rf build\n\n Do you want to proceed?\n ❯ 1. Yes\n   2. No\n")
        #expect(
            shown(screen) == [" Bash command", "   rm -rf build", " Do you want to proceed?", " ❯ 1. Yes", "   2. No"])
        #expect(screen.isWhole)
    }

    @Test func aBoxLosesItsSidesAndAnAgentsInputBoxIsNotTheQuestion() {
        let boxed = screen("╭──────────╮\n│ Edit file? │\n│ 1. Yes     │\n╰──────────╯\n")
        #expect(shown(boxed) == [" Edit file?", " 1. Yes"])
        #expect(boxed.isWhole)
        let input = screen("done\n\nWhich one should I take?\n\n\(rule)\n❯ \n\(rule)\n  auto mode on\n")
        #expect(shown(input) == ["Which one should I take?"])
    }

    @Test func noAnswerIsOfferedForAQuestionThatIsNotAllThere() {
        // Longer than a card shows.
        let long = screen("\(rule)\n" + (1...30).map { "line \($0)" }.joined(separator: "\n") + "\nProceed?\n")
        #expect(!long.isWhole)
        #expect(long.lines.count == PaneScreen.mostLines)
        #expect(long.lines.last?.text == "Proceed?")
        // A menu whose rule has scrolled away: what it is about is above.
        #expect(!screen("cmd\n\nDo you want to proceed?\n ❯ 1. Yes\n").isWhole)
        // It may have begun above the screen's first line.
        #expect(!screen("Do you want to proceed?\n  1. Yes\n").isWhole)
        // Nothing asks, and nothing is there.
        #expect(!screen("\nbuilding\nstill building\n").isWhole)
        #expect(!screen("\n\n$ \n").isWhole)
        #expect(screen("\n\n$ \n").lines.isEmpty)
        #expect(!screen("\n\(String(repeating: "a", count: 300))?\n").isWhole)
    }

    @Test func whatWouldHideOrReorderIsNamedAndSpacesStay() {
        let screen = screen("\nDelete x\u{202E}cod.exe?\u{1B}[2J\n    indented\n")
        #expect(shown(screen) == ["Delete x⟨U+202E⟩cod.exe?⟨U+001B⟩[2J", "    indented"])
        #expect(screen.raw == Array("\nDelete x\u{202E}cod.exe?\u{1B}[2J\n    indented\n".utf8))
    }
}
