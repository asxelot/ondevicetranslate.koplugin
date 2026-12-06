#!/usr/bin/env python3
"""Download an Offline translation model on a computer, ready to copy to the e-reader.

    python3 fetch-model.py --list
    python3 fetch-model.py en-uk --out ./models

Then copy ./models/en-uk to <KOReader folder>/ondevicetranslate/models/
(the exact folder is shown in Tools > Offline translation > Install from a computer).
Only the Python 3 standard library is needed.
"""
import argparse
import gzip
import hashlib
import json
import os
import shutil
import sys
import tempfile
import urllib.request

REGISTRY_URL = "https://storage.googleapis.com/moz-fx-translations-data--303e-prod-translations-data/db/models.json"


def load_registry(path):
    if path:
        with open(path, "rb") as f:
            return json.load(f)
    with urllib.request.urlopen(REGISTRY_URL, timeout=60) as r:
        return json.load(r)


def tiny_models(registry):
    out = {}
    for pair, models in registry["models"].items():
        for m in models:
            f = m.get("files", {})
            if m.get("architecture") == "tiny" and {"model", "vocab", "lexicalShortlist"} <= set(f):
                out[pair] = m
                break
    return out


def is_released(status):
    return isinstance(status, str) and status.startswith("Release")


def fetch(url, dest):
    tmp = dest + ".gz.part"
    with urllib.request.urlopen(url, timeout=120) as r, open(tmp, "wb") as f:
        shutil.copyfileobj(r, f)
    with gzip.open(tmp, "rb") as src, open(dest, "wb") as dst:
        shutil.copyfileobj(src, dst)
    os.remove(tmp)


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("pair", nargs="?", help="language pair, for example en-uk")
    ap.add_argument("--out", default="models", help="output folder (default: ./models)")
    ap.add_argument("--list", action="store_true", help="list the available pairs")
    ap.add_argument("--registry", help="use a local models.json instead of downloading it")
    args = ap.parse_args()

    registry = load_registry(args.registry)
    models = tiny_models(registry)
    if args.list:
        for pair in sorted(models):
            m = models[pair]
            size = m["files"]["model"].get("uncompressedSize", 0) * 1.25 / 2**20
            mark = "" if is_released(m.get("releaseStatus")) else "  (preview)"
            print(f"{pair}\t{size:.0f} MB{mark}")
        return 0
    if not args.pair:
        ap.error("give a language pair or --list")
    m = models.get(args.pair)
    if not m:
        print(f"No tiny model for {args.pair}. Try --list.", file=sys.stderr)
        return 1

    base = registry["baseUrl"]
    final = os.path.join(args.out, args.pair)
    os.makedirs(args.out, exist_ok=True)
    work = tempfile.mkdtemp(prefix=args.pair + ".", dir=args.out)
    try:
        for kind in ("model", "vocab", "lexicalShortlist"):
            path = m["files"][kind]["path"]
            name = os.path.basename(path)[:-3]  # strip .gz
            print(f"Downloading {name} …", flush=True)
            fetch(f"{base}/{path}", os.path.join(work, name))
            if kind == "model":
                expected = m["files"]["model"].get("uncompressedHash")
                if expected and sha256(os.path.join(work, name)) != expected:
                    raise RuntimeError(f"{name}: checksum mismatch")
        if os.path.exists(final):
            shutil.rmtree(final)
        os.rename(work, final)
    except BaseException:
        shutil.rmtree(work, ignore_errors=True)
        raise
    print(f"Done: {final}")
    print("Copy this folder into <KOReader folder>/ondevicetranslate/models/ on the e-reader.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
