import SwiftUI

@main
struct SonicLlaveApp: App {
    @StateObject private var llave = LlaveBluetooth()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(llave)
        }
    }
}
