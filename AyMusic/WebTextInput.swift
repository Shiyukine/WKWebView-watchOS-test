import Observation
import SwiftUI

/// `UIWebView` focuses text fields on the watch but never opens a keyboard.
/// This watches for a focused field, so that a native one can be shown instead,
/// and writes the typed text back into the page.
@MainActor @Observable
final class WebTextInput {
    struct Field: Identifiable, Decodable {
        let type: String
        let label: String
        let value: String
        var id: String { type + label }
    }

    /// The web field waiting for text, if any.
    var field: Field? {
        didSet {
            // Unfocus as soon as the sheet closes, or the next poll reopens it.
            if field == nil { evaluate("window.__field && window.__field.blur()") }
        }
    }

    @ObservationIgnored private weak var webView: NSObject?
    @ObservationIgnored private var timer: Timer?

    func attach(to webView: NSObject) {
        self.webView = webView
        timer?.invalidate()
        // `UIWebView` has no script messages, so the page has to be polled.
        timer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.lookForFocusedField() }
        }
    }

    /// Puts `text` into the web field.
    func commit(_ text: String) {
        guard let data = try? JSONEncoder().encode(text) else { return }
        let literal = String(decoding: data, as: UTF8.self)
        // The prototype setter and the events are what make React notice the change.
        evaluate("""
            (function (text) {
                var e = window.__field;
                if (!e) return;
                var type = e.tagName === 'TEXTAREA' ? HTMLTextAreaElement : HTMLInputElement;
                Object.getOwnPropertyDescriptor(type.prototype, 'value').set.call(e, text);
                e.dispatchEvent(new Event('input', { bubbles: true }));
                e.dispatchEvent(new Event('change', { bubbles: true }));
            })(\(literal))
            """)
        field = nil
    }

    private func lookForFocusedField() {
        // Pages that change without loading are caught here too.
        evaluate(TapFix.script)
        guard field == nil else { return }
        let json = evaluate("""
            (function () {
                var e = document.activeElement;
                if (!e || e.readOnly || e.disabled) return '';
                var type = (e.getAttribute('type') || 'text').toLowerCase();
                var types = ['text', 'email', 'password', 'search', 'tel', 'number', 'url'];
                var isText = e.tagName === 'TEXTAREA'
                    || (e.tagName === 'INPUT' && types.indexOf(type) >= 0);
                if (!isText) return '';
                window.__field = e;
                var label = (e.labels && e.labels[0] && e.labels[0].innerText)
                    || e.getAttribute('aria-label') || e.placeholder || 'Text';
                return JSON.stringify({ type: type, label: label.trim(), value: e.value });
            })()
            """)
        field = json.flatMap { try? JSONDecoder().decode(Field.self, from: Data($0.utf8)) }
    }

    @discardableResult
    private func evaluate(_ script: String) -> String? {
        let selector = NSSelectorFromString("stringByEvaluatingJavaScriptFromString:")
        return webView?.perform(selector, with: script)?.takeUnretainedValue() as? String
    }
}

/// The native text field shown for a focused web field.
struct TextEntryView: View {
    let field: WebTextInput.Field
    let onDone: (String) -> Void

    @State private var text: String

    init(field: WebTextInput.Field, onDone: @escaping (String) -> Void) {
        self.field = field
        self.onDone = onDone
        _text = State(initialValue: field.value)
    }

    var body: some View {
        ScrollView {
            if field.type == "password" {
                SecureField(field.label, text: $text)
                    .textContentType(.password)
            } else {
                TextField(field.label, text: $text)
                    .textContentType(field.type == "email" ? .emailAddress : nil)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            Button("Done") { onDone(text) }
        }
    }
}
