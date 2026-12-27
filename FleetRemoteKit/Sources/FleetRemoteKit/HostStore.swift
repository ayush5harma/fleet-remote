import Foundation

/// The file with the list of hosts: one JSON array. No secret is in it, but the
/// pins are, and they are what tells a host from an impostor.
struct HostStore: Sendable {
    struct Contents {
        var hosts: [RemoteHost] = []
        /// Entries this version cannot read, exactly as they were found.
        var unreadable: [Data] = []
    }

    enum ReadFailure: Error { case unavailable, damaged }

    let file: URL

    func load() throws(ReadFailure) -> Contents {
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch CocoaError.fileReadNoSuchFile {
            return Contents()
        } catch {
            // Asking whether the file exists first would not do: "no" can also
            // mean "not while the device is locked".
            throw .unavailable
        }
        guard let entries = try? JSONSerialization.jsonObject(with: data) as? [Any] else { throw .damaged }
        var contents = Contents()
        for entry in entries {
            guard let raw = try? JSONSerialization.data(withJSONObject: entry, options: .fragmentsAllowed) else {
                throw .damaged
            }
            if let host = try? JSONDecoder().decode(RemoteHost.self, from: raw) {
                contents.hosts.append(host)
            } else {
                contents.unreadable.append(raw)
            }
        }
        return contents
    }

    func save(_ contents: Contents) throws {
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let entries = try contents.hosts.map { try JSONEncoder().encode($0) } + contents.unreadable
        try write(Data("[".utf8) + Data(entries.joined(separator: Data(",".utf8))) + Data("]".utf8), to: file)
    }

    /// Keeps a copy under another name, so that starting over loses nothing.
    func copyAside() throws {
        let name = "hosts-unreadable-\(Int(Date.now.timeIntervalSince1970))-\(UUID().uuidString.prefix(4)).json"
        try write(try Data(contentsOf: file), to: file.deletingLastPathComponent().appending(path: name))
    }

    private func write(_ data: Data, to file: URL) throws {
        var options: Data.WritingOptions = [.atomic]
        #if os(iOS)
            options.insert(.completeFileProtection)
        #endif
        try data.write(to: file, options: options)
    }
}
