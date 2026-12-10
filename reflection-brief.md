# Reflection Brief — Evaluation and Observability Capstone

**Name:** David Süß
**Date:** 2026-12-10

> Every answer cites a file in this repository. Paths are relative to the repo root. Live runs vary
> from run to run, so the numbers quoted here are the ones in the committed files, captured by
> `scripts/capture.sh` on 2026-12-10.

---

## 0. Environment

| Field | Value |
|---|---|
| OS & version | macOS 27.2.1 (arm64), see `environment.txt` |
| Python version | Python 3.13.0 |
| Date run | 2026-12-10 |
| Ran any system live? (which) | Yes. System 1: pipeline run, perturbation, live tests, reviewer detail. System 2: perturbation and live-vs-recorded drift (`--mode record`, Haiku 4.5 and Sonnet 4.6). System 3 ran offline only. |

---

## 1. Validated, routed pipeline

| Evidence | Value |
|---|---|
| Passing test count | `45 passed, 3 skipped` (`01-policy-pipeline/tests.txt`) |
| Routing output file | `01-policy-pipeline/routing_decisions.json` (9 decisions) |
| auto_approve / human_review / spot_check counts | 0 / 9 / 0, plus 1 escalation before routing (`pipeline-run.txt`) |

**1a. Retry boundary.** From my perturbation run (premium line deleted from POL-2025-001),
`01-policy-pipeline/perturbation-run.txt`:

> ```
> "category": "missing_source",
> "detected_pattern": "premium_amount_absent",
> "field": "premium_amount",
> "kind": "escalation",
> "reason": "Field 'premium_amount' returned null — the source document does not contain this information. Retry is futile; escalate to human review."
> ```
> The log shows **one** `HTTP Request: POST` before the escalation. The offline test
> `test_ac_01_04_missing_source_halts_immediately PASSED` (`retry-tests.txt`) pins the same rule:
> `client.call_count == 1`.
>
> Retrying would be worse for two reasons. First, it buys nothing: the premium is not in the text,
> so a second call reads the same document and must return the same honest null. Every retry costs
> tokens and latency for a known outcome. Second, it is dangerous. Retrying with error feedback
> ("premium_amount must not be null") pressures the model to make the validator happy, and the
> easiest way to do that is to invent a plausible premium. Escalating ends the loop while the
> answer is still honest.

**1b. Reading the router.** From `routing_decisions.json`:
`POL-2025-003 auto human_review | reason: "reviewer_disagreement=['coverage_limit']"`.

> No field was below the confidence threshold and there was no integration failure. **The reviewer
> alone** sent this policy to a human. `review-detail.txt` (same code and reviewer model, run
> separately to print the reasons) shows why. The extractor put `coverage_limit=50000`, which is only
> the property-damage limit. The reviewer, at confidence 0.93, objected that the policy also carries
> "Bodily Injury Liability at 50/100 … Uninsured Motorist at 50/100, Medical Payments at $2,000",
> so a single 50,000 is "incomplete and potentially misleading".
>
> If I had trusted confidence alone, POL-2025-003 would have been auto-approved with a coverage
> figure that understates the policy. The same pattern holds for clean POL-2025-001. Its
> `confidence_summary` shows `"coverage_limit": 1.0`, yet the reviewer disagreed. The flat schema
> cannot hold a multi-limit auto policy, and the model was fully confident anyway.

**1c. Where the aggregate lies.** `01-policy-pipeline/calibration-report.txt`:

> ```
> umbrella  exclusions      n=2 conf=0.93 acc=0.00 brier=0.865
> OVERALL brier=0.291
> ```
> Across all six labels, the mean confidence is 0.935 and 4 of 6 are correct (0.67). Overall, that
> looks like a moderately overconfident but usable model. Slicing by `policy_type × field` shows
> where the problem sits. Auto premiums are near-perfect (`brier=0.003`), while umbrella exclusions
> are wrong every time at 93% confidence (`brier=0.865`). One averaged number mixes a reliable cell
> with a cell that should never be auto-approved. A confidence threshold tuned on the aggregate would
> let every umbrella exclusion through.

---

## 2. Schema-enforced two-pass extraction

| Evidence | Value |
|---|---|
| Passing test count | `25 passed` (`02-mortgage-extraction/tests.txt`); mypy and ruff clean (`static-checks.txt`) |
| Document run | `appraisal_informal_sqft.txt` (`extract-run.txt`) |
| Classified type | `type=appraisal` → `tool=extract_appraisal` (pass 1 → pass 2, `extract-run.txt` lines 3–4) |

**2a. Two guarantees.** `02-mortgage-extraction/discrepancy-run.txt`:

