import Foundation
import Testing

@testable import FleetRemoteKit

struct TerminalRulesTests {
    @Test(arguments: [
        ("ls -la", nil), ("", nil),
        ("ls\n", LinesToPaste(count: 1, first: "ls")), ("one\ntwo", LinesToPaste(count: 2, first: "one")),
        ("one\r\ntwo\r\n", LinesToPaste(count: 2, first: "one")), ("one\rtwo", LinesToPaste(count: 2, first: "one")),
        ("\n\n  rm -rf x\n", LinesToPaste(count: 3, first: "rm -rf x")),
        ("\u{1b}[2J\u{202e}x\ny", LinesToPaste(count: 2, first: "[2Jx")),
    ])
    func asksBeforeAPasteThatWouldRun(text: String, lines: LinesToPaste?) {
        #expect(LinesToPaste(text) == lines)
    }

    @Test func aLongFirstLineIsCut() {
        #expect(LinesToPaste(String(repeating: "x", count: 100_000) + "\n")?.first.count == 121)
    }

    @Test(arguments: [
        ("https://example.com/a?b=c", "example.com"), ("HTTP://EXAMPLE.COM", "EXAMPLE.COM"),
        // What is before the @ is a user name, not a place.
        ("https://bank.example@evil.example/login", "evil.example"),
        ("https://b\u{e4}nk.example", "xn--bnk-qla.example"),
        ("ftp://example.com", nil), ("javascript:alert(1)", nil), ("fleet-remote://pair?x", nil), ("tel:123", nil),
        ("https://", nil), ("example.com", nil), ("", nil),
    ])
    func saysWhereALinkGoes(text: String, host: String?) {
        #expect(OutsideLink(text)?.host == host)
    }

    @Test func aHostCopiesOnlyWithPermissionAndLittle() {
        let text = Data("copied".utf8)
        #expect(HostCopy.decide(text, allowed: true) == .copy("copied"))
        #expect(HostCopy.decide(text, allowed: false) == .notAllowed)
        #expect(HostCopy.decide(Data(count: HostCopy.mostBytes + 1), allowed: true) == .tooLarge)
        #expect(HostCopy.decide(Data(repeating: 65, count: HostCopy.mostBytes), allowed: true) != .tooLarge)
        #expect(HostCopy.decide(Data([0xFF, 0xFE]), allowed: true) == .notText)
        #expect(HostCopy.decide(Data(), allowed: true) == .notText)
    }

    @Test func noSizeIsTooSmallForTmux() {
        for (columns, rows) in [(0, 0), (-1, -40), (1, 1), (2, 2)] {
            #expect(TerminalSize(columns: columns, rows: rows) == TerminalSize(columns: 2, rows: 3))
        }
        let phone = TerminalSize(columns: 53, rows: 1)
        #expect(phone.columns == 53 && phone.rows == 3)
        let usual = TerminalSize(columns: 80, rows: 24)
        #expect(usual.columns == 80 && usual.rows == 24)
    }

    @Test func onlyTheViewsSizeInCharactersIsItsSizeReport() {
        #expect(TerminalReport.isSize(Array("\u{1b}[8;1;52t".utf8)[...]))
        for other in ["\u{1b}[4;45;1144t", "\u{1b}[A", "\u{1b}[8~", "8;1;52t", "t", ""] {
            #expect(!TerminalReport.isSize(Array(other.utf8)[...]))
        }
    }
}
