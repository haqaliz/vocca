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

"""M1 contextual engine spike: evaluate Qwen3-ASR on MLX against a Dictation Bench manifest.

Measures no-context vs various context-string conditions and records hypotheses, latency and
memory. Runs locally on Apple Silicon; weights are fetched by mlx-qwen3-asr into the HF cache
(never committed). Not part of the shipped app.
"""

from __future__ import annotations

import argparse
import difflib
import json
import os
import platform
import random
import resource
import sys
import time
from pathlib import Path
from typing import Any, Dict, List, Optional, Sequence

TOOLS = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(TOOLS / "DictationBench"))

from dictation_bench.corpus import Manifest, load_manifest  # noqa: E402
from dictation_bench.metrics import (  # noqa: E402
    normalize_tokens,
    phrase_occurrences,
    score_engines,
)

DEFAULT_MANIFEST = TOOLS / "DictationBench" / "fixtures" / "seed" / "manifest.json"
DEFAULT_MODELS = [
    "mlx-community/Qwen3-ASR-0.6B-8bit",
    "moona3k/mlx-qwen3-asr-1.7b-4bit",
]
DEFAULT_CONDITIONS = [
    "no_context",
    "full_context",
    "oracle_only",
    "distractors_only",
    "hard_distractors",
    "context_100",
    "context_500",
    "context_1000",
    "context_2000",
]

_FALLBACK_WORDS = [
    "maya", "priya", "friday", "monday", "quarterly", "monthly", "report", "retry",
    "timeout", "profile", "schema", "validator", "dictation", "bench", "speaker",
    "split", "vocca", "harness", "skill", "deploy", "delete", "delay", "recall",
    "entity", "challenge", "review", "thursday", "tuesday", "mountain", "trail",
    "budget", "planning", "meeting", "identifier", "duplicate", "function",
]


def _load_word_source() -> List[str]:
    words: List[str] = []
    for path in ("/usr/share/dict/propernames", "/usr/share/dict/words"):
        try:
            for line in Path(path).read_text(encoding="utf-8", errors="ignore").splitlines():
                word = line.strip().lower()
                if word and word.isalpha() and word.isascii() and len(word) >= 3:
                    words.append(word)
        except OSError:
            continue
    if not words:
        words = list(_FALLBACK_WORDS)
    return sorted(set(words))


def _oracle_and_distractor_terms(clip) -> tuple[List[str], List[str]]:
    ref_tokens = normalize_tokens(clip.transcript)
    oracles: List[str] = []
    distractors: List[str] = []
    for term in clip.context_terms:
        phrase = normalize_tokens(term)
        if not phrase:
            continue
        if phrase_occurrences(ref_tokens, phrase):
            oracles.append(term)
        else:
            distractors.append(term)
    return oracles, distractors


def _fillers(words: Sequence[str], count: int, seed: int = 20261229) -> List[str]:
    pool = list(words)
    random.Random(seed).shuffle(pool)
    return pool[:count]


class ContextBuilder:
    def __init__(self, words: Sequence[str]):
        self.words = list(words)

    def context_for(self, clip, condition: str) -> str:
        oracles, distractors = _oracle_and_distractor_terms(clip)
        terms = list(clip.context_terms)
        if condition == "no_context":
            return ""
        if condition == "full_context":
            return " ".join(terms)
        if condition == "oracle_only":
            return " ".join(oracles)
        if condition == "distractors_only":
            return " ".join(distractors)
        if condition == "hard_distractors":
            hard: List[str] = []
            oracle_tokens = {t.lower() for t in oracles}
            for oracle in oracles:
                probe = oracle.split()[0].lower() if oracle.split() else oracle.lower()
                matches = difflib.get_close_matches(probe, self.words, n=4, cutoff=0.72)
                for match in matches:
                    if match.lower() not in oracle_tokens and match not in hard:
                        hard.append(match)
            if not hard:
                hard = distractors
            return " ".join(hard)
        if condition.startswith("context_"):
            try:
                target = int(condition.split("_", 1)[1])
            except ValueError as exc:
                raise ValueError(f"bad context condition {condition!r}") from exc
            combined = list(terms)
            seen = {t.lower() for t in combined}
            for filler in _fillers(self.words, max(target * 2, 100)):
                if len(combined) >= target:
                    break
                if filler not in seen:
                    combined.append(filler)
                    seen.add(filler)
            return " ".join(combined[:target])
        raise ValueError(f"unknown condition: {condition}")


