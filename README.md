<p align="center">
  <img src="docs/images/icon.png" width="96" alt="Meboki Voice icon">
</p>

<h1 align="center">Meboki Voice</h1>

<p align="center">
  Private voice dictation for macOS.<br>
  Hold a key, talk, let go: an open speech model (Parakeet or Whisper) runs on your Mac and types what you said into any app. Your voice never leaves your Mac.
</p>

<p align="center">
  <a href="https://github.com/mebokihq/meboki-voice/releases/latest">Download</a> ·
  <a href="#build-from-source">Build from source</a> ·
  <a href="https://meboki.com">Meboki</a> ·
  <a href="LICENSE">GPL-3.0</a>
</p>

<p align="center">
  <img src="docs/images/popover.gif" width="400" alt="The Meboki Voice menu-bar popover: Start dictation, key mode, language, model and microphone with a moving input level, recent dictations">
</p>

## Features

- **Works in any app:** hold **fn**, talk, let go, and the text is pasted into the field you were typing in. Apps that block paste get it typed.
- **Runs on your Mac:** Parakeet through [FluidAudio](https://github.com/FluidInference/FluidAudio) and Whisper through [WhisperKit](https://github.com/argmaxinc/WhisperKit), both on CoreML and the Neural Engine. Works offline after the model download.
- **Fast:** with Parakeet the text is in about a quarter of a second after you let go of the key (M2 Max).
- **Tidy text:** “um”, “uh” and stutters go, “comma”, “period”, “new line” and “quote … end quote” become punctuation (English), and names you add under **Your words** are spelled your way. Text a model makes up on silence or noise (“Thank you.”, “f f f f”) is left out.
- **History:** every dictation is kept on this Mac with its recording, to play back, copy or search, until you delete it or pick a shorter time. **⌃⌥V** pastes the last one again.
- **The island:** a dark capsule under the menu bar shows the live wave while you talk, then what was inserted. It never takes focus.
- **Hold to talk or Toggle,** any shortcut (a modifier alone, a key with ⌃ ⌥ ⌘, or a function key), **Esc** cancels.
- **No account, no telemetry.**
- **Try it for 7 days,** then a one-time licence keeps dictation on (see [Trial and licence](#trial-and-licence)).

## Install

**Requirements:** Apple Silicon Mac, macOS 14 or later, about 0.5 to 0.7 GB of free disk for a model.

1. [Download the DMG](https://github.com/mebokihq/meboki-voice/releases/latest) and drag Meboki Voice to Applications. It's signed with a Developer ID and notarized by Apple.
2. Open it. The Welcome window walks you through setup:
   - choose the speech model (Parakeet TDT 0.6B v3 is recommended, about 480 MB, downloaded once);
   - allow the **Microphone**;
   - turn on Meboki Voice in **System Settings › Privacy & Security › Accessibility** (to paste into other apps and to see the dictation key);
   - try it in a box on the page.

Reopen the guide any time: right-click the menu-bar icon › Welcome Guide.

If **fn** opens the emoji picker or Apple's dictation, set **System Settings › Keyboard › “Press 🌐 key to”** to **Do Nothing**, or pick another shortcut in Settings › General.

## Usage

| Key | Action |
|---|---|
| Hold fn | Talk; let go to insert (Hold to talk) |
| fn, then fn again | Start and stop (Toggle) |
| Esc | Cancel: nothing is inserted or saved |
| ⌃⌥V | Paste the last dictation again |

The text goes into the app that was focused when you pressed the key. If you switch apps while talking, it's copied instead; in a password field nothing is inserted. After pasting, your clipboard is put back.

Click the menu-bar icon for the popover (start and stop, key mode, language, model and microphone, recent dictations). Right-click it for the menu.

## Models

| Model | Languages | Download | Engine |
|---|---|---|---|
| Parakeet TDT 0.6B v3 (recommended) | 25 European | 483 MB | FluidAudio |
| Parakeet Ultra | 25 European, more accurate | 632 MB | FluidAudio |
| Whisper Large v3 Turbo | 99 | 648 MB | WhisperKit |

Models come from pinned Hugging Face commits, each file checked with SHA-256, into `~/Library/Application Support/Meboki Voice/Models`. Accuracy and speed on a public test set: [eval/README.md](eval/README.md).

## Settings

Click the menu-bar icon, then the gear (or press ⌘,).

| Pane | What you set |
|---|---|
| General | Shortcut, Hold to talk or Toggle, spoken language, paste or type, restore clipboard, space after, launch at login, menu-bar icon, sounds, the island, updates |
| History | Keep dictations (Off, 1 day, 7 days, 30 days, until deleted), play, copy, delete, search, clear all |
| Models | Download, switch, pause and delete models; unload when idle |
| Microphone | Input device, level test, stop after silence (Toggle), longest dictation |
| Text | Remove filler words, spoken punctuation, Your words |
| Privacy | What is sent (no audio, ever), where recordings are kept, logs (off by default) |

<p align="center">
  <img src="docs/images/history.jpg" width="720" alt="Settings › History: dictations by day, each with play, waveform, text, app, time, words, Copy and delete">
</p>

## Privacy

- Audio is recorded only while the key is held, and turned into text on your Mac. It's never sent anywhere.
- The microphone is closed whenever you're not dictating.
- Logs are off by default; when on, they hold timings and word counts, never what you said.
- The only network use: model downloads from Hugging Face, in the signed app one update check a day (a plain request for the public list of versions; Settings › General › Updates turns it off), and with a licence one download a day of the public list of refunded keys.

## Trial and licence

The source code is free under GPL-3.0. The signed app from meboki.com has a 7-day trial, counting only days you dictate. Two days before the end and on the last day, the island says so. After that, dictation needs a licence: holding the key no longer opens the microphone, and a window explains once what still works. History (play, copy, search), Paste last (⌃⌥V), Settings and your models keep working, so your recordings stay yours.

A licence is a one-time purchase for one Mac, with no subscription. Buy it from Settings › Licence or the popover; the key (`MEBOKI-VOICE-…`) arrives by email and is activated by its link or by pasting it in Settings › Licence. A key for Meboki, the grammar app, doesn't unlock Meboki Voice.

The key is checked offline on your Mac. No account, no sign-in. With a licence installed, Meboki Voice downloads the public list of refunded keys from meboki.com once a day; nothing about you or your key is sent.

## Known limits

- Inserting needs Accessibility. Paste is blocked in some apps: switch Settings › General › Insert by to **Type**.
- Parakeet understands 25 European languages; for others pick Whisper Large v3 Turbo.
- Spoken punctuation and Your words matching are English-first.
- The first use of a model after its download takes a while (the Neural Engine compiles it once).
- No live text in the island yet: the text appears when you let go.

## Build from source

Needs Xcode 26 (selected with `xcode-select`) and a code-signing identity (a Developer ID, or a self-signed "Local Code Signing" certificate made in Keychain Access).

```sh
swift build --product MebokiVoice && swift test   # always name the product
Scripts/make-app.sh --install                     # build, sign, copy to ~/Applications, open
Scripts/make-app.sh --debug --install             # DEBUG build (log on, demo flags)
```

A plain `swift build` also builds FluidAudio's command-line tool, which needs package traits this project turns off. Builds you make yourself have no auto-updater. Updates and releases: [docs/releasing.md](docs/releasing.md).

## Development

```sh
swift test                                              # core unit tests (key gestures, clean-up, history, WER)
.build/debug/MebokiVoice --island-demo                  # every island state in turn
.build/debug/MebokiVoice --settings-demo history        # Settings with made-up state (any pane)
.build/debug/MebokiVoice --popover-demo listening       # the popover
.build/debug/MebokiVoice --onboarding-demo try          # a Welcome window page
.build/debug/MebokiVoice --whats-new-demo               # the What's new window
```

| Path | What it holds |
|---|---|
| `Packages/Core` | `MebokiVoiceCore`: catalog, pinned model files, key gestures, text clean-up, history, word error rate, update rules. No AppKit. |
| `Packages/Engines` | `MebokiVoiceEngines`: Parakeet (FluidAudio) and Whisper (WhisperKit) behind `SpeechEngine`. |
| `App/Sources/MebokiVoice` | The menu-bar app: audio capture, key monitor, inserting text, island, popover, Settings, History, onboarding, updates. |
| `App/WhatsNew`, `App/Art` | What's new text per release; icon and DMG background (SVG sources). |
| `eval/` | `voice-bench`, the test set and results. See [eval/README.md](eval/README.md). |
| `Scripts/` | `make-app.sh`, `release.sh`, `test-update.sh`, `make-dmg.sh`, `make-art.sh`, `make-readme-gif.sh`, `check-whats-new.py`, `pin-models.py`. |

Logs: `~/Library/Logs/Meboki Voice/`.

## Contributing

Issues and pull requests are welcome.

- Run `swift test` before opening a pull request.
- Changes to an engine, the model files, the voice detection or the text clean-up need a `voice-bench` run; include the numbers in the pull request.
- Report security issues privately to support@meboki.com.

## Licence

[GPL-3.0](LICENSE). Contributions are accepted under the same licence.

Parakeet weights: CC-BY-4.0 (NVIDIA; Parakeet Ultra by Moondream). Whisper weights: MIT (OpenAI). FluidAudio: Apache-2.0. WhisperKit: MIT. Sparkle: MIT.
