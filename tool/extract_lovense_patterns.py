#!/usr/bin/env python3
"""Turn a copy of the Lovense Remote app's private data into one JSON file
that Pulse Remote imports (Patterns tab → Import).

usage: tool/extract_lovense_patterns.py FOLDER [-o lovense_patterns.json] [--saved-only]

FOLDER is the copied data folder of com.lovense.wear (or any folder above it).
Every file under it is checked, so the layout doesn't matter. The useful parts:
  databases/wear.db       names, authors, toys and playlists of saved patterns
  files/wear/pattern/     pattern data for patterns you saved or created
  files/wear/cache/       pattern data for patterns you previewed or downloaded

Saved patterns keep their real name and author. Cached patterns that are not
in the database are included too (Pulse Remote names them "Edge pattern 3" and
so on); pass --saved-only to leave them out. Only standard-library Python 3.
"""

import argparse
import base64
import json
import os
import re
import sqlite3
import sys
import urllib.parse

HASH = re.compile(r"[0-9a-fA-F]{32}")


def is_pattern(text):
    # Lovense pattern text: "V:1;T:Edge;F:v,v1;S:100;M:…#1,2;3,4;…"
    return "#" in text and re.match(r"\s*V:\d", text) is not None


def decode_name(fname):
    """Cache files are named after the base64 of their download URL."""
    stem = fname[:-3] if fname.endswith(".ta") else fname
    try:
        return base64.b64decode(urllib.parse.unquote(stem), validate=False).decode("utf-8", "ignore")
    except Exception:
        return fname


def find(root, rel_parts):
    """Every folder or file under root whose path ends with rel_parts."""
    hits = []
    for dirpath, dirnames, filenames in os.walk(root):
        for name in dirnames + filenames:
            p = os.path.join(dirpath, name)
            if tuple(os.path.normpath(p).split(os.sep)[-len(rel_parts):]) == rel_parts:
                hits.append(p)
    return hits


def pattern_files(root):
    """Every file under root that holds Lovense pattern text."""
    for dirpath, _, filenames in os.walk(root):
        for fname in sorted(filenames):
            path = os.path.join(dirpath, fname)
            try:
                if os.path.getsize(path) > 20_000_000:
                    continue
                with open(path, "rb") as f:
                    if not re.match(rb"\s*V:\d", f.read(16)):
                        continue
            except OSError:
                continue
            yield path


def index_files(paths):
    """Pattern text by every key it might be looked up with."""
    by_key, all_raw = {}, []
    for path in paths:
        fname = os.path.basename(path)
        with open(path, "r", encoding="utf-8", errors="ignore") as f:
            raw = f.read().strip()
        if not is_pattern(raw):
            continue
        all_raw.append(raw)
        decoded = decode_name(fname)
        keys = {fname, fname.lower(), decoded.lower(), os.path.basename(decoded).lower()}
        keys.update(h.lower() for h in HASH.findall(decoded))
        m = re.search(r"M:([0-9a-fA-F]{32})", raw)
        if m:
            keys.add(m.group(1).lower())
        for k in keys:
            by_key.setdefault(k, raw)
    return by_key, all_raw


def saved_patterns(db_path, by_key):
    conn = sqlite3.connect(f"file:{db_path}?mode=ro", uri=True)
    conn.row_factory = sqlite3.Row
    tables = {r[0] for r in conn.execute("SELECT name FROM sqlite_master WHERE type='table'")}
    if "tb_pattern" not in tables:
        return []
    playlists = {}
    if {"tb_playlist", "tb_playlist_items"} <= tables:
        names = {r["id"]: r["name"] for r in conn.execute("SELECT id, name FROM tb_playlist") if r["name"]}
        for r in conn.execute("SELECT patternId, playlistId FROM tb_playlist_items"):
            if r["playlistId"] in names:
                playlists.setdefault(r["patternId"], []).append(names[r["playlistId"]])

    out = []
    for row in conn.execute("SELECT * FROM tb_pattern"):
        rec = dict(row)
        pid = (rec.get("id") or "").strip()
        path = (rec.get("path") or "").strip()
        text = (rec.get("text") or "").strip()
        raw = text if is_pattern(text) else None
        if raw is None:
            keys = [pid, pid.lower(), path.lower(), os.path.basename(path).lower()]
            keys += [h.lower() for h in HASH.findall(path)]
            raw = next((by_key[k] for k in keys if k and k in by_key), None)
        if raw is None:
            continue
        out.append({
            "name": (rec.get("name") or "").strip(),
            "author": (rec.get("author") or rec.get("creator") or "").strip(),
            "toy": (rec.get("toyName") or "").strip(),
            "playlists": playlists.get(pid, []),
            "raw": raw,
        })
    conn.close()
    return out


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("folder")
    ap.add_argument("-o", "--out", default="lovense_patterns.json")
    ap.add_argument("--saved-only", action="store_true", help="leave out cached patterns that aren't saved")
    a = ap.parse_args(argv)

    files = list(pattern_files(a.folder))
    dbs = [d for d in find(a.folder, ("wear.db",)) if os.path.isfile(d)]
    if not files and not dbs:
        sys.exit(f"No Lovense data found under {a.folder} (looked for wear.db and pattern files).")

    by_key, all_raw = index_files(files)
    records = []
    for db in dbs:
        records += saved_patterns(db, by_key)
    saved = len(records)
    if not a.saved_only:
        records += [{"name": "", "author": "", "toy": "", "playlists": [], "raw": r} for r in all_raw]

    # Drop repeats (same pattern data), keeping the first, best-named copy.
    seen, unique = set(), []
    for r in records:
        if r["raw"] not in seen:
            seen.add(r["raw"])
            unique.append(r)

    with open(a.out, "w", encoding="utf-8") as f:
        json.dump(unique, f, indent=1, ensure_ascii=False)
    named = sum(1 for r in unique if r["name"])
    print(f"Wrote {len(unique)} patterns to {a.out} ({named} named from {saved} saved; "
          f"{len(dbs)} database(s), {len(files)} pattern file(s)).")


if __name__ == "__main__":
    main()