def _model_label(model_id: str) -> str:
    return model_id.split("/")[-1]


def _write_json(path: Path, payload: Any) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(payload, indent=2, sort_keys=True) + "\n", encoding="utf-8")


def _fmt(value: Any, digits: int = 4) -> str:
    if value is None:
        return "—"
    if isinstance(value, float):
        return f"{value:.{digits}f}"
    return str(value)


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--manifest", default=str(DEFAULT_MANIFEST))
    parser.add_argument("--root", default=None)
    parser.add_argument("--out-dir", required=True)
    parser.add_argument("--models", nargs="+", default=DEFAULT_MODELS)
    parser.add_argument("--conditions", nargs="+", default=DEFAULT_CONDITIONS)
    parser.add_argument("--language", default=None, help="optional force language hint")
    parser.add_argument("--max-clips", type=int, default=None)
    args = parser.parse_args(argv)

    try:
        from mlx_qwen3_asr import Session
    except ImportError as exc:
        print("mlx_qwen3_asr is not installed; create a venv and `pip install mlx-qwen3-asr`", file=sys.stderr)
        return 2

    manifest = load_manifest(args.manifest, root=args.root)
    clips = list(manifest.clips)
    if args.max_clips is not None:
        clips = clips[: args.max_clips]
    if not clips:
        print("manifest has no clips", file=sys.stderr)
        return 2

    out_dir = Path(args.out_dir)
    hypotheses_dir = out_dir / "hypotheses"
    hypotheses_dir.mkdir(parents=True, exist_ok=True)
    context_builder = ContextBuilder(_load_word_source())

    all_hypotheses: Dict[str, Dict[str, Dict[str, Any]]] = {}
    metadata: Dict[str, Any] = {
        "manifest": manifest.name,
        "clips": len(clips),
        "conditions": args.conditions,
        "models": {},
        "platform": platform.platform(),
        "python": platform.python_version(),
        "machine": platform.machine(),
        "processors": platform.processor() or os.cpu_count(),
    }

    for model_id in args.models:
        label = _model_label(model_id)
        print(f"== loading {model_id} ==", file=sys.stderr)
        load_start = time.perf_counter()
        session = Session(model=model_id)
        load_ms = (time.perf_counter() - load_start) * 1000.0
        model_info = None
        try:
            model_info = session.model_info
        except Exception:
            model_info = None
        # Warm up Metal compile / model graph without recording it as a clip result.
        warmup_start = time.perf_counter()
        try:
            session.transcribe(str(clips[0].audio_path), context="", language=args.language)
        except Exception as exc:
            print(f"warmup failed for {model_id}: {exc}", file=sys.stderr)
        warmup_ms = (time.perf_counter() - warmup_start) * 1000.0

        model_meta: Dict[str, Any] = {
            "model_id": model_id,
            "label": label,
            "load_ms": load_ms,
            "warmup_ms": warmup_ms,
            "model_info": repr(model_info),
            "conditions": {},
            "maxrss_after_load": resource.getrusage(resource.RUSAGE_SELF).ru_maxrss,
        }

        for condition in args.conditions:
            engine_label = f"{label}/{condition}"
            items: List[Dict[str, Any]] = []
            context_sizes: List[int] = []
            print(f"-- {model_id} :: {condition} --", file=sys.stderr)
            for clip in clips:
                context = context_builder.context_for(clip, condition)
                context_sizes.append(len(context.split()))
                start = time.perf_counter()
                try:
                    result = session.transcribe(
                        str(clip.audio_path), context=context, language=args.language
                    )
                    text = result.text
                    error = None
                except Exception as exc:  # keep an auditable failed row, never hide it
                    text = ""
                    error = f"{type(exc).__name__}: {exc}"
                elapsed_ms = (time.perf_counter() - start) * 1000.0
                item: Dict[str, Any] = {
                    "id": clip.id,
                    "text": text,
                    "final_ms": elapsed_ms,
                }
                if error is not None:
                    item["error"] = error
                items.append(item)

            payload = {
                "engine": engine_label,
                "model_id": model_id,
                "condition": condition,
                "language": args.language,
                "load_ms": load_ms,
                "warmup_ms": warmup_ms,
                "hypotheses": items,
            }
            _write_json(hypotheses_dir / f"{label}__{condition}.json", payload)
            all_hypotheses[engine_label] = {item["id"]: item for item in items}
            model_meta["conditions"][condition] = {
                "context_terms_mean": sum(context_sizes) / len(context_sizes) if context_sizes else 0,
                "context_terms_max": max(context_sizes) if context_sizes else 0,
                "hypotheses_file": str(hypotheses_dir / f"{label}__{condition}.json"),
                "errors": sum(1 for item in items if "error" in item),
            }

        model_meta["maxrss_after_run"] = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
        metadata["models"][label] = model_meta
        try:
            session.close()  # type: ignore[attr-defined]
        except Exception:
            pass
        del session

    # Score only the clips selected (supporting --max-clips) using a manifest subset.
    if args.max_clips is not None:
        manifest = Manifest(
            name=manifest.name,
            description=manifest.description,
            path=manifest.path,
            root=manifest.root,
            clips=clips,
            raw=manifest.raw,
        )
    report = score_engines(manifest, all_hypotheses)
    _write_json(out_dir / "summary.json", {"metadata": metadata, "report": report})

    lines: List[str] = []
    lines.append("# M1 contextual engine spike — Qwen3-ASR (MLX)")
    lines.append("")
    lines.append(
        f"- Model runtime: `mlx-qwen3-asr`; platform: {metadata['platform']} {metadata['machine']}; "
        f"corpus: `{manifest.name}` ({len(clips)} clips)."
    )
    lines.append("- Conditions: " + ", ".join(f"`{c}`" for c in args.conditions))
    lines.append("")
    lines.append(
        "| Model / condition | Terms mean | WER | B-WER | U-WER | Entity recall | False-flip | "
        "Context halluc. | Dumps | Final p50 ms | Final p95 ms |"
    )
    lines.append("|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|")
    for model_id in args.models:
        label = _model_label(model_id)
        for condition in args.conditions:
            engine_label = f"{label}/{condition}"
            overall = report["engines"][engine_label]["overall"]
            cond_meta = metadata["models"][label]["conditions"][condition]
            lines.append(
                f"| {label} / {condition} | {cond_meta['context_terms_mean']:.1f} | "
                f"{_fmt(overall['wer'])} | {_fmt(overall['b_wer'])} | {_fmt(overall['u_wer'])} | "
                f"{_fmt(overall['entity_recall'])} | {_fmt(overall['false_flip_rate'])} | "
                f"{_fmt(overall['context_hallucination_rate'])} | {overall['context_dump_clips']} | "
                f"{_fmt(overall['final_ms_p50'], 1)} | {_fmt(overall['final_ms_p95'], 1)} |"
            )
    lines.append("")
    lines.append("## Runtime")
    lines.append("")
    lines.append("| Model | Load ms | Warmup ms | Max RSS |")
    lines.append("|---|---:|---:|---:|")
    for model_id in args.models:
        label = _model_label(model_id)
        meta = metadata["models"][label]
        lines.append(
            f"| {label} | {meta['load_ms']:.1f} | {meta['warmup_ms']:.1f} | "
            f"{meta['maxrss_after_run']} ({'bytes' if platform.system() == 'Darwin' else 'KB'}) |"
        )
    lines.append("")
    (out_dir / "summary.md").write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"wrote {out_dir / 'summary.md'}, {out_dir / 'summary.json'}", file=sys.stderr)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
