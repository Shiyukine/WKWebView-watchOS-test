import Foundation

/// Makes taps work in `UIWebView` on a real watch.
///
/// A tap there reaches the page as touch events and `mousedown`, but no `click`
/// ever follows, so buttons and links do nothing. This sends the missing click.
final class TapFix: NSObject {
    /// Safe to run again on a page that already has it.
    static let script = #"""
    (function () {
        if (window.__tapFix) return;
        window.__tapFix = true;
        var start = null, realClick = 0, sentClick = 0;
        // `window`, so that a page stopping propagation cannot hide the touch.
        window.addEventListener('click', function (e) {
            if (!e.isTrusted) return;
            // A real click that turns up late must not act a second time.
            if (Date.now() - sentClick < 800) { e.stopImmediatePropagation(); e.preventDefault(); }
            realClick = Date.now();
        }, true);
        window.addEventListener('touchstart', function (e) {
            var t = e.touches[0];
            // `timeStamp` is when the finger moved, not when a busy page heard of it.
            start = e.touches.length === 1
                ? { x: t.clientX, y: t.clientY, target: e.target, stamp: e.timeStamp, heard: Date.now() }
                : null;
        }, { capture: true, passive: true });
        window.addEventListener('touchcancel', function () { start = null; }, true);
        window.addEventListener('touchend', function (e) {
            var tap = start, t = e.changedTouches[0];
            start = null;
            // Moving or holding is a scroll or a long press, not a tap.
            if (!tap || e.timeStamp - tap.stamp > 700
                || Math.abs(t.clientX - tap.x) > 15 || Math.abs(t.clientY - tap.y) > 15) return;
            setTimeout(function () {
                if (realClick >= tap.heard) return;
                var node = tap.target.nodeType === 1 ? tap.target : tap.target.parentNode;
                var element = node.closest('button, a, input, label, select, [role="button"]') || node;
                sentClick = Date.now();
                if (element.click) {
                    element.click();
                } else {
                    // SVG elements have no `click()`.
                    element.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true, view: window }));
                }
            }, 350);
        }, { capture: true, passive: true });
    })()
    """#

    /// `UIWebView` delegate method.
    @objc(webViewDidFinishLoad:) func webViewDidFinishLoad(_ webView: NSObject) {
        _ = webView.perform(NSSelectorFromString("stringByEvaluatingJavaScriptFromString:"), with: Self.script)
    }
}
