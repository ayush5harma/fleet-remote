import FleetRemoteKit
import SwiftTerm
import SwiftUI

/// Everything below the terminal: answers to a waiting program, the keys a
/// phone keyboard does not have, and the field to write a message in.
struct InputBar: View {
    let controller: TerminalController

    var body: some View {
        GlassEffectContainer(spacing: 6) {
            VStack(spacing: 6) {
                if controller.shownPane?.state == .needsYou { QuickReplies(controller: controller) }
                KeyRow(controller: controller)
                if controller.inputMode == .composer { ComposerRow(controller: controller) }
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .frame(maxWidth: 620)
        .padding(.horizontal, 8)
        .padding(.bottom, 6)
        .environment(\.colorScheme, .dark)
    }
}

/// One tap answers a menu or a yes-or-no question. No Return follows: menus act
/// on the key itself.
private struct QuickReplies: View {
    let controller: TerminalController

    var body: some View {
        HStack(spacing: 6) {
            ForEach(QuickReply.allCases, id: \.self) { reply in
                chip(reply == .escape ? "esc" : reply.rawValue, "Answer \(reply.rawValue)") { controller.reply(reply) }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .disabled(controller.phase != .live)
    }

    private func chip(_ text: String, _ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text).font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44).contentShape(.capsule)
        }
        .glassEffect(.regular.tint(PaneState.needsYou.color.opacity(0.35)).interactive(), in: .capsule)
        .accessibilityLabel(name)
        .accessibilityIdentifier("reply-\(text)")
    }
}

private struct KeyRow: View {
    let controller: TerminalController
    /// As wide as a letter on the keyboard below, so that all but the paste
    /// button fit on a phone.
    @ScaledMetric(relativeTo: .callout) private var keyWidth = 31
    @State private var hasMore = false

    var body: some View {
        HStack(spacing: 0) {
            modeButton
            Divider().frame(height: 24)
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    key("esc", "Escape", .escape)
                    key("⇧tab", "Shift Tab", .shiftTab)
                    key("^C", "Control C", .interrupt)
                    arrow("arrow.left", "Left") { $0.sendKeyLeft() }
                    arrow("arrow.down", "Down") { $0.sendKeyDown() }
                    arrow("arrow.up", "Up") { $0.sendKeyUp() }
                    arrow("arrow.right", "Right") { $0.sendKeyRight() }
                    Button { controller.press(.return) } label: { shape(Image(systemName: "return")) }
                        .accessibilityLabel("Return").accessibilityIdentifier("key-Return")
                    key("tab", "Tab", .tab)
                    controlKey
                    if controller.inputMode == .keys { pasteButton }
                }
            }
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
                        .frame(width: hasMore ? 28 : 0)
                }
            }
            .disabled(controller.phase != .live)
        }
        .font(.callout.weight(.medium))
        .padding(.horizontal, 4)
        .clipShape(.capsule)
        .glassEffect(.regular, in: .capsule)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private var modeButton: some View {
        let composes = controller.inputMode == .composer
        return Button {
            controller.choose(composes ? .keys : .composer)
        } label: {
            Image(systemName: composes ? "apple.terminal" : "text.bubble").frame(width: 44, height: 44).contentShape(.rect)
        }
        .accessibilityLabel(composes ? "Type Keys Directly" : "Write a Message")
        .accessibilityIdentifier("input-mode")
    }

    private var controlKey: some View {
        Button {
            controller.toggleControl()
        } label: {
            shape(Text("ctrl"))
                .background(controller.controlIsDown ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), in: .capsule)
                .foregroundStyle(controller.controlIsDown ? .black : .white)
        }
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
        .labelStyle(.iconOnly)
        .buttonBorderShape(.capsule)
        .tint(Color(white: 0.25))
        .frame(minWidth: keyWidth + 8, minHeight: 44)
    }

    private func key(_ text: String, _ name: String, _ key: TerminalKey) -> some View {
        Button { controller.press(key) } label: { shape(Text(text)) }
            .accessibilityLabel(name).accessibilityIdentifier("key-\(name)")
    }

    private func arrow(_ symbol: String, _ name: String, action: @escaping (TerminalView) -> Void) -> some View {
        Button { action(controller.view) } label: { shape(Image(systemName: symbol)) }
            .accessibilityLabel(name).accessibilityIdentifier("key-\(name)")
            .buttonRepeatBehavior(.enabled)
    }

    private func shape(_ label: some View) -> some View {
        label.lineLimit(1).fixedSize().padding(.horizontal, 3).frame(minWidth: keyWidth, minHeight: 44).contentShape(.rect)
    }
}

// MARK: The message

private struct ComposerRow: View {
    @Bindable var controller: TerminalController

    var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            ComposerField(controller: controller, text: $controller.draft)
                .overlay(alignment: .topLeading) {
                    if controller.draft.isEmpty {
                        Text("Message \(controller.title)")
                            .foregroundStyle(.white.opacity(0.6))
                            .lineLimit(1)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 11)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .glassEffect(.regular, in: .rect(cornerRadius: 22))
            Button {
                controller.sendDraft()
            } label: {
                Image(systemName: "arrow.up").font(.body.weight(.bold)).frame(width: 44, height: 44).contentShape(.circle)
            }
            .glassEffect(canSend ? .regular.tint(.accentColor).interactive() : .regular, in: .circle)
            .foregroundStyle(.white.opacity(canSend ? 1 : 0.4))
            .disabled(!canSend)
            .accessibilityLabel("Send")
            .accessibilityHint("Types the message into the pane, then presses Return")
            .accessibilityIdentifier("composer-send")
        }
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

    final class Field: UITextView {
        var send: (() -> Void)?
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
        field.text = text
        field.selectedRange = NSRange(location: text.utf16.count, length: 0)
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.textColor = .white
        field.backgroundColor = .clear
        field.textContainerInset = UIEdgeInsets(top: 11, left: 11, bottom: 11, right: 11)
        field.keyboardAppearance = .dark
        field.smartQuotesType = .no
        field.smartDashesType = .no
        field.accessibilityLabel = "Message"
        field.accessibilityIdentifier = "composer"
        controller.composer = field
        return field
    }

    func updateUIView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        // Setting it while it is the same would end a dictation or a marked
        // text in progress.
        if field.text != text {
            field.text = text
            // A message taken up again goes on at its end.
            field.selectedRange = NSRange(location: field.text.utf16.count, length: 0)
        }
        // A command starts with a small letter.
        let capitals: UITextAutocapitalizationType = controller.shownPane?.runsAgent == false ? .none : .sentences
        if field.autocapitalizationType != capitals { field.autocapitalizationType = capitals }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView field: Field, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width < .infinity else { return nil }
        let wanted = field.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        let line = field.font?.lineHeight ?? 20
        return CGSize(width: width, height: min(max(wanted, 44), line * 5 + 22))
    }
}
