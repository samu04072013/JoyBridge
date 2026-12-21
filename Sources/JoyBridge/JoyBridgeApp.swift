import SwiftUI

@main
struct JoyBridgeApp: App {
    @StateObject private var bluetooth = JoyConBluetoothManager()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(bluetooth)
                .preferredColorScheme(.dark)
        }
    }
}
