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

"""Evaluate a base Qwen3-ASR model and a merged SFT checkpoint on CUDA.

Runs the held-out LibriSpeech eval JSONL (both no-context and deterministic oracle/distractor
context prompts) and the M0 seed manifest, and writes WER, entity recall, and false-flip
metrics. Torch/qwen_asr are imported lazily so the pure metric helpers can be unit-tested
without a GPU.
"""

from __future__ import annotations

import argparse
import json
import random
import re
import time
from pathlib import Path
from typing import Any, Callable, Dict, List, Optional, Sequence

from prepare_open_corpus import build_word_pool, choose_context_terms


def attach_context_terms(
    clean: Sequence[Dict[str, Any]], seed: int = 20261230, distractors: int = 3
) -> List[Dict[str, Any]]:
    """Attach deterministic oracle/distractor context terms to held-out eval rows."""
    pool = build_word_pool([item["transcript"] for item in clean])
    rng = random.Random(seed)
    items: List[Dict[str, Any]] = []
    for item in clean:
        row = dict(item)
        oracle, distractor_terms = choose_context_terms(
            item["transcript"], pool, rng, distractors=distractors
        )
        row["context_terms"] = ([oracle.lower()] if oracle else []) + distractor_terms
        items.append(row)
    return items


def normalize_tokens(text: str) -> List[str]:
    return re.findall(r"[a-z0-9']+", text.lower())


def wer(hyp: str, ref: str) -> tuple[float, int, int]:
    h = normalize_tokens(hyp)
    r = normalize_tokens(ref)
    if not r:
        return (0.0 if not h else 1.0), len(h), 0
    prev = list(range(len(h) + 1))
    for i, ref_token in enumerate(r, 1):
        cur = [i] + [0] * len(h)
        for j, hyp_token in enumerate(h, 1):
            cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (ref_token != hyp_token))
        prev = cur
    edits = prev[-1]
    return edits / len(r), edits, len(r)


def phrase_in(tokens: Sequence[str], phrase: str) -> bool:
    needle = normalize_tokens(phrase)
    if not needle or len(needle) > len(tokens):
        return False
    width = len(needle)
    return any(list(tokens[i : i + width]) == needle for i in range(len(tokens) - width + 1))


def context_metrics(
    hyps: Sequence[str], items: Sequence[Dict[str, Any]]
) -> Dict[str, Any]:
    edits = ref_total = 0
    oracle_hits = oracle_total = distractor_hits = distractor_total = 0
    for hyp, clip in zip(hyps, items):
        _, clip_edits, clip_ref = wer(hyp, clip["transcript"])
        edits += clip_edits
        ref_total += clip_ref
        hyp_tokens = normalize_tokens(hyp)
        ref_tokens = normalize_tokens(clip["transcript"])
        for term in clip.get("context_terms", []):
            if phrase_in(ref_tokens, term):
                oracle_total += 1
                oracle_hits += 1 if phrase_in(hyp_tokens, term) else 0
            else:
                distractor_total += 1
                distractor_hits += 1 if phrase_in(hyp_tokens, term) else 0
    return {
        "clips": len(items),
        "wer": round(edits / ref_total, 4) if ref_total else None,
        "edits": edits,
        "ref_tokens": ref_total,
        "entity_recall": round(oracle_hits / oracle_total, 4) if oracle_total else None,
        "oracle_hits": oracle_hits,
        "oracle_total": oracle_total,
        "false_flip_rate": round(distractor_hits / distractor_total, 4)
        if distractor_total
        else None,
    }


def summarize(
    clean_hyps: Sequence[str],
    clean: Sequence[Dict[str, Any]],
    seed_hyps: Dict[str, Sequence[str]],
    seed_items: Sequence[Dict[str, Any]],
    clean_context_hyps: Optional[Sequence[str]] = None,
) -> Dict[str, Any]:
    result: Dict[str, Any] = {}
    edits = ref_total = 0
    for hyp, item in zip(clean_hyps, clean):
        _, clip_edits, clip_ref = wer(hyp, item["transcript"])
        edits += clip_edits
        ref_total += clip_ref
    result["clean"] = {
        "clips": len(clean),
        "wer": round(edits / ref_total, 4) if ref_total else None,
        "edits": edits,
        "ref_tokens": ref_total,
    }
    if clean_context_hyps is not None:
        result["clean_context"] = context_metrics(clean_context_hyps, clean)
    for condition, hyps in seed_hyps.items():
        result[condition] = context_metrics(hyps, seed_items)
    return result


def transcribe_batches(
    model: Any,
    items: Sequence[Dict[str, Any]],
    context_fn: Callable[[Dict[str, Any]], str],
    batch_size: int,
    language: str,
) -> List[str]:
    outputs: List[str] = []
    for start in range(0, len(items), batch_size):
        batch = items[start : start + batch_size]
        results = model.transcribe(
            audio=[item["audio"] for item in batch],
            context=[context_fn(item) for item in batch],
            language=language,
        )
        outputs.extend(result.text for result in results)
    return outputs


def evaluate_model(
    model_path: str,
    clean: Sequence[Dict[str, Any]],
    seed_manifest: Dict[str, Any],
    seed_audio_root: Path,
    batch_size: int,
    language: str,
) -> Dict[str, Any]:
    import torch
    from qwen_asr import Qwen3ASRModel

    start = time.time()
    model = Qwen3ASRModel.from_pretrained(
        model_path,
        dtype=torch.bfloat16,
        device_map="cuda:0",
        max_inference_batch_size=max(batch_size, 16),
    )
    clean_hyps = transcribe_batches(model, clean, lambda _: "", batch_size, language)
    clean_context_hyps = transcribe_batches(
        model,
        clean,
        lambda clip: " ".join(clip.get("context_terms", [])),
        batch_size,
        language,
    )
    seed_items = []
    for clip in seed_manifest["clips"]:
        item = dict(clip)
        item["audio"] = str((seed_audio_root / clip["audio"]).resolve())
        seed_items.append(item)
    seed_hyps = {
        "no_context": transcribe_batches(model, seed_items, lambda _: "", batch_size, language),
        "full_context": transcribe_batches(
            model,
            seed_items,
            lambda clip: " ".join(clip.get("context_terms", [])),
            batch_size,
            language,
        ),
    }
    result = summarize(
        clean_hyps, clean, seed_hyps, seed_items, clean_context_hyps=clean_context_hyps
    )
    result["wall_seconds"] = round(time.time() - start, 1)
    del model
    torch.cuda.empty_cache()
    return result


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", required=True)
    parser.add_argument("--candidate", required=True)
    parser.add_argument("--eval-clean", required=True, type=Path)
    parser.add_argument("--seed-manifest", required=True, type=Path)
    parser.add_argument("--seed-audio-root", type=Path, default=None)
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("--batch-size", type=int, default=8)
    parser.add_argument("--language", default="English")
    args = parser.parse_args()

    clean = attach_context_terms(
        [
            json.loads(line)
            for line in args.eval_clean.read_text(encoding="utf-8").splitlines()
            if line.strip()
        ]
    )
    seed_manifest = json.loads(args.seed_manifest.read_text(encoding="utf-8"))
    seed_root = args.seed_audio_root or args.seed_manifest.parent
    results = {}
    for name, path in (("base", args.base), ("sft", args.candidate)):
        print(f"evaluating {name}: {path}", flush=True)
        results[name] = evaluate_model(
            path, clean, seed_manifest, seed_root, args.batch_size, args.language
        )
        print(f"done {name}: {results[name]}", flush=True)
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(json.dumps(results, indent=2) + "\n", encoding="utf-8")
    print("wrote", args.out)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
