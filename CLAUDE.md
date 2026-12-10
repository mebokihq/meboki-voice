# CLAUDE.md

Guidance for Claude Code in this repository.

## What this is

**Meboki Voice**: an open-source (GPL-3.0), local voice-dictation menu-bar app for macOS (Apple Silicon, macOS 14+).
Hold a key (fn by default), talk, let go: the audio is transcribed on the Mac (Parakeet through FluidAudio, Whisper
through WhisperKit) and the text is pasted into the app that was focused when the key went down.

It's a sibling of Meboki (`mebokihq/meboki`) and copies code from it (each copied file says so in its header); it
never links to or imports it.

Quick start: `swift build --product MebokiVoice && swift test` (always name the product: a plain `swift build` also builds FluidAudio's CLI, which fails without the TTS and Diarizer traits this package turns off), then `Scripts/make-app.sh --install` to try the real app.

## Rules

- **No audio or text leaves the Mac.** The only network use is model downloads from Hugging Face.
- **An idle app never holds the microphone.** `AudioCapture` starts at key-down and stops at key-up.
- **Never log what was said**: logs carry word counts and timings only.
- **Insert only into the app that had focus at key-down.** If focus moved, copy instead. If secure input is on,
  insert nothing.
- **Eval gate:** any change to an engine, the model files, the VAD or the text clean-up needs a `voice-bench` run
  (`eval/README.md`), with the numbers recorded next to the change.
- Keep `MebokiVoiceCore` free of AppKit and CoreML; put testable logic there (key gestures, text clean-up, WER)
  and test it with Swift Testing.
- Engines live in `MebokiVoiceEngines` behind `SpeechEngine`; the app and `voice-bench` use the same code.

## Layout

- `Packages/Core/Sources/MebokiVoiceCore`: `Catalog` (models), `SpeechEngine` protocol, `KeyGesture` (hold /
  toggle / Esc / shortcut detection), `InsertText`, `WordErrorRate`, `AudioLevel`, `LevelMeter` (island wave, `DictationWords`).
- `Packages/Engines/Sources/MebokiVoiceEngines`: `ParakeetEngine` (FluidAudio), `WhisperKitEngine`,
  `AudioFileReader`, `MemoryFootprint`, `Engines.make`.
- `App/Sources/MebokiVoice`: `AppDelegate` (the dictation loop and the stage-1 menu), `Audio/AudioCapture`
  (AVAudioEngine → 16 kHz mono), `Keys/KeyMonitor` (CGEventTap: modifier-only keys, Esc while recording),
  `Insert/Inserter` (paste with clipboard restore, or typing), `Island/` (`IslandPanel`, `IslandView`, `IslandStyle`,
  `IslandDemo`: `MebokiVoice --island-demo [state]` previews the states), `MenuBar/StatusItem`, `Prefs`, `Log`.
- `eval/`: `bench/` (`voice-bench`), `testset/fetch.py`, `report.py`, `results/`.

## Workflow

- Commit only when asked, on `master`. Commits and tags are SSH-signed.
- After app changes: `swift build --product MebokiVoice && swift test`, then `Scripts/make-app.sh --install`.
- Testing on the user's Mac: never send blind keystrokes (⌘W, Return) to other apps, never test by pressing Return
  in chat or mail apps, and prefer asking the user to test by hand.
