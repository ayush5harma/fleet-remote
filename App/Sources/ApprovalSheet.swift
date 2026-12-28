import FleetRemoteKit
import SwiftUI

/// One waiting `sudo`: everything that is known about it, and the two answers.
/// All of its text was chosen by whoever ran `sudo`, so it is only ever drawn as
/// text, whole, with what would not show named.
struct ApprovalSheet: View {
    @Environment(ApprovalCenter.self) private var center
    let item: ApprovalQueue.Item
    @State private var now = ContinuousClock.now
    /// Long enough for a finger already on its way to somewhere else.
    @State private var hasSettled = false
    @State private var hasSeenTheEnd = false
    @State private var isAtEnd = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let share = shareLeft {
                    // The same time as in the bar above, seen without reading.
                    ProgressView(value: share)
                        .padding(.horizontal)
                        .accessibilityHidden(true)
                }
                ScrollView {
                    content.padding()
                }
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    geometry.contentSize.height > 1 && geometry.containerSize.height > 1
                        && geometry.visibleRect.maxY >= geometry.contentSize.height - 8
                } action: { _, isAtEnd in
                    self.isAtEnd = isAtEnd
                    if isAtEnd { hasSeenTheEnd = true }
                }
                // Names that come late push the last lines down, perhaps off
                // the screen before anybody saw them.
                .task(id: center.queue.asker(of: item.id)) {
                    hasSeenTheEnd = false
                    try? await Task.sleep(for: .milliseconds(300))
                    if isAtEnd { hasSeenTheEnd = true }
                }
                answers
            }
            .background(Color(.card))
            .navigationTitle(Text(verbatim: "sudo on \(item.hostName)"))
            .navigationBarTitleDisplayMode(.inline)
            .navigationSubtitle(others)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Menu("More", systemImage: "ellipsis") {
                        Button("Stop Listening to This Mac", systemImage: "lock.slash") {
                            center.stopListening(to: item.id.host)
                        }
                    }
                    // There with only one too: a button that came with the
                    // second would push its neighbours.
                    Button("All That Wait", systemImage: "list.bullet") { center.showAll() }
                        .disabled(center.isBusy)
                        .badge(waitingCount > 1 ? waitingCount : 0)
                        .accessibilityIdentifier("approval-all")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    // Nothing to be in time for.
                    if !isAnswered { TimeLeft(seconds: item.secondsLeft(at: now), hasExpired: hasExpired) }
                }
                .sharedBackgroundVisibility(.hidden)
            }
        }
        .interactiveDismissDisabled()
        .presentationDetents([.large])
        .presentationBackground(Color(.card))
        // One request takes the place of another without a new sheet.
        .onAppear { AccessibilityNotification.ScreenChanged().post() }
        .sensoryFeedback(trigger: center.step) { _, step in
            switch step {
            case .sent(approved: true): .success
            case .failed: .error
            default: nil
            }
        }
        // The buttons go with it, and the eye may be elsewhere.
        .onChange(of: isWithdrawn) {
            if isWithdrawn { AccessibilityNotification.Announcement(withdrawn).post() }
        }
        .task {
            try? await Task.sleep(for: .seconds(1))
            hasSettled = true
            while !Task.isCancelled, !item.hasExpired() {
                now = .now
                try? await Task.sleep(for: .milliseconds(500))
            }
            now = .now
        }
    }

    private var hasExpired: Bool { item.hasExpired(at: now) }

    private var isWithdrawn: Bool { center.step == .withdrawn }

    private var waitingCount: Int { center.queue.waiting(at: now).count }

    /// What is left of the time the request gave itself.
    private var shareLeft: Double? {
        guard !isAnswered, let request = try? item.content.get(), request.expires > request.created else { return nil }
        return min(Double(item.secondsLeft(at: now)) / Double(request.expires - request.created), 1)
    }

    private var others: LocalizedStringKey {
        if let place = center.queue.place(at: now) { return place.of > 1 ? "\(place.number) of \(place.of)" : "" }
        return switch center.queue.waiting(at: now).count {
        case 0: ""
        case 1: "1 more is waiting"
        case let count: "\(count) more are waiting"
        }
    }

    @ViewBuilder
    private var content: some View {
        let asker = center.queue.asker(of: item.id)
        switch item.content {
        case .success(let request): RequestDetails(request: request, asker: asker, hostName: item.hostName)
        case .failure(let refusal):
            VStack(alignment: .leading, spacing: 12) {
                if let asker { AskerCard(asker: asker, request: nil) }
                Image(systemName: "xmark.shield").font(.largeTitle).foregroundStyle(.red).accessibilityHidden(true)
                Text("This request cannot be approved here").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Text(verbatim: refusal.localizedDescription).accessibilityIdentifier("approval-refusal")
                if !isOver {
                    Text("Deny it to let sudo go on to its next way of asking, such as Touch ID or the password at the Mac.")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: The answers

    private var isRequest: Bool { (try? item.content.get()) != nil }

    private var isAnswered: Bool {
        if case .failed(_, final: true) = center.step { return true }
        return isWithdrawn
    }

    private var isOver: Bool { isAnswered || hasExpired && !center.isBusy }

    /// What this device did, and no more: an approval that left it and was
    /// never confirmed may have counted.
    private var outcome: String {
        switch center.queue.outcome(of: item.id) {
        case .noneSent: "Nothing was approved from this \(Device.name)."
        case .refused: "\(item.hostName) says that it did not take the approval from this \(Device.name)."
        case .unconfirmed:
            "\(item.hostName) did not confirm the approval that this \(Device.name) sent, so look at the terminal where sudo waited."
        }
    }

    private var withdrawn: String { "This request is no longer waiting on \(item.hostName). \(outcome)" }

    private var answers: some View {
        VStack(spacing: 12) {
            message
                .font(.subheadline)
                .multilineTextAlignment(.center)
                // Whole, and with room left for the buttons under it.
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
            if isOver {
                Button { center.close(item) } label: { Text("Close").frame(maxWidth: .infinity) }
                    .buttonStyle(.glass)
                    .controlSize(.large)
            } else {
                // Side by side where the words fit, for the thumb.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { buttons }
                    VStack(spacing: 12) { buttons }
                }
                .disabled(center.isBusy)
            }
        }
        .padding()
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var buttons: some View {
        Button(role: .destructive) { center.deny(item) } label: {
            Label("Deny", systemImage: "xmark").lineLimit(1).fixedSize().frame(maxWidth: .infinity)
        }
        .buttonStyle(.glass)
        .controlSize(.large)
        // A second tap meant for the one before must not answer this one.
        .disabled(center.hasMovedOn && !hasSettled)
        .accessibilityIdentifier("approval-deny")
        if isRequest {
            Button { center.approve(item) } label: {
                Label("Approve", systemImage: Biometry.symbol).lineLimit(1).fixedSize().frame(maxWidth: .infinity)
            }
            .buttonStyle(.prominent)
            .disabled(!hasSettled || !hasSeenTheEnd)
            .accessibilityHint("Asks for \(Biometry.name)")
            .accessibilityIdentifier("approval-approve")
        }
    }

    @ViewBuilder
    private var message: some View {
        switch center.step {
        case .asking: Label("Waiting for \(Biometry.name)", systemImage: Biometry.symbol)
        case .sending: Label("Sending", systemImage: "arrow.up")
        case .sent(approved: true):
            Label("Sent. The Mac still has to check the signature.", systemImage: "checkmark.shield")
                .foregroundStyle(.tint)
        case .sent(approved: false): Label("Denied", systemImage: "xmark")
        case .failed(let text, _):
            Label { Text(verbatim: text) } icon: { Image(systemName: "exclamationmark.triangle.fill").accessibilityHidden(true) }
                .foregroundStyle(.red)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("approval-problem")
        case .withdrawn:
            Text(verbatim: withdrawn).accessibilityIdentifier("approval-withdrawn")
        case .deciding:
            if hasExpired {
                Text(verbatim: "This request has expired. \(outcome)").accessibilityIdentifier("approval-expired")
            } else if isRequest, !hasSeenTheEnd {
                Label("Scroll to the end to approve", systemImage: "arrow.down")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct TimeLeft: View {
    let seconds: Int
    let hasExpired: Bool

    var body: some View {
        Group {
            if hasExpired {
                Text("Expired")
            } else {
                Text(Duration.seconds(seconds), format: .time(pattern: .minuteSecond))
                    .monospacedDigit()
                    .accessibilityLabel("\(seconds) seconds left")
            }
        }
        .font(.headline)
        .foregroundStyle(hasExpired || seconds <= 10 ? Color.red : .primary)
        .fixedSize()
        .accessibilityIdentifier("approval-time")
    }
}

// MARK: - What is asked

private struct RequestDetails: View {
    let request: ApprovalRequest
    let asker: Asker?
    let hostName: String

    var body: some View {
        let warnings = request.warnings
        VStack(alignment: .leading, spacing: 14) {
            AskerCard(asker: asker, request: request)
            Text(verbatim: "\(what) as \(ApprovalWarning.quote(request.runsAs))?")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Warnings(warnings: warnings.filter { !$0.isAboutEnvironment })
            command
            facts
            environment(warnings.first(where: \.isAboutEnvironment))
            Text("Whoever ran sudo chose the command, the folder, the names and the variables. Approve only what you expect right now. One approval is for this one sudo on \(Text(verbatim: hostName)), unless that Mac is set to remember it for a few minutes.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var what: String {
        guard let files = request.editedFiles else { return "Run this" }
        return files.count == 1 && !request.isTruncated ? "Edit this file" : "Edit these files"
    }

    /// Out of room, the Mac sends what is left with nothing in it.
    private var empty: String { request.isTruncated ? "⟨empty or cut⟩" : "⟨empty⟩" }

    private var command: some View {
        VStack(alignment: .leading, spacing: 8) {
            if request.isTruncated {
                Text("Command, not all of it")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
            }
            // The largest thing on the sheet, unless it is long.
            RequestText(words: request.arguments, emptyIs: empty, style: request.arguments.joined().count <= 200 ? .title3 : .body)
                .accessibilityIdentifier("approval-command")
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.terminalGround), in: .rect(cornerRadius: 18))
                .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Color.accentColor, lineWidth: 1.5) }
                // The terminal's own colours, and always its dark ones.
                .environment(\.colorScheme, .dark)
        }
    }

    private var facts: some View {
        VStack(alignment: .leading, spacing: 12) {
            Fact(title: request.editedFiles == nil ? "Runs as" : "Edits as", value: request.runsAs)
            if let group = request.runsInGroup { Fact(title: "In the group", value: group) }
            Fact(title: "Mac user", value: "\(request.user) (\(request.uid))")
            Fact(title: "Folder", value: request.folder)
            Fact(title: "Started by the program", value: request.parent)
            Fact(
                title: "Terminal",
                value: request.terminal.isEmpty && request.pane.isEmpty
                    ? "none" : [request.terminal, request.pane].filter { !$0.isEmpty }.joined(separator: ", pane "))
            if let process = request.process { Fact(title: "Process", value: String(process)) }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.cardRaised), in: .rect(cornerRadius: 18))
    }

    @ViewBuilder
    private func environment(_ warning: ApprovalWarning?) -> some View {
        if warning == nil, request.environment.isEmpty {
            Text("Whoever ran sudo had none of EDITOR, VISUAL, SUDO_EDITOR and PATH set, and no HOME but the account's own.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("Environment").font(.headline).accessibilityAddTraits(.isHeader)
                if let warning { Warnings(warnings: [warning], isLookedUp: request.isLookedUp) }
                if !request.environment.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(request.environment, id: \.name) { Fact(title: $0.name, value: $0.value, isCode: true, emptyIs: empty) }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.cardRaised), in: .rect(cornerRadius: 18))
                }
            }
        }
    }
}

/// Where a request comes from, in the few words that tell sessions apart.
private struct AskerCard: View {
    let asker: Asker?
    /// `nil` where it cannot be read.
    let request: ApprovalRequest?
    @State private var isOpen = false

    var body: some View {
        if let asker {
            // Unlike the facts below: an outline of dashes and no ground.
            Button { withAnimation { isOpen.toggle() } } label: { account(asker) }
                .buttonStyle(.plain)
                .accessibilityHint(isOpen ? "Shows less" : "Shows all of it")
                .accessibilityIdentifier("approval-asker")
        } else if let request {
            VStack(alignment: .leading, spacing: 3) {
                RequestText(Asker.name(nil, request), style: .headline)
                RequestText(Asker.place(nil, request), style: .subheadline, lines: 2).foregroundStyle(.secondary)
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("approval-asker")
        }
    }

    private func account(_ asker: Asker) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text("By its own account").font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Image(systemName: "chevron.down")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
                    .accessibilityHidden(true)
            }
            if isOpen {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(asker.values, id: \.title) { Fact(title: $0.title, value: $0.value) }
                    Text("The Mac looked up these names, and the words are the session's own. They help you find it and prove nothing. What you approve is the command below.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 4)
            } else {
                Group {
                    RequestText(Asker.name(asker, request), style: .headline, lines: 2)
                    RequestText(Asker.place(asker, request), style: .subheadline, lines: 2).foregroundStyle(.secondary)
                    if !asker.why.isEmpty { RequestText(asker.says, style: .subheadline, lines: 2) }
                }
                // The command is what counts, and has to be on the screen too.
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay {
            RoundedRectangle(cornerRadius: 16).strokeBorder(Color.secondary.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
        }
        .contentShape(.rect(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }
}

extension Asker {
    /// Its names, or the program and terminal that the request itself names.
    static func name(_ asker: Asker?, _ request: ApprovalRequest?) -> [Part] {
        if let asker, !asker.name.isEmpty { return asker.name }
        guard let request else { return [.app("Someone")] }
        let program: Part = request.parent.isEmpty ? .app("A program") : .its(request.parent)
        return request.terminal.isEmpty ? [program, .app(" without a terminal")] : [program, .app(" in "), .its(request.terminal)]
    }

    /// Two sessions can go by one name. Two panes cannot.
    static func place(_ asker: Asker?, _ request: ApprovalRequest?) -> [Part] {
        let pane = [asker?.pane, request?.pane].compactMap(\.self).first { !$0.isEmpty }
        // A long one would leave no room for the folder.
        let short = pane.map { $0.count > 40 ? $0.prefix(40) + "…" : $0 }
        let folder = request.map { [Part.its($0.folder)] } ?? []
        guard let short else { return folder.isEmpty ? [] : [.app("In ")] + folder }
        return [.app("Pane "), .its(short)] + (folder.isEmpty ? [] : [.app(" in ")] + folder)
    }

    var says: [Part] { [.app("Says: “"), .its(why), .app("”")] }

    fileprivate var values: [(title: String, value: String)] {
        [("Tool", tool), ("Session", session), ("Pane", pane), ("Title", title), ("Says", why)].filter { !$0.value.isEmpty }
    }
}

private struct Fact: View {
    let title: String
    let value: String
    var isCode = false
    var emptyIs = "⟨empty⟩"

    private var name: some View {
        Text(verbatim: title)
            .font(isCode ? .subheadline.monospaced() : .subheadline)
            .foregroundStyle(.secondary)
    }

    var body: some View {
        // On one line where all of the value fits on it.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                name
                Spacer(minLength: 0)
                RequestText(value, emptyIs: emptyIs, style: .callout)
            }
            VStack(alignment: .leading, spacing: 3) {
                name
                RequestText(value, emptyIs: emptyIs, style: .callout)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Text from the request. It breaks at any character, because iOS would put a
/// hyphen in a long word, and it runs from left to right whatever its letters
/// want, because Arabic or Hebrew ones would move the characters around them.
struct RequestText: View {
    private let text: AttributedString
    private let spoken: String
    private let style: UIFont.TextStyle
    private var isCode = true
    /// Where the whole of it stands elsewhere.
    private var lines: Int?
    /// Read so that the font below is made again when it changes.
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var width: CGFloat = 300

    /// One value. Empty ones are named.
    init(_ value: String, emptyIs empty: String, style: UIFont.TextStyle) {
        self.style = style
        let visible = VisibleText(value)
        text = value.isEmpty ? Self.mark(empty) : Self.draw(visible)
        spoken = value.isEmpty ? empty : Self.speak(visible)
    }

    /// A command. Each word has a ground of its own, and a space inside one is
    /// drawn, so that two words never look like one or one like two.
    init(words: [String], emptyIs empty: String, style: UIFont.TextStyle, lines: Int? = nil) {
        self.style = style
        self.lines = lines
        var whole = AttributedString()
        var parts: [String] = []
        for (index, word) in words.enumerated() {
            if index > 0 { whole += AttributedString("  ") }
            let visible = VisibleText(word, marking: .all)
            var piece = word.isEmpty ? Self.mark(empty) : Self.draw(visible)
            piece.backgroundColor = Color(.terminalText).opacity(0.14)
            whole += piece
            parts.append(word.isEmpty ? empty : Self.speak(VisibleText(word)))
        }
        text = whole
        spoken = parts.joined(separator: ", ")
    }

    /// The app's words around those of a stranger.
    init(_ parts: [Asker.Part], style: UIFont.TextStyle, lines: Int? = nil) {
        self.style = style
        self.lines = lines
        isCode = false
        text = parts.reduce(into: AttributedString()) { whole, part in
            switch part {
            case .app(let words): whole += AttributedString(words)
            case .its(let words): whole += Self.draw(VisibleText(words), asWords: true)
            }
        }
        spoken = parts.map { part in
            switch part {
            case .app(let words): words
            case .its(let words): Self.speak(VisibleText(words))
            }
        }.joined()
    }

    var body: some View {
        let font = isCode
            ? UIFont.monospacedSystemFont(ofSize: UIFont.preferredFont(forTextStyle: style).pointSize, weight: .regular)
            : UIFont.preferredFont(forTextStyle: style)
        Group {
            if lines != nil || text.characters.count <= 600 {
                line(text).lineLimit(lines)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(Self.pieces(of: text, in: font, width: width).enumerated()), id: \.offset) { line($0.element) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            }
        }
        .font(Font(font))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spoken))
        .accessibilityAddTraits(.isStaticText)
    }

    private func line(_ text: AttributedString) -> some View {
        Text(AttributedString("\u{202D}") + text + AttributedString("\u{202C}")).fixedSize(horizontal: false, vertical: true)
    }

    /// iOS leaves a text empty, without a word, when it is many screens high.
    /// So a long one is several, each cut where a line ends anyway.
    private static func pieces(of text: AttributedString, in font: UIFont, width: CGFloat) -> [AttributedString] {
        let string = String(text.characters)
        let typesetter = CTTypesetterCreateWithAttributedString(NSAttributedString(string: string, attributes: [.font: font]))
        var pieces: [AttributedString] = []
        var (start, length) = (0, string.utf16.count)
        while start < length {
            var end = start
            for _ in 0..<12 where end < length { end += max(CTTypesetterSuggestLineBreak(typesetter, end, width), 1) }
            let part = String.Index(utf16Offset: start, in: string)..<String.Index(utf16Offset: min(end, length), in: string)
            // Whole and in one piece rather than without a part of it.
            guard let range = Range(part, in: text) else { return [text] }
            pieces.append(AttributedString(text[range]))
            start = end
        }
        return pieces
    }

    private static func draw(_ visible: VisibleText, asWords: Bool = false) -> AttributedString {
        visible.runs.reduce(into: AttributedString()) { whole, run in
            switch run {
            // Words may break where words do, unless one is too long for that.
            case .plain(let text) where asWords && visible.unusual.isEmpty && text.split(separator: " ").allSatisfy({ $0.count <= 20 }):
                whole += AttributedString(text)
            case .plain(let text): whole += Self.plain(text, unusual: Set(visible.unusual))
            case .mark(let name): whole += Self.mark(name)
            }
        }
    }

    /// Points out the letters that only look like plain ones.
    private static func plain(_ text: String, unusual: Set<Unicode.Scalar>) -> AttributedString {
        guard !unusual.isEmpty else { return AttributedString(breakable(text)) }
        return text.reduce(into: AttributedString()) { whole, character in
            var piece = AttributedString(breakable(String(character)))
            if character.unicodeScalars.contains(where: unusual.contains) {
                piece.foregroundColor = Color(.needsYou)
                piece.underlineStyle = .single
            }
            whole += piece
        }
    }

    private static func mark(_ name: String) -> AttributedString {
        var piece = AttributedString(breakable(name))
        piece.foregroundColor = Color(.needsYou)
        return piece
    }

    private static func breakable(_ text: String) -> String { text.map { "\($0)\u{200B}" }.joined() }

    private static func speak(_ visible: VisibleText) -> String { visible.flat }
}

// MARK: - Warnings

extension ApprovalWarning {
    fileprivate var isAboutEnvironment: Bool { if case .environment = self { true } else { false } }

    private static func list(_ characters: [Unicode.Scalar]) -> String {
        let named = characters.prefix(4).map(\.described).joined(separator: "; ")
        return characters.count > 4 ? "\(named); and \(characters.count - 4) more" : named
    }

    /// In a sentence. The whole of it stands in the command.
    fileprivate static func quote(_ text: String) -> String {
        let flat = VisibleText(text).flat
        return flat.count <= 100 ? flat : "\(flat.prefix(60))… (\(flat.count) characters, all of them in the command below)"
    }

    var title: String {
        switch self {
        case .truncated: "Not all of it is shown"
        case .hiddenVariables: "Passes on variables you cannot see"
        case .unknownOption: "Has an option of sudo this app does not know"
        case .rootShell: "Opens a shell or runs input you do not see"
        case .editsFiles: "Edits files"
        case .otherName: "Goes by a name its caller made up"
        case .assignments: "Sets variables for the command"
        case .hiddenCharacters: "Has characters that hide"
        case .unusualCharacters: "Has unusual characters"
        case .environment: "These variables can change what it does"
        }
    }

    fileprivate func detail(isLookedUp: Bool) -> String {
        switch self {
        case .truncated:
            return "The command or its variables were too long, and the Mac cut them. What is missing can also say who it runs as. If you do not know what it is, deny it and look at the Mac."
        case .hiddenVariables(let option):
            return "\(Self.quote(option)) gives the command the caller's variables. The Mac does not send them, and they can change what runs."
        case .unknownOption(let option):
            return "\(Self.quote(option)) may change who it runs as or what it is given. Read the command itself."
        case .rootShell:
            return "What is typed into it, or stands in a script it reads, runs with these rights and without asking you again."
        case .editsFiles:
            return "The words after the options are files. The editor of whoever ran sudo changes them, and they are written back with these rights. You do not see the changes."
        case .otherName(let name):
            return "The first word is \(name.isEmpty ? "empty" : Self.quote(name)). It is sudo that asks, and it reads the words after that one as always."
        case .assignments(let names):
            return "\(names.prefix(8).map(Self.quote).formatted(.list(type: .and)))\(names.count > 8 ? " and \(names.count - 8) more" : ""): written into the command below, and passed on to what runs. They can change what it does."
        case .hiddenCharacters(let characters):
            return "They would not show, or would move the text around them, so they are named in ⟨ ⟩: \(Self.list(characters))."
        case .unusualCharacters(let characters):
            return "Some can look like plain letters and are not. They are underlined: \(Self.list(characters))."
        case .environment(let names):
            let editors = names.filter { $0 != "PATH" }
            var text: [String] = []
            if names.contains("PATH") {
                text.append(
                    isLookedUp
                        ? "The command is a bare name, so PATH decides which file runs."
                        : "PATH decides which programs it finds.")
            }
            if !editors.isEmpty {
                text.append("\(editors.formatted(.list(type: .and))) can name programs or settings that then run with these rights.")
            }
            return text.joined(separator: " ")
        }
    }
}

private struct Warnings: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let warnings: [ApprovalWarning]
    var isLookedUp = false

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
        if !warnings.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(warnings, id: \.self) { warning in
                    layout {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Color(.needsYou))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: warning.title).font(.subheadline.bold())
                            Text(verbatim: warning.detail(isLookedUp: isLookedUp)).font(.subheadline)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.needsYou).opacity(0.14), in: .rect(cornerRadius: 16))
        }
    }
}
