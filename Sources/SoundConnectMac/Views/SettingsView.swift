import SwiftUI

struct SettingsView: View {
    @ObservedObject var manager: BluetoothManager

    var body: some View {
        Form {
            Section("Device Discovery") {
                Toggle("Show Demo Device when no Sony earbuds are paired", isOn: $manager.demoMode)
                Button("Rescan Paired Bluetooth Devices") {
                    manager.refreshDevices()
                }
            }

            Section("Status") {
                LabeledContent("Detected Devices", value: "\(manager.devices.count)")
                LabeledContent("Last Status", value: manager.statusMessage)
            }

            Section("About") {
                Text("Sound Connect for Sony (macOS) is an unofficial, open-source companion app built with SwiftUI—starting with WF-C510 support. It is not affiliated with or endorsed by Sony Corporation.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440, height: 280)
        .padding()
    }
}
