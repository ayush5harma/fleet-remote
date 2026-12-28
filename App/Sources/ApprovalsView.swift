import FleetRemoteKit
import SwiftUI

/// One Mac's `sudo` approvals: whether this device listens, its key and how to
/// enroll it there, and who else can approve.
struct ApprovalsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(ApprovalCenter.self) private var center
    let host: HostModel
    @State private var listens = true
    @State private var problem: String?
    @State private var askingToReplace = false
    @State private var isChecking = false

    private var name: String { host.host.name }

    var body: some View {
        NavigationStack {
            Form {
                listening
                switch center.key {
                case .success(let key?):
                    keySection(key)
                    if !isEnrolled { enrollment(key) }
                case .success(nil): noKey
                case .failure(let error): Section { Trouble(text: error.localizedDescription); replaceButton }
                }
                approvers
            }
            .accessibilityIdentifier("approvals-page")
            .navigationTitle("Approve sudo")
            .navigationSubtitle(Text(verbatim: name))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", role: .confirm) { dismiss() }.tint(Color(.accentFill))
                }
            }
        }
        .onAppear { listens = Setting.listens(to: host.id) }
        .task {
            while !Task.isCancelled {
                await center.refreshApprovers(of: host)
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private var isEnrolled: Bool { center.approvers[host.id]?.contains(where: center.isThisDevice) == true }

    // MARK: Listening

    private var listening: some View {
        Section {
            Toggle("Listen for Requests", isOn: $listens)
                .tint(Color(.accentFill))
                .onChange(of: listens) {
                    guard listens != Setting.listens(to: host.id) else { return }
                    center.setListens(listens, to: host)
                }
            LabeledContent("Now") { Text(verbatim: state) }
                .accessibilityIdentifier("approval-state")
            if let refusal {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: refusal.localizedDescription)
                    if let next = refusal.recoverySuggestion { Text(verbatim: next).foregroundStyle(.secondary) }
                }
                .font(.subheadline)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("approval-refused-watch")
            }
        } footer: {
            Text(
                "When something on \(Text(verbatim: name)) runs sudo, the command appears here while this app is open, and \(Biometry.name) approves that one command. It covers only sudo: not the password windows of macOS, su, SSH passphrases or the keychain. Without an answer, sudo asks at the Mac as before."
            )
        }
    }

    private var state: String {
        switch center.listening[host.id] {
        case .listening: "Listening"
        case .off: "Off"
        case .turnedOff: "Turned off at the Mac"
        case .noKey: "Needs a key"
        case .notEnrolled: "Not enrolled"
        case .elsewhere: "Another device is listening"
        case .failed(let text): text
        case .starting: "Connecting"
        case nil, .unknown, .notOffered: "Not available"
        }
    }

    /// Why the Mac does not let this device listen, and what to do about it.
    private var refusal: HostClient.WatchFailure? {
        switch center.listening[host.id] {
        case .turnedOff: .turnedOff
        case .elsewhere: .elsewhere
        case .notEnrolled: .notEnrolled
        default: nil
        }
    }

    // MARK: This device's key

    private var noKey: some View {
        Section {
            Button("Make a Key for Approving", systemImage: "key.badge.plus") { attempt { try center.makeKey() } }
            if let problem { Trouble(text: problem) }
        } header: {
            Text("This device")
        } footer: {
            Text("It is not the key this app logs in with. It stays in the Secure Enclave and signs only after \(Biometry.name), every time. Changing \(Biometry.name) on this device ends it.")
        }
    }

    private func keySection(_ key: ApprovalKey) -> some View {
        Section {
            if key.biometryLooksChanged {
                VStack(alignment: .leading, spacing: 8) {
                    Label {
                        Text("\(Biometry.name) has changed since this key was made").font(.headline)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color(.needsYou))
                    }
                    Text("The key does not survive that. Make a new one, enroll it on each Mac again and remove the old one there. Only if you just updated iOS and changed nothing, check first whether it still works.")
                        .foregroundStyle(.secondary)
                }
                .font(.subheadline)
                .accessibilityIdentifier("biometry-changed")
                Button("Make a New Key", systemImage: "key.badge.plus") { attempt { try center.makeKey() } }
                Button("Check This Key", systemImage: Biometry.symbol) {
                    isChecking = true
                    Task {
                        do { try await center.checkKey(); problem = nil } catch { problem = error.localizedDescription }
                        isChecking = false
                    }
                }
                .disabled(isChecking)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Fingerprint").font(.subheadline).foregroundStyle(.secondary)
                CodeText(text: key.fingerprint.description).accessibilityIdentifier("approval-fingerprint")
            }
            if isEnrolled {
                Label("This Mac has it", systemImage: "checkmark.shield").foregroundStyle(.tint)
            }
            if let problem { Trouble(text: problem) }
            if !key.biometryLooksChanged { replaceButton }
        } header: {
            Text("This device's key for approving")
        }
    }

    private var replaceButton: some View {
        Button("Replace This Key", role: .destructive) { askingToReplace = true }
            .confirmationDialog("Replace the key for approving?", isPresented: $askingToReplace, titleVisibility: .visible) {
                Button("Replace", role: .destructive) { attempt { try center.makeKey() } }
            } message: {
                Text("No Mac lets this device approve until you enroll the new key there. Remove the old one on each Mac.")
            }
    }

    private func attempt(_ body: () throws -> Void) {
        do {
            try body()
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }

    // MARK: Enrolling it

    /// The Mac refuses a name that is taken, which this device's old key has
    /// after Face ID changed.
    private var deviceName: String {
        let name = UIDevice.current.userInterfaceIdiom == .pad ? "my-ipad" : "my-phone"
        let taken = Set(center.approvers[host.id]?.map(\.name) ?? [])
        return ([name] + (2...99).map { "\(name)-\($0)" }).first { !taken.contains($0) } ?? name
    }

    @ViewBuilder
    private func enrollment(_ key: ApprovalKey) -> some View {
        Section {
            Step(number: 1, text: "Copy the public key. With Universal Clipboard it is then on the Mac's clipboard too.")
            CodeText(text: key.publicKeyLine).accessibilityIdentifier("approval-key")
            CopyKeyButton(line: key.publicKeyLine, title: "Copy Public Key")
        } header: {
            Text("Enroll it on \(Text(verbatim: name))")
        }
        Section {
            Step(number: 2, text: "At the Mac, open a second Terminal window for step 4, run `sudo -s` in it and leave it.")
            Step(number: 3, text: "In a new window of Terminal, iTerm or Ghostty, outside tmux, run this. It shows the start of the fingerprint and asks for these last \(ApprovalKey.typedCharacters) characters. Type them from here, not from the Mac.")
            CodeText(text: "sudo ~/.local/bin/phone-access approver add \(deviceName) --clipboard")
            Text(verbatim: key.typedPart)
                .font(.title2.monospaced().bold())
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .accessibilityLabel(Text(verbatim: key.typedPart.map(String.init).joined(separator: " ")))
                .accessibilityIdentifier("approval-typed")
        }
        Section {
            Step(number: 4, text: "In the window from step 2, run this and compare all of the fingerprint with the one below. If anything differs, remove that file there: it is somebody else's key.")
            CodeText(text: "ssh-keygen -lf /var/db/fleet-approve/approvers/\(deviceName).pub")
            CodeText(text: key.fingerprint.description)
        } footer: {
            Text("This page notices when the Mac has the key.")
        }
    }

    // MARK: Who else

    @ViewBuilder
    private var approvers: some View {
        if let list = center.approvers[host.id], !list.isEmpty {
            Section {
                ForEach(list) { approver in
                    let isMine = center.isThisDevice(approver)
                    VStack(alignment: .leading, spacing: 6) {
                        ViewThatFits(in: .horizontal) {
                            HStack { approverTitle(approver, isMine: isMine) }
                            VStack(alignment: .leading, spacing: 4) { approverTitle(approver, isMine: isMine) }
                        }
                        if let fingerprint = approver.fingerprint {
                            CodeText(text: fingerprint.description)
                        } else {
                            Text("Not a key. Nothing can approve with it.").font(.footnote)
                        }
                        if let added = approver.added {
                            Text("Added \(added.formatted(date: .abbreviated, time: .shortened))")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("approver-\(approver.name)")
                }
            } header: {
                Text("Can approve on \(Text(verbatim: name))")
            } footer: {
                if list.contains(where: { !center.isThisDevice($0) }) {
                    Text("Each of these keys can approve sudo there. If you do not know one, remove it at the Mac: `sudo ~/.local/bin/phone-access approver remove NAME`")
                }
            }
        }
    }

    @ViewBuilder
    private func approverTitle(_ approver: Approver, isMine: Bool) -> some View {
        Text(verbatim: VisibleText(approver.name).flat).font(.headline)
        Spacer(minLength: 8)
        if isMine {
            Label("This device", systemImage: "checkmark").font(.subheadline).foregroundStyle(.tint)
        } else {
            Label("Not this device", systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(Color(.needsYou))
        }
    }
}

private struct Step: View {
    let number: Int
    let text: LocalizedStringKey

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)").font(.headline.monospacedDigit()).foregroundStyle(.tint)
            Text(text).font(.subheadline)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct Trouble: View {
    let text: String

    var body: some View {
        Label { Text(verbatim: text) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
            .font(.subheadline)
            .foregroundStyle(.red)
            .accessibilityIdentifier("approval-trouble")
    }
}

/// The way to the page, for a host that asks phones; nothing for any other.
struct ApprovalsButton: View {
    @Environment(AppModel.self) private var model
    let host: HostModel

    var body: some View {
        if model.approvals.isOffered(by: host.id) {
            Button("Approve sudo", systemImage: symbol) { model.sheet = .approvals(host.id) }
                .accessibilityIdentifier("approvals-\(host.host.name)")
        }
    }

    private var symbol: String {
        switch model.approvals.listening[host.id] {
        case .listening, .starting: "lock.shield.fill"
        case .off, .turnedOff: "lock.slash"
        default: "lock.shield"
        }
    }
}
