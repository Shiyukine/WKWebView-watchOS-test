import SwiftUI

struct ContentView: View {
    /// YouTube. For Spotify, use its embedded player,
    /// https://open.spotify.com/embed/track/629DixmZGHc7ILtEntuiWE, or its web
    /// player, which is also where to sign in:
    /// https://accounts.spotify.com/login?continue=https%3A%2F%2Fopen.spotify.com%2F
    private let startURL = URL(string: "https://open.spotify.com/embed/track/629DixmZGHc7ILtEntuiWE")!

    /// Whether pages are offered DRM. Full tracks need it on a real watch, in
    /// the web player and in the embed.
    private let allowsDRM = true

    /// Plays silence while nothing else plays, so the web player stays
    /// connected, see `KeepAlive`. Uses more battery.
    private let keepsConnectionAlive = true

    /// `WKWebView` instead of `UIWebView`, see `ModernWebView`.
    private let useWKWebView = true

    /// Shows the Shaka Player DRM test (`ShakaTest`) instead of `startURL`.
    private let runsShakaTest = false

    @State private var textInput = WebTextInput()

    var body: some View {
        if runsShakaTest && ModernWebView.isAvailable {
            ModernWebView(url: ShakaTest.baseURL, allowsDRM: true, html: ShakaTest.html)
                .ignoresSafeArea()
        } else if useWKWebView && ModernWebView.isAvailable {
            ModernWebView(url: startURL, allowsDRM: allowsDRM, keepsAlive: keepsConnectionAlive)
                .ignoresSafeArea()
        } else if WebView.isAvailable {
            WebView(url: startURL, textInput: textInput, allowsDRM: allowsDRM)
                .ignoresSafeArea()
                .sheet(item: $textInput.field) { field in
                    TextEntryView(field: field, onDone: textInput.commit)
                }
        } else {
            Text("WebKit could not be loaded on this watch.")
        }
    }
}
