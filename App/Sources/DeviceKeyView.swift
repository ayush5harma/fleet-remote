import CoreImage.CIFilterBuiltins
import FleetRemoteKit
import SwiftUI

/// The public key and what to do with it, as a sheet.
struct DeviceKeyView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            DeviceKeyForm()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", role: .confirm) { dismiss() }.tint(Color(.accentFill))
                    }
                }
        }
    }
}

struct DeviceKeyForm: View {
    @Environment(AppModel.self) private var model
    @State private var askingToReplace = false

    var body: some View {
        Form {
            switch model.key {
            case .success(let key): details(key)
            case .failure(let error):
                Section {
                    Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
                    Button("Try Again") { model.reloadIfNeeded() }
                }
            }
            Section {
                Button("Replace This Key", role: .destructive) { askingToReplace = true }
            } footer: {
                Text("Every Mac then has to be given the new key.")
            }
        }
        .navigationTitle("This Device's Key")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Replace this \(Device.name)'s key?", isPresented: $askingToReplace, titleVisibility: .visible) {
            Button("Replace", role: .destructive) { model.replaceKey() }
        } message: {
            Text("No Mac will accept this \(Device.name) until you add the new key there.")
        }
    }

    @ViewBuilder
    private func details(_ key: DeviceKey) -> some View {
        Section {
            CodeText(text: key.authorizedKeysLine)
                .accessibilityIdentifier("public-key")
            CopyKeyButton(line: key.authorizedKeysLine)
        } header: {
            Text("Public key")
        } footer: {
            Text(
                "On a Mac set up by fleet, run `phone-access add-key`, paste this and do the step it prints. On any other computer, add it as one line to `~/.ssh/authorized_keys`."
            )
        }
        Section {
            if let image = Self.code(for: key.authorizedKeysLine) {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 220)
                    .padding(16)
                    // A code needs a light margin to be read, in dark mode too.
                    .background(.white, in: .rect(cornerRadius: 16))
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                    .accessibilityLabel("The public key as a QR code")
            }
        }
        Section {
            LabeledContent("Type", value: key.kind == .secureEnclaveP256 ? "ECDSA P-256" : "Ed25519")
            LabeledContent("Kept in", value: key.kind == .secureEnclaveP256 ? "Secure Enclave" : "Keychain, this device only")
        } footer: {
            Text("The private key was made on this \(Device.name). It is never shown, synced or backed up.")
        }
    }

    private static func code(for text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        guard let output = filter.outputImage, let image = CIContext().createCGImage(output, from: output.extent) else {
            return nil
        }
        return UIImage(cgImage: image)
    }
}

struct CopyKeyButton: View {
    let line: String
    var title: LocalizedStringKey = "Copy"
    /// What was copied: a replaced key has not been.
    @State private var copied: String?

    var body: some View {
        Button(copied == line ? "Copied" : title, systemImage: copied == line ? "checkmark" : "doc.on.doc") {
            UIPasteboard.general.string = line
            copied = line
        }
    }
}

/// A key or fingerprint, to be compared by eye. iOS hyphenates a long word when
/// it wraps, which adds a character that is not there, so the text gets
/// invisible places to break at. That is also why it cannot be selected: a copy
/// would carry them along.
struct CodeText: View {
    let text: String

    var body: some View {
        Text(text.map(String.init).joined(separator: "\u{200B}"))
            .font(.footnote.monospaced())
            .accessibilityLabel(text)
    }
}
