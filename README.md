# Evaluation and Observability — Capstone Evidence Pack

Udacity *AI Engineering with Claude* (nd7426), course 3 *Agent Evaluation and Observability with
Claude* (cd15552), final project.

The project writes no new system code. I installed the three reference systems from the course,
ran their full test suites and static checks, ran each one end to end, changed one input per system
on purpose, and backed every design claim with an artifact from my own runs.

| Start here | |
|---|---|
| [`reflection-brief.md`](reflection-brief.md) | The completed brief. Every answer cites a file in this repo. |
| [`perturbation-log.md`](perturbation-log.md) | One own experiment per system: prediction vs. what happened. |
| [`environment.txt`](environment.txt) | OS, Python, course-repo commit, how the venvs were made. |
| [`RUNBOOK-policy-pipeline.md`](RUNBOOK-policy-pipeline.md) | Stand-out: the on-call note for System 1. |

## Results at a glance

| System | Tests | mypy / ruff | End-to-end run |
|---|---|---|---|
| 1 Validated, routed policy pipeline | 45 passed, 3 skipped | clean / clean | live: 9 decisions (0 auto / 9 human / 0 spot), 1 escalation |
| 2 Two-pass mortgage extraction | 25 passed | clean / clean | 3 replay runs: normalization, null for missing, discrepancy `delta -1250.0` |
| 3 Multi-source supply-chain synthesis | 34 passed | clean / clean | briefing with Well-Established / Contested / Incomplete; timeout run exits 0 |

## What I found beyond the happy path

- **Model drift (System 1).** The reviewer model pinned in the reference code,
  `claude-sonnet-4-5-20250929`, was retired on 2026-11-30. The live pipeline and one live test fail
  with HTTP 404 (`01-policy-pipeline/model-drift.txt`, `live-tests.txt`). The offline suite still
  passes, so replay tests alone would not show this.
- **The reviewer catches schema limits, not just extraction errors (System 1).** With
  `claude-sonnet-4-6` as reviewer, all 9 routed policies went to human review. The reasons are
  mostly legitimate: a single `coverage_limit` cannot hold a multi-limit auto policy, and an umbrella
  SIR is not a deductible (`review-detail.txt`). Meanwhile the extractor reported confidence 1.0 on
  those fields.
- **Live vs. recorded (System 2).** In 6 of 9 live Haiku runs on the unmodified course documents,
  the tool output broke the schema (`loan.amount: null`), and Pydantic rejected it. Sonnet 4.6
  never broke it, but wrote `loan.amount: 0.0` for an appraisal with no loan. The course's recorded
  fixture stores the *appraised value* as `loan.amount: 410000.0`, and all tests pass against it
  (`02-mortgage-extraction/live-drift.txt`).
- **Thresholds hide gaps (System 3).** Moving the supplier's on-time rate from 95% to 86% (vs. 78%
  measured) drops the conflict below the 10% relative tolerance. The metric becomes
  "Well-Established" and loses its escalation. A logistics timeout has the same effect: the
  contradicting source disappears, and so does the escalation (`perturbation-log.md`).

## Layout

```
reflection-brief.md  perturbation-log.md  environment.txt  RUNBOOK-policy-pipeline.md
01-policy-pipeline/      tests, static checks, live pipeline run, routing_decisions.json,
                         calibration report, perturbation, model drift, reviewer detail, screenshots/
02-mortgage-extraction/  tests, static checks, 3 replay runs, perturbation (+ repeats), live drift, screenshots/
03-supply-chain/         tests, static checks, investigation run + briefing.md, timeout run + briefing,
                         perturbation, screenshots/
scripts/                 setup.sh, capture.sh, and three small helper scripts (see below)
upstream/                the course repository as a git submodule, pinned, never modified
```

## Reproduce

```bash
git clone --recurse-submodules https://github.com/davisdsuess/evaluation-observability-capstone.git
cd evaluation-observability-capstone
./scripts/setup.sh                 # copies the 3 final-exercise solutions into work/, one venv each
cp .env.example .env               # optional: add a Vocareum key for the live parts
./scripts/capture.sh               # regenerates every artifact in 01-/02-/03- and environment.txt
```

Without a key, `capture.sh` produces all offline artifacts and skips the live runs. Live outputs
vary between runs, so a fresh capture will not match the committed numbers exactly. The committed
files are the ones the brief quotes.

**Helper scripts.** None of them changes system code:
- `scripts/policy_live.py` runs the real `policy-extractor` CLI. It only swaps the retired reviewer
  model for `claude-sonnet-4-6` (via the function's keyword default), because a test asserts the
  pinned default in source.
- `scripts/policy_review_detail.py` prints the reviewer's per-field reasons next to the extracted
  values. The routing file only names the fields.
- `scripts/mortgage_live_drift.py` runs live extractions into a separate cache, so course fixtures
  are never overwritten, and diffs them against the recorded replay.

## Notes on the evidence

- Test suites run without an API key, as the course specifies. That is what the `offline` prefix in
  the captured command lines means. The live tests are captured separately in
  `01-policy-pipeline/live-tests.txt`.
- The local checkout path in captured tracebacks and pytest headers is replaced with `<repo>`.
  Nothing else in the captures is edited.
- Screen recording was not available in my environment. The `screenshots/` images are browser
  screenshots of the captured terminal output files (one file each, named in the title bar), not
  of a live terminal.
- The documents and names in the outputs are the course's synthetic fixtures.

## License

My own files (brief, log, runbook, scripts, README) are mine. The course material in `upstream/` is
© Udacity, Inc., licensed CC BY-NC-ND 4.0. It is referenced as a submodule, not copied or modified.
The captured outputs are produced by running that unmodified code.
