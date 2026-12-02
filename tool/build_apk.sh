#!/usr/bin/env bash
# Builds the release APKs with checked build-time settings.
#
#   tool/build_apk.sh                 # prod and dev
#   tool/build_apk.sh prod            # one flavor
#   tool/build_apk.sh --defines PATH  # a defines file somewhere else
#   tool/build_apk.sh --strict        # stop if any setting is left out
#
# The defines file is, in order: --defines PATH, $PULSE_DART_DEFINES, or
# dart_defines.json in the project folder (gitignored; it can be a link to a
# file kept elsewhere). Copy dart_defines.example.json to start one.
#
# tool/check_dart_defines.py checks it first. Values that are missing,
# placeholders or malformed are left out, so the app uses its built-in
# defaults for them. With no defines file at all, everything is built in.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

defines="${PULSE_DART_DEFINES:-}"
strict=()
flavors=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --defines) defines="$2"; shift 2 ;;
    --strict) strict=(--strict); shift ;;
    -h|--help) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    prod|dev) flavors+=("$1"); shift ;;
    *) echo "unknown argument: $1 (try --help)" >&2; exit 2 ;;
  esac
done
[[ ${#flavors[@]} -eq 0 ]] && flavors=(prod dev)
[[ -z "$defines" && -e dart_defines.json ]] && defines="dart_defines.json"

checked=""
cleanup() { [[ -n "$checked" ]] && rm -f "$checked"; }
trap cleanup EXIT

define_args=()
if [[ -n "$defines" ]]; then
  checked="$(mktemp "${TMPDIR:-/tmp}/pulse_defines.XXXXXX.json")"
  chmod 600 "$checked"
  python3 tool/check_dart_defines.py "$defines" -o "$checked" "${strict[@]}"
  define_args=(--dart-define-from-file="$checked")
else
  echo "No dart_defines.json found: building with the built-in defaults only"
  echo "(no relay address; remote play asks for the token and Website Name in the app)."
fi

for flavor in "${flavors[@]}"; do
  echo
  echo "Building $flavor…"
  flutter build apk --release --flavor "$flavor" "${define_args[@]}"
done
