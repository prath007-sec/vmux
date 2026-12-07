import Testing
import Foundation
@testable import VmuxProtocol
@testable import VmuxApp

@Suite struct ShortcutSpecTests {
    @Test func parsesCombinations() {
        #expect(ShortcutSpec.parse("cmd+shift+n") == ShortcutSpec(key: "n", modifiers: [.cmd, .shift]))
        #expect(ShortcutSpec.parse("Command + Option + Left") == ShortcutSpec(key: "left", modifiers: [.cmd, .opt]))
        #expect(ShortcutSpec.parse("ctrl+alt+enter") == ShortcutSpec(key: "return", modifiers: [.ctrl, .opt]))
        #expect(ShortcutSpec.parse("⌘,") == nil) // symbols need a separator
        #expect(ShortcutSpec.parse("⌘+,") == ShortcutSpec(key: ",", modifiers: [.cmd]))
        #expect(ShortcutSpec.parse("cmd++") == ShortcutSpec(key: "+", modifiers: [.cmd]))
        #expect(ShortcutSpec.parse("cmd+=") == ShortcutSpec(key: "=", modifiers: [.cmd]))
    }

    @Test func rejectsNonsense() {
        #expect(ShortcutSpec.parse("") == nil)
        #expect(ShortcutSpec.parse("cmd+shift") == nil)
        #expect(ShortcutSpec.parse("cmd+a+b") == nil)
        #expect(ShortcutSpec.parse("cmd+banana") == nil)
    }

    @Test func textFormIsCanonical() {
        #expect(ShortcutSpec.parse("shift+cmd+N")?.text == "shift+cmd+n")
        #expect(ShortcutSpec.parse("cmd+opt+ctrl+left")?.text == "ctrl+opt+cmd+left")
        for entry in ShortcutCatalog.all {
            #expect(ShortcutSpec.parse(entry.defaultText)?.text == entry.defaultText, "\(entry.id)")
        }
    }
}

@Suite struct ShortcutResolverTests {
    @Test func overridesReplaceRemoveOrAreIgnored() {
        #expect(ShortcutResolver.resolve(id: "a", defaultText: "cmd+n", overrides: [:])?.text == "cmd+n")
        #expect(ShortcutResolver.resolve(id: "a", defaultText: "cmd+n", overrides: ["a": "ctrl+n"])?.text == "ctrl+n")
        #expect(ShortcutResolver.resolve(id: "a", defaultText: "cmd+n", overrides: ["a": ""]) == nil)
        #expect(ShortcutResolver.resolve(id: "a", defaultText: "cmd+n", overrides: ["a": "none"]) == nil)
        #expect(ShortcutResolver.resolve(id: "a", defaultText: "cmd+n", overrides: ["a": "gibberish key"])?.text == "cmd+n")
        #expect(ShortcutResolver.resolve(id: "a", defaultText: "cmd+n", overrides: ["b": "ctrl+n"])?.text == "cmd+n")
    }

    @Test func conflictsAndUnknownIDsAreReported() {
        let defaults = [(id: "a", text: "cmd+n"), (id: "b", text: "cmd+t")]
        #expect(ShortcutResolver.conflicts(defaults: defaults, overrides: [:]).isEmpty)
        let clash = ShortcutResolver.conflicts(defaults: defaults, overrides: ["b": "cmd+n"])
        #expect(clash["cmd+n"]?.sorted() == ["a", "b"])
        #expect(ShortcutResolver.unknownIDs(defaults: defaults, overrides: ["zzz": "cmd+1", "a": "cmd+2"]) == ["zzz"])
    }

    @Test func theShippedDefaultsDoNotClash() {
        let ids = ShortcutCatalog.all.map(\.id)
        #expect(Set(ids).count == ids.count, "duplicate action ids")
        let clashes = ShortcutResolver.conflicts(defaults: ShortcutCatalog.defaults, overrides: [:])
        #expect(clashes.isEmpty, "default shortcuts used twice: \(clashes)")
    }

    @Test func everyDefaultHasASwiftUIForm() {
        for entry in ShortcutCatalog.all {
            #expect(ShortcutSpec.parse(entry.defaultText)?.keyboardShortcut != nil, "\(entry.id)")
        }
    }
}

@Suite struct WorkspaceOrderTests {
    @Test func targets() {
        #expect(WorkspaceOrder.targetIndex(for: "1", current: 2, count: 4) == 0)
        #expect(WorkspaceOrder.targetIndex(for: "99", current: 2, count: 4) == 3)
        #expect(WorkspaceOrder.targetIndex(for: "0", current: 2, count: 4) == 0)
        #expect(WorkspaceOrder.targetIndex(for: "first", current: 2, count: 4) == 0)
        #expect(WorkspaceOrder.targetIndex(for: "LAST", current: 0, count: 4) == 3)
        #expect(WorkspaceOrder.targetIndex(for: "up", current: 0, count: 4) == 0)
        #expect(WorkspaceOrder.targetIndex(for: "down", current: 3, count: 4) == 3)
        #expect(WorkspaceOrder.targetIndex(for: "down", current: 1, count: 4) == 2)
        #expect(WorkspaceOrder.targetIndex(for: "sideways", current: 1, count: 4) == nil)
        #expect(WorkspaceOrder.clamped(5, count: 0) == 0)
    }
}
