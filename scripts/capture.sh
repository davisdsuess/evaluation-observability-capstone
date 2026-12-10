#!/usr/bin/env bash
# Produce the whole evidence pack in one go: reproduce, run, perturb.
# Every artifact the reflection brief cites is written by this script.
#
#   ./scripts/setup.sh      # once: copy systems into work/, create venvs
#   ./scripts/capture.sh    # offline parts always; live parts if .env has a key
#
# Live runs (need ANTHROPIC_API_KEY + ANTHROPIC_BASE_URL in .env):
#   - System 1 pipeline run and perturbation (real Claude calls)
#   - System 2 perturbation (re-recorded with --mode record)
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

if [ -f .env ]; then set -a; . ./.env; set +a; fi
LIVE=0
if [ -n "${ANTHROPIC_API_KEY:-}" ]; then LIVE=1; fi

mkdir -p 01-policy-pipeline 02-mortgage-extraction 03-supply-chain work/perturb
# All commands run from inside work/<system>/, so evidence paths are relative to it.
E1="../../01-policy-pipeline"; E2="../../02-mortgage-extraction"; E3="../../03-supply-chain"
P="../perturb"

# Test suites run without a key, as the course specifies (live tests skip).
offline() { env -u ANTHROPIC_API_KEY -u ANTHROPIC_BASE_URL "$@"; }

# run <outfile> <cmd...>: echo the command, then tee stdout+stderr into the file.
run() {
  local out="$1"; shift
  local rc
  { echo "\$ $*"; echo; "$@" 2>&1; rc=$?; echo; echo "[exit code: $rc]"; } > "$out"
  echo "wrote ${out#../../}"
}

# ---------------------------------------------------------------- environment
{
  echo "Captured: $(date '+%Y-%m-%d %H:%M %Z')"
  echo "OS: $(sw_vers -productName 2>/dev/null || uname -s) $(sw_vers -productVersion 2>/dev/null || uname -r) ($(uname -m))"
  echo "Python: $(work/policy/.venv/bin/python --version)"
  echo "Course repo (upstream/ submodule): $(git -C upstream log -1 --format='%h %s')"
  echo
  echo "Setup (scripts/setup.sh): each system is copied from its final-exercise solution/ into"
  echo "work/<system>/ and gets its own venv:"
  echo "  python3 -m venv .venv && .venv/bin/pip install -e '.[dev]'"
  echo
  echo "Live API: Vocareum gateway (ANTHROPIC_BASE_URL=https://claude.vocareum.com), key in .env (git-ignored)."
  echo "Live runs in this pack: System 1 pipeline + System 1 perturbation + System 2 perturbation (--mode record)."
  echo "Reviewer model for the live System 1 run: claude-sonnet-4-6 (reference default retired, see 01-policy-pipeline/model-drift.txt)."
} > environment.txt
echo "wrote environment.txt"

# ---------------------------------------------------------------- system 1
cd "$ROOT/work/policy"
run "$E1/tests.txt" offline .venv/bin/pytest tests/ -v
{ run "$E1/.mypy.txt" .venv/bin/mypy policy_extractor/; run "$E1/.ruff.txt" .venv/bin/ruff check policy_extractor/ tests/; } >/dev/null
cat "$E1/.mypy.txt" "$E1/.ruff.txt" > "$E1/static-checks.txt"; rm "$E1/.mypy.txt" "$E1/.ruff.txt"
echo "wrote 01-policy-pipeline/static-checks.txt"
run "$E1/routing-tests-offline.txt" offline .venv/bin/pytest tests/test_us04_routing.py -v
run "$E1/calibration-report.txt" .venv/bin/python "../../upstream/Project-Evaluation and Observability Project/calibration_report.py"
run "$E1/retry-tests.txt" offline .venv/bin/pytest tests/test_us01_retry.py -v

