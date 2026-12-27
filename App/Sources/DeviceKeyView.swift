import CoreImage.CIFilterBuiltins
import FleetRemoteKit
import SwiftUI

/// The public key and what to do with it.
struct DeviceKeyView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false
    @State private var askingToReplace = false

    var body: some View {
        NavigationStack {
            Form {
                switch model.key {
                case .success(let key): details(key)
                case .failure(let error):
                    Section {
                        Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
                        Button("Try Again") { model.reloadKeyIfNeeded() }
                    }
                }
                Section {
                    Button("Replace This Key", role: .destructive) { askingToReplace = true }
                } footer: {
                    Text("Every host then has to be given the new key.")
                }
            }
            .navigationTitle("This Device's Key")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Replace this device's key?", isPresented: $askingToReplace, titleVisibility: .visible) {
                Button("Replace", role: .destructive) {
                    model.replaceKey()
                    copied = false
                }
            } message: {
                Text("No host will accept this device until you add the new key there.")
            }
        }
    }

    @ViewBuilder
    private func details(_ key: DeviceKey) -> some View {
        Section {
            CodeText(text: key.authorizedKeysLine)
                .accessibilityIdentifier("public-key")
            Button(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") {
                UIPasteboard.general.string = key.authorizedKeysLine
                copied = true
            }
        } header: {
            Text("Public key")
        } footer: {
            Text(
                "On a Mac set up by fleet, run `phone-access add-key`, paste this and do the step it prints. On any other host, add it as one line to `~/.ssh/authorized_keys`."
            )
        }
        Section {
            if let image = Self.code(for: key.authorizedKeysLine) {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 260)
                    .padding(12)
                    // A code needs a light margin to be read, in dark mode too.
                    .background(.white, in: .rect(cornerRadius: 12))
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("The public key as a QR code")
            }
        }
        Section {
            LabeledContent("Type", value: key.kind == .secureEnclaveP256 ? "ECDSA P-256" : "Ed25519")
            LabeledContent("Kept in", value: key.kind == .secureEnclaveP256 ? "Secure Enclave" : "Keychain, this device only")
        } footer: {
            Text("The private key was made on this device. It is never shown, synced or backed up.")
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
