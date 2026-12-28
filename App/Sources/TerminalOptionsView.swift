import SwiftUI

struct TerminalOptionsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(.opensFullScreen) private var opensFullScreen
    @AppStorage(.hostMayCopy) private var hostMayCopy
    @AppStorage(.coversTerminal) private var coversTerminal
    @AppStorage(TerminalAppearance.key) private var appearance = TerminalAppearance.dark
    let controller: TerminalController

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Appearance", selection: $appearance) {
                        Text("Always Dark").tag(TerminalAppearance.dark)
                        Text("Match System").tag(TerminalAppearance.system)
                    }
                    Stepper("Text Size: \(Int(controller.fontSize))") {
                        controller.changeFontSize(by: 1)
                    } onDecrement: {
                        controller.changeFontSize(by: -1)
                    }
                } footer: {
                    Text("Programs on the host often choose their colors for a dark screen. Text that would be hard to read is adjusted.")
                }
                Section {
                    Toggle("Open Panes Full Screen", isOn: $opensFullScreen)
                } footer: {
                    Text(
                        "The pane you open hides the others in its window. tmux shares that with the host: the same pane fills the window there too, until you leave the terminal or have been away from the app for a few seconds."
                    )
                }
                Section {
                    Toggle("Let the Host Copy to This Device", isOn: $hostMayCopy)
                } footer: {
                    Text("Programs on the host can then put text on this device's clipboard. They can never read it.")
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
        .presentationDetents([.medium, .large])
        // The sheet's glass over a dark terminal leaves the small print grey on
        // grey.
        .presentationBackground(Color(.systemGroupedBackground))
    }
}
