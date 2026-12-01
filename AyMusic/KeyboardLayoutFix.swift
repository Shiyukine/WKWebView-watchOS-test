import Foundation
import ObjectiveC

/// Stops a `UIWebView` crash that happens after the keyboard has been used.
///
/// `UIWebView` runs WebKit on its own "web thread", and when that thread commits
/// a Core Animation transaction it can also lay out the keyboard's windows. Auto
/// Layout only allows that on the main thread, and UIKit kills the app with
/// "intrinsicContentSize loop detection is main-thread only".
///
/// Layout of those windows is therefore moved back to the main thread. Other
/// views, including the web content, are left alone.
enum KeyboardLayoutFix {
    static func install() { _ = installation }

    private static let installation: Void = {
        let selector = NSSelectorFromString("layoutSublayersOfLayer:")
        guard let viewClass = NSClassFromString("UIView"),
              let method = class_getInstanceMethod(viewClass, selector)
        else { return }

        typealias Layout = @convention(c) (AnyObject, Selector, NSObject) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Layout.self)

        let replacement: @convention(block) (AnyObject, NSObject) -> Void = { view, layer in
            if !Thread.isMainThread && isInKeyboardWindow(layer) {
                DispatchQueue.main.async {
                    _ = layer.perform(NSSelectorFromString("setNeedsLayout"))
                }
                return
            }
            original(view, selector, layer)
        }
        method_setImplementation(method, imp_implementationWithBlock(replacement))
    }()

    private static func isInKeyboardWindow(_ layer: NSObject) -> Bool {
        // The remote keyboard window is a subclass of this one.
        guard let windowClass = NSClassFromString("UITextEffectsWindow") else { return false }
        var current: NSObject? = layer
        while let layer = current {
            if let view = layer.value(forKey: "delegate") as? NSObject, view.isKind(of: windowClass) {
                return true
            }
            current = layer.value(forKey: "superlayer") as? NSObject
        }
        return false
    }
}
