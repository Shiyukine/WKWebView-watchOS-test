/// Makes a page with video usable on the watch, for its sound.
///
/// On a real watch, WebKit crashes the app as soon as it creates the view that
/// shows a `<video>` (`VideoPresentationManagerProxy::createViewWithID`). So
/// videos are never rendered. They still play, without a picture.
enum WatchVideo {
    static let script = #"""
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
}
