import Darwin
import SwiftUI

/// A `WKWebView` on watchOS. Private API, as `WebView` (`UIWebView`).
///
/// watchOS turns several WebKit features off by default, see `configure`. With
/// them on, a Series 12 plays MP3 in an `<audio>` element. Media Source
/// Extensions stay missing.
struct ModernWebView: _UIViewRepresentable {
    let url: URL
    let allowsDRM: Bool
    /// A page to show instead of loading `url`, which then only sets its origin.
    var html: String?
    /// Whether Spotify's pages play silence while idle, see `KeepAlive`.
    var keepsAlive = false

    private static let webViewClass: NSObject.Type? = {
        dlopen("/System/Library/Frameworks/WebKit.framework/WebKit", RTLD_NOW)
        return NSClassFromString("WKWebView") as? NSObject.Type
    }()

    static var isAvailable: Bool { webViewClass != nil }

    func makeUIView(context: Context) -> NSObject {
        // Only created after `isAvailable` has been checked.
        let webView = Self.makeWebView()
        let isSpotify = url.host?.hasSuffix("spotify.com") == true
        let isYouTube = url.host?.hasSuffix("youtube.com") == true
        let isSpotifyEmbed = isSpotify && url.path.hasPrefix("/embed/")
        let userAgent = isSpotifyEmbed ? Self.chromeUserAgent
            : isYouTube ? Self.iPhoneUserAgent : WebView.desktopUserAgent
        webView.setValue(userAgent, forKey: "customUserAgent")
        configure(webView)
        #if DEBUG
        allowInspection(of: webView)
        logRequests(of: webView)
        // First, so that the other scripts' output is forwarded too.
        forwardConsole(of: webView)
        #endif
        // The web player needs these as much as the embed, also when it is
        // reached from the sign-in page.
        if isSpotify || isYouTube {
            addScript(Self.playOnLoad, to: webView)
            addScript(Self.reportOnline, to: webView)
        }
        // Without it, starting a video crashes the app.
        if isYouTube {
            addScript(WatchVideo.script, to: webView)
        }
        if isSpotify && keepsAlive {
            addScript(KeepAlive.script, to: webView)
        }
        let request = URLRequest(url: url) as NSURLRequest
        copySpotifyCookies(to: webView) {
            if let html {
                _ = webView.perform(NSSelectorFromString("loadHTMLString:baseURL:"),
                                    with: html as NSString, with: url as NSURL)
            } else {
                _ = webView.perform(NSSelectorFromString("loadRequest:"), with: request)
            }
        }
        // Deferred: the side insets are only added once the view is on screen.
        DispatchQueue.main.async { Self.removeSideInsets(from: webView) }
        return webView
    }

    func updateUIView(_ webView: NSObject, context: Context) {}

    /// Spotify's embed gives Safari and mobile browsers only a preview clip of a
    /// track, so it is told this is Chrome on a Mac.
    private static let chromeUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/142.0.0.0 Safari/537.36"

    /// YouTube's desktop site needs Media Source Extensions, which the watch
    /// lacks. An iPhone is served streams that play without them.
    private static let iPhoneUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.0 Mobile/15E148 Safari/604.1"

    /// Lets `play()` work without a tap. Spotify calls it only after fetching
    /// the track, too late to count as one, and is then refused. This can only
    /// be set on the configuration, before the web view exists.
    private static func makeWebView() -> NSObject {
        let selector = NSSelectorFromString("initWithFrame:configuration:")
        guard let configurationClass = NSClassFromString("WKWebViewConfiguration") as? NSObject.Type,
              let viewClass: AnyObject = webViewClass,
              let allocated = viewClass.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue(),
              allocated.responds(to: selector)
        else { return webViewClass!.init() }
        let configuration = configurationClass.init()
        // 0 is `WKAudiovisualMediaTypes` none.
        configuration.setValue(0, forKey: "mediaTypesRequiringUserActionForPlayback")
        configuration.setValue(true, forKey: "allowsInlineMediaPlayback")
        typealias Initializer = @convention(c) (AnyObject, Selector, CGRect, AnyObject) -> Unmanaged<AnyObject>
        let initialize = unsafeBitCast(allocated.method(for: selector), to: Initializer.self)
        return initialize(allocated, selector, .zero, configuration).takeRetainedValue() as! NSObject
    }

