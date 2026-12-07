import CryptoKit
import Foundation

/// JavaScript snippets the browser pane runs for automation. Building them is kept apart
/// from WebKit so the text can be checked without a web view.
enum BrowserScripts {
    /// A JavaScript string literal for `text`, safe to paste into a script.
    static func literal(_ text: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [text])) ?? Data("[\"\"]".utf8)
        var json = String(decoding: data, as: UTF8.self)
        json.removeFirst()
        json.removeLast()
        // Legal in JSON strings but line terminators in older JavaScript.
        return json
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }

    /// Defines `find(raw)`: the element for a snapshot ref (`@e3`) or a CSS selector, or null.
    private static let finder = """
    const find = (raw) => {
        try {
            return document.querySelector(raw.startsWith('@') ? ('[data-vmux-ref="' + raw.slice(1) + '"]') : raw);
        } catch (e) { return null; }
    };
    const missing = (raw) => (raw.startsWith('@') ? 'STALE_REF:' : 'NOT_FOUND:') + raw;
    """

    private static func withElement(_ target: String, _ body: String) -> String {
        """
        (function() {
            \(finder)
            const raw = \(literal(target));
            const el = find(raw);
            if (!el) return missing(raw);
            \(body)
        })()
        """
    }

    /// Lists the page's interactive elements and headings, labelling each with a ref. Refs
    /// from earlier snapshots are removed first, so a ref always means what the latest
    /// snapshot said it meant; a ref that no longer resolves is reported as stale.
    static let snapshot = """
    (function() {
        for (const old of document.querySelectorAll('[data-vmux-ref]')) old.removeAttribute('data-vmux-ref');
        const els = document.querySelectorAll('a, button, input, textarea, select, [role="button"], [role="link"], [role="textbox"], [role="checkbox"], [role="tab"], [contenteditable="true"], h1, h2, h3');
        let lines = [];
        let idx = 1;
        for (const el of els) {
            const rect = el.getBoundingClientRect();
            if (rect.width === 0 && rect.height === 0) continue;
            const ref = 'e' + idx;
            idx++;
            el.setAttribute('data-vmux-ref', ref);
            const tag = el.tagName.toLowerCase();
            const role = el.getAttribute('role') || tag;
            const rawText = (el.innerText || el.getAttribute('aria-label') || el.getAttribute('placeholder') || el.getAttribute('name') || '').replace(/\\s+/g, ' ').trim().slice(0, 72);
            const val = (typeof el.value === 'string' && el.value.length > 0 && el.type !== 'password') ? (' value="' + el.value.slice(0, 48) + '"') : '';
            const checked = (el.type === 'checkbox' || el.type === 'radio') ? (el.checked ? ' checked' : ' unchecked') : '';
            const href = (tag === 'a' && el.getAttribute('href')) ? (' href="' + el.getAttribute('href').slice(0, 64) + '"') : '';
            lines.push('@' + ref + ' [' + role + '] "' + rawText.replace(/"/g, "'") + '"' + val + checked + href);
            if (idx > 200) break;
        }
        return lines.join('\\n');
    })()
    """

    static func click(_ target: String) -> String {
        withElement(target, """
        el.scrollIntoView({ block: 'center', inline: 'center' });
            if (typeof el.focus === 'function') el.focus();
            el.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, cancelable: true }));
            el.dispatchEvent(new MouseEvent('mouseup', { bubbles: true, cancelable: true }));
            el.click();
            return 'CLICKED:' + raw;
        """)
    }

    static func hover(_ target: String) -> String {
        withElement(target, """
        el.scrollIntoView({ block: 'center', inline: 'center' });
            for (const type of ['mouseenter', 'mouseover', 'mousemove']) {
                el.dispatchEvent(new MouseEvent(type, { bubbles: type !== 'mouseenter', cancelable: true }));
            }
            return 'HOVERED:' + raw;
        """)
    }

    static func fill(_ target: String, value: String) -> String {
        withElement(target, """
        const val = \(literal(value));
            el.scrollIntoView({ block: 'center', inline: 'center' });
            el.focus();
            if (el instanceof HTMLInputElement || el instanceof HTMLTextAreaElement) {
                // Set through the prototype so frameworks that wrap `value` still see the change.
                const proto = el.tagName === 'TEXTAREA' ? window.HTMLTextAreaElement.prototype : window.HTMLInputElement.prototype;
                const desc = proto ? Object.getOwnPropertyDescriptor(proto, 'value') : null;
                if (desc && desc.set) { desc.set.call(el, val); } else { el.value = val; }
            } else if (el.isContentEditable) {
                el.textContent = val;
            } else {
                el.value = val;
            }
            el.dispatchEvent(new Event('input', { bubbles: true }));
            el.dispatchEvent(new Event('change', { bubbles: true }));
            return 'FILLED:' + raw;
        """)
    }

    /// Chooses an option of a `<select>` by its value or its visible text.
    static func select(_ target: String, value: String) -> String {
        withElement(target, """
        const val = \(literal(value));
            if (!(el instanceof HTMLSelectElement)) return 'NOT_A_SELECT:' + raw;
            const option = Array.from(el.options).find(o => o.value === val || o.text.trim() === val);
            if (!option) return 'NO_SUCH_OPTION:' + val;
            el.value = option.value;
            el.dispatchEvent(new Event('input', { bubbles: true }));
            el.dispatchEvent(new Event('change', { bubbles: true }));
            return 'SELECTED:' + option.value;
        """)
    }

    /// Ticks or unticks a checkbox or radio button, clicking only when its state differs.
    static func setChecked(_ target: String, _ checked: Bool) -> String {
        withElement(target, """
        if (typeof el.checked !== 'boolean') return 'NOT_CHECKABLE:' + raw;
            if (el.checked !== \(checked)) el.click();
            return (el.checked ? 'CHECKED:' : 'UNCHECKED:') + raw;
        """)
    }

    /// The visible text of an element, or of the whole page when `target` is nil.
    static func text(_ target: String?) -> String {
        guard let target, !target.isEmpty else {
            return "(document.body ? document.body.innerText : '')"
        }
        return withElement(target, "return 'TEXT:' + (typeof el.value === 'string' && el.value.length ? el.value : (el.innerText || el.textContent || ''));")
    }

    static func html(_ target: String?) -> String {
        guard let target, !target.isEmpty else {
            return "document.documentElement.outerHTML"
        }
        return withElement(target, "return 'HTML:' + el.outerHTML;")
    }

    /// Scrolls an element into view, or the page by `dy` pixels when `target` is nil.
    static func scroll(_ target: String?, dy: Int) -> String {
        if let target, !target.isEmpty {
            return withElement(target, "el.scrollIntoView({ block: 'center', inline: 'center' }); return 'SCROLLED:' + raw;")
        }
        return "(function() { window.scrollBy(0, \(dy)); return 'SCROLLED:' + Math.round(window.scrollY); })()"
    }

    /// Sends a key to the focused element (or to `target`). Enter also submits the
    /// enclosing form, as a real key press would.
    static func press(_ key: String, target: String?) -> String {
        let name = keyName(key)
        let focus: String
        if let target, !target.isEmpty {
            focus = "const el = find(\(literal(target))); if (!el) return missing(\(literal(target))); el.focus();"
        } else {
            focus = "const el = document.activeElement || document.body;"
        }
        return """
        (function() {
            \(finder)
            \(focus)
            const key = \(literal(name));
            const init = { key: key, code: key.length === 1 ? 'Key' + key.toUpperCase() : key, bubbles: true, cancelable: true };
            const proceed = el.dispatchEvent(new KeyboardEvent('keydown', init));
            el.dispatchEvent(new KeyboardEvent('keypress', init));
            if (proceed && key === 'Enter' && el.form) {
                if (typeof el.form.requestSubmit === 'function') { el.form.requestSubmit(); } else { el.form.submit(); }
            }
            el.dispatchEvent(new KeyboardEvent('keyup', init));
            return 'PRESSED:' + key;
        })()
        """
    }

    /// Maps the names people type (`enter`, `esc`, `up`) to DOM key names.
    static func keyName(_ raw: String) -> String {
        switch raw.lowercased() {
        case "enter", "return": return "Enter"
        case "esc", "escape": return "Escape"
        case "tab": return "Tab"
        case "space": return " "
        case "backspace": return "Backspace"
        case "delete", "del": return "Delete"
        case "up": return "ArrowUp"
        case "down": return "ArrowDown"
        case "left": return "ArrowLeft"
        case "right": return "ArrowRight"
        case "home": return "Home"
        case "end": return "End"
        case "pageup": return "PageUp"
        case "pagedown": return "PageDown"
        default: return raw
        }
    }

    enum WaitCondition: Equatable {
        /// An element matching the selector (or ref) exists and has a size.
        case selector(String)
        /// No element matches the selector.
        case selectorGone(String)
        /// The page's visible text contains this.
        case text(String)
        /// The address contains this.
        case urlContains(String)
        /// The document has finished loading.
        case load

        init?(params: [String: String]) {
            if let v = params["selector"], !v.isEmpty { self = .selector(v) }
            else if let v = params["gone"], !v.isEmpty { self = .selectorGone(v) }
            else if let v = params["text"], !v.isEmpty { self = .text(v) }
            else if let v = params["url_contains"] ?? params["url"], !v.isEmpty { self = .urlContains(v) }
            else if params["load"] != nil { self = .load }
            else { return nil }
        }
    }

    /// An expression that is true once the condition holds.
    static func check(_ condition: WaitCondition) -> String {
        switch condition {
        case .selector(let target):
            return "(function() { \(finder) const el = find(\(literal(target))); if (!el) return false; const r = el.getBoundingClientRect(); return r.width > 0 || r.height > 0; })()"
        case .selectorGone(let target):
            return "(function() { \(finder) return find(\(literal(target))) === null; })()"
        case .text(let text):
            return "(document.body ? document.body.innerText : '').includes(\(literal(text)))"
        case .urlContains(let part):
            return "location.href.includes(\(literal(part)))"
        case .load:
            return "document.readyState === 'complete'"
        }
    }
}

/// Browser profiles keep separate cookies and storage. A profile is known by name; the
/// name maps to a fixed identifier so the same name always opens the same data.
enum BrowserProfile {
    static func isDefault(_ name: String?) -> Bool {
        guard let name = name?.trimmingCharacters(in: .whitespaces).lowercased() else { return true }
        return name.isEmpty || name == "default"
    }

    static func identifier(for name: String) -> UUID {
        let normalized = name.trimmingCharacters(in: .whitespaces).lowercased()
        let digest = Array(SHA256.hash(data: Data("vmux-browser-profile:\(normalized)".utf8)))
        var b = Array(digest.prefix(16))
        b[6] = (b[6] & 0x0F) | 0x50 // version 5 style: derived from a name
        b[8] = (b[8] & 0x3F) | 0x80
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
}
