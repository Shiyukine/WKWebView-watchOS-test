import SwiftUI

@main
struct AyMusicApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .onAppear { AudioStreaming.activate() }
        }
    }
}
