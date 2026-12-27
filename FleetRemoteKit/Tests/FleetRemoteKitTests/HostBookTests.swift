import Foundation
import Testing

@testable import FleetRemoteKit

/// A folder of its own for each test, gone afterwards.
final class Folder {
    let url = FileManager.default.temporaryDirectory.appending(path: "fleetremote-book-\(UUID().uuidString)")
    var file: URL { url.appending(path: "hosts.json") }

    init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    deinit {
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        try? FileManager.default.removeItem(at: url)
    }

    var text: String { get throws { try String(contentsOf: file, encoding: .utf8) } }
    func write(_ text: String) throws { try text.write(to: file, atomically: true, encoding: .utf8) }
    func permissions(_ mode: Int) throws {
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path)
    }
}

struct HostBookTests {
    static let other = RemoteHost(
        name: "studio", user: "dev", addresses: [HostAddress(host: "192.0.2.20", network: .netbird)],
        pinnedKeys: [HostKeyFingerprint(keyB)!])

    @Test func hostsSurviveARestart() throws {
        let folder = try Folder()
        var book = HostBook(file: folder.file)
        #expect(book.hosts.isEmpty)
        #expect(book.readFailure == nil)
        try book.add(.example)
        let again = HostBook(file: folder.file)
        #expect(again.hosts == book.hosts)
        #expect(again.hosts.first?.pinnedKeys.map(\.description) == [keyA])
        #expect(again.hosts.first?.addresses.first?.network == .tailscale)
    }

    /// iOS starts the app while the device is locked: the file is there and
    /// cannot be read. Saving then would replace every pin with nothing.
    @Test func aListThatCannotBeReadIsNeverOverwritten() throws {
        let folder = try Folder()
        var first = HostBook(file: folder.file)
        try first.add(.example)
        let saved = try folder.text
        try folder.permissions(0)

        var book = HostBook(file: folder.file)
        #expect(book.readFailure == .unavailable)
        #expect(throws: HostBook.Refusal.listNotRead) { try book.add(Self.other) }
        #expect(throws: HostBook.Refusal.listNotRead) { try book.remove(RemoteHost.example.id) }
        #expect(throws: HostBook.Refusal.listNotRead) { try book.accept(Self.link("new-mac", keyB), doubleChecked: true) }
        #expect(throws: HostBook.Refusal.listNotRead) { try book.setAsideUnreadable() }
        #expect(book.hosts.isEmpty)

        try folder.permissions(0o600)
        #expect(try folder.text == saved)
        book.readAgainIfNeeded()
        #expect(book.readFailure == nil)
        #expect(book.hosts == first.hosts)
        try book.add(Self.other)
        #expect(HostBook(file: folder.file).hosts.map(\.name) == ["example-mac", "studio"])
    }

    @Test(arguments: ["", "not json", #"{"hosts":[]}"#, #"[{"name":"#])
    func aDamagedListIsReportedAndKept(text: String) throws {
        let folder = try Folder()
        try folder.write(text)
        var book = HostBook(file: folder.file)
        #expect(book.readFailure == .damaged)
        #expect(throws: HostBook.Refusal.listNotRead) { try book.add(.example) }
        #expect(try folder.text == text)

        try book.setAsideUnreadable()
        #expect(book.readFailure == nil)
        try book.add(.example)
        #expect(HostBook(file: folder.file).hosts.count == 1)
        let kept = try FileManager.default.contentsOfDirectory(at: folder.url, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent != "hosts.json" }
        #expect(try kept.map { try String(contentsOf: $0, encoding: .utf8) } == [text])
    }

    @Test func oneBadEntryCostsOnlyItself() throws {
        let folder = try Folder()
        var first = HostBook(file: folder.file)
        try first.add(.example)
        try first.add(Self.other)
        // A pin that cannot be read must not become "no pin", which would mean
        // trusting whatever answers next.
        try folder.write(try folder.text.replacingOccurrences(of: keyA, with: "SHA256:short"))

        var book = HostBook(file: folder.file)
        #expect(book.readFailure == nil)
        #expect(book.hosts.map(\.name) == ["studio"])
        #expect(book.unreadableEntries == 1)

        // It is written back as it was, for a version that can read it.
        var renamed = Self.other
        renamed.id = UUID()
        renamed.name = "laptop"
        try book.add(renamed)
        #expect(try folder.text.contains("SHA256:short"))
        let again = HostBook(file: folder.file)
        #expect(again.hosts.map(\.name) == ["studio", "laptop"])
        #expect(again.unreadableEntries == 1)

        try book.setAsideUnreadable()
        #expect(try !folder.text.contains("SHA256:short"))
        #expect(HostBook(file: folder.file).unreadableEntries == 0)
        #expect(HostBook(file: folder.file).hosts.count == 2)
    }

    @Test func aFailedSaveChangesNothing() throws {
        let folder = try Folder()
        var book = HostBook(file: folder.file)
        try book.add(.example)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.url.path) }
        #expect(throws: (any Error).self) { try book.add(Self.other) }
        #expect(book.hosts.count == 1)
    }

    static func link(_ name: String, _ key: String, address: String = "tailscale.address=100.64.0.9") throws -> PairingLink {
        try PairingLink(parsing: "fleet-remote://pair?host=\(name)&user=dev&\(address)&hostkey=\(key)")
    }
}
