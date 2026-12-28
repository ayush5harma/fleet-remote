import SwiftUI

struct TerminalOptionsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(.opensFullScreen) private var opensFullScreen
    @AppStorage(.hostMayCopy) private var hostMayCopy
    @AppStorage(.coversTerminal) private var coversTerminal
    @AppStorage(TerminalAppearance.key) private var appearance = TerminalAppearance.dark
    let controller: TerminalController
    /// Only a narrow window: in a wide one a half-height sheet sits low, over
    /// the message field.
    let mayBeHalfHeight: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Appearance", selection: $appearance) {
                        Text("Always Dark").tag(TerminalAppearance.dark)
                        Text("Match System").tag(TerminalAppearance.system)
                    }
                    // The fill's green is too dim as text on the dark sheet.
                    .tint(Color(.accent))
                    Stepper("Text Size: \(Int(controller.fontSize))") {
                        controller.changeFontSize(by: 1)
                    } onDecrement: {
                        controller.changeFontSize(by: -1)
                    }
                } footer: {
                    Text("Programs on the Mac often choose their colors for a dark screen. Text that would be hard to read is adjusted.")
                }
                Section {
                    Toggle("Open Panes Full Screen", isOn: $opensFullScreen)
                } footer: {
                    Text(
                        "The pane you open hides the others in its window, on the Mac too, until you leave the terminal or have been away from the app for a few seconds."
                    )
                }
                Section {
                    Toggle("Let the Mac Copy to This \(Device.name)", isOn: $hostMayCopy)
                } footer: {
                    Text("Programs on the Mac can then put text on this \(Device.name)'s clipboard. They can never read it.")
                }
                Section {
                    Toggle("Hide in the App Switcher", isOn: $coversTerminal)
                }
            }
            .tint(Color(.accentFill))
            .navigationTitle("Terminal Options")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done", role: .confirm) { dismiss() }.tint(Color(.accentFill)) }
            }
        }
        .presentationDetents(mayBeHalfHeight ? [.medium, .large] : [.large])
        // The sheet's glass over a dark terminal leaves the small print grey on
        // grey.
        .presentationBackground(Color(.systemGroupedBackground))
    }
}
