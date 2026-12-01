import Darwin
import SwiftUI

/// The legacy `UIWebView` on watchOS.
///
/// `WKWebView` can also be loaded on the watch, but in the simulator it refused
/// to play MP3 audio, while `UIWebView` played it.
///
/// Neither is part of the public watchOS SDK, so the class is loaded at runtime
/// and driven through the Objective-C runtime. This relies on private API: it
/// can break with any watchOS update and App Review is likely to reject it.
struct WebView: _UIViewRepresentable {
    let url: URL
    let textInput: WebTextInput
    /// See `setDRM`.
    let allowsDRM: Bool

    /// The web view does not retain its delegate.
    private static let tapFix = TapFix()

    private static let webViewClass: NSObject.Type? = {
        dlopen("/System/Library/PrivateFrameworks/WebKitLegacy.framework/WebKitLegacy", RTLD_NOW)
        KeyboardLayoutFix.install()
        #if !targetEnvironment(simulator)
        SessionURLProtocol.install()
        #endif
        return NSClassFromString("UIWebView") as? NSObject.Type
    }()

    static var isAvailable: Bool { webViewClass != nil }

    /// Sites decide which version to serve from this, so claim to be Safari on a Mac.
    static let desktopUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 "
        + "(KHTML, like Gecko) Version/27.2 Safari/605.1.15"

    func makeUIView(context: Context) -> NSObject {
        Self.setDRM(enabled: allowsDRM)
        Self.enableWebSocket()
        // Only created after `isAvailable` has been checked.
        let webView = Self.webViewClass!.init()
        Self.setDesktopUserAgent(of: webView)
        webView.setValue(false, forKey: "mediaPlaybackRequiresUserAction")
        webView.setValue(true, forKey: "allowsInlineMediaPlayback")
        webView.setValue(Self.tapFix, forKey: "delegate")
        let request = URLRequest(url: url) as NSURLRequest
        _ = webView.perform(NSSelectorFromString("loadRequest:"), with: request)
        // The bridge waits for the page's script on the main thread, so a busy
        // page freezes the app. Embeds have no text fields: leave them alone.
        if !url.path.hasPrefix("/embed/") {
            textInput.attach(to: webView)
        }
        return webView
    }

    func updateUIView(_ webView: NSObject, context: Context) {}

    /// On a real watch `UIWebView` ignores the user agent in the defaults and
    /// says it is an iPhone, so it is set on the engine's `WebView` inside.
    private static func setDesktopUserAgent(of webView: NSObject) {
        guard webView.responds(to: NSSelectorFromString("_documentView")),
              let documentView = webView.value(forKey: "documentView") as? NSObject,
              documentView.responds(to: NSSelectorFromString("webView")),
              let engine = documentView.value(forKey: "webView") as? NSObject,
              engine.responds(to: NSSelectorFromString("setCustomUserAgent:"))
        else { return }
        engine.setValue(desktopUserAgent, forKey: "customUserAgent")
    }

    /// `WebSocket` is off by default on watchOS. Connections also need the audio
    /// session from `AudioStreaming` to be active.
    private static func enableWebSocket() {
        let key = "WebKitWebSocketEnabled"
        UserDefaults.standard.set(true, forKey: key)
        let selector = NSSelectorFromString("_setBoolValue:forKey:")
        guard let cls: AnyObject = NSClassFromString("WebPreferences"),
              let preferences = cls.perform(NSSelectorFromString("standardPreferences"))?
                  .takeUnretainedValue() as? NSObject,
              preferences.responds(to: selector)
        else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Bool, NSString) -> Void
        unsafeBitCast(preferences.method(for: selector), to: Setter.self)(preferences, selector, true, key as NSString)
    }

    /// Whether pages are offered encrypted media (DRM).
    ///
    /// On a real watch, signed out, Spotify's embedded player did nothing on Play
    /// when DRM was offered, and played the preview clip without it. Must be set
    /// before the web view is created, and is remembered between launches.
    private static func setDRM(enabled: Bool) {
        guard let cls: AnyObject = NSClassFromString("WebPreferences"),
              let preferences = cls.perform(NSSelectorFromString("standardPreferences"))?
                  .takeUnretainedValue() as? NSObject
        else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
        for name in ["setEncryptedMediaAPIEnabled:", "setLegacyEncryptedMediaAPIEnabled:"] {
            let selector = NSSelectorFromString(name)
            guard preferences.responds(to: selector) else { continue }
            unsafeBitCast(preferences.method(for: selector), to: Setter.self)(preferences, selector, enabled)
        }
    }
}
