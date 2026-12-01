/// A silent clip that the page plays whenever it plays nothing else.
///
/// On a real watch the web player's WebSocket closed after about 30 to 40 s
/// without audio and did not come back, while it stayed open during playback.
/// The price is battery: the watch sees an app that never stops playing.
enum KeepAlive {
    static let script = #"""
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
            if (started) started.catch(function (e) { console.log('keep-alive refused: ' + e.name); });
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
        silence.addEventListener('playing', function () { console.log('keep-alive playing'); });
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
