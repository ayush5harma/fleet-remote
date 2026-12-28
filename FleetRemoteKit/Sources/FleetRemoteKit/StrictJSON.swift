import Foundation

/// JSON for text that decides what somebody approves. Foundation's decoder
/// takes a document that names a key twice and drops one of the two in silence,
/// and then what is shown need not be what another reader of the same bytes
/// sees. This one refuses that and everything else that is not plain, and keeps
/// the members in the order they were written.
struct StrictJSON {
    enum Value: Hashable {
        case string(String)
        case integer(Int64)
        case boolean(Bool)
        case null
        case array([Value])
        case object([Member])
    }

    struct Member: Hashable {
        let name: String
        let value: Value
    }

    struct Malformed: Error, Hashable { let reason: String }

    private let bytes: [UInt8]
    private var position = 0
    private static let deepest = 6

    static func parse(_ data: some Sequence<UInt8>) throws(Malformed) -> Value {
        var reader = Self(bytes: Array(data))
        let value = try reader.value(depth: 0)
        reader.skipSpace()
        guard reader.position == reader.bytes.count else { throw Malformed(reason: "there is something after its end") }
        return value
    }

    private init(bytes: [UInt8]) { self.bytes = bytes }

    private var next: UInt8? { position < bytes.count ? bytes[position] : nil }

    private mutating func skipSpace() {
        while let byte = next, byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D { position += 1 }
    }

    private mutating func take(_ character: Unicode.Scalar) -> Bool {
        guard next == UInt8(ascii: character) else { return false }
        position += 1
        return true
    }

    private mutating func word(_ text: String) throws(Malformed) {
        for byte in text.utf8 {
            guard next == byte else { throw Malformed(reason: "it is not JSON") }
            position += 1
        }
    }

    private mutating func value(depth: Int) throws(Malformed) -> Value {
        guard depth < Self.deepest else { throw Malformed(reason: "it is nested too deeply") }
        skipSpace()
        guard let next else { throw Malformed(reason: "it ends too early") }
        switch next {
        case UInt8(ascii: "{"): return try object(depth: depth)
        case UInt8(ascii: "["): return try array(depth: depth)
        case UInt8(ascii: "\""): return .string(try string())
        case UInt8(ascii: "0")...UInt8(ascii: "9"): return .integer(try integer())
        case UInt8(ascii: "t"):
            try word("true")
            return .boolean(true)
        case UInt8(ascii: "f"):
            try word("false")
            return .boolean(false)
        case UInt8(ascii: "n"):
            try word("null")
            return .null
        default: throw Malformed(reason: "it is not JSON")
        }
    }

    private mutating func object(depth: Int) throws(Malformed) -> Value {
        position += 1
        var members: [Member] = []
        skipSpace()
        if take("}") { return .object([]) }
        repeat {
            skipSpace()
            guard next == UInt8(ascii: "\"") else { throw Malformed(reason: "it is not JSON") }
            let name = try string()
            // Every name in the contract is plain ASCII. Others could compare
            // as equal to one without being the same bytes.
            guard members.count < 64 else { throw Malformed(reason: "it has too many fields") }
            guard name.utf8.allSatisfy({ (0x20..<0x7F).contains($0) }) else {
                throw Malformed(reason: "a field has a name it cannot have")
            }
            guard !members.contains(where: { $0.name == name }) else {
                throw Malformed(reason: "it gives “\(name.prefix(32))” more than once")
            }
            skipSpace()
            guard take(":") else { throw Malformed(reason: "it is not JSON") }
            members.append(Member(name: name, value: try value(depth: depth + 1)))
            skipSpace()
        } while take(",")
        guard take("}") else { throw Malformed(reason: next == nil ? "it ends too early" : "it is not JSON") }
        return .object(members)
    }

