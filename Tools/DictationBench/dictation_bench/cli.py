# Copyright 2026 The Vocca Authors
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

"""CLI for the Vocca Dictation Bench (M0/C15)."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

from .corpus import ManifestError, load_manifest
from .metrics import score_engines
from .report import render_markdown


def _load_hypotheses(path: Path) -> Dict[str, Dict[str, Any]]:
    data = json.loads(path.read_text(encoding="utf-8"))
    if isinstance(data, dict) and "hypotheses" in data:
        entries = data["hypotheses"]
    else:
        entries = data
    result: Dict[str, Dict[str, Any]] = {}
    if isinstance(entries, dict):
        for clip_id, value in entries.items():
            if not isinstance(value, dict):
                raise ValueError(f"hypothesis for clip {clip_id!r} must be an object")
            result[str(clip_id)] = value
    elif isinstance(entries, list):
        for index, value in enumerate(entries):
            if not isinstance(value, dict) or not isinstance(value.get("id"), str):
                raise ValueError(f"hypotheses[{index}] must be an object with a string 'id'")
            clip_id = value["id"]
            if clip_id in result:
                raise ValueError(f"duplicate hypothesis id {clip_id!r}")
            result[clip_id] = {k: v for k, v in value.items() if k != "id"}
    else:
        raise ValueError("hypotheses must be a mapping by clip id or a list of objects with 'id'")
    return result


def _parse_engine_specs(specs: List[str]) -> List[Tuple[str, Path]]:
    parsed: List[Tuple[str, Path]] = []
    seen = set()
    for spec in specs:
        if "=" not in spec:
            raise ValueError(f"--engine expects NAME=PATH, got {spec!r}")
        name, path_text = spec.split("=", 1)
        name = name.strip()
        if not name:
            raise ValueError(f"--engine name is empty in {spec!r}")
        if name in seen:
            raise ValueError(f"duplicate engine label {name!r}")
        seen.add(name)
        parsed.append((name, Path(path_text)))
    return parsed


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(prog="dictation-bench", description="Vocca Dictation Bench")
    sub = parser.add_subparsers(dest="command", required=True)

    validate_parser = sub.add_parser("validate", help="validate a corpus manifest")
    validate_parser.add_argument("--manifest", required=True)
    validate_parser.add_argument("--root", default=None)

    score_parser = sub.add_parser("score", help="score hypotheses against a corpus manifest")
    score_parser.add_argument("--manifest", required=True)
    score_parser.add_argument("--root", default=None)
    score_parser.add_argument(
        "--engine",
        action="append",
        required=True,
        metavar="NAME=PATH",
        help="engine label and hypotheses JSON path; repeat for comparison",
    )
    score_parser.add_argument("--out-dir", default=None, help="write report.md and report.json here")
    score_parser.add_argument("--title", default=None)

    args = parser.parse_args(argv)
    try:
        manifest = load_manifest(args.manifest, root=args.root)
    except ManifestError as exc:
        if args.command == "validate":
            print(json.dumps({"ok": False, "errors": exc.errors}, indent=2))
        else:
            print(f"manifest validation failed:\n{exc}", file=sys.stderr)
        return 1

    if args.command == "validate":
        print(
            json.dumps(
                {
                    "ok": True,
                    "name": manifest.name,
                    "clips": len(manifest.clips),
                    "duration_seconds": round(manifest.total_duration_seconds, 3),
                    "splits": {
                        split: sum(1 for clip in manifest.clips if clip.split == split)
                        for split in ("train", "dev", "eval")
                    },
                    "speakers": len({clip.speaker for clip in manifest.clips}),
                    "tags": {tag: sum(1 for clip in manifest.clips if tag in clip.scenario)
                             for tag in manifest.tags()},
                },
                indent=2,
            )
        )
        return 0

    if args.command == "score":
        try:
            engine_specs = _parse_engine_specs(args.engine)
            engine_hypotheses: Dict[str, Dict[str, Dict[str, Any]]] = {}
            for label, path in engine_specs:
                engine_hypotheses[label] = _load_hypotheses(path)
            report = score_engines(manifest, engine_hypotheses)
        except (OSError, ValueError, json.JSONDecodeError) as exc:
            print(f"scoring failed: {exc}", file=sys.stderr)
            return 1

        markdown = render_markdown(report, title=args.title)
        if args.out_dir:
            out_dir = Path(args.out_dir)
            out_dir.mkdir(parents=True, exist_ok=True)
            (out_dir / "report.json").write_text(
                json.dumps(report, indent=2, sort_keys=True) + "\n", encoding="utf-8"
            )
            (out_dir / "report.md").write_text(markdown, encoding="utf-8")
            print(f"wrote {out_dir / 'report.md'} and {out_dir / 'report.json'}")
        else:
            sys.stdout.write(markdown)
        return 0

    return 2
