import Foundation
import IOBluetooth

/// Callback events emitted by the Sony V2 RFCOMM protocol client.
protocol SonyRFCOMMClientDelegate: AnyObject {
    func rfcommClientDidConnect(_ client: SonyRFCOMMClient, channelID: BluetoothRFCOMMChannelID)
    func rfcommClientDidDisconnect(_ client: SonyRFCOMMClient, reason: String)
    func rfcommClient(_ client: SonyRFCOMMClient, didReceiveDualBattery left: Int, leftCharging: Bool, right: Int, rightCharging: Bool)
    func rfcommClient(_ client: SonyRFCOMMClient, didReceiveCaseBattery level: Int, isCharging: Bool)
    func rfcommClient(_ client: SonyRFCOMMClient, didReceiveAmbientState mode: AmbientSoundMode, level: Int, voiceFocus: Bool)
    func rfcommClient(_ client: SonyRFCOMMClient, didReceiveEQPreset preset: EQPreset)
    func rfcommClient(_ client: SonyRFCOMMClient, didReceiveDSEEState enabled: Bool)
    func rfcommClient(_ client: SonyRFCOMMClient, didUpdateLog message: String)
}

/// Implements Sony's V2 MDR Bluetooth RFCOMM protocol (UUID `956C7B26-D49A-4BA8-B03F-B17D393CB6E2`)
/// using macOS `IOBluetooth` for bidirectional battery telemetry and Ambient Sound / NC control.
final class SonyRFCOMMClient: NSObject, IOBluetoothRFCOMMChannelDelegate {
    static let sonyV2UUIDBytes: [UInt8] = [
        0x95, 0x6C, 0x7B, 0x26, 0xD4, 0x9A, 0x4B, 0xA8,
        0xB0, 0x3F, 0xB1, 0x7D, 0x39, 0x3C, 0xB6, 0xE2
    ]

    private static let startByte: UInt8 = 0x3E
    private static let endByte: UInt8 = 0x3C
    private static let escapeByte: UInt8 = 0x3D
    private static let dataTypeACK: UInt8 = 0x01
    private static let dataTypeMDR: UInt8 = 0x0C
    private static let dataTypeMDR2: UInt8 = 0x0E

    weak var delegate: SonyRFCOMMClientDelegate?

    private var device: IOBluetoothDevice?
    private var channel: IOBluetoothRFCOMMChannel?
    private var rxBuffer: [UInt8] = []
    private var txSeq: UInt8 = 0
    private var txQueue: [[UInt8]] = []
    private var waitingForAck = false
    private var ackTimeoutWorkItem: DispatchWorkItem?
    private var syncTimer: Timer?
    private(set) var isConnected = false
    private(set) var connectedAddress: String?

    // MARK: - Connection Management

    func connect(to btDevice: IOBluetoothDevice) {
        let address = btDevice.addressString ?? ""
        if isConnected && connectedAddress == address {
            return
        }
        disconnect()

        self.device = btDevice
        self.connectedAddress = address
        self.txSeq = 0
        self.txQueue.removeAll()
        self.rxBuffer.removeAll()
        self.waitingForAck = false

        guard let channelID = discoverSonyV2ChannelID(on: btDevice) else {
            delegate?.rfcommClient(self, didUpdateLog: "Sony V2 RFCOMM service not found on \(btDevice.name ?? "device")")
            return
        }

        delegate?.rfcommClient(self, didUpdateLog: "Opening Sony V2 RFCOMM channel \(channelID)…")
        var rfcommChannel: IOBluetoothRFCOMMChannel?
        let status = btDevice.openRFCOMMChannelAsync(&rfcommChannel, withChannelID: channelID, delegate: self)
        if status != kIOReturnSuccess {
            delegate?.rfcommClientDidDisconnect(self, reason: "RFCOMM open failed (code \(status))")
        } else {
            self.channel = rfcommChannel
        }
    }

    func disconnect() {
        syncTimer?.invalidate()
        syncTimer = nil
        ackTimeoutWorkItem?.cancel()
        ackTimeoutWorkItem = nil
        waitingForAck = false
        txQueue.removeAll()
        rxBuffer.removeAll()
        if let ch = channel {
            ch.close()
            channel = nil
        }
        let wasConnected = isConnected
        isConnected = false
        connectedAddress = nil
        if wasConnected {
            delegate?.rfcommClientDidDisconnect(self, reason: "Disconnected")
        }
    }