> ```
> classify: ... type=income_verification
> "stated_monthly_total": 10892.17
> "validation": { "consistent": false,
>   "discrepancies": [ { "field": "total_monthly_income",
>       "calculated": 9642.17, "stated": 10892.17, "delta": -1250.0 } ] }
> [exit code: 1]
> ```
> Tool use guarantees **shape**: the answer arrives as a JSON object for a known tool. The validator
> checks **meaning**: do the numbers agree with each other? Every value here is a well-typed number
> in the right field, so tool use is fully satisfied. Only recomputing the sum shows that the stated
> total is $1,250 higher than its parts.
>
> - **What tool use cannot catch:** a wrong but well-formed number. This sum mismatch is one
>   example. A cleaner one is in `live-drift.txt`. On a pay stub where only a bi-weekly salary
>   ($5,673.08 / bi-weekly, $147,500 a year) is stated, the recorded extraction says
>   `base_monthly: 5673.08`. That is the bi-weekly amount in a monthly field. Live runs gave
>   11673.08 (Haiku) and 12258.5 (Sonnet), and the true monthly figure is about 12,291.67.
> - **What the validator cannot catch:** the same error. There is no stated total to compare against,
>   so `missing-field-run.txt` reports `consistent: true`. A redundancy check only works where the
>   document carries redundancy.
>
> My live runs also showed that tool use does not even fully guarantee the shape. In 6 of 9 Haiku
> runs on the three unmodified course documents (`live-drift.txt`), the tool output violated the
> schema (`loan.amount: Input should be a valid number (got None)`), and Pydantic rejected it. Tool
> use guarantees JSON. Only strict schema enforcement or a typed parse guarantees the schema.

**2b. Refusing to fabricate.** `02-mortgage-extraction/missing-field-run.txt` (`income_missing_bonus.txt`,
a pay stub with no bonus line at all):

> ```
> "bonus_monthly": null,
> "bonus_ytd": null,
> "stated_monthly_total": null
> ```
> The document never mentions a bonus, so the honest answer is "not stated". Inventing 0 would claim
> "stated as zero", and inventing any other number would put fake income into an underwriting file.
> The schema choice that allows null is the **nullable union**: income fields are
> `"type": ["number", "null"]`, and `income` only requires what every income document carries.
> Nothing forces the model to produce a bonus.
>
> My live runs show the other side of this choice. Inside `loan`, `amount` is `"type": "number"`
> **and** `required`, with no null branch. On the appraisal, which has no loan amount, the
> course's own recorded fixture says `loan.amount: 410000.0`. That is the *appraised value*
> ("FINAL APPRAISED VALUE … $ 410,000"), not a loan. Sonnet 4.6 wrote `0.0` in 3 of 3 runs
> (`live-drift.txt`). Wherever the schema removed the null option, the models fabricated, exactly
> as the course warned: "Required is a contract."

**2c. Normalization.** `fixtures/documents/appraisal_informal_sqft.txt` says
`Gross Living Area:   approximately 2,400 sq ft (above-grade finished)`. `extract-run.txt` shows
`"gross_living_area_sqft": 2400`.

> Normalizing at extraction time means every consumer gets one canonical type and unit: an integer
> number of square feet. Downstream code can compare and compute without guessing. If the text went
> downstream, every consumer would need its own parser for "approx.", "~", "2.4k", "2,400 SF", and
> they would disagree. The extractor is the only step that still sees the whole sentence. It can
> tell that "approximately 2,400" is the living area, not the 900 sq ft basement or the 441 sq ft
> garage a few lines below.

---

## 3. Multi-source synthesis

| Evidence | Value |
|---|---|
| Passing test count | `34 passed` (`03-supply-chain/tests.txt`); mypy and ruff clean |
| Briefing file | `03-supply-chain/briefing.md` (Well-Established / Contested / Incomplete) |
| Section the conflict landed in | `## Contested`: `on_time_delivery_rate [2 sources, conflicting] ⚠️ ESCALATE` |

**3a. Annotate, don't arbitrate.** `03-supply-chain/briefing.md`:

> ```
> ### on_time_delivery_rate  _[2 sources, conflicting]_  ⚠️ ESCALATE
>     - 95.0 percent — supplier_audit (as of 2026-04-10)
>     - 78.0 percent — logistics (as of 2026-04-05)
> ```
> A reconciled number such as 86.5% would be wrong in both directions. It is far below what the
> supplier claims and far above what our own shipment data measured, and it hides *who* said what.
> The two sources are not equally trustworthy: 95% is the supplier's self-reported audit, and 78% is
> computed from shipment-level records. With both values preserved, a procurement lead can act. They
> can ask the supplier to explain a 17-point gap, pull the 11 late shipments (`late_shipment_count`,
> logistics), and decide which number goes into a contract. An average would remove exactly the
> question that needs asking.

