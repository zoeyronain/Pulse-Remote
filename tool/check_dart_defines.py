#!/usr/bin/env python3
"""Check a dart_defines.json before it's built into the app.

Each value is checked. A missing, placeholder or malformed value is left out
(with a warning), so the app uses its built-in default for it: no relay
address, and remote play asks for the token and Website Name in the app.

Secrets are never printed: the token shows only as "set (N characters)".

    python3 tool/check_dart_defines.py dart_defines.json          # report only
    python3 tool/check_dart_defines.py dart_defines.json -o out.json
        # also write the values that passed, for --dart-define-from-file

Exit status: 0 when the file could be read (even if some values were left
out), 1 when it couldn't (missing, not JSON, not an object). With --strict,
any value left out is also an error.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from urllib.parse import urlparse

EXAMPLE = "dart_defines.example.json"

# Placeholders from dart_defines.example.json: treated as "not set".
PLACEHOLDERS = {
    "PULSE_RELAY_URL": {"wss://relay.example.com/ws"},
    "LOVENSE_DEVELOPER_TOKEN": {"YOUR_LOVENSE_DEVELOPER_TOKEN"},
    "LOVENSE_WEBSITE_NAME": {"Your Website Name"},
    "FIREBASE_API_KEY": {"YOUR_FIREBASE_WEB_API_KEY"},
    "FIREBASE_APP_ID": {"1:000000000000:android:0000000000000000000000"},
    "FIREBASE_PROJECT_ID": {"your-firebase-project"},
    "FIREBASE_SENDER_ID": {"000000000000"},
}

DESCRIPTIONS = {
    "PULSE_RELAY_URL": "partner play relay",
    "LOVENSE_DEVELOPER_TOKEN": "Lovense developer token",
    "LOVENSE_WEBSITE_NAME": "Lovense Website Name",
    "FIREBASE_API_KEY": "Firebase, so defaults come from Remote Config",
    "FIREBASE_APP_ID": "Firebase, so defaults come from Remote Config",
    "FIREBASE_PROJECT_ID": "Firebase, so defaults come from Remote Config",
    "FIREBASE_SENDER_ID": "Firebase, so defaults come from Remote Config",
}

FIREBASE = ["FIREBASE_API_KEY", "FIREBASE_APP_ID", "FIREBASE_PROJECT_ID", "FIREBASE_SENDER_ID"]

SECRET = {"LOVENSE_DEVELOPER_TOKEN", "FIREBASE_API_KEY"}


def check_relay(v: str) -> str | None:
    u = urlparse(v)
    if u.scheme not in ("ws", "wss") or not u.hostname:
        return "must look like wss://relay.example.com/ws"
    return None  # ws:// is allowed for local testing, but warned about in check()


def check_token(v: str) -> str | None:
    if re.search(r"\s", v):
        return "contains spaces or line breaks (copied with extra text?)"
    if len(v) < 16:
        return "looks too short for a Lovense developer token"
    if v.startswith(("'", '"')) or v.endswith(("'", '"')):
        return "has quote marks around it"
    return None


def check_website(v: str) -> str | None:
    if v != v.strip():
        return "has spaces at the start or end"
    if len(v) > 100:
        return "is too long"
    return None


def check_api_key(v: str) -> str | None:
    return None if re.fullmatch(r"AIza[0-9A-Za-z_\-]{35}", v) else "should look like AIza… (39 characters)"


def check_app_id(v: str) -> str | None:
    return None if re.fullmatch(r"1:\d+:android:[0-9a-f]+", v) else "should look like 1:123456789:android:abc123…"


def check_project_id(v: str) -> str | None:
    return None if re.fullmatch(r"[a-z][a-z0-9\-]{4,28}[a-z0-9]", v) else "should be the project ID, e.g. pulse-remote-1a2b3"


def check_sender_id(v: str) -> str | None:
    return None if re.fullmatch(r"\d{6,}", v) else "should be the project number (digits only)"


CHECKS = {
    "PULSE_RELAY_URL": check_relay,
    "LOVENSE_DEVELOPER_TOKEN": check_token,
    "LOVENSE_WEBSITE_NAME": check_website,
    "FIREBASE_API_KEY": check_api_key,
    "FIREBASE_APP_ID": check_app_id,
    "FIREBASE_PROJECT_ID": check_project_id,
    "FIREBASE_SENDER_ID": check_sender_id,
}


def shown(key: str, value: str) -> str:
    return f"set ({len(value)} characters)" if key in SECRET else value


def check(data: object) -> tuple[dict[str, str], list[str], list[str]]:
    """Returns (values that passed, warnings, report lines)."""
    if not isinstance(data, dict):
        raise ValueError("the file must hold a JSON object, like dart_defines.example.json")
    passed: dict[str, str] = {}
    warnings: list[str] = []
    report: list[str] = []

    for key in data:
        if key not in CHECKS:
            warnings.append(f"{key}: not a setting Pulse Remote knows; left out")

    for key, test in CHECKS.items():
        what = DESCRIPTIONS[key]
        raw = data.get(key)
        if raw is None or raw == "":
            report.append(f"  {key}: not set, built-in default ({what})")
            continue
        if not isinstance(raw, str):
            problem = "must be text in quotes"
        elif raw in PLACEHOLDERS[key]:
            problem = "still the example placeholder"
        else:
            problem = test(raw)
        if problem:
            warnings.append(f"{key}: {problem}; left out, built-in default used")
            report.append(f"  {key}: LEFT OUT, built-in default ({what})")
            continue
        passed[key] = raw
        report.append(f"  {key}: {shown(key, raw)}")

    # The token and Website Name only work together.
    tok, site = "LOVENSE_DEVELOPER_TOKEN", "LOVENSE_WEBSITE_NAME"
    if (tok in passed) != (site in passed):
        have, missing = (tok, site) if tok in passed else (site, tok)
        warnings.append(
            f"{have} is set but {missing} isn't; remote play needs both, so the app will ask for "
            f"{DESCRIPTIONS[missing]} in its settings"
        )
    # Firebase needs all four IDs; a partial set is dropped so the app skips it.
    have_fb = [k for k in FIREBASE if k in passed]
    if have_fb and len(have_fb) < len(FIREBASE):
        missing = ", ".join(k for k in FIREBASE if k not in passed)
        warnings.append(f"Firebase needs all four IDs; {missing} missing, so Firebase is left out")
        for k in have_fb:
            del passed[k]
    if passed.get("PULSE_RELAY_URL", "").startswith("ws://"):
        warnings.append("PULSE_RELAY_URL uses ws:// (not encrypted); use wss:// for anything but local testing")
    return passed, warnings, report


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("file", help="the dart_defines.json to check")
    ap.add_argument("-o", "--output", help="write the values that passed here (for --dart-define-from-file)")
    ap.add_argument("--strict", action="store_true", help="fail if any value is left out")
    args = ap.parse_args()

    try:
        with open(args.file, encoding="utf-8") as f:
            data = json.load(f)
        passed, warnings, report = check(data)
    except FileNotFoundError:
        print(f"error: {args.file} not found. Copy {EXAMPLE} to start one.", file=sys.stderr)
        return 1
    except json.JSONDecodeError as e:
        print(f"error: {args.file} isn't valid JSON (line {e.lineno}, column {e.colno}: {e.msg})", file=sys.stderr)
        return 1
    except ValueError as e:
        print(f"error: {args.file}: {e}", file=sys.stderr)
        return 1

    print(f"Build settings from {args.file}:", flush=True)
    for line in report:
        print(line, flush=True)
    for w in warnings:
        print(f"  warning: {w}", file=sys.stderr, flush=True)

    if args.output:
        with open(args.output, "w", encoding="utf-8") as f:
            json.dump(passed, f)
    if args.strict and warnings:
        print("error: --strict and there were warnings", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
