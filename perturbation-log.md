# Perturbation Log

For each system I made one deliberate change to an input, predicted the outcome, ran it, and
recorded what happened. All three are my own experiments, not the starter suggestions. Every
input change is a copy under `work/perturb/`; the course data is untouched. The exact edit is in
each system's `perturbation-diff.txt`. `scripts/capture.sh` reproduces all of it.

---

### System 1 — validated, routed pipeline

- **Change I made (file + what I changed):** Copied `data/policies/POL-2025-001.txt` (a clean auto
  policy) to `work/perturb/POL-2025-001-no-premium.txt` and deleted the line
  `Total Policy Premium ........................  $ 1,847.62`. The premium now appears nowhere in
  the document (`01-policy-pipeline/perturbation-diff.txt`).
- **Command I ran (live API):**
  `.venv/bin/policy-extractor extract ../perturb/POL-2025-001-no-premium.txt --policy-id POL-2025-001`
- **What I predicted:** Claude returns `premium_amount: null`, the validator classifies that as
  `missing_source`, and the retry loop stops at once: exactly one API call, an escalation record,
  exit code 1, and no invented premium.
- **What actually happened (paste the key output line):** One `HTTP Request: POST` line in the log,
  then (`01-policy-pipeline/perturbation-run.txt`):
  ```
  "category": "missing_source",
  "detected_pattern": "premium_amount_absent",
  "kind": "escalation",
  "reason": "Field 'premium_amount' returned null — the source document does not contain this information. Retry is futile; escalate to human review."
  [exit code: 1]
  ```
- **How this differs from the unperturbed run:** The original document
  (`01-policy-pipeline/perturbation-baseline.txt`) also takes one call, but succeeds:
  `premium_amount` 1847.62, `retry_count: 0`, exit code 0. Deleting one line turned a success into
  an escalation without spending a single retry. The model did not fill the gap with a plausible
  number.

---

### System 2 — schema-enforced two-pass extraction

- **Change I made (file + what I changed):** In two copies of
  `fixtures/documents/income_sum_mismatch.txt` I changed the stated total (both the
  `TOTAL MONTHLY EARNINGS` and the `Gross Earnings (Monthly)` line):
  1. `10,892.17` → `9,642.17`, which now *matches* the five monthly line items
     (5,416.67 + 2,140.00 + 1,250.00 + 385.50 + 450.00).
  2. `10,892.17` → `9,643.50`, which is $1.33 off, just past the $1.00 tolerance.

  This is the reverse of the starter suggestion: instead of breaking a correct document, I repaired
  a broken one and then probed the tolerance edge (`02-mortgage-extraction/perturbation-diff.txt`).
- **Commands I ran (live API):**
  ```
  .venv/bin/mortgage-extract ../perturb/income_total_9642.17.txt --mode record
  .venv/bin/mortgage-extract ../perturb/income_total_9643.50.txt --mode record
  # then 3 runs per document per model, separate cache:
  .venv/bin/python ../../scripts/mortgage_live_drift.py --runs 3 --model <model> <both documents>
  ```
- **What I predicted:** Document 1: `consistent: true`, exit 0. Document 2: one discrepancy with
  `delta: -1.33`, exit 1.
- **What actually happened (paste the key output line):** With the shipped CLI (Haiku), **both runs
  crashed before the validator ran**
  (`perturbation-run-matching-total.txt`, `perturbation-run-off-by-1.33.txt`):
  ```
  pydantic_core._pydantic_core.ValidationError: 1 validation error for MortgageExtraction
  loan.amount
    Input should be a valid number [type=float_type, input_value=None, input_type=NoneType]
  ```
  Repeated runs (`perturbation-repeats.txt`):
  - Haiku: 1 of 3 runs per document got through. When it did, the validator behaved exactly as
    predicted: `consistent=True` for 9,642.17, and
    `discrepancies=[total_monthly_income calc=9642.17 stated=9643.5 delta=-1.33]` for 9,643.50.
  - Sonnet 4.6: 3 of 3 runs per document matched the prediction.
- **How this differs from the unperturbed run:** The unperturbed document replays from the course's
  recording and is flagged every time (`discrepancy-run.txt`: `calculated 9642.17`,
  `stated 10892.17`, `delta -1250.0`). The arithmetic safeguard worked exactly as designed on the
  perturbed inputs. But live, the step *before* it fails most of the time: Haiku sends
  `"loan": {"amount": null}` for a pay stub that has no loan. The recording has `"loan": null`
  instead. The tool schema makes `loan.amount` a required non-null number, so the model either
  breaks the schema or has to invent a number. A replay-only test suite never sees this.

---

### System 3 — multi-source synthesis

- **Change I made (file + what I changed):** Copied `data/` to `work/perturb/supply-data/` and changed
  the supplier audit's on-time delivery rate from `95` to `86` (value and statement text in
  `meridian/audit.json`, `03-supply-chain/perturbation-diff.txt`). Logistics still measures 78%. The
  gap is now 8 points, a relative difference of (86 − 78) / 86 = 9.3%, just under `REL_TOL = 0.10`
  in `synthesis.py`.
- **Command I ran:**
  `.venv/bin/supply-chain-investigate meridian --offline --data-root ../perturb/supply-data`
- **What I predicted:** `on_time_delivery_rate` moves from **Contested** to **Well-Established**
  ("corroborated across 2 sources"), and its ⚠️ ESCALATE disappears, even though an 8-point gap on a
  high-impact metric is a real business difference.
- **What actually happened (paste the key output line):** (`03-supply-chain/perturbation-run.txt`)
  ```
  ## Well-Established
  ### on_time_delivery_rate  _[corroborated across 2 sources]_
      - 86.0 percent — supplier_audit (as of 2026-04-10)
      - 78.0 percent — logistics (as of 2026-04-05)
  ## Contested
  _none_
  ```
- **How this differs from the unperturbed run:** In `briefing.md` the same metric is under
  `## Contested` with `[2 sources, conflicting]  ⚠️ ESCALATE` (95.0 vs 78.0). The provenance survived:
  both values and both dates are still printed. But the label and the escalation hinge on a single
  relative threshold. One relative cutoff for every metric fits "percent" metrics badly. For those,
  an absolute gap in points (or a per-metric tolerance) would be the safer rule.

**Second run for the same system (the source-failure path):**
`--simulate-timeout` (`03-supply-chain/timeout-run.txt`) completes with exit code 0, prints
`> Sources unavailable: logistics unavailable (timeout)`, and lists
`late_shipment_count [missing source: timeout reading logistics]` under Incomplete. It also has a
side effect I did not predict. With logistics gone, `on_time_delivery_rate` shows up under
**Well-Established** as `[single source only]` with the supplier's own 95.0%. **Contested** becomes
`_none_`. So an outage removes the very source that contradicted the self-report, and the
high-impact escalation goes with it.
