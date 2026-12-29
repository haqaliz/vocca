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

"""Proto-GRPO post-training smoke for Qwen3-ASR (P6 M6/C21).

This is the M6 training-pipeline smoke: it loads the M3 SFT checkpoint, builds groups of candidate
transcripts (target vs a context-confused candidate), scores each with a 1-WER + entity reward,
computes group-relative advantages, and updates a decoder LoRA with the advantage-weighted NLL
objective. Group members are deterministic synthetic candidates in this smoke (the policy's own
sampled rollouts are the production extension); the run and evaluation are logged honestly.

Input rows match M3 train.jsonl: {"audio","text":"language English<asr_text>...","prompt"}.
"""

from __future__ import annotations

import argparse
import json
import random
import sys
import time
from pathlib import Path
from typing import Any, Dict, List, Tuple

import torch

sys.path.insert(0, str(Path(__file__).resolve().parent))

from edit_grafting import normalize_tokens  # noqa: E402
from train_contextual_sft import (  # noqa: E402
    CastFloatInputsTrainer,
    build_prefix_messages,
    copy_required_hf_files,
    load_audio,
    patch_outer_forward,
)


def levenshtein(a: List[str], b: List[str]) -> int:
    rows, cols = len(a) + 1, len(b) + 1
    matrix = [[0] * cols for _ in range(rows)]
    for i in range(rows):
        matrix[i][0] = i
    for j in range(cols):
        matrix[0][j] = j
    for i in range(1, rows):
        for j in range(1, cols):
            cost = 0 if a[i - 1] == b[j - 1] else 1
            matrix[i][j] = min(
                matrix[i - 1][j - 1] + cost, matrix[i - 1][j] + 1, matrix[i][j - 1] + 1
            )
    return matrix[-1][-1]


def wer(reference: str, hypothesis: str) -> float:
    ref = normalize_tokens(reference)
    hyp = normalize_tokens(hypothesis)
    if not ref:
        return 0.0 if not hyp else 1.0
    return levenshtein(ref, hyp) / len(ref)


def entity_reward(reference: str, candidate: str, prompt_terms: List[str]) -> float:
    ref_tokens = normalize_tokens(reference)
    cand_tokens = normalize_tokens(candidate)
    ref_set = set(ref_tokens)
    cand_set = set(cand_tokens)
    oracle_terms = [normalize_tokens(term) for term in prompt_terms if term.strip()]
    oracle_terms = [tokens for tokens in oracle_terms if tokens and all(t in ref_set for t in tokens)]
    distractors = [
        normalize_tokens(term)
        for term in prompt_terms
        if term.strip() and not all(t in ref_set for t in normalize_tokens(term))
    ]
    recovered = sum(1 for phrase in oracle_terms if all(t in cand_set for t in phrase))
    recalled = recovered / len(oracle_terms) if oracle_terms else 0.0
    false_flips = sum(1 for phrase in distractors if phrase and all(t in cand_set for t in phrase))
    flip_rate = false_flips / len(distractors) if distractors else 0.0
    return 0.5 * recalled - 0.5 * flip_rate


def parse_target(text: str) -> str:
    if "<asr_text>" in text:
        return text.split("<asr_text>", 1)[1]
    return text


def make_candidates(target: str, prompt_terms: List[str], rng: random.Random) -> List[str]:
    candidate = target
    target_tokens = normalize_tokens(target)
    distractors = [
        term for term in prompt_terms if normalize_tokens(term)
        and not all(t in target_tokens for t in normalize_tokens(term))
    ]
    if distractors:
        distractor = rng.choice(distractors).split()[0]
        words = target.split()
        if words:
            index = rng.randrange(len(words))
            candidate = " ".join(words[:index] + [distractor] + words[index + 1 :])
    if candidate == target:
        words = target.split()
        if words:
            candidate = " ".join(words[:-1] + ["wrong"])
        else:
            candidate = "wrong"
    return [target, candidate]


