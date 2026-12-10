# On-call note: policy pipeline (System 1)

For whoever has to triage `policy-extractor pipeline` output at 2 a.m.

**What a healthy run looks like.** Exit code 0 and a JSON summary on stdout whose counts add up
(`decisions_written` + `escalations` = number of `POL-*.txt` files). `routing_decisions.json` has
one record per routed policy, and each `human_review` carries a `reason` naming its signal. On the
bundled 10 documents, expect exactly 1 escalation: POL-2025-009 (`endorsements_absent`,
`missing_source`, because its endorsements live in an "attached Schedule A" that isn't there). Also
expect POL-2025-010 to show `premium_does_not_match_components`.

**Check first, in this order:**

1. **Did it crash on a 404 `model ... was not found` / `retired`?** That is model drift, not a bug.
   The reference reviewer model `claude-sonnet-4-5-20250929` was retired on 2026-11-30
   (`01-policy-pipeline/model-drift.txt`). Run through `scripts/policy_live.py`
   (`REVIEWER_MODEL=claude-sonnet-4-6`), then file a change to update the pinned default and the
   test that asserts it.
2. **Is `auto_approve` 0 and `human_review` everything?** Look at the `reason` strings. If almost
   every record says `reviewer_disagreement=[...]` on structural fields (`coverage_limit`,
   `deductible`), the reviewer is objecting to the *schema*, not the extraction. Examples: a
   multi-limit auto policy squeezed into one `coverage_limit`, an umbrella SIR stored as
   `deductible` (`review-detail.txt`). That is safe (fail-closed), but it is a cost and capacity
   problem for the review queue, not an outage. Escalate to the owner. Do not loosen the router.
3. **Did escalations jump?** Group by `pattern_summary` category. A spike in `missing_source` usually
   means a new document template that hides a field (an attachment, a scan). A spike in `consistency`
   means the numbers really disagree. Neither gets better by retrying.

**Which signal lies.** The extractor's **confidence**. In my runs it reported 1.0 on fields that
the reviewer correctly disputed, and the calibration slice shows `umbrella exclusions conf=0.93
acc=0.00`. Never raise the confidence threshold to clear a backlog. The reviewer and the
integration checks are the signals that catch confident mistakes.

**Never do at 2 a.m.:** change the routing rule to "auto-approve if confidence ≥ X", or increase
`max_retries` to make escalations go away. Both turn honest escalations into invented values.
