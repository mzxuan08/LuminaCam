import SwiftUI

@main
struct LuminaCamApp: App {
    var body: some Scene {
        WindowGroup {
            CameraView()
                .tint(.filmYellow)
                .preferredColorScheme(.dark)
                .statusBarHidden()
        }
    }
}

extension Color {
    static let filmYellow = Color(red: 1, green: 0.843, blue: 0.29)
    static let graphite = Color(white: 0.055)
}
