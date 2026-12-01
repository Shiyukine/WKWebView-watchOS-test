import AVFoundation

/// Declares this app as one that streams audio, together with the `audio`
/// background mode in Info.plist.
enum AudioStreaming {
    /// Call once the app is on screen: watchOS may ask which headphones to use.
    static func activate(then done: @escaping (Bool, Error?) -> Void = { _, _ in }) {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, policy: .longFormAudio)
        } catch {
            useSpeaker()
            return done(false, error)
        }
        session.activate(options: []) { activated, error in
            // Without headphones, still allow ordinary playback.
            if !activated { useSpeaker() }
            done(activated, error)
        }
    }

    private static func useSpeaker() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, policy: .default)
        try? session.setActive(true)
    }
}
