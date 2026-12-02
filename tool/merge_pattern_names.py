#!/usr/bin/env python3
"""Build the bundled pattern library from a Lovense export.

Takes the patterns from NAMED (records with `label`, `toy`, `raw`) and adds
the real `name` and `author` from SOURCES (records with `name`, `author`,
`raw`, e.g. patterns_complete.json), matched on identical raw data. Patterns
without a known name keep their label; the app names hash labels by device.

Patterns whose header names no device (`T:` empty) get a best-guess `toy`:
an air-pump channel (`p`) means the Max, the only toy with a pump; a name
that mentions a known device (e.g. "edge my prostate") means that device.
Others are left without one and show as "Any toy" in the app.

Patterns made for a device listed in EXCLUDE (comma-separated, any case,
e.g. "lush,nora 2") are left out.

usage: tool/merge_pattern_names.py [--exclude EXCLUDE] NAMED OUT SOURCE [SOURCE...]
"""
import json
import re
import sys


def device(raw):
    """The `T:` device in a raw pattern header, normalised for comparison."""
    m = re.search(r"T:([^;#]*)", raw.split("#", 1)[0])
    t = (m.group(1) if m else "").strip().lower()
    return re.sub(r"^(lvs|love)-", "", t).strip()


# Devices a pattern name may mention, lower-case.
KNOWN_DEVICES = ["ambi", "domi", "edge", "hush", "lush", "max", "nora", "gush", "osci", "diamo", "ferri", "spinel"]


def guess_device(rec):
    """Best-guess device for a pattern whose header names none, or ""."""
    channels = (rec.get("channels") or rec.get("toyFunc") or "").split(",")
    if "p" in [c.strip() for c in channels]:
        return "max"
    # Check the export label too: `pattern_pulse_spinel` is named just "Pulse".
    text = " ".join(rec.get(k) or "" for k in ("name", "label")).lower().replace("_", " ")
    for d in KNOWN_DEVICES:
        if re.search(rf"\b{d}\b", text):
            return d
    return ""


def main(named_path, out_path, *source_paths, exclude=()):
    names = {}
    for path in source_paths:
        for rec in json.load(open(path, encoding="utf-8")):
            raw = (rec.get("raw") or "").strip()
            name = (rec.get("name") or "").strip()
            if raw and name and raw not in names:
                names[raw] = (name, (rec.get("author") or "").strip())

    records = json.load(open(named_path, encoding="utf-8"))
    before = len(records)
    records = [r for r in records if device(r.get("raw") or "") not in exclude]
    hits = 0
    for rec in records:
        known = names.get((rec.get("raw") or "").strip())
        if known:
            rec["name"], author = known
            if author:
                rec["author"] = author
            hits += 1

    guessed = 0
    for rec in records:
        if not device(rec.get("raw") or ""):
            rec["toy"] = guess_device(rec)
            guessed += bool(rec["toy"])

    # The same pattern often appears in several source files; keep one copy
    # of each name + data pair (same data under different names is kept).
    seen = set()
    unique = []
    for rec in records:
        key = ((rec.get("name") or rec.get("label") or "").strip(), (rec.get("raw") or "").strip())
        if key not in seen:
            seen.add(key)
            unique.append(rec)
    dupes = len(records) - len(unique)
    records = unique

    with open(out_path, "w", encoding="utf-8") as f:
        json.dump(records, f, ensure_ascii=False)
    print(f"removed {dupes} duplicates")
    print(
        f"kept {len(records)} of {before} patterns; {hits} got a name from "
        f"{len(names)} known names; guessed a device for {guessed}"
    )


if __name__ == "__main__":
    args = sys.argv[1:]
    exclude = set()
    if args[:1] == ["--exclude"] and len(args) > 1:
        exclude = {d.strip().lower() for d in args[1].split(",") if d.strip()}
        args = args[2:]
    if len(args) < 3:
        sys.exit(__doc__)
    main(*args, exclude=exclude)
