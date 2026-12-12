# Speech benchmark

Measures each engine and model on the same clips: word error rate, punctuation and capitals, time from the end of
a recording to the text, load time, memory and download size, and whether silence produces text.

**Any change to an engine, the model files, the VAD or the text clean-up needs a run here**, with the numbers
recorded next to the change.

## Test set

`python3 -I eval/testset/fetch.py` downloads the clips (only the start of each archive) and writes
`eval/testset/manifest.jsonl`. The audio goes to `eval/testset/audio/` and is never committed.

| Set | Clips | Source (licence) |
|---|---|---|
| `librispeech-clean` | 16, 2–35 s | LibriSpeech test-clean (CC-BY-4.0), English read speech |
| `librispeech-other` | 16 | LibriSpeech test-other (CC-BY-4.0), harder speakers |
| `librispeech-long` | 4, ~23–99 s | consecutive test-clean utterances of one chapter, joined |
| `fleurs-de`, `-es`, `-it`, `-nl`, `-fr` | 8 each | FLEURS dev (CC-BY-4.0), `google/fleurs` at a pinned commit |
| `silence` | 4 | generated: digital silence, pink and brown noise, 50 Hz hum. Any text is a hallucination. |
| `own` (optional) | yours | rows in `eval/testset/own.jsonl` (`id`, `audio`, `lang`, `ref`), audio next to it. Not committed. |

LibriSpeech references are upper-case without punctuation; FLEURS references keep both. Scoring normalizes case,
punctuation and English numbers 0–999 (`TranscriptNormalizer` in Core), so only the words count. The `punct` and
`caps` columns say how many transcripts have punctuation and start with a capital.

## Running

```sh
swift build -c release --product voice-bench
.build/release/voice-bench list
.build/release/voice-bench run --model parakeet-tdt-0.6b-v3            # downloads the model the first time
.build/release/voice-bench run --model whisper-small --lang clip        # pass each clip's language instead of auto
.build/release/voice-bench run --ggml ~/path/ggml-large-v3-turbo-q5_0.bin  # whisper.cpp via `whisper-server`, comparison only (not an app engine, PLAN D5)
python3 eval/report.py                                                  # tables from the latest eval/results/<date>/
.build/release/voice-bench clean [--lang en] < lines.txt                # the text clean-up alone on transcripts, one per line
```

Every clip is scored twice: the engine's text (`hyp`, WER) and what the app would insert (`clean`, clean WER): the
near-silence gate, `HallucinationFilter` and `TextCleanup` with the default Settings (fillers and spoken punctuation
on, no Your words; the clip's language with `--lang clip`, else the engine's). `report.py` shows `raw → clean`,
and silence clips with text before and after. The clean-up rules themselves are unit-tested in Core
(`TextCleanupTests`: false positives such as "um-brellas", "had had", "the trial period" stay).

Run one model per process (the runner does) and nothing heavy beside it. After a run that downloaded a model, run
it again with `--limit 1 --out eval/results/coldload` for the load time of a model already on disk;
`eval/report.py` picks it up.

Each run writes `eval/results/<date>/<model>.<lang>.jsonl` (one line per clip: reference, transcript, latency,
edits) and `<model>.<lang>.summary.json`.

Latency is transcription only, with the model loaded and warmed up: what the user waits for after letting go of
the key, minus inserting. Peak memory is the process's physical footprint; memory CoreML keeps on the Neural
Engine isn't all counted.
