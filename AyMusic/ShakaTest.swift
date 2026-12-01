import Foundation

/// A test page that plays public streams with Shaka Player, to see whether
/// FairPlay works on the watch at all, apart from Spotify's player.
///
/// The streams, certificate, license server and token are the public test ones
/// from Shaka Player's own demo (`demo/common/assets.js`, Axinom test vectors),
/// reduced to the audio track. The clear stream is Apple's HLS example.
enum ShakaTest {
    /// Only gives the page a secure origin, which DRM needs. Nothing is fetched
    /// from it.
    static let baseURL = URL(string: "https://localhost/shaka-test")!

    static let html = #"""
    <!DOCTYPE html>
    <html>
    <head>
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <style>
      body { margin: 0; padding: 0 6px 40px; background: #000; color: #fff; font: 11px -apple-system; }
      button { display: block; width: 100%; margin: 4px 0; padding: 7px; border: 0; border-radius: 8px;
               background: #333; color: #fff; font-size: 14px; }
      #log div { margin: 2px 0; word-break: break-word; }
    </style>
    </head>
    <body>
    <button data-test="clear">Clear</button>
    <button data-test="fairplay">FairPlay</button>
    <button data-test="legacy">FairPlay legacy</button>
    <button id="stop">Stop</button>
    <div id="log"></div>
    <script>
    // Newest line first, so it is visible without scrolling.
    var started = Date.now();
    function log(text) {
      text = ((Date.now() - started) / 1000).toFixed(1) + ' ' + text;
      var line = document.createElement('div');
      line.textContent = text;
      document.getElementById('log').prepend(line);
      console.log(text);
    }
    addEventListener('error', function (e) { log('page error: ' + (e.message || 'load failed ' + (e.target && e.target.src))); }, true);
    addEventListener('unhandledrejection', function (e) { log('rejection: ' + (e.reason && (e.reason.code || e.reason.message || e.reason))); });

    // Log how the license server answers, below Shaka's networking.
    (function () {
      var isLicense = function (url) { return String(url).indexOf('AcquireLicense') >= 0; };
      var original = window.fetch;
      window.fetch = function (input, init) {
        var url = input.url || input;
        var result = original.apply(this, arguments);
        if (isLicense(url)) {
          result.then(function (r) { log('license HTTP ' + r.status + ' ' + (r.headers.get('X-AxDrm-ErrorMessage') || '')); },
                      function (e) { log('license fetch failed: ' + e.name + ' ' + e.message); });
        }
        return result;
      };
      var open = XMLHttpRequest.prototype.open;
      XMLHttpRequest.prototype.open = function (method, url) {
        if (isLicense(url)) {
          this.addEventListener('loadend', function () { log('license HTTP ' + this.status + ' ' + (this.getResponseHeader('X-AxDrm-ErrorMessage') || '')); });
        }
        return open.apply(this, arguments);
      };
    })();

    // Which part of Shaka's modern request does WebKit refuse?
    (function () {
      var request = navigator.requestMediaKeySystemAccess;
      if (!request) return;
      var request0 = request.bind(navigator);
      var base = { initDataTypes: ['skd', 'sinf', 'cenc'], audioCapabilities: [{ contentType: 'audio/mp4; codecs="mp4a.40.2"' }] };
      var variants = {
        'plain': {},
        'distinctiveIdentifier optional': { distinctiveIdentifier: 'optional' },
        'persistentState optional': { persistentState: 'optional' },
        'sessionTypes temporary': { sessionTypes: ['temporary'] }
      };
      Object.keys(variants).forEach(function (name) {
        request0('com.apple.fps', [Object.assign({}, base, variants[name])]).then(
          function () { log('variant ' + name + ': ok'); },
          function (e) { log('variant ' + name + ': ' + e.name); });
      });
    })();

    // Log what reaches WebKit's DRM, wrapped before Shaka's polyfills.
    (function () {
      var request = navigator.requestMediaKeySystemAccess;
      if (request) {
        navigator.requestMediaKeySystemAccess = function (system, configs) {
          // With `src=` Shaka asks for the playlist's MIME type, which WebKit
          // on the watch refuses. Ask for the audio inside it instead.
          configs = configs.map(function (config) {
            var types = (config.videoCapabilities || []).map(function (c) { return c.contentType; });
            if (types.indexOf('application/vnd.apple.mpegurl') < 0) return config;
            var changed = Object.assign({}, config, {
              initDataTypes: ['skd', 'sinf', 'cenc'],
              audioCapabilities: [{ contentType: 'audio/mp4; codecs="mp4a.40.2"' }]
            });
            delete changed.videoCapabilities;
            return changed;
          });
          var result = request.call(navigator, system, configs);
          log('EME asks ' + system + ' ' + JSON.stringify(configs).slice(0, 400));
          result.then(function () { log('EME access ' + system + ': ok'); },
                      function (e) { log('EME access ' + system + ': ' + e.name); });
          return result;
        };
      }
      var session = window.MediaKeySession && MediaKeySession.prototype;
      if (session) {
        ['generateRequest', 'update'].forEach(function (name) {
          var original = session[name];
          session[name] = function () {
            var result = original.apply(this, arguments);
            result.then(function () { log('EME ' + name + ': ok'); },
                        function (e) { log('EME ' + name + ': ' + e.name + ' ' + e.message); });
            return result;
          };
        });
      }
      var setKeys = HTMLMediaElement.prototype.webkitSetMediaKeys;
      if (setKeys) {
        HTMLMediaElement.prototype.webkitSetMediaKeys = function (keys) {
          if (keys) log('legacy keys attached');
          return setKeys.apply(this, arguments);
        };
      }
      var keys = window.WebKitMediaKeys && WebKitMediaKeys.prototype;
      if (keys) {
        var create = keys.createSession;
        keys.createSession = function () {
          var made = create.apply(this, arguments);
          log('legacy createSession: ' + (made ? 'ok' : 'null'));
          if (made) {
            made.addEventListener('webkitkeymessage', function (e) { log('legacy key message ' + e.message.byteLength + ' bytes'); });
            made.addEventListener('webkitkeyadded', function () { log('legacy KEY ADDED'); });
            made.addEventListener('webkitkeyerror', function () {
              log('legacy key error ' + (made.error && (made.error.code + ' system ' + made.error.systemCode)));
            });
          }
          return made;
        };
      }
    })();
    </script>
    <script src="https://cdn.jsdelivr.net/npm/shaka-player@5.3.6/dist/shaka-player.compiled.js"></script>
    <script>
    var CLEAR = 'https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_ts/a1/prog_index.m3u8';
    var PROTECTED = 'https://media.axprod.net/TestVectors/Hls/protected_hls_1080p_h264_singlekey/audio-en.m3u8';
    var CERTIFICATE = 'https://vtb.axinom.com/FPScert/fairplay.cer';
    var LICENSE = 'https://drm-fairplay-licensing.axprod.net/AcquireLicense';
    var TOKEN = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.ewogICJ2ZXJzaW9uIjogMSwKICAiY29tX2tleV9pZCI6ICI2OWU1NDA4OC1lOWUwLTQ1MzAtOGMxYS0xZWI2ZGNkMGQxNGUiLAogICJtZXNzYWdlIjogewogICAgInR5cGUiOiAiZW50aXRsZW1lbnRfbWVzc2FnZSIsCiAgICAidmVyc2lvbiI6IDIsCiAgICAibGljZW5zZSI6IHsKICAgICAgImFsbG93X3BlcnNpc3RlbmNlIjogdHJ1ZQogICAgfSwKICAgICJjb250ZW50X2tleXNfc291cmNlIjogewogICAgICAiaW5saW5lIjogWwogICAgICAgIHsKICAgICAgICAgICJpZCI6ICI0MDYwYTg2NS04ODc4LTQyNjctOWNiZi05MWFlNWJhZTFlNzIiLAogICAgICAgICAgImVuY3J5cHRlZF9rZXkiOiAid3QzRW51dVI1UkFybjZBRGYxNkNCQT09IiwKICAgICAgICAgICJ1c2FnZV9wb2xpY3kiOiAiUG9saWN5IEEiCiAgICAgICAgfQogICAgICBdCiAgICB9LAogICAgImNvbnRlbnRfa2V5X3VzYWdlX3BvbGljaWVzIjogWwogICAgICB7CiAgICAgICAgIm5hbWUiOiAiUG9saWN5IEEiLAogICAgICAgICJwbGF5cmVhZHkiOiB7CiAgICAgICAgICAibWluX2RldmljZV9zZWN1cml0eV9sZXZlbCI6IDE1MCwKICAgICAgICAgICJwbGF5X2VuYWJsZXJzIjogWwogICAgICAgICAgICAiNzg2NjI3RDgtQzJBNi00NEJFLThGODgtMDhBRTI1NUIwMUE3IgogICAgICAgICAgXQogICAgICAgIH0KICAgICAgfQogICAgXQogIH0KfQ.l8PnZznspJ6lnNmfAE9UQV532Ypzt1JXQkvrk8gFSRw';

    var current = null;
    var legacyInstalled = false;

    function describe(error) {
      if (!error || error.code === undefined) return String(error && error.message || error);
      var codes = shaka.util.Error.Code;
      var name = Object.keys(codes).filter(function (k) { return codes[k] === error.code; })[0];
      return 'shaka ' + error.code + ' ' + name + ' ' + JSON.stringify(error.data || []).slice(0, 160);
    }

    async function stop() {
      if (!current) return;
      var old = current;
      current = null;
      old.timers.forEach(clearTimeout);
      old.audio.pause();
      await old.player.destroy().catch(function () {});
      old.audio.remove();
      old.finish(false);
    }

    // Resolves true once sound has run for two seconds, false on timeout.
    async function run(name) {
      await stop();
      log('=== ' + name);
      var legacy = name === 'legacy';
      if (legacy && !legacyInstalled) shaka.polyfill.PatchedMediaKeysApple.install(true);
      if (!legacy && legacyInstalled) shaka.polyfill.PatchedMediaKeysApple.uninstall();
      legacyInstalled = legacy;

      var audio = document.createElement('audio');
      document.body.appendChild(audio);
      var player = new shaka.Player();
      // A license round trip is slow on the watch.
      var limit = name === 'clear' ? 15000 : 40000;
      var done;
      var result = new Promise(function (resolve) { done = resolve; });
      var mine = current = { audio: audio, player: player, timers: [], finish: done };

      // Wrapped again here: the legacy polyfill replaces this one.
      var attach = HTMLMediaElement.prototype.setMediaKeys;
      if (attach) {
        audio.setMediaKeys = function (keys) {
          if (keys) log('setMediaKeys');
          return attach.call(this, keys);
        };
      }
      ['loadedmetadata', 'canplay', 'playing', 'stalled', 'encrypted', 'webkitneedkey'].forEach(function (event) {
        audio.addEventListener(event, function () { log('media ' + event); }, { once: true });
      });
      audio.addEventListener('webkitneedkey', function (e) {
        var text = e.initData ? String.fromCharCode.apply(null, e.initData).replace(/[^ -~]/g, '') : '';
        log('needkey data ' + text.slice(0, 90));
      }, { once: true });
      audio.addEventListener('error', function () {
        log('media error ' + (audio.error && (audio.error.code + ' ' + audio.error.message)));
      });
      var advanced = false;
      audio.addEventListener('timeupdate', function () {
        if (!advanced && audio.currentTime > 2) {
          advanced = true;
          log(name + ': PLAYING, time ' + audio.currentTime.toFixed(1));
          done(true);
        }
      });

      try {
        // No Media Source on watchOS, so the stream goes to `src=`.
        await player.attach(audio, false);
        player.addEventListener('error', function (e) { log(describe(e.detail)); });
        player.configure('streaming.preferNativeHls', true);
        player.configure('streaming.useNativeHlsForFairPlay', true);
        if (name !== 'clear') {
          // Under the name `com.apple.fps`, Shaka attaches keys only after an
          // `encrypted` event, which its legacy polyfill cannot send before then.
          var system = legacy ? 'com.apple.fps.1_0' : 'com.apple.fps';
          var drm = { servers: {}, advanced: {} };
          drm.servers[system] = LICENSE;
          drm.advanced[system] = { serverCertificateUri: CERTIFICATE, headers: { 'X-AxDRM-Message': TOKEN } };
          player.configure({ drm: drm });
        }
        var types = shaka.net.NetworkingEngine.RequestType;
        var net = player.getNetworkingEngine();
        net.registerRequestFilter(function (type, request) {
          if (type === types.LICENSE) log('license request ' + (request.body ? request.body.byteLength : 0) + ' bytes');
        });
        net.registerResponseFilter(function (type, response) {
          if (type === types.LICENSE) log('license RESPONSE ' + response.data.byteLength + ' bytes');
          if (type === types.SERVER_CERTIFICATE) log('certificate ' + response.data.byteLength + ' bytes');
        });
        player.load(name === 'clear' ? CLEAR : PROTECTED).then(
          function () { log('load ok, key system "' + player.keySystem() + '"'); },
          function (e) { log('load FAILED: ' + describe(e)); });
        // On a real watch `load()` alone may fetch nothing until `play()`.
        [1000, 4000].forEach(function (ms) {
          mine.timers.push(setTimeout(function () {
            if (audio.paused) audio.play().catch(function (e) { log('play(): ' + e.name); });
          }, ms));
        });
      } catch (e) {
        log('setup FAILED: ' + describe(e));
      }

      mine.timers.push(setTimeout(function () {
        log(name + ': no sound after ' + limit / 1000 + ' s. readyState=' + audio.readyState + ' network=' + audio.networkState
            + ' paused=' + audio.paused + ' time=' + audio.currentTime.toFixed(1));
        done(false);
      }, limit));
      var played = await result;
      mine.timers.forEach(clearTimeout);
      return played;
    }

    async function runAll() {
      var summary = [];
      for (var name of ['clear', 'legacy', 'fairplay']) {
        var played = await run(name);
        summary.push(name + (played ? ' played' : ' FAILED'));
        // Pressing a button takes over from the automatic run.
        if (manual) return;
        if (played) await new Promise(function (r) { setTimeout(r, 1500); });
      }
      await stop();
      log('RESULT: ' + summary.join(', '));
    }

    var manual = false;
    document.querySelectorAll('button[data-test]').forEach(function (button) {
      button.onclick = function () { manual = true; run(button.dataset.test); };
    });
    document.getElementById('stop').onclick = function () { manual = true; stop(); };

    if (window.shaka) {
      shaka.polyfill.installAll();
      log('Shaka ' + shaka.Player.version + ', supported=' + shaka.Player.isBrowserSupported()
          + ', secure=' + isSecureContext + ', MSE=' + typeof window.MediaSource);
      // The first stream stalled at 0 s when started right at launch.
      setTimeout(function () { if (!manual) runAll(); }, 3000);
    } else {
      log('Shaka did not load');
    }
    </script>
    </body>
    </html>
    """#
}
