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

"""Regenerate the synthetic checkout-safe seed corpus for the Dictation Bench.

This is TTS audio generated with macOS `say`. It is machinery/seed material only: it is not
real dictation and no accuracy claim may be based on it. Real dictation recordings live outside
the repository (private root) — see Tools/DictationBench/README.md.
"""

from __future__ import annotations

import array
import json
import math
import shutil
import subprocess
import sys
import wave
from pathlib import Path

HERE = Path(__file__).resolve().parent
OUT_ROOT = HERE / "fixtures" / "seed"
AUDIO_DIR = OUT_ROOT / "audio"

CLIPS = [
    {
        "id": "everyday-samantha",
        "voice": "Samantha (English (US))",
        "speaker": "tts-samantha",
        "transcript": "Please send the quarterly report to Maya before Friday afternoon.",
        "scenario": ["everyday", "dictionary"],
        "context_terms": ["Maya", "Priya", "Friday", "Monday", "quarterly", "monthly"],
        "rate": 180,
    },
    {
        "id": "everyday-daniel",
        "voice": "Daniel (English (UK))",
        "speaker": "tts-daniel",
        "transcript": "Remind me to call Priya about the Monday planning meeting.",
        "scenario": ["everyday", "dictionary"],
        "context_terms": ["Priya", "Maya", "Monday", "Friday", "planning", "budget"],
        "rate": 175,
    },
    {
        "id": "coding-samantha",
        "voice": "Samantha (English (US))",
        "speaker": "tts-samantha",
        "transcript": "Add a retry loop to the fetch user profile function and handle the timeout error.",
        "scenario": ["coding", "dictionary"],
        "context_terms": ["fetch user profile", "retry loop", "timeout error", "parse response"],
        "rate": 180,
    },
    {
        "id": "coding-daniel",
        "voice": "Daniel (English (UK))",
        "speaker": "tts-daniel",
        "transcript": "Update the dictation bench schema validator to reject duplicate clip identifiers.",
        "scenario": ["coding", "dictionary"],
        "context_terms": ["dictation bench", "schema validator", "clip identifiers", "speaker split"],
        "rate": 175,
    },
    {
        "id": "harness-samantha",
        "voice": "Samantha (English (US))",
        "speaker": "tts-samantha",
        "transcript": "Use the vocca report skill bug twelve.",
        "scenario": ["harness-skill", "dictionary"],
        "context_terms": ["vocca-report", "vocca-next", "vocca-begin", "bug twelve"],
        "rate": 180,
    },
    {
        "id": "harness-rishi",
        "voice": "Rishi",
        "speaker": "tts-rishi",
        "transcript": "Run the vocca next skill for this project.",
        "scenario": ["harness-skill", "dictionary"],
        "context_terms": ["vocca-next", "vocca-report", "vocca-begin"],
        "rate": 175,
    },
    {
        "id": "short-moira",
        "voice": "Moira",
        "speaker": "tts-moira",
        "transcript": "Deploy it now.",
        "scenario": ["short", "dictionary"],
        "context_terms": ["deploy", "delete", "delay"],
        "rate": 175,
    },
    {
        "id": "short-karen",
        "voice": "Karen",
        "speaker": "tts-karen",
        "transcript": "Confirm delete.",
        "scenario": ["short", "dictionary"],
        "context_terms": ["Confirm delete", "Cancel", "confirm deployment"],
        "rate": 175,
    },
    {
        "id": "jargon-daniel",
        "voice": "Daniel (English (UK))",
        "speaker": "tts-daniel",
        "transcript": "Check the entity recall and false flip rate on the challenge set.",
        "scenario": ["everyday", "dictionary"],
        "context_terms": ["entity recall", "false flip rate", "challenge set", "context dump"],
        "rate": 175,
    },
    {
        "id": "everyday-karen",
        "voice": "Karen",
        "speaker": "tts-karen",
        "transcript": "Schedule a review with Kai and Tessa on Thursday morning.",
        "scenario": ["everyday", "dictionary"],
        "context_terms": ["Kai", "Tessa", "Thursday", "Tuesday", "review"],
        "rate": 175,
    },
    {
        "id": "everyday-moira",
        "voice": "Moira",
        "speaker": "tts-moira",
        "transcript": "The quick brown fox jumps over the lazy dog near the river bank.",
        "scenario": ["everyday"],
        "context_terms": ["quick brown fox", "river bank", "lazy dog", "mountain trail"],
        "rate": 175,
    },
]

DERIVED = [
    {
        "id": "noisy-everyday",
        "base": "everyday-samantha",
        "kind": "noise",
        "scenario": ["everyday", "noisy", "dictionary"],
    },
    {
        "id": "quiet-coding",
        "base": "coding-samantha",
        "kind": "quiet",
        "scenario": ["coding", "quiet", "dictionary"],
    },
]


