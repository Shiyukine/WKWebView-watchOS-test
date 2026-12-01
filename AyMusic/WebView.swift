import Darwin
import SwiftUI

/// A `WKWebView` on watchOS, set up for Spotify and YouTube.
///
/// WebKit is not part of the public watchOS SDK, so its classes are loaded at
/// runtime and driven through the Objective-C runtime. This relies on private
/// API: it can break with any watchOS update and App Review is likely to reject
/// it.
struct WebView: _UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> NSObject {
        let webView = Self.makeWebView()
        webView.setValue(userAgent, forKey: "customUserAgent")
        Self.enableFeatures(of: webView)
        for script in scripts {
            Self.addScript(script, to: webView)
        }
        _ = webView.perform(NSSelectorFromString("loadRequest:"), with: URLRequest(url: url) as NSURLRequest)
        // Deferred: the side insets are only added once the view is on screen.
        DispatchQueue.main.async { Self.removeSideInsets(from: webView) }
        return webView
    }

    func updateUIView(_ webView: NSObject, context: Context) {}

    // MARK: - Per site

    private var isSpotify: Bool { url.host?.hasSuffix("spotify.com") == true }
    private var isYouTube: Bool { url.host?.hasSuffix("youtube.com") == true }

    private var userAgent: String {
        // Spotify's embed gives Safari and mobile browsers only a preview clip.
        if isSpotify && url.path.hasPrefix("/embed/") {
            return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/142.0.0.0 Safari/537.36"
        }
        // YouTube's desktop site needs Media Source Extensions, which the watch
        // lacks. An iPhone is served streams that play without them.
        if isYouTube {
            return "Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.0 Mobile/15E148 Safari/604.1"
        }
        // Safari on a Mac, for desktop versions.
        return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.2 Safari/605.1.15"
    }

    private var scripts: [String] {
        var scripts = [PageScripts.reportOnline]
        if isYouTube { scripts += [PageScripts.hideVideo, PageScripts.stayVisible] }
        if isSpotify { scripts.append(PageScripts.keepAlive) }
        return scripts
    }

    // MARK: - WebKit

    /// Lets `play()` work without a tap. Spotify calls it only after fetching
    /// the track, too late to count as one. This can only be set on the
    /// configuration, before the web view exists.
    private static func makeWebView() -> NSObject {
        dlopen("/System/Library/Frameworks/WebKit.framework/WebKit", RTLD_NOW)
        let viewClass: AnyObject = NSClassFromString("WKWebView")!
        let configuration = (NSClassFromString("WKWebViewConfiguration") as! NSObject.Type).init()
        // 0 is `WKAudiovisualMediaTypes` none.
        configuration.setValue(0, forKey: "mediaTypesRequiringUserActionForPlayback")
        configuration.setValue(true, forKey: "allowsInlineMediaPlayback")
        let allocated = viewClass.perform(NSSelectorFromString("alloc"))!.takeUnretainedValue()
        let selector = NSSelectorFromString("initWithFrame:configuration:")
        typealias Initializer = @convention(c) (AnyObject, Selector, CGRect, AnyObject) -> Unmanaged<AnyObject>
        let initialize = unsafeBitCast(allocated.method(for: selector), to: Initializer.self)
        return initialize(allocated, selector, .zero, configuration).takeRetainedValue() as! NSObject
    }

    /// Turns on what watchOS has off. Without `AVFoundationEnabled` no audio
    /// format plays. Spotify needs WebSockets, whose connections also need the
    /// audio session from `AyMusicApp` to be active.
    private static func enableFeatures(of webView: NSObject) {
        guard let preferences = webView.value(forKeyPath: "configuration.preferences") as? NSObject,
              let preferencesClass: AnyObject = NSClassFromString("WKPreferences"),
              let features = preferencesClass.perform(NSSelectorFromString("_features"))?
                  .takeUnretainedValue() as? [NSObject]
        else { return }
        let wanted = ["AVFoundationEnabled", "WebSocketEnabled"]
        let selector = NSSelectorFromString("_setEnabled:forFeature:")
        typealias Setter = @convention(c) (AnyObject, Selector, Bool, AnyObject) -> Void
        let set = unsafeBitCast(preferences.method(for: selector), to: Setter.self)
        for feature in features {
            if let key = feature.value(forKey: "key") as? String, wanted.contains(key) {
                set(preferences, selector, true, feature)
            }
        }
    }

    /// Runs `source` in each page before the page's own scripts.
    private static func addScript(_ source: String, to webView: NSObject) {
        guard let controller = webView.value(forKeyPath: "configuration.userContentController") as? NSObject,
              let scriptClass: AnyObject = NSClassFromString("WKUserScript"),
              let allocated = scriptClass.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue()
        else { return }
        let selector = NSSelectorFromString("initWithSource:injectionTime:forMainFrameOnly:")
        typealias Initializer = @convention(c) (AnyObject, Selector, NSString, Int, Bool) -> Unmanaged<AnyObject>
        let initialize = unsafeBitCast(allocated.method(for: selector), to: Initializer.self)
        // 0 is `WKUserScriptInjectionTime.atDocumentStart`.
        let script = initialize(allocated, selector, source as NSString, 0, true).takeRetainedValue()
        _ = controller.perform(NSSelectorFromString("addUserScript:"), with: script)
    }

    /// WebKit insets the page by 15 points on each side, which pushes its right
    /// edge off screen. The vertical safe area is handled separately and stays.
    private static func removeSideInsets(from webView: NSObject) {
        guard let scrollView = webView.value(forKey: "scrollView") as? NSObject,
              let inset = scrollView.value(forKey: "contentInset") as? NSValue
        else { return }
        // `UIEdgeInsets` is not public on watchOS, so a zero value is built from
        // its type encoding. 32 bytes covers four `CGFloat`s on every watch.
        let zero = [UInt8](repeating: 0, count: 32)
        let noInset = zero.withUnsafeBytes {
            NSValue(bytes: $0.baseAddress!, objCType: inset.objCType)
        }
        scrollView.setValue(noInset, forKey: "contentInset")
    }
}
