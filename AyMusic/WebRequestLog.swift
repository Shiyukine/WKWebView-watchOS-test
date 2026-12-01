import Foundation

/// Prints every URL `ModernWebView` loads, each line starting with `[url]`,
/// through WebKit's private `_WKResourceLoadDelegate`. Unlike hooks in the page,
/// it also covers frames, scripts and images. WebSockets are not reported here,
/// `WebConsole` prints those.
///
/// WebKit holds the delegate weakly, hence `shared`.
final class WebRequestLog: NSObject {
    static let shared = WebRequestLog()

    @objc(webView:resourceLoad:didSendRequest:)
    func sent(_ webView: NSObject, load: NSObject, request: NSURLRequest) {
        log(request.httpMethod ?? "GET", request.url)
    }

    @objc(webView:resourceLoad:didReceiveResponse:)
    func received(_ webView: NSObject, load: NSObject, response: URLResponse) {
        guard let http = response as? HTTPURLResponse else { return }
        log("\(http.statusCode)", http.url)
    }

    @objc(webView:resourceLoad:didCompleteWithError:response:)
    func completed(_ webView: NSObject, load: NSObject, error: NSError?, response: URLResponse?) {
        guard let error else { return }
        log("FAILED (\(error.localizedDescription))", load.value(forKey: "originalURL") as? URL)
    }

    private func log(_ what: String, _ url: URL?) {
        print("[url]", what, Self.redacted(url))
        fflush(stdout)
    }

    /// Blanks sign-in data, so the output can be shared.
    private static func redacted(_ url: URL?) -> String {
        var text = url?.absoluteString ?? "?"
        if text.hasPrefix("data:") { return String(text.prefix(40)) + "…" }
        let secrets = [
            (#"(?i)([?&#][^=&#]*(token|key|sig|hmac|code|auth|secret|pass|session|otp)[^=&#]*=)[^&#]*"#, "$1<hidden>"),
            // YouTube's media addresses carry the public IP address.
            (#"([?&/]ip[=/])[^&/]*"#, "$1<hidden>"),
            (#"eyJ[\w-]+\.[\w-]+\.[\w-]+|BQ[\w-]{20,}"#, "<token>"),
            (#"[\w.+-]+(@|%40)[\w-]+(\.[\w-]+)*\.[A-Za-z]{2,}"#, "<email>"),
        ]
        for (pattern, replacement) in secrets {
            text = text.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        return text
    }
}