    private func startAutoSync() {
        syncTimer?.invalidate()
        syncTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            guard let self, self.isConnected, !self.waitingForAck, self.txQueue.isEmpty else { return }
            self.enqueueMDR([0x66, 0x17])
        }
    }

    // MARK: - Sony V2 High-Level Queries & Commands

    func requestInitialState() {
        enqueueMDR([0x00, 0x00]) // CONNECT_GET_PROTOCOL_INFO
        enqueueMDR([0x22, 0x01]) // GET_BATTERY_DUAL (Left / Right)
        enqueueMDR([0x22, 0x02]) // GET_BATTERY_CRADLE (Case)
        enqueueMDR([0x66, 0x17]) // NCASM_GET_PARAM (Ambient Sound / NC)
        enqueueMDR([0x56, 0x00]) // EQEBB_GET_PARAM (Preset EQ)
        enqueueMDR([0xE6, 0x01]) // AUDIO_GET_PARAM (DSEE Upscaling)
    }

    func refreshBatteryAndAmbientState() {
        guard isConnected else { return }
        enqueueMDR([0x22, 0x01])
        enqueueMDR([0x22, 0x02])
        enqueueMDR([0x66, 0x17])
        enqueueMDR([0x56, 0x00])
        enqueueMDR([0xE6, 0x01])
    }

    /// Sends Sony V2 `EQEBB_SET_PARAM` (`0x58 0x00`) to switch EQ preset on the earbuds.
    func setEQPreset(_ preset: EQPreset) {
        guard isConnected else { return }
        enqueueMDR([0x58, 0x00, preset.protocolID, 0x00])
    }

    /// Sends Sony V2 `AUDIO_SET_PARAM` (`0xE8 0x01`) to toggle DSEE Upscaling on the earbuds.
    func setDSEE(_ enabled: Bool) {
        guard isConnected else { return }
        enqueueMDR([0xE8, 0x01, enabled ? 0x01 : 0x00])
    }

    /// Sends Sony V2 `NCASM_SET_PARAM` (`0x68 0x17`) to switch Ambient Sound / NC / Off on the earbuds.
    func setAmbientSound(mode: AmbientSoundMode, level: Int, voiceFocus: Bool) {
        guard isConnected else { return }
        let clampedLevel = UInt8(max(1, min(20, level)))
        let focusByte: UInt8 = voiceFocus ? 0x01 : 0x00

        let payload: [UInt8]
        switch mode {
        case .ambientSound:
            // [SET, NCASM_0x17, valueChange=1, enabled=1, ambient=1, voiceFocus, level(1..20)]
            payload = [0x68, 0x17, 0x01, 0x01, 0x01, focusByte, clampedLevel]
        case .noiseCanceling:
            // [SET, NCASM_0x17, valueChange=1, enabled=1, ambient=0, voiceFocus=0, level=0]
            payload = [0x68, 0x17, 0x01, 0x01, 0x00, 0x00, 0x00]
        case .off:
            // [SET, NCASM_0x17, valueChange=1, enabled=0, ambient=0, voiceFocus=0, level=0]
            payload = [0x68, 0x17, 0x01, 0x00, 0x00, 0x00, 0x00]
        }
        enqueueMDR(payload)
    }

    // MARK: - SDP Discovery

    private func discoverSonyV2ChannelID(on btDevice: IOBluetoothDevice) -> BluetoothRFCOMMChannelID? {
        _ = btDevice.performSDPQuery(nil)
        guard let services = btDevice.services as? [IOBluetoothSDPServiceRecord] else {
            return nil
        }

        for record in services {
            var channelID: BluetoothRFCOMMChannelID = 0
            guard record.getRFCOMMChannelID(&channelID) == kIOReturnSuccess else { continue }
            guard let attr = record.getAttributeDataElement(0x0001),
                  let description = attr.description.lowercased() as String? else {
                continue
            }
            // Match UUID bytes 95 6c 7b 26 d4 9a 4b a8 b0 3f b1 7d 39 3c b6 e2
            let compact = description.replacingOccurrences(of: " ", with: "")
            if compact.contains("956c7b26d49a4ba8b03fb17d393cb6e2") {
                return channelID
            }
        }
        return nil
    }

    // MARK: - Stop-and-Wait ARQ Transmission

    private func enqueueMDR(_ payload: [UInt8]) {
        txQueue.append(payload)
        pumpQueue()
    }

    private func pumpQueue() {
        guard isConnected, !waitingForAck, !txQueue.isEmpty, let ch = channel else { return }
        let payload = txQueue.removeFirst()
        let frame = Self.buildFrame(type: Self.dataTypeMDR, seq: txSeq, payload: payload)
        txSeq = 1 - txSeq
        waitingForAck = true

        var bytes = [UInt8](frame)
        let result = ch.writeSync(&bytes, length: UInt16(bytes.count))
        if result != kIOReturnSuccess {
            waitingForAck = false
            delegate?.rfcommClient(self, didUpdateLog: "RFCOMM write failed (code \(result))")
            return
        }

        // Release queue if device doesn't ACK within 1.5s so subsequent commands don't stall
        ackTimeoutWorkItem?.cancel()
        let timeout = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.waitingForAck {
                self.waitingForAck = false
                self.pumpQueue()
            }
        }
        ackTimeoutWorkItem = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: timeout)
    }

    private func sendAck(forIncomingSeq seq: UInt8) {
        guard let ch = channel else { return }
        let ackSeq: UInt8 = 1 - seq
        let frame = Self.buildFrame(type: Self.dataTypeACK, seq: ackSeq, payload: [])
        var bytes = [UInt8](frame)
        _ = ch.writeSync(&bytes, length: UInt16(bytes.count))
    }

    // MARK: - IOBluetoothRFCOMMChannelDelegate

    func rfcommChannelOpenComplete(_ rfcommChannel: IOBluetoothRFCOMMChannel!, status error: IOReturn) {
        guard error == kIOReturnSuccess else {
            isConnected = false
            delegate?.rfcommClientDidDisconnect(self, reason: "RFCOMM open error (\(error))")
            return
        }
        channel = rfcommChannel
        isConnected = true
        let chID = rfcommChannel.getID()
        delegate?.rfcommClientDidConnect(self, channelID: chID)
        requestInitialState()
        startAutoSync()
    }

    func rfcommChannelClosed(_ rfcommChannel: IOBluetoothRFCOMMChannel!) {
        syncTimer?.invalidate()
        syncTimer = nil
        ackTimeoutWorkItem?.cancel()
        waitingForAck = false
        txQueue.removeAll()
        isConnected = false
        channel = nil
        delegate?.rfcommClientDidDisconnect(self, reason: "RFCOMM channel closed")
    }

    func rfcommChannelData(_ rfcommChannel: IOBluetoothRFCOMMChannel!, data dataPointer: UnsafeMutableRawPointer!, length dataLength: Int) {
        let chunk = Array(UnsafeBufferPointer(
            start: dataPointer.assumingMemoryBound(to: UInt8.self),
            count: dataLength
        ))
        rxBuffer.append(contentsOf: chunk)

        while let start = rxBuffer.firstIndex(of: Self.startByte),
              let end = rxBuffer[start...].firstIndex(of: Self.endByte) {
            let rawInner = Array(rxBuffer[(start + 1)..<end])
            rxBuffer.removeSubrange(...end)
            let body = Self.unescapeBytes(rawInner)
            guard body.count >= 7 else { continue }

            let type = body[0]
            let seq = body[1]
            let len = (Int(body[2]) << 24) | (Int(body[3]) << 16) | (Int(body[4]) << 8) | Int(body[5])
            let payloadEnd = min(body.count - 1, 6 + len)
            let payload = payloadEnd >= 6 ? Array(body[6..<payloadEnd]) : []

            if type == Self.dataTypeACK {
                ackTimeoutWorkItem?.cancel()
                waitingForAck = false
                pumpQueue()
                continue
            }

            if type == Self.dataTypeMDR || type == Self.dataTypeMDR2 {
                sendAck(forIncomingSeq: seq)
                handleMDRPayload(payload)
            }
        }
    }

    // MARK: - Sony V2 Payload Decoders

    private func handleMDRPayload(_ payload: [UInt8]) {
        guard payload.count >= 2 else { return }
        let cmd = payload[0]
        let sub = payload[1]

        switch (cmd, sub) {
        // BATTERY_RET_PARAM (0x23) / BATTERY_NTFY_PARAM (0x25) — Dual L/R earbuds
        case (0x23, 0x01), (0x25, 0x01):
            guard payload.count >= 6 else { return }
            let leftLevel = Int(payload[2])
            let leftCharging = payload[3] != 0
            let rightLevel = Int(payload[4])
            let rightCharging = payload[5] != 0
            DispatchQueue.main.async {
                self.delegate?.rfcommClient(
                    self,
                    didReceiveDualBattery: leftLevel,
                    leftCharging: leftCharging,
                    right: rightLevel,
                    rightCharging: rightCharging
                )
            }

        // BATTERY_RET_PARAM (0x23) / BATTERY_NTFY_PARAM (0x25) — Charging case / cradle
        case (0x23, 0x02), (0x25, 0x02):
            guard payload.count >= 4 else { return }
            let caseLevel = Int(payload[2])
            let caseCharging = payload[3] != 0
            DispatchQueue.main.async {
                self.delegate?.rfcommClient(self, didReceiveCaseBattery: caseLevel, isCharging: caseCharging)
            }

        // NCASM_RET_PARAM (0x67) / NCASM_NTFY_PARAM (0x69) — Ambient Sound / NC state (including button presses!)
        case (0x67, 0x17), (0x69, 0x17):
            let enabled: Bool
            let ambient: Bool
            let voiceFocus: Bool
            let level: Int

            if payload.count >= 7 {
                enabled = payload[3] != 0
                ambient = payload[4] != 0
                voiceFocus = payload[5] != 0
                level = max(1, min(20, Int(payload[6])))
            } else if payload.count == 6 {
                enabled = payload[2] != 0
                ambient = payload[3] != 0
                voiceFocus = payload[4] != 0
                level = max(1, min(20, Int(payload[5])))
            } else {
                return
            }

            let mode: AmbientSoundMode
            if !enabled {
                mode = .off
            } else if ambient {
                mode = .ambientSound
            } else {
                mode = .noiseCanceling
            }

            DispatchQueue.main.async {
                self.delegate?.rfcommClient(
                    self,
                    didReceiveAmbientState: mode,
                    level: level,
                    voiceFocus: voiceFocus
                )
            }

        // EQEBB_RET_PARAM (0x57) / EQEBB_NTFY_PARAM (0x59) — Equalizer preset
        case (0x57, 0x00), (0x59, 0x00):
            guard payload.count >= 3 else { return }
            if let preset = EQPreset(protocolID: payload[2]) {
                DispatchQueue.main.async {
                    self.delegate?.rfcommClient(self, didReceiveEQPreset: preset)
                }
            }

        // AUDIO_RET_PARAM (0xE7) / AUDIO_NTFY_PARAM (0xE9) — DSEE Upscaling state
        case (0xE7, 0x01), (0xE9, 0x01):
            guard payload.count >= 3 else { return }
            let enabled = payload[2] != 0
            DispatchQueue.main.async {
                self.delegate?.rfcommClient(self, didReceiveDSEEState: enabled)
            }

        default:
            break
        }
    }

    // MARK: - Framing & Escaping Helpers

    private static func escapeBytes(_ bytes: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count + 8)
        for b in bytes {
            if b == endByte || b == escapeByte || b == startByte {
                out.append(escapeByte)
                out.append(b & 0xEF)
            } else {
                out.append(b)
            }
        }
        return out
    }

    private static func unescapeBytes(_ bytes: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var i = 0
        while i < bytes.count {
            if bytes[i] == escapeByte && i + 1 < bytes.count {
                out.append(bytes[i + 1] | 0x10)
                i += 2
            } else {
                out.append(bytes[i])
                i += 1
            }
        }
        return out
    }

    private static func buildFrame(type: UInt8, seq: UInt8, payload: [UInt8]) -> Data {
        let len = UInt32(payload.count)
        var body: [UInt8] = [
            type,
            seq,
            UInt8((len >> 24) & 0xFF),
            UInt8((len >> 16) & 0xFF),
            UInt8((len >> 8) & 0xFF),
            UInt8(len & 0xFF)
        ]
        body.append(contentsOf: payload)
        let checksum = body.reduce(UInt16(0)) { ($0 + UInt16($1)) & 0xFF }
        body.append(UInt8(checksum))

        var frame: [UInt8] = [startByte]
        frame.append(contentsOf: escapeBytes(body))
        frame.append(endByte)
        return Data(frame)
    }
}
