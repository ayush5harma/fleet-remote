import Foundation

/// What `sudo` makes of its own options, as far as somebody approving the
/// command has to know it. It follows `parse_args.c` of sudo 1.9.17p2, which
/// macOS 27 has: options end at the first word that is neither an option nor a
/// `NAME=value`, so an option of the command's own is never taken for one.
/// Compared with that loop on 200,000 random command lines on 2026-12-28.
struct SudoCommandLine: Hashable {
    enum Target: Hashable {
        case user(String)
        /// `-g` without `-u`: the account that ran `sudo`, in that group.
        case caller(group: String)
    }

    private(set) var target = Target.user("root")
    /// The option, as written, that hands over variables the request does not
    /// show.
    private(set) var keepsEnvironment: String?
    private(set) var opensShell = false
    /// `-e`: the words after the options are files.
    private(set) var edits = false
    /// The name in the first word, when that is not `sudo`. It decides nothing:
    /// `sudo` goes by the file that was started, the first word is whatever its
    /// caller put there, and the Mac asks no phone when that file has another
    /// name, such as `sudoedit`.
    private(set) var otherName: String?
    /// The names of the variables that the command line sets.
    private(set) var assigned: [String] = []
    /// An option that this list does not know. What follows it is not read.
    private(set) var unknown: String?
    /// Where the command starts, if there is one.
    private(set) var commandIndex: Int?

    init(_ arguments: [String]) {
        var user: String?
        var group: String?
        var index = 1
        let name = arguments.first ?? ""
        if Array(name.utf8.split(separator: UInt8(ascii: "/")).last ?? ""[...].utf8) != Array("sudo".utf8) { otherName = name }

        func take(_ option: UInt8, _ value: String?, as written: String) {
            switch Unicode.Scalar(option) {
            case "E": keepsEnvironment = keepsEnvironment ?? written
            case "s", "i": opensShell = true
            case "e": edits = true
            case "u": user = value
            case "g": group = value
            default: break
            }
        }

        // Bytes, because Swift compares whole characters: a combining accent
        // after `--` would hide the option from a comparison of strings.
        parsing: while index < arguments.count {
            let word = arguments[index]
            let bytes = Array(word.utf8)
            let dash = UInt8(ascii: "-")
            if bytes == [dash, dash] {
                index += 1
                break
            }
            guard bytes.count > 1, bytes[0] == dash else {
                // `NAME=value` sets a variable, and options may follow it.
                // It looks only at the word before, so a `--` that was the
                // value of an option ends this as well.
                guard Self.isAssignment(bytes), index == 1 || Array(arguments[index - 1].utf8) != [dash, dash],
                    let end = bytes.firstIndex(of: UInt8(ascii: "="))
                else { break }
                let variable = String(decoding: bytes[..<end], as: UTF8.self)
                if !assigned.contains(variable) { assigned.append(variable) }
                index += 1
                continue
            }
            index += 1

            if bytes[1] == dash {
                let end = bytes.firstIndex(of: UInt8(ascii: "=")) ?? bytes.count
                let name = String(decoding: bytes[2..<end], as: UTF8.self)
                var value = end < bytes.count ? String(decoding: bytes[(end + 1)...], as: UTF8.self) : nil
                guard let option = Self.long(name) else {
                    // An abbreviation that fits several. sudo refuses it, but
                    // this is no place to rely on that.
                    if Array("preserve-env".utf8).starts(with: name.utf8) { take(UInt8(ascii: "E"), nil, as: word) }
                    unknown = word
                    break parsing
                }
                if option.takesValue, value == nil {
                    value = arguments.indices.contains(index) ? arguments[index] : nil
                    index += 1
                }
                take(option.letter, value, as: word)
                continue
            }

            var at = 1
            while at < bytes.count {
                let letter = bytes[at]
                at += 1
                let rest = String(decoding: bytes[at...], as: UTF8.self)
                if Self.lettersWithValue.contains(letter) {
                    if at < bytes.count {
                        take(letter, rest, as: word)
                    } else {
                        take(letter, arguments.indices.contains(index) ? arguments[index] : nil, as: word)
                        index += 1
                    }
                    break
                }
                if letter == UInt8(ascii: "h") {
                    // `-h HOST`, though the host may be left out: alone in its
                    // word it takes a next one that is not an option.
                    if at == bytes.count, bytes.count == 2, arguments.indices.contains(index),
                        !arguments[index].utf8.starts(with: [dash]), !Self.isAssignment(Array(arguments[index].utf8))
                    {
                        index += 1
                    }
                    break
                }
                guard Self.lettersAlone.contains(letter) else {
                    unknown = word
                    // It may still be there, behind the one not known.
                    if bytes[at...].contains(UInt8(ascii: "E")) { take(UInt8(ascii: "E"), nil, as: word) }
                    break parsing
                }
                take(letter, nil, as: word)
            }
        }

        if let user { target = .user(user) } else if let group { target = .caller(group: group) }
        if unknown == nil, index < arguments.count { commandIndex = index }
    }

    /// `NAME=value`, by sudo's own rule: a path is none, nor is a word without a
    /// name.
    private static func isAssignment(_ word: [UInt8]) -> Bool {
        word.first != UInt8(ascii: "/") && word.first != UInt8(ascii: "=") && word.contains(UInt8(ascii: "="))
    }

    // MARK: sudo's options

    private static let lettersAlone = Set("ABbEeHiKklNnPSsVv".utf8)
    private static let lettersWithValue = Set("aCcDgpRrTtUu".utf8)

    /// By letter, with whether a value has to follow. The value of
    /// `--preserve-env` may be left out, and then it is not the next word.
    private static let longOptions: [(name: String, letter: UInt8, takesValue: Bool)] = [
        ("askpass", "A", false), ("auth-type", "a", true), ("background", "b", false), ("bell", "B", false),
        ("chdir", "D", true), ("chroot", "R", true), ("close-from", "C", true), ("command-timeout", "T", true),
        ("edit", "e", false), ("group", "g", true), ("help", "h", false), ("host", "h", true), ("list", "l", false),
        ("login", "i", false), ("login-class", "c", true), ("no-update", "N", false), ("non-interactive", "n", false),
        ("other-user", "U", true), ("preserve-env", "E", false), ("preserve-groups", "P", false),
        ("prompt", "p", true), ("remove-timestamp", "K", false), ("reset-timestamp", "k", false),
        ("role", "r", true), ("set-home", "H", false), ("shell", "s", false), ("stdin", "S", false),
        ("type", "t", true), ("user", "u", true), ("validate", "v", false), ("version", "V", false),
    ].map { ($0.0, UInt8(ascii: $0.1), $0.2) }

    /// As getopt_long reads them: the whole name, or a beginning that fits one.
    private static func long(_ name: String) -> (letter: UInt8, takesValue: Bool)? {
        let bytes = Array(name.utf8)
        if let exact = longOptions.first(where: { Array($0.name.utf8) == bytes }) { return (exact.letter, exact.takesValue) }
        let fitting = longOptions.filter { $0.name.utf8.starts(with: bytes) }
        return fitting.count == 1 ? (fitting[0].letter, fitting[0].takesValue) : nil
    }
}
