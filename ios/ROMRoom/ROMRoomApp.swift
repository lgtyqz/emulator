import SwiftUI

@main
struct ROMRoomApp: App {
    @StateObject private var library = GameLibrary()

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environmentObject(library)
                .preferredColorScheme(.dark)
                .tint(RoomTheme.accent)
        }
    }
}

enum RoomTheme {
    static let background = Color(red: 0.035, green: 0.04, blue: 0.055)
    static let panel = Color(red: 0.075, green: 0.08, blue: 0.10)
    static let accent = Color(red: 1, green: 0.48, blue: 0.30)
}
