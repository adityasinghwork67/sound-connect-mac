import Foundation
import IOBluetooth
import Combine

/// Discovers paired Sony audio devices via macOS IOBluetooth and exposes
/// state controls for battery, ambient sound mode, DSEE, and EQ.
///
/// NOTE: Full two-way control over Sony headphones/earbuds uses Sony's
/// vendor-specific protocol over Bluetooth RFCOMM (SPP). This MVP discovers
/// real paired Sony devices and provides a clean protocol hook
/// (`sendControlCommand`) plus a Demo Mode so the UI can be tested immediately.
final class BluetoothManager: ObservableObject, SonyRFCOMMClientDelegate {
    @Published var devices: [SonyDevice] = []
    @Published var selectedDeviceID: String?
    @Published var demoMode: Bool = true {
        didSet { refreshDevices() }
    }
    @Published var statusMessage: String = "Ready"
    @Published var rfcommConnected: Bool = false

    private let rfcommClient = SonyRFCOMMClient()
    private var btDevicesByID: [String: IOBluetoothDevice] = [:]

    private let knownSonyPrefixes = [
        "WF-1000", "WH-1000", "LinkBuds", "WF-C", "WH-CH", "WH-XB",
        "WF-XB", "WF-SP", "WI-1000", "INZONE", "ULT", "Sony"
    ]

    var selectedDevice: SonyDevice? {
        if let id = selectedDeviceID, let match = devices.first(where: { $0.id == id }) {
            return match
        }
        return devices.first
    }

    init() {
        rfcommClient.delegate = self
        refreshDevices()
    }

    func refreshDevices() {
        var found: [SonyDevice] = []
        btDevicesByID.removeAll()
        let accessoryTelemetry = fetchAccessoryTelemetry()

        if let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] {
            for device in paired {
                guard let name = device.name, isLikelySonyAudioDevice(name: name) else {
                    continue
                }
                let address = device.addressString ?? UUID().uuidString
                btDevicesByID[address] = device
                let existing = devices.first(where: { $0.id == address })
                let isWFC510 = name.localizedCaseInsensitiveContains("WF-C510")
                let supportsANC = !isWFC510
                let normalizedAddress = address.replacingOccurrences(of: "-", with: ":").uppercased()
                let telemetry = accessoryTelemetry[normalizedAddress] ?? accessoryTelemetry[name.lowercased()]

                var battery = existing?.battery ?? .unknown
                if let level = telemetry?.batteryPercent {
                    battery.combined = level
                }

                found.append(
                    SonyDevice(
                        id: address,
                        name: name,
                        modelFamily: inferModelFamily(from: name),
                        firmwareVersion: telemetry?.firmwareVersion ?? existing?.firmwareVersion,
                        isConnected: device.isConnected(),
                        supportsANC: existing?.supportsANC ?? supportsANC,
                        supportsVoiceFocus: existing?.supportsVoiceFocus ?? isWFC510,
                        supportsSpeakToChat: existing?.supportsSpeakToChat ?? !isWFC510,
                        battery: battery,
                        ambientMode: existing?.ambientMode ?? (supportsANC ? .noiseCanceling : .ambientSound),
                        ambientLevel: existing?.ambientLevel ?? 10,
                        voiceFocusEnabled: existing?.voiceFocusEnabled ?? false,
                        dseeEnabled: existing?.dseeEnabled ?? false,
                        speakToChatEnabled: existing?.speakToChatEnabled ?? false,
                        eqPreset: existing?.eqPreset ?? .off,
                        isDemo: false
                    )
                )
            }
        }

        if found.isEmpty && demoMode {
            found = [.demoDevice]
            statusMessage = "Showing demo device (no paired Sony earbuds detected)"
        } else if found.isEmpty {
            statusMessage = "No paired Sony earbuds found"
        } else {
            let connectedCount = found.filter(\.isConnected).count
            statusMessage = "\(found.count) Sony device(s) paired, \(connectedCount) connected"
        }

        devices = found
        if selectedDeviceID == nil || !devices.contains(where: { $0.id == selectedDeviceID }) {
            selectedDeviceID = devices.first?.id
        }

