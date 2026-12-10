#!/usr/bin/env python3
"""Builds the benchmark test set (eval/README.md): downloads public speech clips, converts them to 16 kHz mono WAV
in eval/testset/audio/ and writes eval/testset/manifest.jsonl. The audio is never committed; this script and the
manifest are. Needs ffmpeg.

Sets (all CC-BY-4.0):
  librispeech-clean, librispeech-other  LibriSpeech test-clean / test-other (openslr.org/12), English read speech
  librispeech-long                      several test-clean utterances of one chapter joined (~30 s and ~90 s)
  fleurs-de, -es, -it, -nl, -fr         FLEURS dev (google/fleurs on Hugging Face, pinned commit), read sentences
  silence                               generated: digital silence, low noise, mains hum (must give no text)
  own                                   your own recordings, listed in eval/testset/own.jsonl (optional, not public)

Only the first part of each archive is downloaded: the script stops reading once it has its clips.

Usage: python3 -I eval/testset/fetch.py [--per-set N]
"""
import argparse
import csv
import io
import json
import os
import subprocess
import sys
import tarfile
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
AUDIO = os.path.join(HERE, "audio")
CACHE = os.path.join(HERE, "cache")
MANIFEST = os.path.join(HERE, "manifest.jsonl")

LIBRI = {
    "librispeech-clean": "https://www.openslr.org/resources/12/test-clean.tar.gz",
    "librispeech-other": "https://www.openslr.org/resources/12/test-other.tar.gz",
}
FLEURS_COMMIT = "70bb2e84b976b7e960aa89f1c648e09c59f894dd"
FLEURS_BASE = f"https://huggingface.co/datasets/google/fleurs/resolve/{FLEURS_COMMIT}/data"
FLEURS = {"de": "de_de", "es": "es_419", "it": "it_it", "nl": "nl_nl", "fr": "fr_fr"}

UA = {"User-Agent": "meboki-voice-eval/0.1"}


def ffmpeg(args):
    subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", *args], check=True)


def to_wav(src_bytes, ext, dest):
    tmp = os.path.join(CACHE, "tmp" + ext)
    with open(tmp, "wb") as f:
        f.write(src_bytes)
    ffmpeg(["-i", tmp, "-ac", "1", "-ar", "16000", "-c:a", "pcm_s16le", dest])
    os.remove(tmp)


def duration(path):
    out = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", path],
                         capture_output=True, text=True, check=True).stdout
    return round(float(out.strip()), 2)


def stream_tar(url):
    req = urllib.request.Request(url, headers=UA)
    resp = urllib.request.urlopen(req)
    return resp, tarfile.open(fileobj=resp, mode="r|gz")


def fetch_libri(name, url, chapters_wanted):
    """Reads whole chapters (flac + transcript) until `chapters_wanted` are complete."""
    print(f"{name}: streaming {url}")
    flacs, trans, done = {}, {}, []
    resp, tar = stream_tar(url)
    for m in tar:
        if not m.isfile():
            continue
        base = os.path.basename(m.name)
        chapter = os.path.dirname(m.name)
        if base.endswith(".flac"):
            flacs.setdefault(chapter, {})[base[:-5]] = tar.extractfile(m).read()
        elif base.endswith(".trans.txt"):
            trans[chapter] = tar.extractfile(m).read().decode()
        for ch in list(trans):
            if ch not in done and ch in flacs and len(flacs[ch]) >= len(trans[ch].strip().splitlines()):
                done.append(ch)
        if len(done) >= chapters_wanted:
            break
    resp.close()
    chapters = []
    for ch in done:
        utts = []
        for line in trans[ch].strip().splitlines():
            uid, text = line.split(" ", 1)
            if uid in flacs[ch]:
                utts.append((uid, text, flacs[ch][uid]))
        chapters.append(utts)
    return chapters


def pick_spread(items, n, key):
    """n items spread over the range of `key` (short to long)."""
    items = sorted(items, key=key)
    if len(items) <= n:
        return items
    step = (len(items) - 1) / (n - 1)
    return [items[round(i * step)] for i in range(n)]


def libri_sets(per_set):
    rows = []
    for name, url in LIBRI.items():
        chapters = fetch_libri(name, url, 3 if name == "librispeech-clean" else 2)
        converted = []
        for utts in chapters:
            for uid, text, data in utts:
                dest = os.path.join(AUDIO, f"{uid}.wav")
                if not os.path.exists(dest):
                    to_wav(data, ".flac", dest)
                converted.append((uid, text, dest, duration(dest)))
        for uid, text, dest, secs in pick_spread(converted, per_set, key=lambda r: r[3]):
            rows.append(dict(id=uid, audio=f"audio/{uid}.wav", lang="en", ref=text, set=name, seconds=secs))
        if name == "librispeech-clean":
            rows += long_clips(chapters, converted)
    return rows


