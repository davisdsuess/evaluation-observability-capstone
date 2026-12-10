"""Compare live mortgage extractions against the recorded (replay) ones.

Run from work/mortgage with that venv and a key in the environment:

    .venv/bin/python ../../scripts/mortgage_live_drift.py [--runs 3] [--model M] DOC...

Live responses go to a separate cache (work/perturb/mortgage-live-cache) with
mode="record", so the course's recorded fixtures are never overwritten. For each
document and run it prints the outcome in one line: the classified type, whether
the result passed the Pydantic model, the consistency verdict, and the fields
that differ from the replayed extraction.
"""

from __future__ import annotations

import argparse
import shutil
from pathlib import Path
from typing import Any

from pydantic import ValidationError

from mortgage_extractor.client import RecordingClient
from mortgage_extractor.config import DEFAULT_MODEL
from mortgage_extractor.pipeline import Pipeline
from mortgage_extractor.validator import validate

CACHE = Path(__file__).resolve().parents[1] / "work" / "perturb" / "mortgage-live-cache"


def flatten(obj: Any, prefix: str = "") -> dict[str, Any]:
    if isinstance(obj, dict):
        out: dict[str, Any] = {}
        for k, v in obj.items():
            out.update(flatten(v, f"{prefix}{k}."))
        return out
    return {prefix.rstrip("."): obj}


def replay(doc: str) -> dict[str, Any] | None:
    try:
        return Pipeline(client=RecordingClient(mode="replay")).run(doc).model_dump(mode="json")
    except Exception:  # no recording for a perturbed document
        return None


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("docs", nargs="+", type=Path)
    ap.add_argument("--runs", type=int, default=3)
    ap.add_argument("--model", default=DEFAULT_MODEL)
    args = ap.parse_args()

    for doc_path in args.docs:
        doc = doc_path.read_text()
        baseline = replay(doc)
        print(f"\n## {doc_path.name}  (model={args.model}, recorded baseline={'yes' if baseline else 'none'})")
        for i in range(1, args.runs + 1):
            run_cache = CACHE / f"{args.model}-{doc_path.stem}-run{i}"
            shutil.rmtree(run_cache, ignore_errors=True)
            run_cache.mkdir(parents=True)
            client = RecordingClient(mode="record", cache_dir=run_cache)
            pipe = Pipeline(model=args.model, client=client)
            try:
                result = pipe.run(doc)
            except ValidationError as exc:
                errs = "; ".join(f"{'.'.join(map(str, e['loc']))}: {e['msg']} (got {e['input']!r})" for e in exc.errors())
                print(f"run {i}: SCHEMA VIOLATION -> pydantic rejected the tool output: {errs}")
                continue
            report = validate(result)
            live = result.model_dump(mode="json")
            diffs = []
            if baseline:
                a, b = flatten(baseline), flatten(live)
                diffs = [f"{k}: {a.get(k)!r} -> {b.get(k)!r}" for k in sorted(set(a) | set(b)) if a.get(k) != b.get(k)]
            disc = [f"{d.field} calc={d.calculated} stated={d.stated} delta={d.delta}" for d in report.discrepancies]
            print(
                f"run {i}: ok  consistent={report.consistent}"
                + (f"  discrepancies=[{'; '.join(disc)}]" if disc else "")
                + (f"  income.stated_monthly_total={live.get('income', {}) and live['income'].get('stated_monthly_total')}")
                + (f"\n        drift vs recorded: {diffs}" if baseline else "")
            )


if __name__ == "__main__":
    main()