**3b. Source goes dark.** `03-supply-chain/timeout-run.txt` (`--simulate-timeout`):

> ```
> > Sources unavailable: logistics unavailable (timeout)
> ## Incomplete
> ### late_shipment_count  _[missing source: timeout reading logistics]_
> ### production_capacity_utilization  _[missing source: no source reported this metric]_  ⚠️ ESCALATE
> [exit code: 0]
> ```
> "Unreachable" and "nothing to report" are different facts, and the briefing keeps them apart. A
> timeout is labelled `timeout reading logistics`, which means "we don't know, try again". The
> capacity metric is labelled `no source reported this metric`, which means "nobody has this data".
> The run still finishes because the reader returns the failure as a value (`ok=False` with context)
> instead of raising. The coordinator records the gap and carries on with the other three sources.
>
> One cost I observed: with logistics gone, `on_time_delivery_rate` appears under Well-Established
> as `[single source only]` with the supplier's 95.0%, and `## Contested` says `_none_`. The outage
> silently removed the contradiction and its escalation. Graceful degradation should also mark the
> metrics that the missing source *used to* cover.

**3c. Dates as a guardrail.** Two claims about Meridian's on-time delivery (`briefing.md`):
`95.0 percent — supplier_audit (as of 2026-04-10)` and `78.0 percent — logistics (as of 2026-04-05)`.
Two claims about its defect rate: `180.0 ppm — supplier_audit (as of 2026-04-10)` and
`190.0 ppm — internal_quality (as of 2026-04-08)`.

> Because every claim must carry a date, a reader can first ask "same period?" before calling
> something a contradiction. Here both on-time figures describe Q1 2026 and were collected five days
> apart, so the 17-point gap is a real conflict, not a change over time. The 72-hour Long Beach port
> strike (`industry_news, 2026-03-17`) is a dated, bounded event. It explains some of the late
> shipments in March rather than contradicting a quarterly lead time of 12 days. Without dates, a
> February recall, a March strike and an April audit would read like three sources disagreeing. With
> dates, they read as a timeline.

---

## 4. Synthesis

**4a. One principle.**

> System 2, `02-mortgage-extraction/discrepancy-run.txt`. The model extracted every number
> faithfully, and the document itself was wrong: `stated 10892.17` against `calculated 9642.17`,
> `delta -1250.0`, the performance bonus counted twice. A design that trusted the model's extraction
> as "the answer" would have shipped a monthly income 13% too high into an underwriting decision.
> Recomputing the sum in plain Python caught it, with no LLM call. My live drift runs repeated the
> lesson one level up. The course's own recorded fixture records an appraised value as
> `loan.amount: 410000.0`, and all 25 tests pass against it. Tests that replay a recording only
> prove the code is consistent with that recording, not that the recording is right.

**4b. Confidence ≠ correctness.**

> It mattered most in System 1. In my live run, `routing_decisions.json` shows
> `"coverage_limit": 1.0` confidence for POL-2025-001. `review-detail.txt` shows that the extracted
> value (100000) is only one of several limits on that policy (bodily injury, property damage, PIP, uninsured motorist). The model was certain about a value
> the schema could not even represent correctly. The same shows up in the calibration report:
> `umbrella exclusions conf=0.93 acc=0.00`. Confidence is the model's opinion of itself. It is
> useful as one routing signal, never as the only one. This is why the router requires
> confidence **and** an independent reviewer **and** the integration checks. In my run, the
> reviewer signal alone sent POL-2025-003 to a human.

**4c. Apply it.**

> At work I deal with pet-insurance claims, where an LLM could read vet invoices (free-form PDFs
> from thousands of clinics) and extract line items, fees and the invoice total for reimbursement. I
> would reach for **validated retry with escalation** first, combined with the arithmetic check from
> System 2. Line items must sum to the stated total, and a missing total or a missing treatment date
> is a `missing_source` escalation, never a retry. An invoice is self-redundant, which makes it ideal
> for this pattern. Reimbursement itself would then go through deterministic routing, like System 1.
>
> To know when it broke, I would instrument:
> - the escalation rate by category (`missing_source` vs `consistency`) per clinic template;
> - the schema-violation rate per model version (the failure I saw live in 6 of 9 Haiku runs);
> - the consistency-failure rate;
> - a Brier score sliced by animal type × field;
> - a weekly replay of a labelled golden set against the live model. That last one is exactly the
>   drift check that showed the retired reviewer model (`model-drift.txt`) and the schema violations
>   (`live-drift.txt`), which replayed tests alone never show.