def run_say(voice: str, rate: int, text: str, out_path: Path) -> None:
    out_path.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(
        [
            "say",
            "-v",
            voice,
            "-r",
            str(rate),
            "--file-format=WAVE",
            "--data-format=LEI16@16000",
            "-o",
            str(out_path),
            text,
        ],
        check=True,
    )


def read_pcm(path: Path) -> array.array:
    with wave.open(str(path), "rb") as wav:
        if wav.getnchannels() != 1 or wav.getsampwidth() != 2 or wav.getframerate() != 16000:
            raise RuntimeError(f"unexpected WAV shape for {path}")
        data = wav.readframes(wav.getnframes())
    samples = array.array("h")
    samples.frombytes(data)
    return samples


def write_pcm(path: Path, samples: array.array) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(path), "wb") as wav:
        wav.setnchannels(1)
        wav.setsampwidth(2)
        wav.setframerate(16000)
        wav.writeframes(samples.tobytes())


def make_noisy(samples: array.array, snr_db: float = 20.0) -> array.array:
    rms = math.sqrt(sum(float(s) * float(s) for s in samples) / max(1, len(samples)))
    target_noise_rms = max(1.0, rms / (10.0 ** (snr_db / 20.0)))
    # Deterministic 120/240/997 Hz hum in the same spirit as Tests/Fixtures/noisy.wav.
    raw = []
    for n in range(len(samples)):
        t = n / 16000.0
        value = (
            math.sin(2.0 * math.pi * 120.0 * t)
            + 0.5 * math.sin(2.0 * math.pi * 240.0 * t)
            + 0.25 * math.sin(2.0 * math.pi * 997.0 * t)
        )
        raw.append(value)
    raw_rms = math.sqrt(sum(v * v for v in raw) / max(1, len(raw)))
    scale = target_noise_rms / raw_rms if raw_rms else 0.0
    result = array.array("h")
    for sample, noise in zip(samples, raw):
        value = int(round(sample + noise * scale))
        value = max(-32768, min(32767, value))
        result.append(value)
    return result


def make_quiet(samples: array.array, factor: float = 0.15) -> array.array:
    return array.array("h", (int(round(s * factor)) for s in samples))


def main() -> int:
    if shutil.which("say") is None:
        print("macOS `say` is required to regenerate the synthetic seed corpus", file=sys.stderr)
        return 1
    if OUT_ROOT.exists():
        shutil.rmtree(OUT_ROOT)
    AUDIO_DIR.mkdir(parents=True, exist_ok=True)

    clips_by_id = {}
    manifest_clips = []
    for spec in CLIPS:
        audio_rel = f"audio/{spec['id']}.wav"
        out_path = OUT_ROOT / audio_rel
        run_say(spec["voice"], spec["rate"], spec["transcript"], out_path)
        samples = read_pcm(out_path)
        clip = {
            "id": spec["id"],
            "audio": audio_rel,
            "transcript": spec["transcript"],
            "speaker": spec["speaker"],
            "split": "eval",
            "source": "synthetic",
            "license": "Generated with macOS say; no third-party content",
            "scenario": spec["scenario"],
            "context_terms": spec["context_terms"],
            "duration_seconds": round(len(samples) / 16000.0, 3),
        }
        clips_by_id[spec["id"]] = clip
        manifest_clips.append(clip)

    for derived in DERIVED:
        base = clips_by_id[derived["base"]]
        base_samples = read_pcm(OUT_ROOT / base["audio"])
        if derived["kind"] == "noise":
            samples = make_noisy(base_samples)
        elif derived["kind"] == "quiet":
            samples = make_quiet(base_samples)
        else:
            raise RuntimeError(f"unknown derivation kind {derived['kind']}")
        audio_rel = f"audio/{derived['id']}.wav"
        out_path = OUT_ROOT / audio_rel
        write_pcm(out_path, samples)
        manifest_clips.append(
            {
                "id": derived["id"],
                "audio": audio_rel,
                "transcript": base["transcript"],
                "speaker": base["speaker"],
                "split": "eval",
                "source": "synthetic",
                "license": base["license"],
                "scenario": derived["scenario"],
                "context_terms": base["context_terms"],
                "duration_seconds": round(len(samples) / 16000.0, 3),
                "notes": f"Derived from {derived['base']} ({derived['kind']}); TTS stand-in",
            }
        )

    manifest = {
        "schema_version": 1,
        "name": "vocca-seed-synthetic",
        "description": "Checkout-safe synthetic TTS seed corpus. Machinery only - not real dictation; do not quote accuracy claims from it.",
        "clips": manifest_clips,
    }
    (OUT_ROOT / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    print(f"wrote {len(manifest_clips)} clips to {OUT_ROOT}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
