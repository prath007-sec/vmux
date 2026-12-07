import Testing
import Foundation
@testable import VmuxProtocol

@Suite struct OSCNotificationTests {
    @Test func osc9IsABody() {
        #expect(OSCNotification.parse(code: 9, payload: "Build done") == .init(title: nil, body: "Build done"))
        #expect(OSCNotification.parse(code: 9, payload: "a;b") == .init(title: nil, body: "a;b"))
    }

    @Test func osc9ProgressReportsAreNotNotifications() {
        #expect(OSCNotification.parse(code: 9, payload: "4;1;50") == nil)
        #expect(OSCNotification.parse(code: 9, payload: "9;/some/dir") == nil)
    }

    @Test func osc777HasTitleAndBody() {
        #expect(OSCNotification.parse(code: 777, payload: "notify;Tests;All 12 passed; nice") == .init(title: "Tests", body: "All 12 passed; nice"))
        #expect(OSCNotification.parse(code: 777, payload: "notify;Only title") == .init(title: nil, body: "Only title"))
        #expect(OSCNotification.parse(code: 777, payload: "other;x;y") == nil)
        #expect(OSCNotification.parse(code: 777, payload: "notify;;") == nil)
    }

    @Test func osc99SeparatesMetadataFromText() {
        #expect(OSCNotification.parse(code: 99, payload: ";Hello") == .init(title: nil, body: "Hello"))
        #expect(OSCNotification.parse(code: 99, payload: "i=1:d=0:p=title;Deploy") == .init(title: "Deploy", body: ""))
        #expect(OSCNotification.parse(code: 99, payload: "i=1:p=body;finished") == .init(title: nil, body: "finished"))
        #expect(OSCNotification.parse(code: 99, payload: "i=1;") == nil)
    }

    @Test func emptyAndUnknownAreIgnored() {
        #expect(OSCNotification.parse(code: 9, payload: "") == nil)
        #expect(OSCNotification.parse(code: 52, payload: "c;abc") == nil)
    }
}

@Suite struct NotificationPolicyTests {
    func ctx(_ source: String, focused: Bool = false, active: Bool = true, agent: Bool = false, repeated: Bool = false) -> NotificationPolicy.Context {
        .init(source: source, isFocused: focused, appIsActive: active, agentIsReporting: agent, isRepeat: repeated)
    }

    @Test func unfocusedPaneGetsEverything() {
        let e = NotificationPolicy.effects(for: ctx("agent", active: false))
        #expect(e == .init(record: true, markUnread: true, banner: true, requestAttention: true))
        #expect(NotificationPolicy.effects(for: ctx("agent")).requestAttention == false)
    }

    @Test func focusedPaneIsRecordedQuietly() {
        let e = NotificationPolicy.effects(for: ctx("agent", focused: true))
        #expect(e == .init(record: true, markUnread: false, banner: false, requestAttention: false))
    }

    @Test func finishedCommandYouWatchedIsDropped() {
        #expect(NotificationPolicy.effects(for: ctx("shell-hook", focused: true)) == .none)
        #expect(NotificationPolicy.effects(for: ctx("shell-hook")).banner)
    }

    @Test func escapeSequenceNotificationsYieldToAgentHooks() {
        #expect(NotificationPolicy.effects(for: ctx("osc9", agent: true)) == .none)
        #expect(NotificationPolicy.effects(for: ctx("osc777", agent: false)).record)
        #expect(NotificationPolicy.effects(for: ctx("agent", agent: true)).record)
    }

    @Test func repeatsAreDropped() {
        #expect(NotificationPolicy.effects(for: ctx("cli", repeated: true)) == .none)
    }

    @Test func scriptedNotificationsShowEvenWhenFocused() {
        let e = NotificationPolicy.effects(for: ctx("cli", focused: true))
        #expect(e.markUnread && e.banner)
    }
}
