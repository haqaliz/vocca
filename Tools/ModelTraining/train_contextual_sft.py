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
#
# Adapted from QwenLM/Qwen3-ASR finetuning/qwen3_asr_sft.py (Apache-2.0,
# Copyright 2026 The Alibaba Qwen team) for Vocca's P6/M3 contextual-SFT smoke
# pipeline. Changes: optional PEFT LoRA, max_steps, audio_root resolution,
# local device selection, merged checkpoint export, run metadata.

"""Contextual SFT training for Qwen3-ASR (P6 M3).

Input JSONL rows: {"audio": path, "text": "language English<asr_text>...", "prompt": context}
Accepts any corpus generated in this shape; use --lora + --max_steps for local smoke runs.
"""

from __future__ import annotations

import argparse
import json
import os
import shutil
import time
import wave
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Dict, List, Optional

import numpy as np
import torch
from datasets import load_dataset
from qwen_asr import Qwen3ASRModel
from transformers import GenerationConfig, Trainer, TrainingArguments

REQUIRED_HF_FILES = [
    "config.json",
    "generation_config.json",
    "preprocessor_config.json",
    "processor_config.json",
    "tokenizer_config.json",
    "tokenizer.json",
    "special_tokens_map.json",
    "chat_template.json",
    "merges.txt",
    "vocab.json",
]


def patch_outer_forward(model) -> None:
    cls = model.__class__
    if getattr(cls, "_vocca_forward_patched", False):
        return
    if not hasattr(model, "thinker") or not hasattr(model.thinker, "forward"):
        raise RuntimeError("model has no .thinker.forward; incompatible Qwen3-ASR build")

    def forward(
        self,
        input_ids=None,
        attention_mask=None,
        input_features=None,
        feature_attention_mask=None,
        labels=None,
        **kwargs,
    ):
        return self.thinker.forward(
            input_ids=input_ids,
            attention_mask=attention_mask,
            input_features=input_features,
            feature_attention_mask=feature_attention_mask,
            labels=labels,
            **kwargs,
        )

    cls.forward = forward
    cls._vocca_forward_patched = True


def load_audio(path: str, sr: int = 16000):
    # The Dictation Bench/training corpus contract is 16 kHz mono 16-bit PCM WAV; reading it
    # directly keeps training off librosa/numba (whose pinned numba build breaks on NumPy 2.6).
    with wave.open(str(path), "rb") as wav_file:
        if (
            wav_file.getnchannels() != 1
            or wav_file.getsampwidth() != 2
            or wav_file.getframerate() != sr
        ):
            raise ValueError(
                f"expected {sr} Hz mono 16-bit WAV: {path} "
                f"(channels={wav_file.getnchannels()}, width={wav_file.getsampwidth()}, "
                f"rate={wav_file.getframerate()})"
            )
        raw = wav_file.readframes(wav_file.getnframes())
    return np.frombuffer(raw, dtype="<i2").astype(np.float32) / 32768.0


def build_prefix_messages(prompt: str, audio_array):
    return [
        {"role": "system", "content": prompt or ""},
        {"role": "user", "content": [{"type": "audio", "audio": audio_array}]},
    ]


def make_preprocess_fn_prefix_only(processor):
    def _preprocess(ex: Dict[str, Any]) -> Dict[str, Any]:
        prompt = ex.get("prompt", "") or ""
        prefix_msgs = build_prefix_messages(prompt, None)
        prefix_text = processor.apply_chat_template(
            [prefix_msgs], add_generation_prompt=True, tokenize=False
        )[0]
        return {
            "prompt": prompt,
            "audio": ex["audio"],
            "target": ex["text"],
            "prefix_text": prefix_text,
        }

    return _preprocess


@dataclass
class DataCollatorForQwen3ASRFinetuning:
    processor: Any
    sampling_rate: int = 16000

    def __call__(self, features: List[Dict[str, Any]]) -> Dict[str, torch.Tensor]:
        audio_paths = [f["audio"] for f in features]
        prefix_texts = [f["prefix_text"] for f in features]
        targets = [f["target"] for f in features]
        eos = self.processor.tokenizer.eos_token or ""
        full_texts = [pfx + tgt + eos for pfx, tgt in zip(prefix_texts, targets)]
        audios = [load_audio(p, sr=self.sampling_rate) for p in audio_paths]
        full_inputs = self.processor(
            text=full_texts,
            audio=audios,
            return_tensors="pt",
            padding=True,
            truncation=False,
        )
        prefix_inputs = self.processor(
            text=prefix_texts,
            audio=audios,
            return_tensors="pt",
            padding=True,
            truncation=False,
        )
        prefix_lens = prefix_inputs["attention_mask"].sum(dim=1).tolist()
        labels = full_inputs["input_ids"].clone()
        for i, pl in enumerate(prefix_lens):
            labels[i, :pl] = -100
        pad_id = self.processor.tokenizer.pad_token_id
        if pad_id is not None:
            labels[labels == pad_id] = -100
        full_inputs["labels"] = labels
        return full_inputs


