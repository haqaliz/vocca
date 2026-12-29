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

"""Import M5 correction-capture JSONL exports into a private corpus + SFT rows.

This is the local bridge between the app's opt-in correction capture and the P6 training /
evaluation tooling. It never uploads anything: every output stays under ``--out-dir`` (the
private corpus root, kept outside git). The importer requires an explicit ``--consent`` flag
for the named speaker and records that consent in ``LICENSE_LEDGER.json``.

Outputs under ``--out-dir``:
  * ``audio/<id>.wav`` — validated 16 kHz mono 16-bit PCM extracted from the export;
  * ``manifest.json`` — Dictation Bench manifest (source=consent, consent=true);
  * ``train.jsonl`` — contextual-SFT rows for ``train_contextual_sft.py``;
  * ``LICENSE_LEDGER.json`` — speaker consent/provenance ledger.

Re-importing the same export is idempotent: records whose id is already present are skipped.
"""

from __future__ import annotations

import argparse
import base64
import binascii
import hashlib
import io
import json
import re
import sys
import wave
from pathlib import Path
from typing import Any, Dict, List, Optional, Sequence, Tuple

sys.path.insert(0, str(Path(__file__).resolve().parent))
from edit_grafting import normalize_tokens  # noqa: E402

TARGET_PREFIX = "language English<asr_text>"


def join_context(terms: Sequence[str]) -> str:
    return " ".join(terms).strip()


def contains_phrase(haystack: Sequence[str], phrase: str) -> bool:
    needle = normalize_tokens(phrase)
    if not needle or len(needle) > len(haystack):
        return False
    width = len(needle)
    return any(list(haystack[i : i + width]) == needle for i in range(len(haystack) - width + 1))


def mixture_rows(transcript: str, context_terms: Sequence[str]) -> List[Dict[str, str]]:
    """Mirror the synthetic generator's five context-mixture conditions for real clips."""
    terms = list(dict.fromkeys(t.strip() for t in context_terms if t.strip()))
    if not terms:
        return [{"condition": "no_context", "prompt": ""}]
    tokens = normalize_tokens(transcript)
    oracles = [term for term in terms if contains_phrase(tokens, term)]
    distractors = [term for term in terms if term not in oracles]
    first_oracle = oracles[0] if oracles else ""
    first_distractor = distractors[0] if distractors else ""
    return [
        {"condition": "no_context", "prompt": ""},
        {"condition": "oracle_only", "prompt": join_context(oracles)},
        {"condition": "oracle_plus_distractors", "prompt": join_context(oracles + distractors)},
        {"condition": "distractor_only", "prompt": join_context(distractors)},
        {"condition": "partial_oracle", "prompt": f"{first_oracle} and {first_distractor}".strip()},
    ]


def read_export_records(export_paths: Sequence[Path]) -> List[Dict[str, Any]]:
    records: List[Dict[str, Any]] = []
    for path in export_paths:
        try:
            text = path.read_text(encoding="utf-8")
        except OSError as error:
            raise ValueError(f"cannot read export {path}: {error}") from error
        for line_number, line in enumerate(text.splitlines(), start=1):
            if not line.strip():
                continue
            try:
                record = json.loads(line)
            except json.JSONDecodeError as error:
                raise ValueError(f"{path}:{line_number}: invalid JSON: {error}") from error
            if not isinstance(record, dict):
                raise ValueError(f"{path}:{line_number}: record must be a JSON object")
            records.append(record)
    return records