    private mutating func array(depth: Int) throws(Malformed) -> Value {
        position += 1
        var items: [Value] = []
        skipSpace()
        if take("]") { return .array([]) }
        repeat {
            items.append(try value(depth: depth + 1))
            skipSpace()
        } while take(",")
        guard take("]") else { throw Malformed(reason: next == nil ? "it ends too early" : "it is not JSON") }
        return .array(items)
    }

    /// Whole numbers from zero: the contract has no others.
    private mutating func integer() throws(Malformed) -> Int64 {
        let start = position
        while let byte = next, (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) { position += 1 }
        let digits = bytes[start..<position]
        guard digits.count == 1 || digits.first != UInt8(ascii: "0"), digits.count <= 18 else {
            throw Malformed(reason: "it has a number it cannot have")
        }
        // A fraction, an exponent and a sign are not in the contract.
        if let byte = next, [UInt8(ascii: "."), UInt8(ascii: "e"), UInt8(ascii: "E")].contains(byte) {
            throw Malformed(reason: "it has a number it cannot have")
        }
        return digits.reduce(0) { $0 * 10 + Int64($1 - UInt8(ascii: "0")) }
    }

    private mutating func string() throws(Malformed) -> String {
        position += 1
        var text = String.UnicodeScalarView()
        while true {
            let start = position
            while let byte = next, byte != UInt8(ascii: "\""), byte != UInt8(ascii: "\\"), byte >= 0x20 { position += 1 }
            guard let plain = String(validating: bytes[start..<position], as: UTF8.self) else {
                throw Malformed(reason: "it holds bytes that are not text")
            }
            text.append(contentsOf: plain.unicodeScalars)
            switch next {
            case UInt8(ascii: "\""):
                position += 1
                return String(text)
            case UInt8(ascii: "\\"):
                position += 1
                text.append(try escape())
            case nil: throw Malformed(reason: "it ends too early")
            default: throw Malformed(reason: "it holds a control character as it is")
            }
        }
    }

    private mutating func escape() throws(Malformed) -> Unicode.Scalar {
        guard let byte = next else { throw Malformed(reason: "it ends too early") }
        position += 1
        switch byte {
        case UInt8(ascii: "\""): return "\""
        case UInt8(ascii: "\\"): return "\\"
        case UInt8(ascii: "/"): return "/"
        case UInt8(ascii: "b"): return "\u{8}"
        case UInt8(ascii: "f"): return "\u{C}"
        case UInt8(ascii: "n"): return "\n"
        case UInt8(ascii: "r"): return "\r"
        case UInt8(ascii: "t"): return "\t"
        case UInt8(ascii: "u"):
            let first = try hex4()
            if let scalar = Unicode.Scalar(first) { return scalar }
            guard (0xD800..<0xDC00).contains(first), take("\\"), take("u") else {
                throw Malformed(reason: "it holds half a character")
            }
            let second = try hex4()
            guard (0xDC00..<0xE000).contains(second),
                let scalar = Unicode.Scalar(0x10000 + ((first - 0xD800) << 10) + (second - 0xDC00))
            else { throw Malformed(reason: "it holds half a character") }
            return scalar
        default: throw Malformed(reason: "it has an escape that JSON does not know")
        }
    }

    private mutating func hex4() throws(Malformed) -> UInt32 {
        var value: UInt32 = 0
        for _ in 0..<4 {
            guard let byte = next, let digit = Character(Unicode.Scalar(byte)).hexDigitValue else {
                throw Malformed(reason: "it has an escape that JSON does not know")
            }
            value = value << 4 | UInt32(digit)
            position += 1
        }
        return value
    }
}

extension StrictJSON.Value {
    var string: String? { if case .string(let value) = self { value } else { nil } }
    var integer: Int64? { if case .integer(let value) = self { value } else { nil } }
    var array: [StrictJSON.Value]? { if case .array(let value) = self { value } else { nil } }
    var members: [StrictJSON.Member]? { if case .object(let value) = self { value } else { nil } }
}
