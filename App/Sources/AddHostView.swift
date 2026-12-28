import FleetRemoteKit
import SwiftUI
import VisionKit

struct AddHostView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var address = ""
    @State private var user = ""
    @State private var port = ""
    @State private var socket = ""
    @State private var scanning = false
    @State private var typing = false
    /// Opened by a button that says to scan.
    var startsScanning = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if case .success(let key) = model.key {
                        CopyKeyButton(line: key.authorizedKeysLine, title: "Copy This Device's Key")
                    }
                    NavigationLink {
                        DeviceKeyForm()
                    } label: {
                        Label("Show It as a Code", systemImage: "qrcode")
                    }
                } header: {
                    StepTitle(number: 1, title: "Let the Mac accept this device")
                } footer: {
                    Text("On a Mac set up by fleet, run `phone-access add-key`, paste the key and do the step it prints.")
                }

                Section {
                    if DataScannerViewController.isSupported {
                        Button("Scan the Code", systemImage: "qrcode.viewfinder") { scanning = true }
                    }
                    HStack {
                        Label("Pairing Link", systemImage: "link")
                        Spacer()
                        PasteButton(payloadType: String.self) { texts in
                            let text = texts.first ?? ""
                            Task { @MainActor in use(text) }
                        }
                        .buttonBorderShape(.capsule)
                        .tint(Color(.accentFill))
                    }
                    DisclosureGroup(isExpanded: $typing) {
                        field("Address", "192.0.2.10 or a DNS name", $address).keyboardType(.URL)
                        field("User", "Your user name on the Mac", $user)
                        field("Port", "22", $port).keyboardType(.numberPad)
                        field("Name", "Optional", $name)
                        field("tmux socket", "Default", $socket)
                        Text("Works with any Mac or Linux host that runs sshd and tmux. The socket matters only if you start tmux with `-L`.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } label: {
                        Label("Type It In", systemImage: "keyboard")
                    }
                } header: {
                    StepTitle(number: 2, title: "Pair")
                } footer: {
                    Text("On a Mac set up by fleet, run `phone-access pair`. It shows a code to scan and a link to paste.\n\nA scanned code or pasted link carries the Mac's key. If you type the address, the app shows the key first: compare it before you trust it.")
                }
            }
            .onAppear { if startsScanning, DataScannerViewController.isSupported { scanning = true } }
            .navigationTitle("Add a Mac")
            .navigationBarTitleDisplayMode(.inline)
            .keepsBarWhileScrolling()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                // A code or a link adds by itself.
                if typing {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Add", action: add).disabled(host == nil).tint(Color(.accentFill))
                    }
                }
            }
            .navigationDestination(isPresented: $scanning) {
                CodeScanner { text in
                    scanning = false
                    use(text)
                }
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("Scan the Code")
            }
        }
    }

    private func field(_ label: String, _ prompt: String, _ text: Binding<String>) -> some View {
        LabeledContent(label) {
            TextField(label, text: text, prompt: Text(prompt))
                .multilineTextAlignment(.trailing)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("field-\(label)")
        }
    }

    private var host: RemoteHost? {
        let address = address.trimmingCharacters(in: .whitespaces)
        let user = user.trimmingCharacters(in: .whitespaces)
        let name = name.trimmingCharacters(in: .whitespaces)
        let socket = socket.trimmingCharacters(in: .whitespaces)
        guard HostAddress.isValidHost(address), RemoteHost.isValidUser(user), let port = port.isEmpty ? 22 : Int(port),
            (1...65535).contains(port)
        else { return nil }
        return RemoteHost(
            name: name.isEmpty ? address : name, user: user, port: port,
            addresses: [HostAddress(host: address, network: .other("other"))], tmuxSocket: socket.isEmpty ? nil : socket)
    }

    private func add() {
        guard let host else { return }
        dismiss()
        model.add(host)
    }

    private func use(_ text: String) {
        // The confirmation is a sheet of its own, and only one can be up.
        dismiss()
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            model.open(link: text)
        }
    }
}

extension View {
    /// On iPhone Duo's outer display the bar left with the scrolled form, and
    /// with it Cancel and Add, while the keyboard was up.
    @ViewBuilder
    fileprivate func keepsBarWhileScrolling() -> some View {
        if #available(iOS 27.0, *) { toolbarMinimizationBehavior(.never, for: .navigationBar) } else { self }
    }
}

/// One of the steps of pairing.
struct StepTitle: View {
    let number: Int
    let title: LocalizedStringKey

    var body: some View {
        Label(title, systemImage: "\(number).circle.fill")
            .font(.headline)
            .foregroundStyle(.primary)
            .textCase(nil)
            .accessibilityLabel(Text("Step \(number): \(Text(title))"))
            .accessibilityAddTraits(.isHeader)
    }
}

