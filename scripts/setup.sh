#!/usr/bin/env bash
# Copy the three finished reference systems out of the pinned course repo into
# work/ (git-ignored) and give each its own virtual environment.
# The course repo in upstream/ is never modified.
set -euo pipefail
cd "$(dirname "$0")/.."
git submodule update --init upstream

PY="${PYTHON:-python3}"
declare -a NAMES=(policy mortgage supply)
declare -a SRCS=(
  "upstream/Build a Validated, Routed Insurance Policy Extraction Pipeline/04-hitl-routing/solution"
  "upstream/Build a Resilient Mortgage Document Extraction System/04-validate-mathematical-consistency/solution"
  "upstream/Investigate Supply Chain Risk with Multi-Source Synthesis/03-resilient-coordinator/solution"
)

mkdir -p work
for i in 0 1 2; do
  dst="work/${NAMES[$i]}"
  if [ ! -d "$dst" ]; then
    cp -R "${SRCS[$i]}" "$dst"
  fi
  if [ ! -x "$dst/.venv/bin/python" ]; then
    "$PY" -m venv "$dst/.venv"
    "$dst/.venv/bin/pip" install -q --upgrade pip
    "$dst/.venv/bin/pip" install -q -e "$dst[dev]"
  fi
  echo "ready: $dst"
done
