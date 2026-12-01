import AVFoundation
import SwiftUI

@main
struct AyMusicApp: App {
    /// The page to show:
    /// - Spotify's embedded player for one track:
    ///   https://open.spotify.com/embed/track/629DixmZGHc7ILtEntuiWE
    /// - Spotify's web player, which is also where to sign in:
    ///   https://accounts.spotify.com/login?continue=https%3A%2F%2Fopen.spotify.com%2F
    /// - YouTube, sound only: https://m.youtube.com/watch?v=YvZ47rREvms
    private let startURL = URL(string: "https://m.youtube.com/watch?v=YvZ47rREvms")!

    var body: some Scene {
        WindowGroup {
            WebView(url: startURL)
                .ignoresSafeArea()
                .onAppear(perform: streamAudio)
        }
    }

    /// Declares this app as one that streams audio, together with the `audio`
    /// background mode in Info.plist. watchOS then allows WebSockets. Called once
    /// the app is on screen, as watchOS may ask which headphones to use.
    private func streamAudio() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, policy: .longFormAudio)
        session.activate(options: []) { _, _ in }
    }
}
