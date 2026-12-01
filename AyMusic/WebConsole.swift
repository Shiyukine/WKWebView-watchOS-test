import Foundation

/// Prints a page's console in Xcode's console, each line starting with `[web]`,
/// along with the URLs of its WebSockets and what its media elements do.
/// Used by `ModernWebView` in debug builds.
final class WebConsole: NSObject {
    static let shared = WebConsole()

    /// The name of the script message handler `script` posts to.
    static let name = "console"

    /// Forwards console calls, uncaught errors, rejected promises and failed
    /// loads. Emails and tokens are blanked, so the output can be shared.
    static let script = #"""
    (function () {
        var handlers = window.webkit && window.webkit.messageHandlers;
        var handler = handlers && handlers.console;
        if (!handler) return;
        function text(value) {
            if (value instanceof Error) return value.name + ': ' + value.message + '\n' + (value.stack || '');
            if (typeof value !== 'object' || value === null) return String(value);
            try { return JSON.stringify(value); } catch (e) { return String(value); }
        }
        function send(level, message) {
            message = message
                .replace(/[\w.+-]+@[\w-]+(\.[\w-]+)*\.[A-Za-z]{2,}/g, '<email>')
                .replace(/eyJ[\w-]+\.[\w-]+\.[\w-]+|BQ[\w-]{20,}/g, '<token>')
                .replace(/((?:token|key|sig|signature|code)=)[^&\s"']+/gi, '$1<hidden>');
            handler.postMessage(level + ': ' + message.slice(0, 2000));
        }
        ['log', 'info', 'debug', 'warn', 'error', 'trace'].forEach(function (level) {
            var original = console[level];
            console[level] = function () {
                send(level, Array.prototype.map.call(arguments, text).join(' '));
                if (original) return original.apply(console, arguments);
            };
        });
        window.addEventListener('error', function (event) {
            var target = event.target;
            send('uncaught', event.message
                ? event.message + ' @ ' + event.filename + ':' + event.lineno
                : 'failed to load ' + (target && (target.currentSrc || target.src || target.href)));
        }, true);
        window.addEventListener('unhandledrejection', function (event) {
            send('rejection', text(event.reason));
        });
        // `WebRequestLog` does not see these.
        var Socket = window.WebSocket;
        if (Socket) {
            window.WebSocket = function (url, protocols) {
                send('socket', 'opening ' + url);
                var socket = protocols === undefined ? new Socket(url) : new Socket(url, protocols);
                var host = String(url).split('?')[0];
                socket.addEventListener('open', function () { send('socket', 'OPEN ' + host); });
                socket.addEventListener('close', function (e) { send('socket', 'closed ' + e.code + ' ' + host); });
                return socket;
            };
            window.WebSocket.prototype = Socket.prototype;
            ['CONNECTING', 'OPEN', 'CLOSING', 'CLOSED'].forEach(function (name, value) { window.WebSocket[name] = value; });
        }
        // Media elements are often never put in the page, so their events do not
        // reach `window`: listen on each one the first time it is used.
        var watched = new WeakSet();
        function watch(media) {
            if (watched.has(media)) return;
            watched.add(media);
            ['loadedmetadata', 'playing', 'pause', 'waiting', 'stalled', 'ended', 'error', 'encrypted', 'webkitneedkey']
                .forEach(function (name) {
                    media.addEventListener(name, function () {
                        var error = name === 'error' && media.error;
                        send('media event', name + ' at ' + media.currentTime.toFixed(1) + ' s, readyState ' + media.readyState
                            + (error ? ', error ' + error.code + ' ' + error.message : ''));
                    });
                });
        }
        ['load', 'play'].forEach(function (name) {
            var original = HTMLMediaElement.prototype[name];
            HTMLMediaElement.prototype[name] = function () {
                watch(this);
                send('media ' + name, this.currentSrc || this.src || '(no source yet)');
                var result = original.apply(this, arguments);
                if (result) result.catch(function (e) { send('media ' + name, 'refused: ' + e.name); });
                return result;
            };
        });
        if (window.top === window) {
            ['online', 'offline'].forEach(function (name) {
                window.addEventListener(name, function () { send('network', name); });
            });
            send('network', 'onLine=' + navigator.onLine + ' WebSocket=' + typeof Socket);
        }
        // Shows that forwarding works on pages that log nothing themselves.
        send('connected', location.protocol + '//' + location.host + location.pathname);
    })();
    """#

    @objc(userContentController:didReceiveScriptMessage:)
    func receive(_ controller: NSObject, message: NSObject) {
        print("[web]", message.value(forKey: "body") ?? "")
        // Without it, `devicectl` and `simctl` consoles show nothing until exit.
        fflush(stdout)
    }
}
