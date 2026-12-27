import Foundation

enum AmbientSoundMode: String, CaseIterable, Identifiable {
    case noiseCanceling = "Noise Canceling"
    case ambientSound = "Ambient Sound"
    case off = "Off"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .noiseCanceling: return "ear.trianglebadge.exclamationmark"
        case .ambientSound: return "waveform.circle"
        case .off: return "speaker.wave.2"
        }
    }
}

enum EQPreset: String, CaseIterable, Identifiable {
    case off = "Off"
    case bright = "Bright"
    case excited = "Excited"
    case mellow = "Mellow"
    case relaxed = "Relaxed"
    case vocal = "Vocal"
    case trebleBoost = "Treble Boost"
    case bassBoost = "Bass Boost"
    case speech = "Speech"

    var id: String { rawValue }

    /// Sony V2 MDR protocol `EqPresetId` byte values (`0x56`/`0x57`/`0x58`/`0x59`).
    var protocolID: UInt8 {
        switch self {
        case .off: return 0x00
        case .bright: return 0x10
        case .excited: return 0x11
        case .mellow: return 0x12
        case .relaxed: return 0x13
        case .vocal: return 0x14
        case .trebleBoost: return 0x15
        case .bassBoost: return 0x16
        case .speech: return 0x17
        }
    }

    init?(protocolID: UInt8) {
        guard let match = Self.allCases.first(where: { $0.protocolID == protocolID }) else {
            return nil
        }
        self = match
    }
}

struct BatteryStatus: Equatable {
    var combined: Int?
    var left: Int?
    var right: Int?
    var chargingCase: Int?
    var isLeftCharging: Bool = false
    var isRightCharging: Bool = false
    var isCaseCharging: Bool = false

    static let sample = BatteryStatus(
        combined: 85,
        left: 85,
        right: 82,
        chargingCase: 64,
        isLeftCharging: false,
        isRightCharging: false,
        isCaseCharging: true
    )

    static let unknown = BatteryStatus(combined: nil, left: nil, right: nil, chargingCase: nil)
}

struct SonyDevice: Identifiable, Equatable {
    let id: String // Bluetooth address string
    var name: String
    var modelFamily: String
    var firmwareVersion: String?
    var isConnected: Bool
    var supportsANC: Bool
    var supportsVoiceFocus: Bool
    var supportsSpeakToChat: Bool
    var battery: BatteryStatus
    var ambientMode: AmbientSoundMode = .ambientSound
    var ambientLevel: Double = 10 // 1...20
    var voiceFocusEnabled: Bool = false
    var dseeEnabled: Bool = false
    var speakToChatEnabled: Bool = false
    var eqPreset: EQPreset = .off
    var isDemo: Bool = false

    static let demoDevice = SonyDevice(
        id: "DEMO-WF-C510",
        name: "WF-C510 (Demo)",
        modelFamily: "WF-C510",
        firmwareVersion: "1.1.5",
        isConnected: true,
        supportsANC: false,
        supportsVoiceFocus: true,
        supportsSpeakToChat: false,
        battery: .sample,
        ambientMode: .ambientSound,
        ambientLevel: 12,
        voiceFocusEnabled: false,
        dseeEnabled: true,
        speakToChatEnabled: false,
        eqPreset: .bassBoost,
        isDemo: true
    )
}
