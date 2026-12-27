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

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if DataScannerViewController.isSupported {
                        Button("Scan the Code", systemImage: "qrcode.viewfinder") { scanning = true }
                    }
                    HStack {
                        Text("Pairing link")
                        Spacer()
                        PasteButton(payloadType: String.self) { texts in
                            let text = texts.first ?? ""
                            Task { @MainActor in use(text) }
                        }
                        .buttonBorderShape(.capsule)
                    }
                } header: {
                    Text("Pair")
                } footer: {
                    Text("On a Mac set up by fleet, run `phone-access pair`. It shows a code to scan and a link to paste.")
                }

                Section {
                    field("Address", "192.0.2.10 or a DNS name", $address).keyboardType(.URL)
                    field("User", "Your user name on the host", $user)
                    field("Port", "22", $port).keyboardType(.numberPad)
                    field("Name", "Optional", $name)
                } header: {
                    Text("Or type it in")
                } footer: {
                    Text("Works with any Mac or Linux host that runs sshd and tmux. You confirm its key on the first connection.")
                }

                Section {
                    field("tmux socket", "Default", $socket)
                } footer: {
                    Text("Only if you start tmux with `-L`.")
                }
            }
            .navigationTitle("Add a Mac")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", action: add).disabled(host == nil)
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

/// Says what a pairing link would do before it does it: a link can come from
/// anywhere, and it decides which machine this app trusts.
struct ConfirmPairingView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let link: PairingLink

    var body: some View {
        let outcome = model.outcome(of: link)
        NavigationStack {
            Form {
                if case .conflicts(let id) = outcome {
                    Section {
                        Label(
                            "\(model.host(id)?.host.name ?? "A host") is already at this address with a different key. If you reinstalled it, remove it in the app and pair again. Otherwise do not use this code.",
                            systemImage: "exclamationmark.shield")
                    }
                }
                Section("Host") {
                    LabeledContent("Name", value: link.name)
                    LabeledContent("User", value: link.user)
                    LabeledContent("Port", value: String(link.port))
                }
                Section("Addresses") {
                    ForEach(link.addresses, id: \.self) { LabeledContent($0.network.label, value: $0.host) }
                }
                Section {
                    ForEach(link.hostKeys, id: \.self) {
                        CodeText(text: $0.description)
                    }
                } header: {
                    Text("Host keys")
                } footer: {
                    Text("The app connects only to a machine that has one of these keys. Add it only if the code is on your own Mac's screen.")
                }
            }
            .navigationTitle(title(outcome))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isUpdate(outcome) ? "Update" : "Add") {
                        model.accept(link)
                        dismiss()
                    }
                    .disabled(isConflict(outcome))
                }
            }
        }
    }

    private typealias Outcome = [RemoteHost].PairingOutcome

    private func isUpdate(_ outcome: Outcome?) -> Bool {
        if case .updated = outcome { true } else { false }
    }
    private func isConflict(_ outcome: Outcome?) -> Bool {
        if case .conflicts = outcome { true } else { false }
    }
    private func title(_ outcome: Outcome?) -> String {
        isUpdate(outcome) ? "Update This Mac?" : "Add This Mac?"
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