if [ "$LIVE" = 1 ]; then
  # Drift: the reference default reviewer model is retired on the gateway.
  run "$E1/model-drift.txt" .venv/bin/policy-extractor pipeline data/policies/ --routing-out "$P/unused.json" --seed 42
  run "$E1/live-tests.txt" .venv/bin/pytest tests/ -m live -v
  # Real end-to-end run, reviewer swapped to a model the gateway still serves.
  run "$E1/pipeline-run.txt" .venv/bin/python ../../scripts/policy_live.py pipeline data/policies/ \
      --routing-out "$E1/routing_decisions.json" --seed 42

  # Why the reviewer disagreed: extracted value vs reviewer reason for three policies.
  run "$E1/review-detail.txt" bash -c '.venv/bin/python ../../scripts/policy_review_detail.py \
      data/policies/POL-2025-001.txt data/policies/POL-2025-003.txt data/policies/POL-2025-006.txt 2>&1 | grep -v "HTTP Request"'

  # Perturbation: copy a clean policy and delete its premium line.
  cp data/policies/POL-2025-001.txt "$P/POL-2025-001-no-premium.txt"
  sed -i.bak '/Total Policy Premium/d' "$P/POL-2025-001-no-premium.txt" && rm "$P/POL-2025-001-no-premium.txt.bak"
  diff data/policies/POL-2025-001.txt "$P/POL-2025-001-no-premium.txt" > "$E1/perturbation-diff.txt"
  run "$E1/perturbation-baseline.txt" .venv/bin/policy-extractor extract data/policies/POL-2025-001.txt --policy-id POL-2025-001
  run "$E1/perturbation-run.txt" .venv/bin/policy-extractor extract "$P/POL-2025-001-no-premium.txt" --policy-id POL-2025-001
else
  echo "no API key: skipping live System 1 runs (offline routing test captured instead)"
fi

# ---------------------------------------------------------------- system 2
cd "$ROOT/work/mortgage"
run "$E2/tests.txt" offline .venv/bin/pytest tests/ -v
{ run "$E2/.mypy.txt" .venv/bin/mypy mortgage_extractor/; run "$E2/.ruff.txt" .venv/bin/ruff check mortgage_extractor/ tests/; } >/dev/null
cat "$E2/.mypy.txt" "$E2/.ruff.txt" > "$E2/static-checks.txt"; rm "$E2/.mypy.txt" "$E2/.ruff.txt"
echo "wrote 02-mortgage-extraction/static-checks.txt"
run "$E2/extract-run.txt"        .venv/bin/mortgage-extract fixtures/documents/appraisal_informal_sqft.txt --mode replay --verbose
run "$E2/missing-field-run.txt"  .venv/bin/mortgage-extract fixtures/documents/income_missing_bonus.txt --mode replay --verbose
run "$E2/discrepancy-run.txt"    .venv/bin/mortgage-extract fixtures/documents/income_sum_mismatch.txt --mode replay --verbose

