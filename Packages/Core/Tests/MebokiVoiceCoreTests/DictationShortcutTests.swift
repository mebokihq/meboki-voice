import Foundation
import Testing
@testable import MebokiVoiceCore

@Suite struct DictationShortcutTests {
    @Test func defaultIsFn() {
        #expect(DictationShortcut.default.glyphs == ["fn"])
        #expect(DictationShortcut.default.isFn)
    }

    @Test func comboNeedsAModifierUnlessFunctionKey() {
        #expect(DictationShortcut.record(keyCode: 49, modifiers: [], key: "Space") == .failure(.needsModifier))
        #expect(DictationShortcut.record(keyCode: 2, modifiers: [.shift], key: "D") == .failure(.needsModifier))
        #expect(DictationShortcut.record(keyCode: 96, modifiers: [], key: "F5")
                == .success(DictationShortcut.combo(keyCode: 96, modifiers: [], key: "F5")))
        let s = DictationShortcut.record(keyCode: 49, modifiers: [.control, .option], key: "Space")
        #expect(s == .success(DictationShortcut.combo(keyCode: 49, modifiers: [.control, .option], key: "Space")))
    }

    @Test func glyphsInSystemOrder() {
        let s: DictationShortcut = .combo(keyCode: 49, modifiers: [.command, .control, .option], key: "Space")
        #expect(s.glyphs == ["⌃", "⌥", "⌘", "Space"])
        #expect(s.display == "⌃⌥⌘Space")
        #expect(DictationShortcut.modifier(.rightCommand).display == "Right ⌘")
    }

    @Test func matchesExactModifiers() {
        let s: DictationShortcut = .combo(keyCode: 49, modifiers: [.control, .option], key: "Space")
        #expect(s.matchesKeyDown(keyCode: 49, modifiers: [.control, .option]))
        #expect(!s.matchesKeyDown(keyCode: 49, modifiers: [.control, .option, .shift]))
        #expect(!s.matchesKeyDown(keyCode: 48, modifiers: [.control, .option]))
        #expect(!DictationShortcut.default.matchesKeyDown(keyCode: 63, modifiers: []))
    }

    @Test func roundTripsThroughJSON() {
        for s in [DictationShortcut.default, .modifier(.rightOption),
                  .combo(keyCode: 96, modifiers: [], key: "F5")] {
            #expect(DictationShortcut.decode(s.encoded()) == s)
        }
        #expect(DictationShortcut.decode(Data("nope".utf8)) == nil)
    }

    @Test func modifierKeyFromCode() {
        #expect(ModifierKey(keyCode: 63) == .fn)
        #expect(ModifierKey(keyCode: 54) == .rightCommand)
        #expect(ModifierKey(keyCode: 55) == nil)  // left ⌘ isn't offered
    }
}