/// Says what a pairing link would do before it does it: a link can come from
/// anywhere, and it decides which machine this app trusts.
struct ConfirmPairingView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var askingAgain = false
    let link: PairingLink

    var body: some View {
        let review = model.book.review(link)
        NavigationStack {
            Form {
                warnings(review)
                Section("Account") {
                    LabeledContent("User", value: link.user)
                    LabeledContent("Port", value: String(link.port))
                    if case .new = review.outcome { LabeledContent("Name", value: link.name) }
                }
                addresses(review)
                keys(review)
            }
            .navigationTitle(title(review))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(verb(review)) {
                        if review.needsSecondConfirmation { askingAgain = true } else { accept(doubleChecked: false) }
                    }
                    .disabled(isConflict(review))
                    .tint(Color(.accentFill))
                }
            }
            .onAppear { DevelopmentLog.note("Pairing question shown: \(title(review))") }
            .alert(secondQuestion(review), isPresented: $askingAgain) {
                Button("\(verb(review)) Anyway", role: .destructive) { accept(doubleChecked: true) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(secondReason(review))
            }
        }
    }

    private func accept(doubleChecked: Bool) {
        // On a failure the reason is shown over whatever is on screen.
        _ = model.accept(link, doubleChecked: doubleChecked)
        dismiss()
    }

    @ViewBuilder
    private func warnings(_ review: PairingReview) -> some View {
        switch review.outcome {
        case .conflict(let saved):
            Section {
                Label(
                    "\(saved.name) is already saved at this address with a different key. If you reinstalled it, remove it in the app and pair again. Otherwise do not use this code.",
                    systemImage: "exclamationmark.shield")
            }
        case .update(let saved):
            Section {
                Label("This changes \(saved.name), which you already have.", systemImage: "arrow.triangle.2.circlepath")
                Text("Its port and addresses change. It keeps its name here\(saved.name == link.name ? "" : ", although the code calls it \(link.name)"). No key is added or removed.")
                    .foregroundStyle(.secondary)
                // Which Mac a request comes from is checked by this name.
                if let name = review.newNameInApprovals {
                    Text("Its requests to approve sudo then have to name the Mac \(name).").foregroundStyle(.secondary)
                }
                LabeledContent("Port now", value: String(saved.port))
                ForEach(saved.addresses, id: \.self) { LabeledContent("\($0.network.label) now", value: $0.host) }
            }
        case .new:
            if let saved = review.sameMachine {
                Section { Text("This is another account on \(saved.name), which you already have: the key is the same.") }
            }
            if review.namesakes.isEmpty {
                if review.sameMachine == nil, !model.hosts.isEmpty {
                    // A name can be spelled to look like another one.
                    Section {
                        Text("This is a new Mac. It is not \(model.hosts.map(\.host.name).formatted(.list(type: .or))).")
                    }
                }
            } else {
                Section {
                    Label(
                        review.namesakes.allSatisfy(\.pinnedKeys.isEmpty)
                            ? "You already have a Mac with this name, but no key for it yet. This may be a different machine."
                            : "You already have a Mac with this name. This is a different machine: its key is not the same.",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                        .foregroundStyle(.red)
                    ForEach(review.namesakes) { saved in
                        Text("The key of your \(saved.name) (\(saved.user), \(saved.addresses.first?.host ?? "no address")):")
                        if saved.pinnedKeys.isEmpty { Text("None confirmed yet.").foregroundStyle(.secondary) }
                        ForEach(saved.pinnedKeys, id: \.self) { CodeText(text: $0.description) }
                    }
                    Text("The key in this code:")
                    ForEach(link.hostKeys, id: \.self) { CodeText(text: $0.description) }
                }
            }
        }
    }

    private func addresses(_ review: PairingReview) -> some View {
        Section {
            ForEach(link.addresses, id: \.self) { address in
                VStack(alignment: .leading, spacing: 4) {
                    LabeledContent(address.network.label, value: address.host)
                    if review.strangers.contains(address) {
                        Label("Not a private network address", systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.red)
                    }
                }
            }
        } header: {
            Text("Addresses")
        } footer: {
            if !review.strangers.isEmpty {
                Text("The code says which network an address belongs to, but this one is not in that network's range.")
            }
        }
    }

    private func keys(_ review: PairingReview) -> some View {
        Section {
            ForEach(link.hostKeys, id: \.self) { key in
                CodeText(text: key.description)
                if review.untrustedKeys.contains(key) {
                    Text("Not trusted, and this update does not change that.").font(.footnote).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("The Mac's keys in this code")
        } footer: {
            if case .update = review.outcome {
                Text("The app goes on trusting only the keys it already had.")
            } else {
                Text("The app connects only to a machine that has one of these keys. Add it only if the code is on your own Mac's screen.")
            }
        }
    }

    private func isConflict(_ review: PairingReview) -> Bool {
        if case .conflict = review.outcome { true } else { false }
    }

    private func verb(_ review: PairingReview) -> String {
        if case .update = review.outcome { "Update" } else { "Add" }
    }

    private func title(_ review: PairingReview) -> String {
        switch review.outcome {
        case .update(let saved): "Update \(saved.name)?"
        case .conflict: "Different Key"
        case .new: review.namesakes.isEmpty ? "Add This Mac?" : "Not the Same Mac"
        }
    }

    private func secondQuestion(_ review: PairingReview) -> String {
        review.namesakes.isEmpty ? "Not a Private Network Address" : "This May Not Be Your \(review.namesakes[0].name)"
    }

    private func secondReason(_ review: PairingReview) -> String {
        var reasons: [String] = []
        if let saved = review.namesakes.first {
            reasons.append("The code uses the name of \(saved.name), but not a key you trust for it.")
        }
        if !review.strangers.isEmpty {
            reasons.append("\(review.strangers.map(\.host).formatted(.list(type: .and))) may be anywhere on the internet.")
        }
        return (reasons + ["What you type in its sessions goes to that machine."]).joined(separator: " ")
    }
}

private struct CodeScanner: UIViewControllerRepresentable {
    let found: @MainActor (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        try? scanner.startScanning()
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(found: found) }

    @MainActor final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        private var found: (@MainActor (String) -> Void)?

        init(found: @escaping @MainActor (String) -> Void) { self.found = found }

        func dataScanner(
            _ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]
        ) {
            for case .barcode(let code) in items {
                // Other codes may be in view; wait for ours.
                guard let text = code.payloadStringValue, text.lowercased().hasPrefix("\(PairingLink.scheme):") else { continue }
                let found = found
                self.found = nil
                found?(text)
                return
            }
        }
    }
}
