import FleetRemoteKit
import SwiftTerm
import SwiftUI

/// Everything below the terminal, one family of glass within the thumb's reach:
/// the panes, answers to a waiting program, the keys a phone keyboard does not
/// have, and the field to write a message in.
struct InputBar: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    let controller: TerminalController
    @Binding var isHidden: Bool
    let keyboardIsUp: Bool
    /// The height of the screen's column, under its bars and the keyboard too.
    let height: Double
    /// What the keyboard takes of it.
    let covered: Double
    @State private var width = 0.0
    /// The owner's choice to have the keys out. Not the one of 0.4.0, whose
    /// keys stood under the panes: carried over, it hid the strip.
    @AppStorage("keysTray") private var keysWanted = false
    @Environment(AppModel.self) private var model

    private var needsYou: Bool { controller.shownPane?.state == .needsYou }

    private var panes: WindowPanes? {
        guard let window = controller.window, window.panes.count > 1 else { return nil }
        return window
    }

    private var layout: ControlsLayout {
        ControlsLayout(
            width: width, height: height, covered: covered, keyboardIsUp: keyboardIsUp, isNarrow: sizeClass == .compact,
            composing: controller.inputMode == .composer, needsYou: needsYou, hasPanes: panes != nil,
            keysWanted: keysWanted)
    }

    /// Who else waits, on any Mac.
    private var others: [Inbox.Item] {
        model.inbox.waiting(besides: .init(host: controller.host.id, pane: controller.pane))
    }

    /// The shown pane waits, or another does.
    private var somethingWaits: Bool { needsYou || !others.isEmpty }

    /// Once this one needs nothing, the one that has waited longest is offered.
    /// Not in a low window, where the terminal needs the height.
    private var next: Inbox.Item? {
        guard !needsYou, !ControlsLayout.isShort(height, covered: covered, width: width) else { return nil }
        return others.first
    }

    var body: some View {
        Group {
            if isHidden { handle } else { controls }
        }
        .frame(maxWidth: layout.widest.map { CGFloat($0) } ?? .infinity)
        .padding(.horizontal, 8)
        .padding(.bottom, layout.hidesTopBar ? 4 : 8)
        .padding(.top, 4)
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
    }

    private var controls: some View {
        let layout = layout
        return GlassEffectContainer(spacing: 8) {
            VStack(spacing: 8) {
                if let next { NextPill(item: next) { model.open(next) } }
                ForEach(layout.rows.dropLast(), id: \.self) { row in
                    upper(row, in: layout)
                }
                bottom(layout.rows.last ?? [], in: layout)
            }
        }
        .buttonStyle(.plain)
    }

    private func upper(_ row: [ControlsLayout.Item], in layout: ControlsLayout) -> some View {
        HStack(spacing: 8) {
            ForEach(row, id: \.self) { item in
                switch item {
                case .panes: if let panes { PaneStrip(controller: controller, window: panes) }
                // The pane strip says who waits; without it the replies do.
                case .replies: QuickReplies(controller: controller, showsBubble: !shows(.panes, in: layout))
                case .keys: keys(in: layout)
                case .message: EmptyView()
                }
            }
        }
    }

    /// The row under the thumb. It is one view in every layout, with conditions
    /// inside it: another message field would not have the keyboard.
    private func bottom(_ row: [ControlsLayout.Item], in layout: ControlsLayout) -> some View {
        HStack(alignment: .bottom, spacing: 8) {
            if layout.hidesTopBar { hideKeyboard }
            if row.contains(.replies) {
                // Closer than the container's spacing, glass runs together.
                QuickReplies(controller: controller, showsBubble: false, spacing: 8)
                    .frame(width: 6 * 44 + 5 * 8)
                    .padding(.vertical, 2)
            }
            if row.contains(.message) {
                ComposerRow(
                    controller: controller, keys: layout.offersKeys ? $keysWanted : nil,
                    isShort: ControlsLayout.isShort(height, covered: covered, width: width))
            }
            if row.contains(.keys) { keys(in: layout) }
        }
    }

    private func keys(in layout: ControlsLayout) -> some View {
        Keys(controller: controller, repliesShow: shows(.replies, in: layout), inTwoRows: layout.keysInTwoRows)
    }

    private func shows(_ item: ControlsLayout.Item, in layout: ControlsLayout) -> Bool {
        layout.rows.joined().contains(item)
    }

    private var hideKeyboard: some View {
        Button {
            controller.closeKeyboard()
        } label: {
            Image(systemName: "keyboard.chevron.compact.down").font(.body.weight(.medium))
                .frame(width: 48, height: 48).contentShape(.circle).hoverEffect(.highlight)
        }
        .glassEffect(.regular.interactive(), in: .circle)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .largeContent("Hide Keyboard", "keyboard.chevron.compact.down")
        .accessibilityLabel("Hide Keyboard")
        .accessibilityIdentifier("hide-keyboard")
    }

    /// All that is left while reading.
    private var handle: some View {
        HStack {
            Spacer()
            Button {
                isHidden = false
            } label: {
                Image(systemName: "chevron.up")
                    .font(.body.weight(.medium))
                    .frame(width: 48, height: 48)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .overlay(alignment: .topTrailing) {
                if somethingWaits {
                    Circle().fill(PaneState.needsYou.color).frame(width: 14, height: 14).allowsHitTesting(false)
                }
            }
            .largeContent("Show Controls", "chevron.up")
            .accessibilityLabel(somethingWaits ? "Needs you. Show Controls" : "Show Controls")
            .accessibilityIdentifier("show-controls")
        }
    }
}

