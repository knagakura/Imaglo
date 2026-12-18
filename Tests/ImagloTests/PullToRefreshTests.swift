import AppKit
import Testing
@testable import Imaglo

@MainActor
@Test func aPullRefreshesOnlyOnceOnRelease() {
    let pull = PullToRefresh()
    var updates = 0
    func send(_ phase: PullToRefresh.Phase, _ y: CGFloat = 0) {
        pull.receive(phase, dy: y, atTop: true) { updates += 1 }
    }
    send(.began)
    send(.changed, 71)
    send(.ended)
    #expect(updates == 0)
    send(.began, 10)
    send(.changed, 62)
    #expect(pull.progress == 1)
    #expect(updates == 0)
    send(.changed, 30)
    send(.ended)
    send(.ended)
    send(.changed, 100)
    send(.ended)
    #expect(updates == 1)
    #expect(pull.progress == 0)
    send(.began, 72)
    send(.ended)
    #expect(updates == 2)
}

@MainActor
@Test func reachingTopReversingAndHorizontalSwipesDoNotRefresh() {
    let pull = PullToRefresh()
    func send(_ phase: PullToRefresh.Phase, x: CGFloat = 0, y: CGFloat = 0, top: Bool = true) {
        pull.receive(phase, dx: x, dy: y, atTop: top) { Issue.record("Unexpected reload") }
    }
    send(.began, y: 15, top: false)
    send(.changed, y: 100)
    send(.ended)
    send(.began, x: -50, y: 4)
    send(.changed, y: 100)
    send(.ended)
    send(.began, y: 90)
    send(.changed, y: -30)
    send(.ended)
    send(.began, y: 90)
    send(.cancelled)
    send(.ended)
    send(.began, y: 90)
    send(.ended, top: false)
    #expect(pull.progress == 0)
}

@MainActor
@Test func wheelBurstsWaitForIdleAndCancelWhenLeavingTheGallery() async throws {
    let pull = PullToRefresh()
    var updates = 0
    func tick(top: Bool = true) {
        pull.receive(.wheel, dy: 24, atTop: top) { updates += 1 }
    }
    tick(top: false)
    for _ in 0..<4 { tick() }
    #expect(pull.progress == 0)
    pull.cancel()
    for _ in 0..<5 { tick() }
    #expect(pull.progress == 1)
    pull.cancel()
    try await Task.sleep(for: .milliseconds(250))
    #expect(updates == 0)
    for _ in 0..<5 { tick() }
    #expect(updates == 0)
    let deadline = ContinuousClock.now + .seconds(2)
    while updates == 0 && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(20))
    }
    #expect(updates == 1)
    #expect(pull.progress == 0)
}
