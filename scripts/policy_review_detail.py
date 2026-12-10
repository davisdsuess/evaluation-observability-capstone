"""Show *why* the reviewer sent a policy to a human: extracted value vs reviewer reason.

The routing file only names the disagreeing fields. This prints, per policy,
the extractor's value for every field and the reviewer's verdict and reason,
using the same functions and the same reviewer model as scripts/policy_live.py.

    .venv/bin/python ../../scripts/policy_review_detail.py data/policies/POL-2025-001.txt ...
"""

from __future__ import annotations

import os
import sys
from pathlib import Path

from anthropic import Anthropic

from policy_extractor.client import AnthropicMessagesClient
from policy_extractor.retry import extract_with_retry
from policy_extractor.reviewer import independent_review

REVIEWER = os.environ.get("REVIEWER_MODEL", "claude-sonnet-4-6")
client = AnthropicMessagesClient(Anthropic())

for path in map(Path, sys.argv[1:]):
    doc = path.read_text()
    out = extract_with_retry(client=client, policy_id=path.stem, document_text=doc, max_retries=3)
    print(f"\n## {path.stem}")
    if not hasattr(out, "premium_amount"):
        print(f"escalated: {out}")
        continue
    record = {
        "policy_id": out.policy_id,
        "policy_type": out.policy_type,
        "premium_amount": out.premium_amount,
        "deductible": out.deductible,
        "coverage_limit": out.coverage_limit,
        "endorsements": [{"name": e.name, "limit": e.limit} for e in (out.endorsements or [])],
        "exclusions": out.exclusions,
    }
    review = independent_review(client=client, source_document=doc, extracted_record=record, model=REVIEWER)
    for field, a in sorted(review.agreements.items()):
        value = record.get(field, "(not in record)")
        print(f"- {field}: extracted={value!r}")
        print(f"    reviewer: {a.agreement} (conf {a.review_confidence:.2f}) {a.reason or ''}")
