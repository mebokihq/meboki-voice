# Meboki Voice

Local voice dictation for macOS. Hold a key, talk, let go, and the text appears in whatever app you're typing in.
An open speech model (Parakeet or Whisper) runs on your Mac; no audio leaves it. No account, no telemetry.

Apple Silicon, macOS 14 or later.

## Install

Download the newest `MebokiVoice-<version>.dmg` from [Releases](https://github.com/mebokihq/meboki-voice/releases)
(signed with a Developer ID and notarized by Apple), open it and drag Meboki Voice to Applications. The app checks
for updates once a day (Settings › General › Updates turns that off): a plain request for the public list of versions,
nothing about you, your audio or your text.

## Build from source

```sh
swift build --product MebokiVoice && swift test   # name the product: a plain `swift build` also builds FluidAudio's CLI, which needs the traits this package turns off
Scripts/make-app.sh --install     # builds Meboki Voice.app, copies it to ~/Applications and opens it
```

A build from source has no updater. Releases: [docs/releasing.md](docs/releasing.md).

## Use

On first launch the Welcome window picks a model (Parakeet TDT 0.6B v3 by default, about 480 MB, downloaded once)
and asks for the Microphone and Accessibility (to paste into other apps and to see the dictation key).

**Dictate:** hold **fn** and talk; let go to insert. **Esc** cancels. Any other shortcut (a modifier alone, a key
with ⌃ ⌥ ⌘, or a function key) and a Toggle mode are in Settings › General. If fn opens the emoji picker or Apple's
dictation, set System Settings › Keyboard › “Press 🌐 key to” to **Do Nothing**.

**History** (Settings › History) keeps every dictation with its recording on this Mac until you delete it, or for
the time you pick (Off, 1 day, 7 days, 30 days). Play it back, copy the text, search. **⌃⌥V** pastes the last one again.

Before it goes in, the text is cleaned up (Settings › Text): “um” and “uh” and words said twice are dropped, “comma”,
“period” and “new line” become punctuation (English), names from **Your words** are spelled your way, and text a
model makes up on silence or noise (“Thank you.”, “f f f f”) is left out.

The text is pasted (your clipboard is put back right after) or, for apps that block paste, typed. If you switch
apps while talking, the text is copied instead of inserted; in a password field nothing is inserted.

## Models

| Model | Languages | Download | Engine |
|---|---|---|---|
| Parakeet TDT 0.6B v3 (default) | 25 European | 483 MB | [FluidAudio](https://github.com/FluidInference/FluidAudio) (CoreML, Neural Engine) |
| Parakeet Ultra | 25 European | 632 MB | FluidAudio |
| Whisper Large v3 Turbo | 99 | 648 MB | [WhisperKit](https://github.com/argmaxinc/WhisperKit) (CoreML) |

Models are downloaded from pinned Hugging Face commits, each file checked with SHA-256, into `~/Library/Application Support/Meboki Voice/Models`.
Accuracy and speed on a public test set: [eval/README.md](eval/README.md).

## Layout

| Path | What |
|---|---|
| `Packages/Core` | `MebokiVoiceCore`: pure Swift (catalog, engine protocol, key gestures, word error rate). Unit-tested. |
| `Packages/Engines` | `MebokiVoiceEngines`: the speech engines (FluidAudio, WhisperKit) behind `SpeechEngine`. |
| `App/Sources/MebokiVoice` | The menu-bar app: audio capture, key monitor, inserting text, island, Settings, History, updates. |
| `App/WhatsNew`, `App/Art` | The What's new text per release; the icon and DMG background (SVG sources). |
| `eval/` | `voice-bench`, the test set and results. |
| `Scripts/` | `make-app.sh` (build and sign), `release.sh` (notarized DMG and appcast), `test-update.sh`, `make-dmg.sh`, `make-art.sh`, `check-whats-new.py`, `pin-models.py`. |

## Licence

GPL-3.0. Parakeet weights: CC-BY-4.0 (NVIDIA). Whisper weights: MIT (OpenAI). FluidAudio: Apache-2.0. WhisperKit: MIT. Sparkle: MIT.
