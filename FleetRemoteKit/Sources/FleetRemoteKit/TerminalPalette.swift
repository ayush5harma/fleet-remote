/// The sixteen colours a terminal program names by number, as 0xRRGGBB in the
/// order of the ANSI codes: black, red, green, yellow, blue, magenta, cyan,
/// white, then the bright eight. Each set belongs to one ground, the terminal's
/// colour in the asset catalogue; the tests hold them to it.
public struct TerminalPalette: Sendable {
    public let colors: [UInt32]

    /// On the green-black ground.
    public static let dark = TerminalPalette(colors: [
        0x1B2A26, 0xFF7B72, 0x4FD08A, 0xE8B75A, 0x6CB6FF, 0xD6A2F2, 0x66C8DA, 0xC9D6D1,
        0x7F948D, 0xFFA198, 0x7BE6AC, 0xFFD27F, 0x9CD0FF, 0xE9C1FF, 0x9AD3F6, 0xF4F9F7,
    ])

    /// On the pale ground. "White" is a grey here: a program writes with it.
    public static let light = TerminalPalette(colors: [
        0x16231F, 0xB3261E, 0x0A7552, 0x875800, 0x1A5FBF, 0x8636A8, 0x0E6A7D, 0x586862,
        0x596C65, 0x99211B, 0x075C40, 0x6B4600, 0x104C99, 0x6B2B87, 0x0A5364, 0x2B3A35,
    ])
}
