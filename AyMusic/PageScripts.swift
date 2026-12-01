/// JavaScript added to pages to work around what a real watch gets wrong.
enum PageScripts {
    /// Pages are told they are offline although requests get through, and
    /// Spotify then never opens its WebSocket: no last track, and Play does
    /// nothing.
    static let reportOnline = #"""
    Object.defineProperty(Navigator.prototype, 'onLine', { configurable: true, get: function () { return true; } });
    window.addEventListener('offline', function (event) { event.stopImmediatePropagation(); }, true);
    """#

    /// For YouTube, which then plays sound only. WebKit crashes the app as soon
    /// as it creates the view that shows a `<video>`, so none is rendered.
    static let hideVideo = #"""
    (function () {
        // Missing on the watch, and YouTube throws without it.
        if (!navigator.mediaSession) {
            Object.defineProperty(navigator, 'mediaSession', {
                value: { setActionHandler: function () {}, setPositionState: function () {}, metadata: null, playbackState: 'none' }
            });
        }
        var style = document.createElement('style');
        // `display: none` keeps the sound and creates no video layer.
        style.textContent = 'video { display: none !important; }';
        document.documentElement.appendChild(style);
    })();
    """#

    /// For YouTube, whose video then keeps playing in the background. WebKit
    /// pauses media when the app leaves the screen, so it is started again, and
    /// the page is told it stays visible so that it does not pause it as well.
    static let stayVisible = #"""
    (function () {
        var realState = Object.getOwnPropertyDescriptor(Document.prototype, 'visibilityState').get;
        var away = function () { return realState.call(document) === 'hidden'; };
        Object.defineProperty(Document.prototype, 'hidden', { configurable: true, get: function () { return false; } });
        Object.defineProperty(Document.prototype, 'visibilityState', { configurable: true, get: function () { return 'visible'; } });
        ['visibilitychange', 'webkitvisibilitychange', 'pagehide', 'blur'].forEach(function (name) {
            document.addEventListener(name, function (event) { event.stopImmediatePropagation(); }, true);
            window.addEventListener(name, function (event) { event.stopImmediatePropagation(); }, true);
        });
        var pause = HTMLMediaElement.prototype.pause;
        HTMLMediaElement.prototype.pause = function () {
            if (!away()) return pause.apply(this, arguments);
        };
        document.addEventListener('pause', function (event) {
            var media = event.target;
            // The page is only marked hidden a moment after WebKit's pause.
            setTimeout(function () {
                if (away() && media.paused) media.play().catch(function () {});
            }, 300);
        }, true);
    })();
    """#

    /// Plays a silent clip whenever the page plays nothing else. Spotify's
    /// WebSocket otherwise closes after about 30 to 40 s without audio and does
    /// not come back. The price is battery.
    static let keepAlive = #"""
    (function () {
        if (window.top !== window) return;
        // Ten seconds of silence as a WAV file: 8 kHz, mono, 16 bit.
        var rate = 8000, length = rate * 10 * 2;
        var wav = new DataView(new ArrayBuffer(44 + length));
        function text(at, value) {
            for (var i = 0; i < value.length; i++) wav.setUint8(at + i, value.charCodeAt(i));
        }
        text(0, 'RIFF'); wav.setUint32(4, 36 + length, true); text(8, 'WAVE');
        text(12, 'fmt '); wav.setUint32(16, 16, true); wav.setUint16(20, 1, true); wav.setUint16(22, 1, true);
        wav.setUint32(24, rate, true); wav.setUint32(28, rate * 2, true); wav.setUint16(32, 2, true);
        wav.setUint16(34, 16, true); text(36, 'data'); wav.setUint32(40, length, true);

        var silence = new Audio(URL.createObjectURL(new Blob([wav], { type: 'audio/wav' })));
        silence.loop = true;
        var play = HTMLMediaElement.prototype.play;
        var busy = new Set(), watched = new WeakSet(), pending;

        function update() {
            if (busy.size) return silence.pause();
            if (!silence.paused) return;
            var started = play.call(silence);
            if (started) started.catch(function () {});
        }
        // Not at once: a player pauses and resumes while changing tracks.
        function later() {
            clearTimeout(pending);
            pending = setTimeout(update, 2000);
        }
        function done(media) {
            busy.delete(media);
            later();
        }
        silence.addEventListener('pause', later);

        HTMLMediaElement.prototype.play = function () {
            var media = this;
            if (media !== silence) {
                if (!watched.has(media)) {
                    watched.add(media);
                    ['pause', 'ended', 'emptied', 'error'].forEach(function (name) {
                        media.addEventListener(name, function () { done(media); });
                    });
                }
                // Out of the way before the other audio starts.
                busy.add(media);
                silence.pause();
            }
            var result = play.apply(media, arguments);
            if (media !== silence && result) result.catch(function () { done(media); });
            return result;
        };
        later();
    })();
    """#
}
