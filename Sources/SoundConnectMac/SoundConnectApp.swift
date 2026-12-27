import SwiftUI

@main
struct SoundConnectApp: App {
    @StateObject private var bluetoothManager = BluetoothManager()

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(manager: bluetoothManager)
        } label: {
            Label("Sound Connect for Sony", systemImage: menuBarIconName)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(manager: bluetoothManager)
        }
    }

    private var menuBarIconName: String {
        guard let device = bluetoothManager.selectedDevice, device.isConnected else {
            return "earbuds"
        }
        return "earbuds.case.fill"
    }
}