def build_model_inputs(processor, prompt: str, candidate: str, wav_path: str) -> Dict[str, torch.Tensor]:
    prefix_msgs = build_prefix_messages(prompt, None)
    prefix_text = processor.apply_chat_template(
        [prefix_msgs], add_generation_prompt=True, tokenize=False
    )[0]
    eos = processor.tokenizer.eos_token or ""
    full_text = prefix_text + candidate + eos
    audio = load_audio(wav_path, sr=16000)
    full_inputs = processor(
        text=[full_text], audio=[audio], return_tensors="pt", padding=True, truncation=False
    )
    prefix_inputs = processor(
        text=[prefix_text], audio=[audio], return_tensors="pt", padding=True, truncation=False
    )
    prefix_len = int(prefix_inputs["attention_mask"].sum(dim=1).tolist()[0])
    labels = full_inputs["input_ids"].clone()
    labels[:, :prefix_len] = -100
    pad_id = processor.tokenizer.pad_token_id
    if pad_id is not None:
        labels[labels == pad_id] = -100
    full_inputs["labels"] = labels
    return full_inputs


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--model_path", required=True)
    parser.add_argument("--train_file", required=True)
    parser.add_argument("--output_dir", required=True)
    parser.add_argument("--rows", type=int, default=12)
    parser.add_argument("--steps", type=int, default=10)
    parser.add_argument("--lr", type=float, default=3e-5)
    parser.add_argument("--lora_r", type=int, default=8)
    parser.add_argument("--lora_alpha", type=int, default=16)
    parser.add_argument("--seed", type=int, default=20261229)
    parser.add_argument("--dtype", choices=["float32", "float16"], default="float32")
    parser.add_argument("--device", choices=["auto", "mps", "cpu"], default="auto")
    parser.add_argument("--no_merge", action="store_true")
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    start_time = time.time()
    rng = random.Random(args.seed)
    output_dir = Path(args.output_dir)
    output_dir.mkdir(parents=True, exist_ok=True)
    device = args.device
    if device == "auto":
        device = "mps" if torch.backends.mps.is_available() else "cpu"
    dtype = torch.float32 if args.dtype == "float32" else torch.float16

    from qwen_asr import Qwen3ASRModel
    from peft import LoraConfig, get_peft_model

    wrapper = Qwen3ASRModel.from_pretrained(args.model_path, dtype=dtype, device_map=None)
    model = wrapper.model
    processor = wrapper.processor
    patch_outer_forward(model)
    target_modules = [
        name
        for name, module in model.named_modules()
        if isinstance(module, torch.nn.Linear)
        and name.startswith("thinker.model.layers.")
        and name.endswith((".q_proj", ".k_proj", ".v_proj", ".o_proj", ".gate_proj", ".up_proj", ".down_proj"))
    ]
    lora = LoraConfig(
        r=args.lora_r, lora_alpha=args.lora_alpha, lora_dropout=0.05, bias="none",
        target_modules=target_modules, task_type=None,
    )
    model = get_peft_model(model, lora)
    model.to(device)
    model.train()
    model.print_trainable_parameters()

    rows: List[Dict[str, Any]] = []
    with Path(args.train_file).open("r", encoding="utf-8") as handle:
        for line in handle:
            if line.strip():
                row = json.loads(line)
                if row.get("condition") in {"oracle_plus_distractors", "distractor_only", "oracle_only"}:
                    rows.append(row)
    rng.shuffle(rows)
    rows = rows[: args.rows]
    if not rows:
        raise SystemExit("no context-mixture rows selected")

    optimizer = torch.optim.AdamW(
        [p for p in model.parameters() if p.requires_grad], lr=args.lr
    )
    history: List[Dict[str, Any]] = []
    step = 0
    cursor = 0
    while step < args.steps:
        row = rows[cursor % len(rows)]
        cursor += 1
        target = parse_target(row["text"])
        prompt = row.get("prompt", "") or ""
        prompt_terms = prompt.split()
        candidates = make_candidates(target, prompt_terms, rng)
        rewards = [
            1.0 - wer(target, candidate) + 0.25 * entity_reward(target, candidate, prompt_terms)
            for candidate in candidates
        ]
        mean_reward = sum(rewards) / len(rewards)
        variance = sum((r - mean_reward) ** 2 for r in rewards) / len(rewards)
        std = max(variance ** 0.5, 1e-6)
        advantages = [(r - mean_reward) / std for r in rewards]
        optimizer.zero_grad(set_to_none=True)
        group_loss = torch.zeros((), device=device)
        for candidate, advantage in zip(candidates, advantages):
            inputs = build_model_inputs(processor, prompt, candidate, row["audio"])
            inputs = {
                k: v.to(device) if torch.is_tensor(v) else v for k, v in inputs.items()
            }
            model_dtype = getattr(model, "dtype", None)
            if model_dtype is not None:
                inputs = {
                    k: v.to(dtype=model_dtype) if torch.is_tensor(v) and v.is_floating_point() else v
                    for k, v in inputs.items()
                }
            output = model(**inputs)
            loss = output.loss
            weighted = advantage * loss
            weighted.backward()
            group_loss = group_loss + weighted.detach()
        torch.nn.utils.clip_grad_norm_(
            [p for p in model.parameters() if p.requires_grad], 1.0
        )
        optimizer.step()
        step += 1
        entry = {
            "step": step,
            "row": row.get("id"),
            "rewards": rewards,
            "advantages": advantages,
            "weighted_loss": float(group_loss.item()),
        }
        history.append(entry)
        print(entry, flush=True)

    model.eval()
    merged_dir = output_dir / "merged"
    merged_dir.mkdir(parents=True, exist_ok=True)
    saved = model.merge_and_unload() if not args.no_merge else model
    if not args.no_merge:
        try:
            saved.generation_config.temperature = None
            saved.generation_config.top_p = None
            saved.generation_config.do_sample = False
        except Exception:
            pass
        saved.save_pretrained(str(merged_dir), safe_serialization=True)
        copy_required_hf_files(Path(args.model_path), merged_dir)

    metadata = {
        "model_path": args.model_path,
        "train_file": args.train_file,
        "rows": len(rows),
        "steps": args.steps,
        "lr": args.lr,
        "lora_r": args.lora_r,
        "lora_alpha": args.lora_alpha,
        "seed": args.seed,
        "device": device,
        "dtype": str(dtype),
        "elapsed_seconds": round(time.time() - start_time, 2),
        "history": history,
        "merged_dir": str(merged_dir),
        "note": "Smoke candidates are deterministic target/confused pairs; production GRPO should sample policy rollouts.",
    }
    (output_dir / "grpo_metadata.json").write_text(
        json.dumps(metadata, indent=2) + "\n", encoding="utf-8"
    )
    print(f"saved {merged_dir}; elapsed {metadata['elapsed_seconds']}s", flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