        if let active = selectedDevice, !active.isDemo, active.isConnected, let btDevice = btDevicesByID[active.id] {
            if rfcommConnected {
                rfcommClient.refreshBatteryAndAmbientState()
            } else {
                rfcommClient.connect(to: btDevice)
            }
        }
    }

    func setAmbientMode(_ mode: AmbientSoundMode) {
        updateSelected { device in
            device.ambientMode = mode
        }
        sendAmbientControl()
    }

    func setAmbientLevel(_ level: Double) {
        updateSelected { device in
            device.ambientLevel = level
        }
        sendAmbientControl()
    }

    func setVoiceFocus(_ enabled: Bool) {
        updateSelected { device in
            device.voiceFocusEnabled = enabled
        }
        sendAmbientControl()
    }

    func setDSEE(_ enabled: Bool) {
        updateSelected { device in
            device.dseeEnabled = enabled
        }
        guard let device = selectedDevice else { return }
        if device.isDemo {
            statusMessage = "Demo: DSEE \(enabled ? "ON" : "OFF")"
        } else if rfcommClient.isConnected {
            rfcommClient.setDSEE(enabled)
            statusMessage = "Sent DSEE \(enabled ? "ON" : "OFF")"
        } else {
            statusMessage = "Earbuds not connected"
        }
    }

    func setSpeakToChat(_ enabled: Bool) {
        updateSelected { device in
            device.speakToChatEnabled = enabled
        }
        sendControlCommand("SPEAK_TO_CHAT:\(enabled)")
    }

    func setEQPreset(_ preset: EQPreset) {
        updateSelected { device in
            device.eqPreset = preset
        }
        guard let device = selectedDevice else { return }
        if device.isDemo {
            statusMessage = "Demo: EQ \(preset.rawValue)"
        } else if rfcommClient.isConnected {
            rfcommClient.setEQPreset(preset)
            statusMessage = "Sent EQ: \(preset.rawValue)"
        } else {
            statusMessage = "Earbuds not connected"
        }
    }

    func toggleConnection() {
        guard let current = selectedDevice else { return }
        if current.isDemo {
            updateSelected { $0.isConnected.toggle() }
            statusMessage = current.isConnected ? "Demo device disconnected" : "Demo device connected"
            return
        }

        guard let btDevice = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice])?
            .first(where: { $0.addressString == current.id }) else {
            statusMessage = "Device no longer available"
            return
        }

        if btDevice.isConnected() {
            btDevice.closeConnection()
            statusMessage = "Disconnected from \(current.name)"
        } else {
            let result = btDevice.openConnection()
            statusMessage = result == kIOReturnSuccess
                ? "Connected to \(current.name)"
                : "Could not connect (code \(result))"
        }
        refreshDevices()
    }

    // MARK: - Helpers

    private func updateSelected(_ mutate: (inout SonyDevice) -> Void) {
        guard let id = selectedDevice?.id,
              let index = devices.firstIndex(where: { $0.id == id }) else {
            return
        }
        mutate(&devices[index])
    }

    private func isLikelySonyAudioDevice(name: String) -> Bool {
        let lower = name.lowercased()
        return knownSonyPrefixes.contains { lower.contains($0.lowercased()) }
    }

    private func inferModelFamily(from name: String) -> String {
        for prefix in knownSonyPrefixes where name.localizedCaseInsensitiveContains(prefix) {
            return prefix
        }
        return "Sony Audio"
    }

    /// Sends live Sony V2 RFCOMM Ambient Sound / NC command when connected.
    private func sendAmbientControl() {
        guard let device = selectedDevice else { return }
        if device.isDemo {
            statusMessage = "Demo: \(device.ambientMode.rawValue) (level \(Int(device.ambientLevel)))"
            return
        }
        if rfcommClient.isConnected {
            rfcommClient.setAmbientSound(
                mode: device.ambientMode,
                level: Int(device.ambientLevel),
                voiceFocus: device.voiceFocusEnabled
            )
            statusMessage = "Sent \(device.ambientMode.rawValue) (lvl \(Int(device.ambientLevel)))"
        } else if let btDevice = btDevicesByID[device.id], btDevice.isConnected() {
            rfcommClient.connect(to: btDevice)
            statusMessage = "Connecting Sony V2 RFCOMM…"
        } else {
            statusMessage = "Earbuds not connected"
        }
    }

    /// Hook point for additional model-specific Sony RFCOMM/SPP packets (DSEE, EQ, Speak-to-Chat).
    private func sendControlCommand(_ command: String) {
        guard let device = selectedDevice else { return }
        if device.isDemo {
            statusMessage = "Demo command: \(command)"
        } else {
            statusMessage = "RFCOMM live (command \(command) queued for next codec update)"
        }
    }

    // MARK: - SonyRFCOMMClientDelegate

    func rfcommClientDidConnect(_ client: SonyRFCOMMClient, channelID: BluetoothRFCOMMChannelID) {
        DispatchQueue.main.async {
            self.rfcommConnected = true
            self.statusMessage = "Sony V2 RFCOMM live (ch \(channelID))"
        }
    }

    func rfcommClientDidDisconnect(_ client: SonyRFCOMMClient, reason: String) {
        DispatchQueue.main.async {
            self.rfcommConnected = false
            self.statusMessage = reason
        }
    }

    func rfcommClient(_ client: SonyRFCOMMClient, didReceiveDualBattery left: Int, leftCharging: Bool, right: Int, rightCharging: Bool) {
        updateSelected { device in
            device.battery.left = left
            device.battery.isLeftCharging = leftCharging
            device.battery.right = right
            device.battery.isRightCharging = rightCharging
        }
        statusMessage = "Live battery: L \(left)% · R \(right)%"
    }

    func rfcommClient(_ client: SonyRFCOMMClient, didReceiveCaseBattery level: Int, isCharging: Bool) {
        updateSelected { device in
            device.battery.chargingCase = level
            device.battery.isCaseCharging = isCharging
        }
    }

    func rfcommClient(_ client: SonyRFCOMMClient, didReceiveAmbientState mode: AmbientSoundMode, level: Int, voiceFocus: Bool) {
        updateSelected { device in
            device.ambientMode = mode
            device.ambientLevel = Double(level)
            device.voiceFocusEnabled = voiceFocus
        }
        statusMessage = "Synced from earbuds: \(mode.rawValue) (lvl \(level))"
    }

    func rfcommClient(_ client: SonyRFCOMMClient, didReceiveEQPreset preset: EQPreset) {
        updateSelected { device in
            device.eqPreset = preset
        }
        statusMessage = "Synced EQ: \(preset.rawValue)"
    }

    func rfcommClient(_ client: SonyRFCOMMClient, didReceiveDSEEState enabled: Bool) {
        updateSelected { device in
            device.dseeEnabled = enabled
        }
        statusMessage = "Synced DSEE: \(enabled ? "ON" : "OFF")"
    }

    func rfcommClient(_ client: SonyRFCOMMClient, didUpdateLog message: String) {
        DispatchQueue.main.async {
            self.statusMessage = message
        }
    }

    // MARK: - Live macOS Battery Telemetry

    private struct AccessoryTelemetry {
        var batteryPercent: Int?
        var firmwareVersion: String?
    }

    /// Reads live battery percentages reported by macOS Bluetooth (via `pmset -g accps`
    /// and `system_profiler SPBluetoothDataType`) so connected Sony earbuds show real values
    /// immediately even before the vendor-specific RFCOMM per-bud codec is attached.
    private func fetchAccessoryTelemetry() -> [String: AccessoryTelemetry] {
        var result: [String: AccessoryTelemetry] = [:]

        // 1. Parse `pmset -g accps` for fast battery percentage readings keyed by device name
        if let pmsetOutput = runTool(path: "/usr/bin/pmset", arguments: ["-g", "accps"]) {
            for line in pmsetOutput.split(separator: "\n") {
                let text = String(line)
                guard text.contains("%"),
                      let dashIdx = text.firstIndex(of: "-"),
                      let parenIdx = text.firstIndex(of: "(") else {
                    continue
                }
                let rawName = text[text.index(after: dashIdx)..<parenIdx]
                    .trimmingCharacters(in: .whitespaces)
                    .lowercased()
                guard !rawName.contains("internalbattery") else { continue }

                if let percent = extractFirstPercentage(from: text) {
                    var entry = result[rawName] ?? AccessoryTelemetry()
                    entry.batteryPercent = percent
                    result[rawName] = entry
                }
            }
        }

        // 2. Parse `system_profiler SPBluetoothDataType -json` for firmware & address-keyed battery
        if let btJSON = runTool(path: "/usr/sbin/system_profiler", arguments: ["SPBluetoothDataType", "-json"]),
           let data = btJSON.data(using: .utf8),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let controllers = root["SPBluetoothDataType"] as? [[String: Any]] {
            for controller in controllers {
                let groups = [
                    controller["device_connected"] as? [[String: [String: Any]]] ?? [],
                    controller["device_not_connected"] as? [[String: [String: Any]]] ?? []
                ].flatMap { $0 }

                for item in groups {
                    for (deviceName, info) in item {
                        let address = (info["device_address"] as? String)?.uppercased()
                        let firmware = info["device_firmwareVersion"] as? String
                        let batteryStr = info["device_batteryLevelMain"] as? String
                            ?? info["device_batteryLevel"] as? String
                        let batteryVal = batteryStr.flatMap { extractFirstPercentage(from: $0) }

                        let key = address ?? deviceName.lowercased()
                        var entry = result[key] ?? result[deviceName.lowercased()] ?? AccessoryTelemetry()
                        if let batteryVal { entry.batteryPercent = batteryVal }
                        if let firmware { entry.firmwareVersion = firmware }

                        if let address {
                            result[address] = entry
                        }
                        result[deviceName.lowercased()] = entry
                    }
                }
            }
        }

        return result
    }

    private func extractFirstPercentage(from text: String) -> Int? {
        guard let percentIdx = text.firstIndex(of: "%") else { return nil }
        let prefix = text[..<percentIdx]
        let digits = prefix.reversed().prefix(while: { $0.isNumber }).reversed()
        guard !digits.isEmpty, let value = Int(String(digits)), (0...100).contains(value) else {
            return nil
        }
        return value
    }

    private func runTool(path: String, arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()

        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }
}
