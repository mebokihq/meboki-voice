# Meboki Voice

Local voice dictation for macOS. Hold a key, talk, let go, and the text appears in whatever app you're typing in.
An open speech model (Parakeet or Whisper) runs on your Mac; no audio leaves it. No account, no telemetry.

Apple Silicon, macOS 14 or later. Early development: the dictation loop, the island, Settings, onboarding, History
and the text clean-up work; signed releases come next.

## Build and run

```sh
swift build --product MebokiVoice && swift test   # name the product: a plain `swift build` also builds FluidAudio's CLI, which needs the traits this package turns off
Scripts/make-app.sh --install     # builds Meboki Voice.app, copies it to ~/Applications and opens it
```

On first launch, allow Accessibility (to paste into other apps and to see the dictation key) and the Microphone.
Then pick **Download Parakeet TDT 0.6B v3** in the menu-bar menu (about 460 MB, once).

**Dictate:** hold **fn** and talk; let go to insert. **Esc** cancels. Other keys (Right ⌘, Right ⌥, Right ⌃) and a
Toggle mode are in the menu. If fn opens the emoji picker or Apple's dictation, set System Settings › Keyboard ›
“Press 🌐 key to” to **Do Nothing**.

Before it goes in, the text is cleaned up (Settings › Text): “um” and “uh” and words said twice are dropped, “comma”,
“period” and “new line” become punctuation (English), names from **Your words** are spelled your way, and text a
model makes up on silence or noise (“Thank you.”, “f f f f”) is left out.

The text is pasted (your clipboard is put back right after) or, for apps that block paste, typed. If you switch
apps while talking, the text is copied instead of inserted; in a password field nothing is inserted.

## Models

| Model | Languages | Download | Engine |
|---|---|---|---|
| Parakeet TDT 0.6B v3 (default) | 25 European | 460 MB | [FluidAudio](https://github.com/FluidInference/FluidAudio) (CoreML, Neural Engine) |
| Parakeet Ultra | 25 European | 600 MB | FluidAudio |
| Whisper Large v3 Turbo | 99 | 616 MB | [WhisperKit](https://github.com/argmaxinc/WhisperKit) (CoreML) |

Models are downloaded from Hugging Face into `~/Library/Application Support/Meboki Voice/Models`.
Accuracy and speed on a public test set: [eval/README.md](eval/README.md).

## Layout

| Path | What |
|---|---|
| `Packages/Core` | `MebokiVoiceCore`: pure Swift (catalog, engine protocol, key gestures, word error rate). Unit-tested. |
| `Packages/Engines` | `MebokiVoiceEngines`: the speech engines (FluidAudio, WhisperKit) behind `SpeechEngine`. |
| `App/Sources/MebokiVoice` | The menu-bar app: audio capture, key monitor, inserting text. |
| `eval/` | `voice-bench`, the test set and results. |
| `Scripts/` | Building the app. |

## Licence

GPL-3.0. Parakeet weights: CC-BY-4.0 (NVIDIA). Whisper weights: MIT (OpenAI). FluidAudio: Apache-2.0. WhisperKit: MIT.
