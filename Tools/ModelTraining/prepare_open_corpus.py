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

"""Prepare speaker-disjoint LibriSpeech open-data corpora for contextual SFT and eval.

Uses the Hugging Face parquet mirror of LibriSpeech (CC BY 4.0) so the download is fast and
deterministic. Raw audio and licensed corpus files stay outside git under ``--out-dir``.

Outputs:
  * ``audio/<utt>.wav`` — 16 kHz mono 16-bit PCM;
  * ``train.jsonl`` — two rows per clip (``no_context`` + oracle/distractor ``context``);
  * ``eval/audio/*.wav`` + ``eval/eval_clean.jsonl`` — speaker-disjoint test-clean subset;
  * ``stats.json`` + ``LICENSE_LEDGER.json``.
"""

from __future__ import annotations

import argparse
import io
import json
import random
import re
import sys
import wave
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from typing import Any, Dict, List, Sequence

TARGET_PREFIX = "language English<asr_text>"
DEFAULT_TRAIN_SHARDS = 4
DEFAULT_EVAL_SHARD = "clean/test/0000.parquet"
REPO_ID = "openslr/librispeech_asr"
REVISION = "refs/convert/parquet"


def normalize_target(text: str) -> str:
    t = " ".join(text.strip().split()).lower()
    if not t:
        return ""
    t = t[0].upper() + t[1:]
    if t[-1] not in ".?!":
        t += "."
    return t


def build_word_pool(transcripts: Sequence[str], min_frequency: int = 2) -> List[str]:
    freq: Dict[str, int] = {}
    for text in transcripts:
        for word in re.findall(r"[A-Za-z']{5,}", text):
            lowered = word.lower()
            freq[lowered] = freq.get(lowered, 0) + 1
    return sorted(word for word, count in freq.items() if count >= min_frequency)


def choose_context_terms(
    transcript: str, pool: Sequence[str], rng: random.Random, distractors: int = 3
) -> tuple[str, List[str]]:
    words = re.findall(r"[A-Za-z']{5,}", transcript) or re.findall(r"[A-Za-z']{2,}", transcript)
    pool_set = set(pool)
    candidates = [word for word in words if word.lower() in pool_set]
    oracle = max(candidates, key=len) if candidates else (words[0] if words else "")
    present = set(re.findall(r"[a-z']+", transcript.lower()))
    chosen: List[str] = []
    if pool:
        tries = 0
        while len(chosen) < distractors and tries < 200:
            tries += 1
            word = rng.choice(list(pool))
            if word not in present and word not in chosen and word != oracle.lower():
                chosen.append(word)
    return oracle, chosen


def context_mixture_rows(
    transcript: str, pool: Sequence[str], rng: random.Random, conditions: str = "two"
) -> List[tuple[str, str]]:
    oracle, distractors = choose_context_terms(transcript, pool, rng)
    oracle_term = oracle.lower()
    if conditions == "two":
        context_prompt = " ".join(([oracle_term] if oracle_term else []) + distractors).strip()
        return [("no_context", ""), ("context", context_prompt)]
    all_terms = ([oracle_term] if oracle_term else []) + distractors
    first_oracle = oracle_term
    first_distractor = distractors[0] if distractors else ""
    return [
        ("no_context", ""),
        ("oracle_only", oracle_term),
        ("oracle_plus_distractors", " ".join(all_terms).strip()),
        ("distractor_only", " ".join(distractors).strip()),
        ("partial_oracle", f"{first_oracle} and {first_distractor}".strip()),
    ]


def build_training_rows(
    clips: Sequence[Dict[str, Any]],
    seed: int,
    conditions: str = "two",
    repeat_no_context: int = 1,
) -> tuple[List[Dict[str, Any]], int]:
    if conditions not in ("two", "five"):
        raise ValueError(f"unknown conditions mode: {conditions}")
    if repeat_no_context < 1:
        raise ValueError("repeat_no_context must be >= 1")
    pool = build_word_pool([clip["text"] for clip in clips])
    rng = random.Random(seed)
    rows: List[Dict[str, Any]] = []
    for clip in clips:
        for condition, prompt in context_mixture_rows(
            clip["text"], pool, rng, conditions=conditions
        ):
            repeats = repeat_no_context if condition == "no_context" else 1
            for rep in range(repeats):
                row_id = f"{clip['id']}__{condition}"
                if rep:
                    row_id += f"_{rep + 1}"
                rows.append(
                    {
                        "id": row_id,
                        "audio": clip["audio"],
                        "text": f"{TARGET_PREFIX}{clip['text']}",
                        "prompt": prompt,
                        "condition": condition,
                        "speaker": clip["speaker"],
                    }
                )
    return rows, len(pool)