class CastFloatInputsTrainer(Trainer):
    def _prepare_inputs(self, inputs):
        inputs = super()._prepare_inputs(inputs)
        model_dtype = getattr(self.model, "dtype", None)
        if model_dtype is not None:
            for key, value in list(inputs.items()):
                if torch.is_tensor(value) and value.is_floating_point():
                    inputs[key] = value.to(dtype=model_dtype)
        return inputs


def copy_required_hf_files(src_dir: Path, dst_dir: Path) -> None:
    dst_dir.mkdir(parents=True, exist_ok=True)
    for name in REQUIRED_HF_FILES:
        src = src_dir / name
        if src.exists():
            shutil.copy2(src, dst_dir / name)


def resolve_base_snapshot(model_path: str) -> Optional[Path]:
    candidate = Path(model_path)
    if (candidate / "config.json").exists():
        return candidate
    try:
        from huggingface_hub import snapshot_download
        return Path(snapshot_download(model_path))
    except Exception:
        return None


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--model_path", default="Qwen/Qwen3-ASR-0.6B")
    parser.add_argument("--train_file", required=True)
    parser.add_argument("--eval_file", default="")
    parser.add_argument("--output_dir", required=True)
    parser.add_argument("--audio_root", default="")
    parser.add_argument("--sr", type=int, default=16000)
    parser.add_argument("--batch_size", type=int, default=1)
    parser.add_argument("--grad_acc", type=int, default=4)
    parser.add_argument("--lr", type=float, default=2e-4)
    parser.add_argument("--epochs", type=float, default=1.0)
    parser.add_argument("--max_steps", type=int, default=-1)
    parser.add_argument("--log_steps", type=int, default=5)
    parser.add_argument("--warmup_ratio", type=float, default=0.02)
    parser.add_argument("--lora", action="store_true")
    parser.add_argument("--lora_r", type=int, default=8)
    parser.add_argument("--lora_alpha", type=int, default=16)
    parser.add_argument("--lora_dropout", type=float, default=0.05)
    parser.add_argument(
        "--lora_scope",
        choices=["decoder", "all"],
        default="decoder",
        help="apply LoRA only to the text decoder layers (default) or every matching module",
    )
    parser.add_argument(
        "--target_modules",
        nargs="+",
        default=["q_proj", "k_proj", "v_proj", "o_proj", "gate_proj", "up_proj", "down_proj"],
    )
    parser.add_argument("--dtype", choices=["auto", "float16", "bfloat16", "float32"], default="auto")
    parser.add_argument("--device", choices=["auto", "cuda", "mps", "cpu"], default="auto")
    parser.add_argument("--gradient_checkpointing", action="store_true")
    parser.add_argument("--seed", type=int, default=20261229)
    parser.add_argument("--no_merge", action="store_true")
    return parser.parse_args()


def resolve_audio_paths(train_file: Path, audio_root: str) -> Path:
    if not audio_root:
        return train_file
    rows = []
    for line in train_file.read_text(encoding="utf-8").splitlines():
        if not line.strip():
            continue
        row = json.loads(line)
        audio_path = Path(row["audio"])
        if not audio_path.is_absolute():
            row["audio"] = str(Path(audio_root) / audio_path)
        rows.append(row)
    resolved = train_file.with_name(train_file.stem + ".resolved.jsonl")
    with resolved.open("w", encoding="utf-8") as handle:
        for row in rows:
            handle.write(json.dumps(row, ensure_ascii=False) + "\n")
    return resolved


