import Foundation
import Testing
@testable import MebokiVoiceCore

@Suite struct KeyGestureTests {
    let t0 = Date(timeIntervalSinceReferenceDate: 0)

    @Test func holdStartsAndStops() {
        var g = KeyGesture(mode: .hold)
        #expect(g.keyDown(at: t0) == .start)
        #expect(g.keyDown(at: t0 + 0.1) == .none)  // auto-repeat
        #expect(g.keyUp(at: t0 + 2) == .stop)
        #expect(!g.isRecording)
    }

    @Test func holdShortPressCancels() {
        var g = KeyGesture(mode: .hold, minimumHold: 0.25)
        #expect(g.keyDown(at: t0) == .start)
        #expect(g.keyUp(at: t0 + 0.1) == .cancel)
    }

    @Test func holdWithOtherKeyIsAShortcut() {
        var g = KeyGesture(mode: .hold)
        #expect(g.keyDown(at: t0) == .start)
        #expect(g.otherKey() == .cancel)
        #expect(g.keyUp(at: t0 + 1) == .none)
    }

    @Test func escapeCancels() {
        var g = KeyGesture(mode: .hold)
        _ = g.keyDown(at: t0)
        #expect(g.escape() == .cancel)
        #expect(g.keyUp(at: t0 + 1) == .none)
        #expect(g.escape() == .none)
    }

    @Test func toggleStartsOnFirstPressStopsOnSecond() {
        var g = KeyGesture(mode: .toggle)
        #expect(g.keyDown(at: t0) == .start)
        #expect(g.keyUp(at: t0 + 0.1) == .none)
        #expect(g.isRecording)
        #expect(g.otherKey() == .none)  // typing while recording isn't a key press of ours
        #expect(g.keyDown(at: t0 + 5) == .stop)
        #expect(g.keyUp(at: t0 + 5.1) == .none)
        #expect(!g.isRecording)
    }

    @Test func toggleShortcutCancels() {
        var g = KeyGesture(mode: .toggle)
        #expect(g.keyDown(at: t0) == .start)
        #expect(g.otherKey() == .cancel)
        #expect(g.keyUp(at: t0 + 0.2) == .none)
        #expect(!g.isRecording)
    }

    @Test func otherKeyWithoutPressDoesNothing() {
        var g = KeyGesture(mode: .hold)
        #expect(g.otherKey() == .none)
        #expect(g.keyUp(at: t0) == .none)
    }
}

@Suite struct InsertTextTests {
    @Test func trimsAndAddsSpace() {
        #expect(InsertText.prepare("  Hello there. ", addSpaceAfter: true) == "Hello there. ")
        #expect(InsertText.prepare("Hello", addSpaceAfter: false) == "Hello")
        #expect(InsertText.prepare("  ", addSpaceAfter: true) == "")
        #expect(InsertText.wordCount("One two  three.") == 3)
    }
}
