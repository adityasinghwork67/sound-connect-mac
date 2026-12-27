import SwiftUI

struct MenuBarView: View {
    @ObservedObject var manager: BluetoothManager

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerSection

            if let device = manager.selectedDevice {
                Divider()
                batterySection(device.battery)
                Divider()
                ambientSoundSection(device)
                Divider()
                audioFeaturesSection(device)
                Divider()
                actionsSection(device)
            } else {
                Divider()
                emptyStateSection
            }

            footerSection
        }
        .padding(14)
        .frame(width: 310)
    }

    private var headerSection: some View {
        HStack(spacing: 10) {
            Image(systemName: "earbuds")
                .font(.title2)
                .foregroundStyle(.tint)

            VStack(alignment: .leading, spacing: 2) {
                Text("Sound Connect for Sony")
                    .font(.headline)
                if let device = manager.selectedDevice {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(device.isConnected ? Color.green : Color.secondary)
                            .frame(width: 7, height: 7)
                        Text(device.firmwareVersion.map { "\(device.name) · v\($0)" } ?? device.name)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("No Sony earbuds connected")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            if manager.devices.count > 1 {
                Picker("Device", selection: Binding(
                    get: { manager.selectedDevice?.id ?? "" },
                    set: { manager.selectedDeviceID = $0 }
                )) {
                    ForEach(manager.devices) { dev in
                        Text(dev.name).tag(dev.id)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 120)
            }
        }
    }

    private func batterySection(_ battery: BatteryStatus) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let combined = battery.combined, battery.left == nil && battery.right == nil {
                HStack(spacing: 10) {
                    Image(systemName: "battery.100")
                        .font(.title3)
                        .foregroundStyle(combined <= 20 ? .red : .green)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Earbuds Battery")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("Reported by macOS Bluetooth")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    Spacer()
                    Text("\(combined)%")
                        .font(.title3.monospacedDigit().weight(.semibold))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }

            HStack(spacing: 10) {
                BatteryCard(label: "Left", percent: battery.left, isCharging: battery.isLeftCharging, icon: "earbud.left")
                BatteryCard(label: "Right", percent: battery.right, isCharging: battery.isRightCharging, icon: "earbud.right")
                BatteryCard(label: "Case", percent: battery.chargingCase, isCharging: battery.isCaseCharging, icon: "earbuds.case")
            }

            if battery.left == nil && battery.right == nil && battery.combined != nil {
                Text("Per-bud & case levels require Sony RFCOMM telemetry (coming in next update).")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func ambientSoundSection(_ device: SonyDevice) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Ambient Sound Control")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            Picker("Mode", selection: Binding(
                get: { device.ambientMode },
                set: { manager.setAmbientMode($0) }
            )) {
                ForEach(availableModes(for: device)) { mode in
                    Text(mode.rawValue.replacingOccurrences(of: "Noise Canceling", with: "ANC")
                        .replacingOccurrences(of: "Ambient Sound", with: "Ambient"))
                    .tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if device.ambientMode == .ambientSound {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Ambient Level")
                            .font(.caption)
                        Spacer()
                        Text("\(Int(device.ambientLevel))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: Binding(
                            get: { device.ambientLevel },
                            set: { manager.setAmbientLevel($0) }
                        ),
                        in: 1...20,
                        step: 1
                    )

                    if device.supportsVoiceFocus {
                        Toggle("Voice Focus", isOn: Binding(
                            get: { device.voiceFocusEnabled },
                            set: { manager.setVoiceFocus($0) }
                        ))
                        .font(.caption)
                    }
                }
            }
        }
    }

    private func audioFeaturesSection(_ device: SonyDevice) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Sound Enhancements")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            Toggle("DSEE Upscaling", isOn: Binding(
                get: { device.dseeEnabled },
                set: { manager.setDSEE($0) }
            ))

            if device.supportsSpeakToChat {
                Toggle("Speak-to-Chat", isOn: Binding(
                    get: { device.speakToChatEnabled },
                    set: { manager.setSpeakToChat($0) }
                ))
            }

            HStack {
                Text("Equalizer")
                    .font(.subheadline)
                Spacer()
                Picker("Equalizer", selection: Binding(
                    get: { device.eqPreset },
                    set: { manager.setEQPreset($0) }
                )) {
                    ForEach(EQPreset.allCases) { preset in
                        Text(preset.rawValue).tag(preset)
                    }
                }
                .labelsHidden()
                .frame(width: 130)
            }
        }
    }

    private func availableModes(for device: SonyDevice) -> [AmbientSoundMode] {
        device.supportsANC ? AmbientSoundMode.allCases : [.ambientSound, .off]
    }

    private func actionsSection(_ device: SonyDevice) -> some View {
        HStack {
            Button(device.isConnected ? "Disconnect" : "Connect") {
                manager.toggleConnection()
            }
            .buttonStyle(.borderedProminent)

            Spacer()

            Button {
                manager.refreshDevices()
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
        }
    }

    private var emptyStateSection: some View {
        VStack(spacing: 8) {
            Text("Pair your Sony earbuds in macOS Bluetooth Settings, or enable Demo Mode in Settings to preview controls.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button("Refresh Devices") {
                manager.refreshDevices()
            }
            .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    private var footerSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(manager.statusMessage)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(1)

            HStack {
                if #available(macOS 14.0, *) {
                    SettingsLink {
                        Text("Settings...")
                    }
                    .buttonStyle(.link)
                } else {
                    Button("Settings...") {
                        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
                    }
                    .buttonStyle(.link)
                }

                Spacer()

                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.link)
            }
            .font(.caption)
        }
    }
}

private struct BatteryCard: View {
    let label: String
    let percent: Int?
    let isCharging: Bool
    let icon: String

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.body)
                .foregroundStyle(percentColor)
            Text(percent.map { "\($0)%" } ?? "--")
                .font(.caption.monospacedDigit().weight(.semibold))
            HStack(spacing: 2) {
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if isCharging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 8))
                        .foregroundStyle(.green)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private var percentColor: Color {
        guard let percent else { return .secondary }
        if percent <= 20 { return .red }
        if percent <= 40 { return .orange }
        return .primary
    }
}