/// The key that goes from the message field to the keys and back. It stays in
/// the bottom corner in both.
private struct ModeButton: View {
    let controller: TerminalController

    var body: some View {
        let composes = controller.inputMode == .composer
        Button {
            controller.choose(composes ? .keys : .composer)
        } label: {
            Image(systemName: composes ? "keyboard" : "text.bubble")
                .font(.body.weight(.medium))
                .frame(width: 48, height: 48)
                .contentShape(.circle)
                .hoverEffect(.highlight)
        }
        .largeContent(composes ? "Type Keys Directly" : "Write a Message", composes ? "keyboard" : "text.bubble")
        .accessibilityLabel(composes ? "Type Keys Directly" : "Write a Message")
        .accessibilityIdentifier("input-mode")
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

/// One tap answers a menu or a yes-or-no question. No Return follows: menus act
/// on the key itself.
private struct QuickReplies: View {
    let controller: TerminalController
    let showsBubble: Bool
    var spacing: CGFloat = 6

    var body: some View {
        HStack(spacing: spacing) {
            if showsBubble {
                Image(systemName: PaneState.needsYou.symbol)
                    .font(.body.weight(.medium))
                    .foregroundStyle(PaneState.needsYou.color)
                    .frame(width: 28)
                    .accessibilityHidden(true)
            }
            ForEach(QuickReply.allCases, id: \.self) { reply in
                chip(reply == .escape ? "esc" : reply.rawValue, "Answer \(reply.rawValue)") { controller.reply(reply) }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .disabled(controller.phase != .live)
    }

    private func chip(_ text: String, _ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .font(.body.weight(.semibold).monospaced())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(.capsule)
                .hoverEffect(.highlight)
        }
        .glassEffect(.regular.interactive(), in: .capsule)
        .accessibilityShowsLargeContentViewer { Text(text) }
        .accessibilityLabel(name)
        .accessibilityIdentifier("reply-\(text)")
    }
}

private struct Keys: View {
    let controller: TerminalController
    /// The quick replies have esc then.
    let repliesShow: Bool
    /// Every key in sight, where there is the height for it.
    let inTwoRows: Bool
    /// A full touch target each. What does not fit is a swipe away, so the
    /// most used come first.
    @ScaledMetric(relativeTo: .callout) private var keyWidth = 44
    @State private var hasMore = false

    var body: some View {
        Group {
            if inTwoRows { tray } else { row }
        }
        .font(.callout.weight(.medium))
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private var tray: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if !repliesShow { escape }
                tab
                shiftTab
                interrupt
                controlKey
                enter
            }
            .disabled(controller.phase != .live)
            HStack(spacing: 0) {
                arrows
                // Between the message and typing into the terminal itself.
                ModeButton(controller: controller)
                pasteButton.labelStyle(.titleOnly)
                    .frame(maxWidth: .infinity)
                    .disabled(controller.phase != .live)
            }
            .disabled(controller.phase != .live && controller.inputMode == .keys)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
    }

    private var row: some View {
        HStack(spacing: 0) {
            // Without the field this row is the bottom one, and takes the key
            // that brings the field back.
            if controller.inputMode == .keys {
                ModeButton(controller: controller)
                Divider().frame(height: 24)
            }
            // The keys share the width where all of them fit, and scroll where
            // they do not.
            ViewThatFits(in: .horizontal) {
                keys
                scrollingKeys
            }
            .disabled(controller.phase != .live)
        }
        // Clear of the capsule's round ends, which shift-tab touched.
        .padding(.horizontal, 8)
        .clipShape(.capsule)
        .glassEffect(.regular, in: .capsule)
    }

    /// The chevron and the fade are this view's own: hung around the whole row
    /// they stayed, over tab, after a turn had made room for every key.
    private var scrollingKeys: some View {
        ScrollView(.horizontal) { keys }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .onScrollGeometryChange(for: Bool.self) {
                $0.contentOffset.x + $0.containerSize.width < $0.contentSize.width - 4
            } action: { hasMore = $1 }
            // The row can end right after a key, and then nothing would say
            // that it goes on.
            .mask {
                HStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: hasMore ? 20 : 0)
                    Color.clear.frame(width: hasMore ? 20 : 0)
                }
            }
            .overlay(alignment: .trailing) {
                if hasMore {
                    Image(systemName: "chevron.compact.right")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }

    private var keys: some View {
        HStack(spacing: 0) {
            if !repliesShow { escape }
            shiftTab
            interrupt
            controlKey
            arrows
            enter
            tab
            if controller.inputMode == .keys { pasteButton.labelStyle(.iconOnly) }
        }
    }

    private var escape: some View { key("esc", "Escape", .escape) }
    private var tab: some View { key("tab", "Tab", .tab) }
    private var shiftTab: some View { key("⇧tab", "Shift Tab", .shiftTab) }
    private var interrupt: some View { key("^C", "Control C", .interrupt) }

    private var enter: some View {
        Button { controller.press(.return) } label: { shape(Image(systemName: "return")) }
            .accessibilityShowsLargeContentViewer { Label("Return", systemImage: "return") }
            .accessibilityLabel("Return").accessibilityIdentifier("key-Return")
    }

    @ViewBuilder
    private var arrows: some View {
        arrow("arrow.left", "Left") { $0.sendKeyLeft() }
        arrow("arrow.down", "Down") { $0.sendKeyDown() }
        arrow("arrow.up", "Up") { $0.sendKeyUp() }
        arrow("arrow.right", "Right") { $0.sendKeyRight() }
    }

    private var controlKey: some View {
        Button {
            controller.toggleControl()
        } label: {
            shape(Text("ctrl"))
                .foregroundStyle(controller.controlIsDown ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .background(controller.controlIsDown ? Color(.accentFill) : .clear, in: .capsule)
        }
        .accessibilityShowsLargeContentViewer { Text("ctrl") }
        .accessibilityLabel("Control")
        .accessibilityIdentifier("key-Control")
        .accessibilityHint("Applies to the next key")
        .accessibilityAddTraits(controller.controlIsDown ? .isSelected : [])
    }

    private var pasteButton: some View {
        // Apple's own button: reading the clipboard any other way asks for
        // permission each time.
        PasteButton(payloadType: String.self) { texts in
            let text = texts.joined(separator: "\n")
            Task { @MainActor in controller.paste(text) }
        }
        .buttonBorderShape(.capsule)
        .tint(Color(.accentFill))
        .frame(minWidth: keyWidth, minHeight: 48)
    }

    private func key(_ text: String, _ name: String, _ key: TerminalKey) -> some View {
        Button { controller.press(key) } label: { shape(Text(text)) }
            .accessibilityShowsLargeContentViewer { Text(text) }
            .accessibilityLabel(name).accessibilityIdentifier("key-\(name)")
    }

    private func arrow(_ symbol: String, _ name: String, action: @escaping (TerminalView) -> Void) -> some View {
        Button { action(controller.view) } label: { shape(Image(systemName: symbol)) }
            .accessibilityShowsLargeContentViewer { Label(name, systemImage: symbol) }
            .accessibilityLabel(name).accessibilityIdentifier("key-\(name)")
            .buttonRepeatBehavior(.enabled)
    }

    private func shape(_ label: some View) -> some View {
        label.lineLimit(1).fixedSize().padding(.horizontal, 3)
            .frame(minWidth: keyWidth, maxWidth: .infinity, minHeight: 48)
            .contentShape(.rect).hoverEffect(.highlight)
    }
}

// MARK: The message

private struct ComposerRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Bindable var controller: TerminalController
    /// Given when the keys are folded away unless asked for.
    let keys: Binding<Bool>?
    let isShort: Bool

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if let keys {
                keysButton(keys)
            } else {
                // No room for the keys beside the message: they take its place.
                ModeButton(controller: controller)
                    .glassEffect(.regular.interactive(), in: .circle)
            }
            ComposerField(controller: controller, text: $controller.draft, isShort: isShort)
                .overlay(alignment: .topLeading) {
                    if controller.draft.isEmpty {
                        // Large text has room for the one word. A pane's title
                        // after it would read as an order.
                        Text(typeSize.isAccessibilitySize || !agentIsClaude ? "Message" : "Message Claude")
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .dynamicTypeSize(...(isShort ? DynamicTypeSize.accessibility1 : .accessibility5))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 13)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .glassEffect(.regular, in: .rect(cornerRadius: 24))
            Button {
                controller.sendDraft()
            } label: {
                Image(systemName: "arrow.up").font(.body.weight(.semibold)).frame(width: 48, height: 48)
                    .contentShape(.circle).hoverEffect(.highlight)
            }
            .foregroundStyle(canSend ? AnyShapeStyle(.white) : AnyShapeStyle(.tertiary))
            .glassEffect(canSend ? .regular.tint(Color(.accentFill)).interactive() : .regular, in: .circle)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .disabled(!canSend)
            .largeContent("Send", "arrow.up")
            .accessibilityLabel("Send")
            .accessibilityHint("Types the message into the pane, then presses Return")
            .accessibilityIdentifier("composer-send")
        }
    }

    private func keysButton(_ shown: Binding<Bool>) -> some View {
        Button {
            shown.wrappedValue.toggle()
        } label: {
            Image(systemName: "keyboard").font(.body.weight(.medium)).frame(width: 48, height: 48)
                .contentShape(.circle).hoverEffect(.highlight)
        }
        .foregroundStyle(shown.wrappedValue ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .glassEffect(
            shown.wrappedValue ? .regular.tint(Color(.accentFill)).interactive() : .regular.interactive(), in: .circle
        )
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .largeContent(shown.wrappedValue ? "Hide Keys" : "Show Keys", "keyboard")
        .accessibilityLabel(shown.wrappedValue ? "Hide Keys" : "Show Keys")
        .accessibilityIdentifier("keys-toggle")
    }

    /// Claude Code names its process after its version, so the command alone
    /// does not tell; a pane with a state is an agent's.
    private var agentIsClaude: Bool {
        guard let pane = controller.shownPane else { return false }
        return pane.runsAgent && !["codex", "agy", "gemini"].contains(pane.command)
    }

    private var canSend: Bool {
        controller.phase == .live && !controller.isSending && ComposedMessage(controller.draft) != nil
    }
}

/// UIKit's text view, for two things SwiftUI's has no switch for: a command
/// must keep its straight quotes and its two dashes.
private struct ComposerField: UIViewRepresentable {
    let controller: TerminalController
    @Binding var text: String
    let isShort: Bool

    final class Field: UITextView {
        var send: (() -> Void)?
        var leftWithKeyboard: (() -> Void)?
        var arrived: (() -> Void)?
        override func willMove(toWindow window: UIWindow?) {
            if window == nil, isFirstResponder { leftWithKeyboard?() }
            super.willMove(toWindow: window)
        }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { arrived?() }
        }
        override var keyCommands: [UIKeyCommand]? {
            let command = UIKeyCommand(title: "Send", action: #selector(sendNow), input: "\r", modifierFlags: .command)
            command.wantsPriorityOverSystemBehavior = true
            return [command]
        }
        @objc private func sendNow() { send?() }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: ComposerField
        init(_ parent: ComposerField) { self.parent = parent }

        func textViewDidChange(_ view: UITextView) { parent.text = view.text }

        func textView(_ view: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            !parent.controller.sentWithControl(text)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> Field {
        let field = Field()
        field.delegate = context.coordinator
        field.send = { [weak controller] in controller?.sendDraft() }
        field.leftWithKeyboard = { [weak controller] in controller?.keyboardLeftTheWindow() }
        // Not from inside the move itself, where UIKit would not have it.
        field.arrived = { [weak controller] in Task { controller?.giveKeyboardBack() } }
        field.text = text
        field.selectedRange = NSRange(location: text.utf16.count, length: 0)
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.textColor = .label
        field.backgroundColor = .clear
        field.textContainerInset = UIEdgeInsets(top: 13, left: 11, bottom: 13, right: 11)
        field.smartQuotesType = .no
        field.smartDashesType = .no
        field.accessibilityLabel = "Message"
        field.accessibilityIdentifier = "composer"
        controller.composers.add(field)
        return field
    }

    func updateUIView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        let keyboard: UIKeyboardAppearance = context.environment.colorScheme == .dark ? .dark : .default
        if field.keyboardAppearance != keyboard { field.keyboardAppearance = keyboard }
        // Setting it while it is the same would end a dictation or a marked
        // text in progress.
        if field.text != text {
            field.text = text
            // A message taken up again goes on at its end.
            field.selectedRange = NSRange(location: field.text.utf16.count, length: 0)
        }
        // At the largest sizes one line of a sideways phone left the terminal
        // no rows with the keyboard up.
        let largest: UIContentSizeCategory? = isShort ? .accessibilityMedium : nil
        if field.maximumContentSizeCategory != largest { field.maximumContentSizeCategory = largest }
        // A command starts with a small letter.
        let capitals: UITextAutocapitalizationType = controller.shownPane?.runsAgent == false ? .none : .sentences
        if field.autocapitalizationType != capitals { field.autocapitalizationType = capitals }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView field: Field, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width < .infinity else { return nil }
        let wanted = field.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        let line = field.font?.lineHeight ?? 20
        // Five lines of accessibility text would leave the terminal none, and
        // so would two on a phone held sideways.
        let isLarge = context.environment.dynamicTypeSize.isAccessibilitySize
        let lines: CGFloat = isShort ? (isLarge ? 1 : 2) : (isLarge ? 2 : 5)
        return CGSize(width: width, height: min(max(wanted, 48), line * lines + 26))
    }
}