    private func configure(_ webView: NSObject) {
        guard let preferences = webView.value(forKeyPath: "configuration.preferences") as? NSObject,
              let preferencesClass: AnyObject = NSClassFromString("WKPreferences"),
              let features = preferencesClass.perform(NSSelectorFromString("_features"))?
                  .takeUnretainedValue() as? [NSObject]
        else { return }
        let wanted = [
            // Off by default on watchOS, and without it no audio format plays.
            "AVFoundationEnabled": true,
            "MediaDataLoadsAutomatically": true,
            "MediaPreloadingEnabled": true,
            "AllowsInlineMediaPlayback": true,
            "RequiresUserGestureForAudioPlayback": false,
            // Off by default on watchOS. Connections also need the audio session
            // from `AudioStreaming` to be active.
            "WebSocketEnabled": true,
            "MediaSourceEnabled": true,
            "ManagedMediaSourceEnabled": true,
            "EncryptedMediaAPIEnabled": allowsDRM,
            "LegacyEncryptedMediaAPIEnabled": allowsDRM,
        ]
        let selector = NSSelectorFromString("_setEnabled:forFeature:")
        typealias Setter = @convention(c) (AnyObject, Selector, Bool, AnyObject) -> Void
        let set = unsafeBitCast(preferences.method(for: selector), to: Setter.self)
        for feature in features {
            if let key = feature.value(forKey: "key") as? String, let enabled = wanted[key] {
                set(preferences, selector, enabled, feature)
            }
        }
    }

    /// On a real watch `load()` alone fetches nothing, and Spotify's embed
    /// waits for the data before it calls `play()`, so Play appears dead.
    private static let playOnLoad = #"""
    (function () {
        var load = HTMLMediaElement.prototype.load;
        HTMLMediaElement.prototype.load = function () {
            var media = this;
            load.apply(media, arguments);
            // Not at once: `play()` in the same turn as `load()` also fetched nothing.
            setTimeout(function () {
                if (media.src && media.readyState === 0) media.play().catch(function () {});
            }, 1000);
        };
    })();
    """#

    /// Turns on every switch for Safari's Web Inspector found on the web view.
    /// Whether Safari lists the app also depends on the system, not only on these.
    private func allowInspection(of webView: NSObject) {
        let preferences = webView.value(forKeyPath: "configuration.preferences") as? NSObject
        let switches: [(NSObject?, String)] = [
            (webView, "setInspectable:"),
            (webView, "_setAllowsRemoteInspection:"),
            (preferences, "_setDeveloperExtrasEnabled:"),
        ]
        typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
        for (object, name) in switches {
            let selector = NSSelectorFromString(name)
            let found = object?.responds(to: selector) == true
            if let object, found {
                unsafeBitCast(object.method(for: selector), to: Setter.self)(object, selector, true)
            }
            print("[inspect]", name, found ? "on" : "not available")
        }
        fflush(stdout)
    }

    private func logRequests(of webView: NSObject) {
        let selector = NSSelectorFromString("_setResourceLoadDelegate:")
        guard webView.responds(to: selector) else { return print("[url] request logging not available") }
        _ = webView.perform(selector, with: WebRequestLog.shared)
    }

    private func forwardConsole(of webView: NSObject) {
        guard let controller = webView.value(forKeyPath: "configuration.userContentController") as? NSObject
        else { return }
        _ = controller.perform(NSSelectorFromString("addScriptMessageHandler:name:"),
                               with: WebConsole.shared, with: WebConsole.name)
        addScript(WebConsole.script, to: webView, mainFrameOnly: false)
    }

    /// A real watch tells pages they are offline although requests get through,
    /// and Spotify's web player then never opens its WebSocket: no last track,
    /// and Play does nothing.
    private static let reportOnline = #"""
    Object.defineProperty(Navigator.prototype, 'onLine', { configurable: true, get: function () { return true; } });
    window.addEventListener('offline', function (event) { event.stopImmediatePropagation(); }, true);
    """#

    /// Runs `source` in each page before the page's own scripts.
    private func addScript(_ source: String, to webView: NSObject, mainFrameOnly: Bool = true) {
        guard let controller = webView.value(forKeyPath: "configuration.userContentController") as? NSObject,
              let scriptClass: AnyObject = NSClassFromString("WKUserScript"),
              let allocated = scriptClass.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue()
        else { return }
        let selector = NSSelectorFromString("initWithSource:injectionTime:forMainFrameOnly:")
        typealias Initializer = @convention(c) (AnyObject, Selector, NSString, Int, Bool) -> Unmanaged<AnyObject>
        let initialize = unsafeBitCast(allocated.method(for: selector), to: Initializer.self)
        // 0 is `WKUserScriptInjectionTime.atDocumentStart`.
        let script = initialize(allocated, selector, source as NSString, 0, mainFrameOnly).takeRetainedValue()
        _ = controller.perform(NSSelectorFromString("addUserScript:"), with: script)
    }

    /// `WKWebView` keeps its own cookies. Copying Spotify's from the ones
    /// `WebView` uses keeps this app's sign-in.
    private func copySpotifyCookies(to webView: NSObject, then done: @escaping () -> Void) {
        let cookies = (HTTPCookieStorage.shared.cookies ?? []).filter { $0.domain.hasSuffix("spotify.com") }
        guard let store = webView.value(forKeyPath: "configuration.websiteDataStore.httpCookieStore") as? NSObject
        else { return done() }
        let group = DispatchGroup()
        for cookie in cookies {
            group.enter()
            let completion: @convention(block) () -> Void = { group.leave() }
            _ = store.perform(NSSelectorFromString("setCookie:completionHandler:"), with: cookie, with: completion)
        }
        group.notify(queue: .main, execute: done)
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