def decode_audio_to_wav(data: bytes, out_path: Path) -> float:
    import soundfile as sf

    array, sample_rate = sf.read(io.BytesIO(data), dtype="int16")
    if array.ndim > 1:
        array = array[:, 0]
    if sample_rate != 16000:
        raise ValueError(f"expected 16000 Hz audio, got {sample_rate}")
    out_path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(out_path), "wb") as handle:
        handle.setnchannels(1)
        handle.setsampwidth(2)
        handle.setframerate(16000)
        handle.writeframes(array.astype("<i2").tobytes())
    return len(array) / 16000.0


def _require_lazy_deps() -> None:
    for module in ("huggingface_hub", "pyarrow.parquet", "soundfile"):
        try:
            __import__(module)
        except ImportError as error:
            raise SystemExit(
                f"missing Python dependency {module!r}; run inside the training venv"
            ) from error


def _download_parquet(parquet_dir: Path, names: Sequence[str]) -> List[Path]:
    from huggingface_hub import hf_hub_download

    def fetch(name: str) -> Path:
        return Path(
            hf_hub_download(
                REPO_ID,
                filename=name,
                repo_type="dataset",
                revision=REVISION,
                local_dir=str(parquet_dir),
            )
        )

    with ThreadPoolExecutor(max_workers=min(4, len(names))) as executor:
        return list(executor.map(fetch, names))