def long_clips(chapters, converted):
    """Joins consecutive utterances of one chapter into ~30 s and ~90 s clips."""
    by_id = {c[0]: c for c in converted}
    rows = []
    # (target seconds, chapter, first utterance): four different stretches of speech.
    for target, ch, start in ((30, 0, 0), (30, 1, 0), (90, 2, 0), (90, 0, 8)):
        utts = chapters[ch % len(chapters)]
        chosen, total = [], 0.0
        for uid, text, _ in utts[start:] + utts[:start]:
            secs = by_id[uid][3]
            if chosen and total + secs > target * 1.15 and total >= target * 0.7:
                break
            chosen.append(by_id[uid])
            total += secs
            if total >= target:
                break
        cid = f"long-{target}s-{chosen[0][0]}"
        dest = os.path.join(AUDIO, f"{cid}.wav")
        if not os.path.exists(dest):
            lst = os.path.join(CACHE, "concat.txt")
            with open(lst, "w") as f:
                for c in chosen:
                    f.write(f"file '{c[2]}'\n")
            ffmpeg(["-f", "concat", "-safe", "0", "-i", lst, "-c", "copy", dest])
        rows.append(dict(id=cid, audio=f"audio/{cid}.wav", lang="en", ref=" ".join(c[1] for c in chosen),
                         set="librispeech-long", seconds=duration(dest)))
    return rows


def fleurs_sets(per_set):
    rows = []
    for lang, folder in FLEURS.items():
        tsv_url = f"{FLEURS_BASE}/{folder}/dev.tsv"
        print(f"fleurs-{lang}: {tsv_url}")
        text = urllib.request.urlopen(urllib.request.Request(tsv_url, headers=UA)).read().decode()
        refs, seen_ids = {}, set()
        for r in csv.reader(io.StringIO(text), delimiter="\t", quoting=csv.QUOTE_NONE):
            if len(r) >= 3 and r[0] not in seen_ids:
                seen_ids.add(r[0])  # one speaker per sentence
                refs[r[1]] = (r[0], r[2])
        resp, tar = stream_tar(f"{FLEURS_BASE}/{folder}/audio/dev.tar.gz")
        got = 0
        for m in tar:
            base = os.path.basename(m.name)
            if not m.isfile() or base not in refs:
                continue
            sid, ref = refs.pop(base)
            cid = f"fleurs-{lang}-{sid}"
            dest = os.path.join(AUDIO, f"{cid}.wav")
            if not os.path.exists(dest):
                to_wav(tar.extractfile(m).read(), ".wav", dest)
            rows.append(dict(id=cid, audio=f"audio/{cid}.wav", lang=lang, ref=ref, set=f"fleurs-{lang}",
                             seconds=duration(dest)))
            got += 1
            if got >= per_set:
                break
        resp.close()
    return rows


def silence_set():
    specs = [
        ("silence-digital-3s", ["-f", "lavfi", "-i", "anullsrc=r=16000:cl=mono", "-t", "3"]),
        ("silence-pink-6s", ["-f", "lavfi", "-i", "anoisesrc=r=16000:c=pink:a=0.003:seed=1", "-t", "6"]),
        ("silence-brown-10s", ["-f", "lavfi", "-i", "anoisesrc=r=16000:c=brown:a=0.02:seed=2", "-t", "10"]),
        ("silence-hum-5s", ["-f", "lavfi", "-i", "sine=f=50:r=16000", "-af", "volume=0.01", "-t", "5"]),
    ]
    rows = []
    for cid, args in specs:
        dest = os.path.join(AUDIO, f"{cid}.wav")
        if not os.path.exists(dest):
            ffmpeg([*args, "-ac", "1", "-ar", "16000", "-c:a", "pcm_s16le", dest])
        rows.append(dict(id=cid, audio=f"audio/{cid}.wav", lang="", ref="", set="silence", seconds=duration(dest)))
    return rows


def own_set():
    """Your own recordings: eval/testset/own.jsonl rows with id, audio (relative to this folder), lang, ref."""
    path = os.path.join(HERE, "own.jsonl")
    if not os.path.exists(path):
        return []
    rows = []
    for line in open(path):
        if line.strip():
            r = json.loads(line)
            r.setdefault("set", "own")
            r["seconds"] = duration(os.path.join(HERE, r["audio"]))
            rows.append(r)
    return rows


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--per-set", type=int, default=16, help="clips per LibriSpeech set (FLEURS: half)")
    a = ap.parse_args()
    os.makedirs(AUDIO, exist_ok=True)
    os.makedirs(CACHE, exist_ok=True)
    rows = libri_sets(a.per_set) + fleurs_sets(max(1, a.per_set // 2)) + silence_set() + own_set()
    with open(MANIFEST, "w") as f:
        for r in rows:
            f.write(json.dumps(r, ensure_ascii=False) + "\n")
    by_set = {}
    for r in rows:
        by_set.setdefault(r["set"], []).append(r["seconds"])
    for s, secs in by_set.items():
        print(f"{s:20} {len(secs):3} clips  {sum(secs):6.0f} s")
    print(f"{len(rows)} clips → {MANIFEST}")


if __name__ == "__main__":
    sys.exit(main())
