import Testing
import Foundation
import JavaScriptCore
@testable import VmuxApp

@Suite struct BrowserScriptTests {
    /// Compiles `script` without running it; returns the syntax error, if any.
    func syntaxError(_ script: String) -> String? {
        let context = JSContext()!
        context.evaluateScript("(function() { return function() { return (\(script)); }; })")
        return context.exception?.toString()
    }

    let awkward = "a'b\"c\\d\n\u{2028}</script>`${x}"

    @Test func literalsSurviveAwkwardText() {
        let context = JSContext()!
        let value = context.evaluateScript(BrowserScripts.literal(awkward))
        #expect(context.exception == nil)
        #expect(value?.toString() == awkward)
        #expect(!BrowserScripts.literal(awkward).contains("\u{2028}"))
    }

    @Test func everyGeneratedScriptIsValidJavaScript() {
        let scripts: [(String, String)] = [
            ("snapshot", BrowserScripts.snapshot),
            ("click", BrowserScripts.click(awkward)),
            ("hover", BrowserScripts.hover("@e3")),
            ("fill", BrowserScripts.fill("#q", value: awkward)),
            ("select", BrowserScripts.select("select[name='x']", value: awkward)),
            ("check", BrowserScripts.setChecked("@e1", true)),
            ("text", BrowserScripts.text(awkward)),
            ("text page", BrowserScripts.text(nil)),
            ("html", BrowserScripts.html("@e2")),
            ("html page", BrowserScripts.html(nil)),
            ("scroll", BrowserScripts.scroll(nil, dy: -300)),
            ("scroll to", BrowserScripts.scroll(awkward, dy: 0)),
            ("press", BrowserScripts.press("enter", target: nil)),
            ("press on", BrowserScripts.press(awkward, target: awkward)),
            ("wait selector", BrowserScripts.check(.selector(awkward))),
            ("wait gone", BrowserScripts.check(.selectorGone("@e9"))),
            ("wait text", BrowserScripts.check(.text(awkward))),
            ("wait url", BrowserScripts.check(.urlContains(awkward))),
            ("wait load", BrowserScripts.check(.load)),
        ]
        for (name, script) in scripts {
            #expect(syntaxError(script) == nil, "\(name): \(syntaxError(script) ?? "")")
        }
    }

    @Test func waitConditionsComeFromParams() {
        #expect(BrowserScripts.WaitCondition(params: ["selector": "#a"]) == .selector("#a"))
        #expect(BrowserScripts.WaitCondition(params: ["gone": ".spinner"]) == .selectorGone(".spinner"))
        #expect(BrowserScripts.WaitCondition(params: ["text": "Done"]) == .text("Done"))
        #expect(BrowserScripts.WaitCondition(params: ["url_contains": "/ok"]) == .urlContains("/ok"))
        #expect(BrowserScripts.WaitCondition(params: ["load": "true"]) == .load)
        #expect(BrowserScripts.WaitCondition(params: ["timeout": "5"]) == nil)
    }

    @Test func keyNames() {
        #expect(BrowserScripts.keyName("enter") == "Enter")
        #expect(BrowserScripts.keyName("ESC") == "Escape")
        #expect(BrowserScripts.keyName("down") == "ArrowDown")
        #expect(BrowserScripts.keyName("a") == "a")
    }

    @Test func profileNamesMapToStableIdentifiers() {
        #expect(BrowserProfile.identifier(for: "work") == BrowserProfile.identifier(for: " Work "))
        #expect(BrowserProfile.identifier(for: "work") != BrowserProfile.identifier(for: "personal"))
        #expect(BrowserProfile.isDefault(nil) && BrowserProfile.isDefault("") && BrowserProfile.isDefault("Default"))
        #expect(!BrowserProfile.isDefault("work"))
    }
}

@Suite struct BrowserFailureTests {
    @Test @MainActor func failureTokensBecomeErrors() {
        #expect(AppStore.browserElementFailure("CLICKED:@e1") == nil)
        #expect(AppStore.browserElementFailure("STALE_REF:@e5")?.contains("take a new snapshot") == true)
        #expect(AppStore.browserElementFailure("NOT_FOUND:#x") != nil)
        #expect(AppStore.browserElementFailure("NO_SUCH_OPTION:Blue") != nil)
    }
}
