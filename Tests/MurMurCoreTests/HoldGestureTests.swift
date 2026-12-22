import Testing

@testable import MurMurCore

@Suite struct HoldGestureTests {
    @Test func holdToTalk() {
        var key = HoldGesture()
        #expect(key.keyDown(at: 0) == .start)
        #expect(key.keyDown(at: 0.1) == nil)
        #expect(key.keyUp(at: 2) == .finish)
        #expect(key.phase == .idle)
    }

    @Test func doubleTapTalksHandsFree() {
        var key = HoldGesture()
        #expect(key.keyDown(at: 0) == .start)
        #expect(key.keyUp(at: 0.1) == nil)
        #expect(key.keyDown(at: 0.3) == .lock)
        #expect(key.keyUp(at: 0.4) == nil)
        #expect(key.otherKey(at: 5) == nil)
        #expect(key.keyDown(at: 9) == .finish)
        #expect(key.keyUp(at: 9.1) == nil)
    }

    @Test func singleTapLeavesNothingBehind() {
        var key = HoldGesture()
        _ = key.keyDown(at: 0)
        _ = key.keyUp(at: 0.1)
        #expect(key.expire(at: 0.2) == nil)
        #expect(key.expire(at: 0.5) == .cancel)
        #expect(key.expire(at: 0.6) == nil)
    }

    @Test func shortcutsCancelButLateKeysDoNot() {
        var key = HoldGesture()
        _ = key.keyDown(at: 0)
        #expect(key.otherKey(at: 0.2) == .cancel)
        #expect(key.keyUp(at: 0.3) == nil)
        _ = key.keyDown(at: 10)
        #expect(key.otherKey(at: 15) == nil)
        #expect(key.keyUp(at: 16) == .finish)
    }

    @Test func menuToggle() {
        var key = HoldGesture()
        #expect(key.cancel() == nil)
        #expect(key.toggle() == .start)
        #expect(key.toggle() == .finish)
        #expect(key.toggle() == .start)
        #expect(key.cancel() == .cancel)
    }
}