def prepare_corpus(
    out_dir: Path,
    train_shards: int = DEFAULT_TRAIN_SHARDS,
    target_hours: float = 25.0,
    min_clip_seconds: float = 1.0,
    max_clip_seconds: float = 20.0,
    eval_clips: int = 80,
    seed: int = 20261229,
    conditions: str = "two",
    repeat_no_context: int = 1,
) -> Dict[str, Any]:
    _require_lazy_deps()
    from pyarrow import parquet as pq

    out_dir = out_dir.resolve()
    parquet_dir = out_dir / "parquet"
    audio_dir = out_dir / "audio"
    eval_dir = out_dir / "eval"
    eval_audio = eval_dir / "audio"
    audio_dir.mkdir(parents=True, exist_ok=True)
    eval_audio.mkdir(parents=True, exist_ok=True)
    train_names = [f"clean/train.100/{index:04d}.parquet" for index in range(train_shards)]
    *train_paths, test_path = _download_parquet(parquet_dir, train_names + [DEFAULT_EVAL_SHARD])

    clips: List[Dict[str, Any]] = []
    total_seconds = 0.0
    for pf_path in train_paths:
        parquet_file = pq.ParquetFile(pf_path)
        stop = False
        for batch in parquet_file.iter_batches(
            batch_size=64, columns=["audio", "text", "speaker_id", "id"]
        ):
            for row in batch.to_pylist():
                if total_seconds >= target_hours * 3600:
                    stop = True
                    break
                audio = row.get("audio") or {}
                data = audio.get("bytes")
                if not data:
                    continue
                utterance_id = row["id"]
                wav_path = audio_dir / f"{utterance_id}.wav"
                try:
                    duration = decode_audio_to_wav(data, wav_path)
                except Exception:
                    wav_path.unlink(missing_ok=True)
                    continue
                if duration < min_clip_seconds or duration > max_clip_seconds:
                    wav_path.unlink(missing_ok=True)
                    continue
                clips.append(
                    {
                        "id": utterance_id,
                        "audio": str(wav_path),
                        "text": normalize_target(row["text"]),
                        "speaker": f"spk-{row['speaker_id']}",
                        "duration": duration,
                    }
                )
                total_seconds += duration
            if stop:
                break
        if stop:
            break

    rows, pool_size = build_training_rows(
        clips, seed, conditions=conditions, repeat_no_context=repeat_no_context
    )
    with (out_dir / "train.jsonl").open("w", encoding="utf-8") as handle:
        for row in rows:
            handle.write(json.dumps(row, ensure_ascii=False) + "\n")

    train_speakers = {clip["speaker"] for clip in clips}
    eval_items: List[Dict[str, Any]] = []
    test_file = pq.ParquetFile(test_path)
    for batch in test_file.iter_batches(batch_size=64, columns=["audio", "text", "speaker_id", "id"]):
        for row in batch.to_pylist():
            if len(eval_items) >= eval_clips:
                break
            speaker = f"spk-{row['speaker_id']}"
            if speaker in train_speakers:
                continue
            data = (row.get("audio") or {}).get("bytes")
            if not data:
                continue
            utterance_id = row["id"]
            wav_path = eval_audio / f"{utterance_id}.wav"
            try:
                duration = decode_audio_to_wav(data, wav_path)
            except Exception:
                wav_path.unlink(missing_ok=True)
                continue
            if duration < 1.0 or duration > 20.0:
                wav_path.unlink(missing_ok=True)
                continue
            eval_items.append(
                {
                    "id": utterance_id,
                    "audio": str(wav_path),
                    "transcript": normalize_target(row["text"]),
                    "speaker": speaker,
                    "duration": duration,
                }
            )
        if len(eval_items) >= eval_clips:
            break
    with (eval_dir / "eval_clean.jsonl").open("w", encoding="utf-8") as handle:
        for item in eval_items:
            handle.write(json.dumps(item, ensure_ascii=False) + "\n")

    stats = {
        "train_clips": len(clips),
        "train_hours": round(total_seconds / 3600.0, 3),
        "rows": len(rows),
        "train_speakers": len(train_speakers),
        "pool_size": pool_size,
        "eval_clips": len(eval_items),
        "conditions": conditions,
        "repeat_no_context": repeat_no_context,
        "train_shards": train_names,
        "eval_shard": DEFAULT_EVAL_SHARD,
    }
    (out_dir / "stats.json").write_text(json.dumps(stats, indent=2) + "\n", encoding="utf-8")
    ledger = {
        "schema_version": 1,
        "corpus": f"LibriSpeech train-clean-100 subset ({stats['train_hours']}h) + test-clean eval subset",
        "sources": [
            {
                "name": "LibriSpeech (OpenSLR 12 / openslr/librispeech_asr HF parquet mirror)",
                "license": "CC BY 4.0",
                "url": "https://www.openslr.org/12/",
                "use": "local research/training/evaluation; raw audio stays outside git",
                "train_shards": train_names,
                "eval_shard": DEFAULT_EVAL_SHARD,
            }
        ],
        "notes": [
            "Generated by Tools/ModelTraining/prepare_open_corpus.py.",
            "Context prompts are synthetically derived from transcripts and a distractor word pool.",
        ],
    }
    (out_dir / "LICENSE_LEDGER.json").write_text(
        json.dumps(ledger, indent=2) + "\n", encoding="utf-8"
    )
    return stats


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out-dir", required=True, type=Path)
    parser.add_argument("--train-shards", type=int, default=DEFAULT_TRAIN_SHARDS)
    parser.add_argument("--target-hours", type=float, default=25.0)
    parser.add_argument("--min-clip-seconds", type=float, default=1.0)
    parser.add_argument("--max-clip-seconds", type=float, default=20.0)
    parser.add_argument("--eval-clips", type=int, default=80)
    parser.add_argument("--seed", type=int, default=20261229)
    parser.add_argument("--conditions", choices=["two", "five"], default="two")
    parser.add_argument("--repeat-no-context", type=int, default=1)
    args = parser.parse_args()
    stats = prepare_corpus(
        out_dir=args.out_dir,
        train_shards=args.train_shards,
        target_hours=args.target_hours,
        min_clip_seconds=args.min_clip_seconds,
        max_clip_seconds=args.max_clip_seconds,
        eval_clips=args.eval_clips,
        seed=args.seed,
        conditions=args.conditions,
        repeat_no_context=args.repeat_no_context,
    )
    print(json.dumps(stats))


if __name__ == "__main__":
    raise SystemExit(main())