def decode_wav_base64(record_id: str, encoded: Any) -> Tuple[bytes, float]:
    if not isinstance(encoded, str) or not encoded.strip():
        raise ValueError(f"record {record_id}: missing audio_wav_base64")
    try:
        wav_bytes = base64.b64decode(encoded, validate=True)
    except (binascii.Error, ValueError) as error:
        raise ValueError(f"record {record_id}: invalid base64 audio: {error}") from error
    try:
        with wave.open(io.BytesIO(wav_bytes), "rb") as wav_file:
            channels = wav_file.getnchannels()
            width = wav_file.getsampwidth()
            rate = wav_file.getframerate()
            frames = wav_file.getnframes()
    except wave.Error as error:
        raise ValueError(f"record {record_id}: invalid WAV audio: {error}") from error
    if channels != 1 or width != 2 or rate != 16000:
        raise ValueError(
            f"record {record_id}: expected 16 kHz mono 16-bit WAV "
            f"(got channels={channels}, width={width}, rate={rate})"
        )
    if frames <= 0:
        raise ValueError(f"record {record_id}: WAV has no frames")
    return wav_bytes, frames / float(rate)


def safe_audio_name(record_id: str) -> str:
    cleaned = re.sub(r"[^A-Za-z0-9._-]", "_", record_id).strip("._") or "clip"
    if cleaned == record_id:
        return cleaned
    digest = hashlib.sha1(record_id.encode("utf-8")).hexdigest()[:8]
    return f"{cleaned}-{digest}"


def load_existing(out_dir: Path) -> Tuple[List[Dict[str, Any]], List[Dict[str, Any]], Optional[Dict[str, Any]]]:
    manifest_path = out_dir / "manifest.json"
    train_path = out_dir / "train.jsonl"
    manifest: Optional[Dict[str, Any]] = None
    clips: List[Dict[str, Any]] = []
    if manifest_path.exists():
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        clips = list(manifest.get("clips", []))
    rows: List[Dict[str, Any]] = []
    if train_path.exists():
        for line in train_path.read_text(encoding="utf-8").splitlines():
            if line.strip():
                rows.append(json.loads(line))
    return clips, rows, manifest


