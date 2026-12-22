#!/usr/bin/env bash
# Checks Soapcap Relay against its spec, a line for each requirement.
#   ./check.sh                 everything (the notes and the pictures aside)
#   ./check.sh C5 D1           only these, quickly
#   ./check.sh --details C5    with every failure in full
#   ./check.sh --notes [04 soap]  E3: real notes from Claude; spends usage,
#                              and RELAY_NOTES_MODEL has to name the model
#   ./check.sh --pictures DIR  G1: every screen and state as PNG files
# Exits 0 only when nothing fails. See Checks/README.md.
set -eu
export PYTHONDONTWRITEBYTECODE=1
cd "$(dirname "${BASH_SOURCE[0]}")"
exec uv run --no-project --quiet python Checks/run.py "$@"
