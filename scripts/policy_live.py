"""Run `policy-extractor` live with a reviewer model the gateway still serves.

The reference code pins the reviewer to claude-sonnet-4-5-20250929, which the
Vocareum gateway retired on 2026-11-30 (HTTP 404, see
01-policy-pipeline/model-drift.txt). A test asserts that default, so the source
is left untouched. This wrapper only swaps the keyword default of
`independent_review` for this process, then hands over to the real CLI.

    REVIEWER_MODEL=claude-sonnet-4-6 python scripts/policy_live.py pipeline data/policies/ ...
"""

from __future__ import annotations

import os
import sys

from policy_extractor import reviewer
from policy_extractor.__main__ import main

model = os.environ.get("REVIEWER_MODEL", "claude-sonnet-4-6")
assert reviewer.independent_review.__kwdefaults__ is not None
reviewer.independent_review.__kwdefaults__["model"] = model
print(f"[policy_live] reviewer model = {model}", file=sys.stderr)

sys.argv[0] = "policy-extractor"
sys.exit(main())
