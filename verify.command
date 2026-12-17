#!/bin/zsh
set -eu
cd "$(dirname "$0")"
python3 Handoff/check_constants.py
codesign --verify --strict "Valve Lab.app"
exe="./Valve Lab.app/Contents/MacOS/ValveLab"
"$exe" --test
"$exe" --ui-test
candidate="$(mktemp "${TMPDIR:-/tmp}/valvelab-run.XXXXXXXX")"
"$exe" --reference > "$candidate"
python3 Handoff/compare.py "$candidate"
echo "Candidate output saved in $candidate"