def import_exports(
    export_paths: Sequence[Path],
    out_dir: Path,
    speaker: str,
    split: str,
    consent: bool,
    scenarios: Sequence[str],
    context_terms: Sequence[str],
    name: Optional[str] = None,
) -> Dict[str, Any]:
    if not consent:
        raise ValueError("explicit --consent is required to import speaker recordings")
    if not speaker.strip():
        raise ValueError("--speaker must be non-empty")
    if split not in ("train", "dev", "eval"):
        raise ValueError("--split must be one of train/dev/eval")
    clean_scenarios = [tag.strip() for tag in scenarios if tag.strip()]
    if not clean_scenarios:
        raise ValueError("--scenario must include at least one non-empty tag")
    clean_terms = list(dict.fromkeys(t.strip() for t in context_terms if t.strip()))

    existing_clips, existing_rows, existing_manifest = load_existing(out_dir)
    seen_ids = {str(clip.get("id")) for clip in existing_clips}
    for clip in existing_clips:
        if clip.get("speaker") == speaker and clip.get("split") != split:
            raise ValueError(
                f"speaker {speaker!r} already has clips in split {clip.get('split')!r}; "
                "speaker-disjoint splits forbid adding it to {split!r}"
            )

    prepared: List[Tuple[str, bytes, float, str]] = []
    new_records: List[Dict[str, Any]] = []
    all_records = read_export_records(export_paths)
    skipped = 0
    for record in all_records:
        record_id = str(record.get("id", "")).strip()
        if not record_id:
            raise ValueError("export record is missing id")
        if record_id in seen_ids:
            skipped += 1
            continue
        transcript = str(record.get("corrected_text", "")).strip()
        if not transcript:
            raise ValueError(f"record {record_id}: corrected_text is empty")
        raw_transcript = str(record.get("raw_transcript", "")).strip() or transcript
        wav_bytes, duration = decode_wav_base64(record_id, record.get("audio_wav_base64"))
        seen_ids.add(record_id)
        prepared.append((record_id, wav_bytes, duration, transcript))
        new_records.append(
            {
                "id": record_id,
                "raw_transcript": raw_transcript,
                "transcript": transcript,
                "engine_id": str(record.get("engine_id", "unknown")),
                "duration_seconds": round(duration, 3),
            }
        )

    if not prepared:
        return {
            "clips": 0,
            "rows": 0,
            "skipped": skipped,
            "out_dir": str(out_dir),
        }

    audio_dir = out_dir / "audio"
    audio_dir.mkdir(parents=True, exist_ok=True)
    clips = list(existing_clips)
    rows = list(existing_rows)
    for (record_id, wav_bytes, duration, transcript), info in zip(prepared, new_records):
        filename = safe_audio_name(record_id) + ".wav"
        (audio_dir / filename).write_bytes(wav_bytes)
        clips.append(
            {
                "id": record_id,
                "audio": f"audio/{filename}",
                "transcript": transcript,
                "speaker": speaker,
                "split": split,
                "source": "consent",
                "consent": True,
                "scenario": clean_scenarios,
                "context_terms": clean_terms,
                "duration_seconds": round(duration, 3),
            }
        )
        for row in mixture_rows(transcript, clean_terms):
            rows.append(
                {
                    "id": f"{record_id}__{row['condition']}",
                    "audio": str(audio_dir / filename),
                    "text": f"{TARGET_PREFIX}{transcript}",
                    "prompt": row["prompt"],
                    "condition": row["condition"],
                    "speaker": speaker,
                }
            )

    manifest = {
        "schema_version": 1,
        "name": name or (existing_manifest or {}).get("name") or out_dir.name,
        "description": (
            "Private consented dictation corpus imported from local M5 correction-capture "
            "exports. Keep outside git and do not redistribute without separate consent."
        ),
        "clips": clips,
    }
    out_dir.mkdir(parents=True, exist_ok=True)
    (out_dir / "manifest.json").write_text(
        json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8"
    )
    with (out_dir / "train.jsonl").open("w", encoding="utf-8") as handle:
        for row in rows:
            handle.write(json.dumps(row, ensure_ascii=False) + "\n")
    ledger = {
        "schema_version": 1,
        "corpus": manifest["name"],
        "sources": [
            {
                "name": f"Consented dictation ({speaker})",
                "license": "Explicit speaker consent; local training/evaluation only",
                "use": "local own-speech-model training and evaluation",
                "clips": len(clips),
            }
        ],
        "notes": [
            "Audio and transcripts remain local under the private corpus root.",
            "No upload or redistribution is performed by this importer.",
        ],
    }
    (out_dir / "LICENSE_LEDGER.json").write_text(
        json.dumps(ledger, indent=2, ensure_ascii=False) + "\n", encoding="utf-8"
    )
    return {
        "clips": len(clips),
        "rows": len(rows),
        "skipped": skipped,
        "out_dir": str(out_dir),
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--export",
        action="append",
        required=True,
        type=Path,
        help="M5 correction-capture JSONL export (repeat for multiple files)",
    )
    parser.add_argument("--out-dir", required=True, type=Path)
    parser.add_argument("--speaker", required=True)
    parser.add_argument("--split", default="eval", choices=["train", "dev", "eval"])
    parser.add_argument(
        "--consent",
        action="store_true",
        help="required explicit confirmation that this speaker consented to local corpus use",
    )
    parser.add_argument(
        "--scenario",
        action="append",
        default=None,
        help="scenario tag (repeatable; default correction-capture)",
    )
    parser.add_argument(
        "--context-terms",
        default="",
        help="comma-separated dictionary/context terms (oracle terms auto-detected per clip)",
    )
    parser.add_argument("--name", default=None)
    args = parser.parse_args()
    if not args.consent:
        parser.error("--consent is required: do not import recordings without explicit consent")
    scenarios = args.scenario or ["correction-capture"]
    context_terms = [t.strip() for t in args.context_terms.split(",") if t.strip()]
    try:
        result = import_exports(
            export_paths=args.export,
            out_dir=args.out_dir,
            speaker=args.speaker,
            split=args.split,
            consent=args.consent,
            scenarios=scenarios,
            context_terms=context_terms,
            name=args.name,
        )
    except ValueError as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    print(
        f"imported {result['clips']} clips / {result['rows']} rows "
        f"(skipped {result['skipped']} duplicates) under {result['out_dir']}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