def main() -> int:
    args = parse_args()
    start_time = time.time()
    output_dir = Path(args.output_dir)
    output_dir.mkdir(parents=True, exist_ok=True)
    train_file = resolve_audio_paths(Path(args.train_file), args.audio_root)

    if args.device == "auto":
        if torch.cuda.is_available():
            device = "cuda"
        elif torch.backends.mps.is_available():
            device = "mps"
        else:
            device = "cpu"
    else:
        device = args.device
    print(f"device={device} torch={torch.__version__}", flush=True)

    if args.dtype == "auto":
        if device == "cuda":
            torch_dtype = torch.bfloat16
        elif device == "mps":
            torch_dtype = torch.float16
        else:
            torch_dtype = torch.float32
    else:
        torch_dtype = getattr(torch, args.dtype)

    asr_wrapper = Qwen3ASRModel.from_pretrained(
        args.model_path, dtype=torch_dtype, device_map=None
    )
    model = asr_wrapper.model
    processor = asr_wrapper.processor
    patch_outer_forward(model)
    model.generation_config = GenerationConfig.from_model_config(model.config)
    if hasattr(model.config, "use_cache"):
        model.config.use_cache = False

    if args.lora:
        from peft import LoraConfig, get_peft_model

        target_modules = list(args.target_modules)
        if args.lora_scope == "decoder":
            suffix_tuple = tuple(f".{name}" for name in args.target_modules)
            target_modules = [
                name
                for name, module in model.named_modules()
                if isinstance(module, torch.nn.Linear)
                and name.startswith("thinker.model.layers.")
                and name.endswith(suffix_tuple)
            ]
            print(f"decoder LoRA target modules: {len(target_modules)}", flush=True)
        lora_config = LoraConfig(
            r=args.lora_r,
            lora_alpha=args.lora_alpha,
            lora_dropout=args.lora_dropout,
            bias="none",
            target_modules=target_modules,
            task_type=None,
        )
        model = get_peft_model(model, lora_config)
        model.print_trainable_parameters()

    raw_ds = load_dataset(
        "json",
        data_files={
            "train": str(train_file),
            **({"validation": args.eval_file} if args.eval_file else {}),
        },
    )
    ds = raw_ds.map(make_preprocess_fn_prefix_only(processor), num_proc=1)
    keep = {"prompt", "audio", "target", "prefix_text"}
    for split in ds.keys():
        drop = [c for c in ds[split].column_names if c not in keep]
        if drop:
            ds[split] = ds[split].remove_columns(drop)

    collator = DataCollatorForQwen3ASRFinetuning(processor=processor, sampling_rate=args.sr)

    training_args = TrainingArguments(
        output_dir=str(output_dir / "checkpoints"),
        per_device_train_batch_size=args.batch_size,
        gradient_accumulation_steps=args.grad_acc,
        learning_rate=args.lr,
        num_train_epochs=args.epochs,
        max_steps=args.max_steps,
        logging_steps=args.log_steps,
        lr_scheduler_type="linear",
        warmup_ratio=args.warmup_ratio,
        dataloader_num_workers=0,
        dataloader_pin_memory=False,
        save_strategy="no",
        eval_strategy="no",
        do_eval=False,
        bf16=(device in ("cuda", "mps") and torch_dtype == torch.bfloat16),
        fp16=(torch_dtype == torch.float16),
        remove_unused_columns=False,
        report_to="none",
        seed=args.seed,
        use_cpu=(device == "cpu"),
    )

    trainer = CastFloatInputsTrainer(
        model=model,
        args=training_args,
        train_dataset=ds["train"],
        eval_dataset=ds.get("validation", None),
        data_collator=collator,
        tokenizer=processor.tokenizer,
    )
    if args.gradient_checkpointing:
        model.gradient_checkpointing_enable()
        if hasattr(model, "enable_input_require_grads"):
            model.enable_input_require_grads()

    trainer.train()

    adapter_dir = None
    if args.lora:
        adapter_dir = output_dir / "adapter"
        adapter_dir.mkdir(parents=True, exist_ok=True)
        trainer.model.save_pretrained(str(adapter_dir))

    merged_dir = output_dir / "merged"
    merged_dir.mkdir(parents=True, exist_ok=True)
    saved_model = trainer.model
    if args.lora and not args.no_merge:
        merged = saved_model.merge_and_unload()
        saved_model = merged
    if not args.no_merge:
        saved_model.save_pretrained(str(merged_dir), safe_serialization=True)
        snapshot = resolve_base_snapshot(args.model_path)
        if snapshot is not None:
            copy_required_hf_files(snapshot, merged_dir)
        else:
            print("warning: could not locate base snapshot files to copy", flush=True)

    metadata = {
        "model_path": args.model_path,
        "train_file": str(args.train_file),
        "audio_root": args.audio_root,
        "rows": len(ds["train"]),
        "device": device,
        "torch": torch.__version__,
        "dtype": str(torch_dtype),
        "lora": args.lora,
        "lora_r": args.lora_r if args.lora else None,
        "lora_alpha": args.lora_alpha if args.lora else None,
        "lora_scope": args.lora_scope if args.lora else None,
        "target_modules": args.target_modules if args.lora else None,
        "batch_size": args.batch_size,
        "grad_acc": args.grad_acc,
        "lr": args.lr,
        "epochs": args.epochs,
        "max_steps": args.max_steps,
        "seed": args.seed,
        "elapsed_seconds": round(time.time() - start_time, 2),
        "log_history": trainer.state.log_history,
        "adapter_dir": str(adapter_dir) if adapter_dir else None,
        "merged_dir": str(merged_dir) if not args.no_merge else None,
    }
    (output_dir / "train_metadata.json").write_text(
        json.dumps(metadata, indent=2, default=str) + "\n", encoding="utf-8"
    )
    print(f"saved merged checkpoint: {merged_dir}", flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
