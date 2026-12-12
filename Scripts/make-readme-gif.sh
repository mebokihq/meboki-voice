#!/usr/bin/env bash
# Makes docs/images/popover.gif, the README's main image: the Ready popover, still except the microphone meter in
# the model row, which moves like someone talking (a made-up level, the same every run).
# Usage: Scripts/make-readme-gif.sh [width]     (default: the 2x render, 800 px; the README shows it at 400)
# Needs ffmpeg. Renders the 11 meter pictures with the DEBUG demo (`--popover-demo --frames`, ~25 s), then builds
# the GIF with one shared 96-color palette and only the changed rectangle stored per frame (~140 KB). The PNGs carry
# alpha: drop it first (format=rgb24), or every frame is stored whole.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WIDTH="${1:-}"
OUT="$ROOT/docs/images/popover.gif"
command -v ffmpeg >/dev/null || { echo "ffmpeg is missing: brew install ffmpeg"; exit 1; }
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

cd "$ROOT"
swift build --product MebokiVoice >/dev/null
.build/debug/MebokiVoice --popover-demo --frames "$TMP/frames"

# One line per 80 ms frame for ffmpeg's concat reader (the last file is listed twice so its duration counts).
LIST="$TMP/list.txt"
: > "$LIST"
last=""
while read -r n; do
  last="$TMP/frames/$(printf 'bars-%02d.png' "$n")"
  printf "file '%s'\nduration 0.08\n" "$last" >> "$LIST"
done < "$TMP/frames/sequence.txt"
printf "file '%s'\n" "$last" >> "$LIST"

ffmpeg -loglevel error -y -f concat -safe 0 -i "$LIST" \
  -vf "format=rgb24${WIDTH:+,scale=$WIDTH:-1:flags=lanczos},split[a][b];[a]palettegen=max_colors=96[p];[b][p]paletteuse=dither=none:diff_mode=rectangle" \
  -loop 0 "$OUT"
ls -l "$OUT"
