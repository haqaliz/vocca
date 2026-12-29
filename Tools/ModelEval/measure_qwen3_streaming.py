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

"""Measure Qwen3-ASR MLX windowed-re-decode streaming on seed clips (M1 runtime spike).

Reports first-partial latency, total time, final text and streaming metrics. This is a probe,
not the M0 benchmark (streaming conditions are evaluated separately from batch).
"""

from __future__ import annotations

import argparse
import json
import sys
import time
import wave
from pathlib import Path

import numpy as np

TOOLS = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(TOOLS / "DictationBench"))

from dictation_bench.corpus import load_manifest  # noqa: E402


def _read_wav(path: Path) -> np.ndarray:
    with wave.open(str(path), "rb") as wav:
        if wav.getnchannels() != 1 or wav.getsampwidth() != 2 or wav.getframerate() != 16000:
            raise ValueError(f"unexpected WAV shape: {path}")
        samples = np.frombuffer(wav.readframes(wav.getnframes()), dtype="<i2")
    return samples.astype(np.float32) / 32768.0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--manifest", default=str(TOOLS / "DictationBench/fixtures/seed/manifest.json")
    )
    parser.add_argument("--model", default="mlx-community/Qwen3-ASR-0.6B-8bit")
    parser.add_argument("--clips", type=int, default=3)
    parser.add_argument("--chunk-sec", type=float, default=1.0)
    parser.add_argument("--context", choices=("none", "full"), default="full")
    parser.add_argument("--out", default=None)
    args = parser.parse_args()

    from mlx_qwen3_asr import Session
    from mlx_qwen3_asr.streaming import streaming_metrics

    manifest = load_manifest(args.manifest)
    clips = manifest.clips[: args.clips]
    session = Session(model=args.model)
    rows = []
    try:
        for clip in clips:
            audio = _read_wav(clip.audio_path)
            context = " ".join(clip.context_terms) if args.context == "full" else ""
            load_start = time.perf_counter()
            state = session.init_streaming(chunk_size_sec=args.chunk_sec, context=context)
            first_ms = None
            step = max(1, int(args.chunk_sec * 16000))
            for offset in range(0, len(audio), step):
                state = session.feed_audio(audio[offset : offset + step], state)
                if first_ms is None and state.text.strip():
                    first_ms = (time.perf_counter() - load_start) * 1000.0
            state = session.finish_streaming(state)
            total_ms = (time.perf_counter() - load_start) * 1000.0
            row = {
                "id": clip.id,
                "context_terms": len(clip.context_terms) if args.context == "full" else 0,
                "first_partial_ms": first_ms,
                "total_ms": total_ms,
                "text": state.text,
                "metrics": streaming_metrics(state),
            }
            rows.append(row)
            print(
                f"{clip.id}: first={first_ms:.1f}ms total={total_ms:.1f}ms "
                f"rewrites={row['metrics']['rewrite_events']} text={state.text!r}",
                file=sys.stderr,
            )
    finally:
        try:
            session.close()  # type: ignore[attr-defined]
        except Exception:
            pass

    output = {"model": args.model, "chunk_sec": args.chunk_sec, "context": args.context, "rows": rows}
    text = json.dumps(output, indent=2, sort_keys=True) + "\n"
    if args.out:
        Path(args.out).write_text(text, encoding="utf-8")
        print(f"wrote {args.out}", file=sys.stderr)
    else:
        sys.stdout.write(text)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