if [ "$LIVE" = 1 ]; then
  # Perturbation: fix the stated total so it matches the monthly line items
  # (5,416.67 + 2,140.00 + 1,250.00 + 385.50 + 450.00 = 9,642.17), then move it
  # $1.33 off, just past the $1.00 tolerance.
  for v in 9,642.17 9,643.50; do
    f="$P/income_total_${v//,/}.txt"
    sed "s/TOTAL MONTHLY EARNINGS                         10,892.17/TOTAL MONTHLY EARNINGS                          $v/; s/Gross Earnings (Monthly)              10,892.17/Gross Earnings (Monthly)               $v/" \
      fixtures/documents/income_sum_mismatch.txt > "$f"
  done
  { diff fixtures/documents/income_sum_mismatch.txt "$P/income_total_9642.17.txt";
    echo "---"; diff fixtures/documents/income_sum_mismatch.txt "$P/income_total_9643.50.txt"; } > "$E2/perturbation-diff.txt"
  # The CLI exactly as shipped (Haiku, --mode record) on both perturbed documents.
  run "$E2/perturbation-run-matching-total.txt" .venv/bin/mortgage-extract "$P/income_total_9642.17.txt" --mode record
  run "$E2/perturbation-run-off-by-1.33.txt"    .venv/bin/mortgage-extract "$P/income_total_9643.50.txt" --mode record
  # Repeat each perturbed document 3x per model (separate cache, fixtures untouched).
  run "$E2/perturbation-repeats.txt" bash -c '
    for m in claude-haiku-4-5-20251001 claude-sonnet-4-6; do
      .venv/bin/python ../../scripts/mortgage_live_drift.py --runs 3 --model "$m" \
        ../perturb/income_total_9642.17.txt ../perturb/income_total_9643.50.txt 2>&1 | grep -v "HTTP Request"
    done'
  # Stand-out: live vs recorded on the three unmodified course documents.
  run "$E2/live-drift.txt" bash -c '
    for m in claude-haiku-4-5-20251001 claude-sonnet-4-6; do
      .venv/bin/python ../../scripts/mortgage_live_drift.py --runs 3 --model "$m" \
        fixtures/documents/income_sum_mismatch.txt fixtures/documents/income_missing_bonus.txt \
        fixtures/documents/appraisal_informal_sqft.txt 2>&1 | grep -v "HTTP Request"
    done'
else
  echo "no API key: skipping live System 2 perturbation"
fi

# ---------------------------------------------------------------- system 3
cd "$ROOT/work/supply"
run "$E3/tests.txt" offline .venv/bin/pytest tests/ -v
{ run "$E3/.mypy.txt" .venv/bin/mypy supply_chain_risk/; run "$E3/.ruff.txt" .venv/bin/ruff check supply_chain_risk/ tests/; } >/dev/null
cat "$E3/.mypy.txt" "$E3/.ruff.txt" > "$E3/static-checks.txt"; rm "$E3/.mypy.txt" "$E3/.ruff.txt"
echo "wrote 03-supply-chain/static-checks.txt"
run "$E3/investigation-run.txt" .venv/bin/supply-chain-investigate meridian --offline
.venv/bin/supply-chain-investigate meridian --offline 2>/dev/null > "$E3/briefing.md"; echo "wrote 03-supply-chain/briefing.md"
run "$E3/timeout-run.txt" .venv/bin/supply-chain-investigate meridian --offline --simulate-timeout
.venv/bin/supply-chain-investigate meridian --offline --simulate-timeout 2>/dev/null > "$E3/briefing-timeout.md"; echo "wrote 03-supply-chain/briefing-timeout.md"

# Perturbation: audit's on-time rate 95 -> 86, i.e. 9.3% from logistics' 78 (REL_TOL is 10%).
rm -rf "$P/supply-data" && cp -R data "$P/supply-data"
sed -i.bak 's/"value": 95,/"value": 86,/; s/on-time delivery rate of 95%/on-time delivery rate of 86%/' "$P/supply-data/meridian/audit.json" && rm "$P/supply-data/meridian/audit.json.bak"
diff data/meridian/audit.json "$P/supply-data/meridian/audit.json" > "$E3/perturbation-diff.txt"
run "$E3/perturbation-run.txt" .venv/bin/supply-chain-investigate meridian --offline --data-root "$P/supply-data"

cd "$ROOT"
# Replace the local checkout path with <repo> so no home path is published.
grep -rIl "$ROOT" 01-* 02-* 03-* environment.txt 2>/dev/null | while read -r f; do
  ROOT="$ROOT" perl -pi -e 's/\Q$ENV{ROOT}\E/<repo>/g' "$f"
done
if grep -rIl "$HOME" 01-* 02-* 03-* environment.txt 2>/dev/null; then
  echo "WARN: absolute home path still found in the files above" >&2
fi
# Keys must never land in the evidence pack.
if grep -rIl "voc-[A-Za-z0-9]" 01-* 02-* 03-* environment.txt 2>/dev/null; then
  echo "ERROR: a key-like string ended up in the evidence pack" >&2; exit 1
fi
echo "done"
