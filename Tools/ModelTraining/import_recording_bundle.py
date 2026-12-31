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

"""Import a consented / licensed recording bundle into a private Vocca corpus.

Input is a JSONL metadata file (``clips.jsonl``) plus WAV files referenced by relative paths.
The importer never uploads or downloads anything; every output stays under ``--out-dir`` (keep
it outside git). It requires ``--consent`` on the command line and ``consent: true`` on every
consent clip, validates 16 kHz mono 16-bit WAVs, rejects speaker leakage across splits, and
writes a DictationBench manifest, train-split-only contextual-SFT rows, and a licence ledger.

Outputs under ``--out-dir``:
  * ``audio/<id>.wav`` — validated WAV copies;
  * ``manifest.json`` — validated DictationBench manifest (train + dev + eval clips);
  * ``train.jsonl`` — contextual-SFT rows for train-split clips only;
  * ``LICENSE_LEDGER.json`` — source/licence/speaker ledger.
"""

from __future__ import annotations

import argparse
import json
import shutil
import sys
import tempfile
import wave
from collections import defaultdict
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

sys.path.insert(0, str(Path(__file__).resolve().parent))
from import_correction_corpus import (  # noqa: E402
    TARGET_PREFIX,
    mixture_rows,
    safe_audio_name,
)

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "DictationBench"))
from dictation_bench.corpus import ManifestError, load_manifest  # noqa: E402

VALID_SPLITS = ("train", "dev", "eval")
VALID_SOURCES = ("consent", "public")


def _directory_within(path: Path, root: Path) -> bool:
    try:
        path.resolve().relative_to(root.resolve())
    except ValueError:
        return False
    return True


def _clean_scenarios(value: Any, prefix: str) -> List[str]:
    if not isinstance(value, list) or not value:
        raise ValueError(f"{prefix}: scenario must be a non-empty array of tags")
    cleaned: List[str] = []
    for tag in value:
        if not isinstance(tag, str) or not tag.strip():
            raise ValueError(f"{prefix}: scenario tags must be non-empty strings")
        tag = tag.strip()
        if tag in cleaned:
            raise ValueError(f"{prefix}: duplicate scenario tag {tag!r}")
        cleaned.append(tag)
    return cleaned


def _clean_terms(value: Any, prefix: str) -> List[str]:
    if value is None:
        return []
    if not isinstance(value, list):
        raise ValueError(f"{prefix}: context_terms must be an array when present")
    cleaned: List[str] = []
    seen: set[str] = set()
    for term in value:
        if not isinstance(term, str) or not term.strip():
            raise ValueError(f"{prefix}: context terms must be non-empty strings")
        term = term.strip()
        if len(term) > 256:
            raise ValueError(f"{prefix}: context term exceeds 256 characters")
        key = " ".join(term.casefold().split())
        if key in seen:
            raise ValueError(f"{prefix}: duplicate context term {term!r}")
        seen.add(key)
        cleaned.append(term)
    if len(cleaned) > 2000:
        raise ValueError(f"{prefix}: context_terms exceeds the 2000-entry cap")
    return cleaned


def _read_wav(path: Path, prefix: str) -> float:
    try:
        with wave.open(str(path), "rb") as wav:
            channels = wav.getnchannels()
            width = wav.getsampwidth()
            rate = wav.getframerate()
            frames = wav.getnframes()
    except (wave.Error, EOFError, OSError) as error:
        raise ValueError(f"{prefix}: unreadable WAV: {error}") from error
    if channels != 1 or width != 2 or rate != 16000:
        raise ValueError(
            f"{prefix}: expected 16 kHz mono 16-bit PCM WAV "
            f"(got channels={channels}, width={width}, rate={rate})"
        )
    if frames <= 0:
        raise ValueError(f"{prefix}: WAV has no frames")
    return frames / float(rate)


def read_bundle(metadata_path: Path) -> List[Dict[str, Any]]:
    metadata_path = metadata_path.resolve()
    try:
        text = metadata_path.read_text(encoding="utf-8")
    except OSError as error:
        raise ValueError(f"cannot read metadata {metadata_path}: {error}") from error
    root = metadata_path.parent
    records: List[Dict[str, Any]] = []
    seen_ids: set[str] = set()
    for line_number, line in enumerate(text.splitlines(), start=1):
        if not line.strip():
            continue
        prefix = f"{metadata_path.name}:{line_number}"
        try:
            record = json.loads(line)
        except json.JSONDecodeError as error:
            raise ValueError(f"{prefix}: invalid JSON: {error}") from error
        if not isinstance(record, dict):
            raise ValueError(f"{prefix}: record must be a JSON object")

        record_id = str(record.get("id", "")).strip()
        if not record_id:
            raise ValueError(f"{prefix}: missing id")
        if record_id in seen_ids:
            raise ValueError(f"{prefix}: duplicate id {record_id!r}")
        seen_ids.add(record_id)
        prefix = f"{prefix} ({record_id})"

        audio = record.get("audio")
        if not isinstance(audio, str) or not audio.strip():
            raise ValueError(f"{prefix}: audio must be a non-empty relative path")
        relative = Path(audio)
        if relative.is_absolute() or ".." in relative.parts:
            raise ValueError(f"{prefix}: audio path must stay inside the bundle: {audio!r}")
        audio_path = (root / relative).resolve()
        if not _directory_within(audio_path, root):
            raise ValueError(f"{prefix}: audio path escapes the bundle: {audio!r}")
        if not audio_path.is_file():
            raise ValueError(f"{prefix}: audio file missing: {audio_path}")
        duration = _read_wav(audio_path, prefix)

        transcript = record.get("transcript")
        if not isinstance(transcript, str) or not transcript.strip():
            raise ValueError(f"{prefix}: transcript must be a non-empty string")
        transcript = transcript.strip()

        speaker = record.get("speaker")
        if not isinstance(speaker, str) or not speaker.strip():
            raise ValueError(f"{prefix}: speaker must be a non-empty string")
        speaker = speaker.strip()

        split = record.get("split")
        if split not in VALID_SPLITS:
            raise ValueError(f"{prefix}: split must be one of {VALID_SPLITS} (got {split!r})")

        source = record.get("source", "consent")
        if source not in VALID_SOURCES:
            raise ValueError(f"{prefix}: source must be one of {VALID_SOURCES} (got {source!r})")
        consent_value = record.get("consent", False)
        if not isinstance(consent_value, bool):
            raise ValueError(f"{prefix}: consent must be a boolean when present")
        if source == "consent" and consent_value is not True:
            raise ValueError(f"{prefix}: consent clip requires consent: true")

        license_value = record.get("license")
        if source == "public":
            if not isinstance(license_value, str) or not license_value.strip():
                raise ValueError(f"{prefix}: public clip must name its license")
            license_value = license_value.strip()
        elif license_value is not None:
            if not isinstance(license_value, str) or not license_value.strip():
                raise ValueError(f"{prefix}: license must be a non-empty string when present")
            license_value = license_value.strip()

        license_url = record.get("license_url")
        if license_url is not None:
            if not isinstance(license_url, str) or not license_url.strip():
                raise ValueError(f"{prefix}: license_url must be a non-empty string when present")
            license_url = license_url.strip()

        language = record.get("language", "en")
        if not isinstance(language, str) or not language.strip():
            raise ValueError(f"{prefix}: language must be a non-empty string when present")
        notes = record.get("notes")
        if notes is not None and not isinstance(notes, str):
            raise ValueError(f"{prefix}: notes must be a string when present")

        records.append(
            {
                "id": record_id,
                "audio": audio_path,
                "duration": duration,
                "transcript": transcript,
                "speaker": speaker,
                "split": split,
                "source": source,
                "consent": consent_value,
                "license": license_value,
                "license_url": license_url,
                "scenario": _clean_scenarios(record.get("scenario"), prefix),
                "context_terms": _clean_terms(record.get("context_terms"), prefix),
                "language": language.strip(),
                "notes": notes,
            }
        )
    if not records:
        raise ValueError("metadata contains no clips")
    by_split: Dict[str, set] = {split: set() for split in VALID_SPLITS}
    for record in records:
        by_split[record["split"]].add(record["speaker"])
    splits = [split for split in VALID_SPLITS if by_split[split]]
    for index, split_a in enumerate(splits):
        for split_b in splits[index + 1 :]:
            overlap = by_split[split_a] & by_split[split_b]
            if overlap:
                raise ValueError(
                    f"speaker leakage across splits {split_a}/{split_b}: "
                    + ", ".join(sorted(overlap))
                )
    return records


def import_bundle(
    metadata_path: Path,
    out_dir: Path,
    consent: bool,
    name: Optional[str] = None,
    allow_train_only: bool = False,
) -> Dict[str, Any]:
    if not consent:
        raise ValueError("explicit --consent is required to import recordings")
    records = read_bundle(metadata_path)
    out_dir = Path(out_dir)
    if out_dir.exists() and any(out_dir.iterdir()):
        raise ValueError(f"output directory is not empty: {out_dir}")
    out_dir.parent.mkdir(parents=True, exist_ok=True)
    staging = Path(tempfile.mkdtemp(prefix=f".{out_dir.name}.", dir=str(out_dir.parent)))
    try:
        audio_dir = staging / "audio"
        audio_dir.mkdir()
        clips: List[Dict[str, Any]] = []
        rows: List[Dict[str, Any]] = []
        seen_filenames: set[str] = set()
        for record in records:
            filename = safe_audio_name(record["id"]) + ".wav"
            if filename in seen_filenames:
                raise ValueError(f"audio filename collision for id {record['id']!r}")
            seen_filenames.add(filename)
            shutil.copy2(record["audio"], audio_dir / filename)
            clip: Dict[str, Any] = {
                "id": record["id"],
                "audio": f"audio/{filename}",
                "transcript": record["transcript"],
                "speaker": record["speaker"],
                "split": record["split"],
                "source": record["source"],
                "consent": record["consent"],
                "scenario": record["scenario"],
                "context_terms": record["context_terms"],
                "duration_seconds": round(record["duration"], 3),
                "language": record["language"],
            }
            if record["license"] is not None:
                clip["license"] = record["license"]
            if record["license_url"] is not None:
                clip["license_url"] = record["license_url"]
            if record["notes"] is not None:
                clip["notes"] = record["notes"]
            clips.append(clip)
            if record["split"] == "train":
                final_audio = str((out_dir / "audio" / filename).resolve())
                for row in mixture_rows(record["transcript"], record["context_terms"]):
                    rows.append(
                        {
                            "id": f"{record['id']}__{row['condition']}",
                            "audio": final_audio,
                            "text": f"{TARGET_PREFIX}{record['transcript']}",
                            "prompt": row["prompt"],
                            "condition": row["condition"],
                            "speaker": record["speaker"],
                        }
                    )

        manifest = {
            "schema_version": 1,
            "name": name or metadata_path.resolve().parent.name,
            "description": (
                "Private owned/consented recording corpus imported from a recording bundle. "
                "Keep outside git and do not redistribute without a separate agreement."
            ),
            "clips": clips,
        }
        (staging / "manifest.json").write_text(
            json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8"
        )
        with (staging / "train.jsonl").open("w", encoding="utf-8") as handle:
            for row in rows:
                handle.write(json.dumps(row, ensure_ascii=False) + "\n")

        source_groups: Dict[Tuple[str, str, str], Dict[str, Any]] = {}
        speakers: Dict[str, Dict[str, Any]] = {}
        for record in records:
            if record["source"] == "consent":
                license_text = (
                    record["license"]
                    or "Explicit speaker consent; local training/evaluation only"
                )
            else:
                license_text = record["license"]
            key = (record["source"], license_text, record["license_url"] or "")
            group = source_groups.setdefault(
                key,
                {
                    "source": record["source"],
                    "name": f"Consented recordings ({record['source']})",
                    "license": license_text,
                    "use": "local own-speech-model training and evaluation",
                    "clips": 0,
                    "duration_seconds": 0.0,
                },
            )
            if record["license_url"]:
                group["license_url"] = record["license_url"]
            if record["source"] == "consent":
                group["name"] = "Consented recordings"
            group["clips"] += 1
            group["duration_seconds"] += record["duration"]

            speaker = speakers.setdefault(
                record["speaker"],
                {
                    "speaker": record["speaker"],
                    "split": record["split"],
                    "clips": 0,
                    "duration_seconds": 0.0,
                    "consent": True,
                    "sources": set(),
                },
            )
            speaker["clips"] += 1
            speaker["duration_seconds"] += record["duration"]
            speaker["consent"] = speaker["consent"] and bool(record["consent"])
            speaker["sources"].add(record["source"])

        ledger_sources = []
        for group in source_groups.values():
            group["duration_seconds"] = round(group["duration_seconds"], 3)
            ledger_sources.append(group)
        ledger_speakers = []
        for speaker in sorted(speakers.values(), key=lambda item: item["speaker"]):
            speaker["duration_seconds"] = round(speaker["duration_seconds"], 3)
            speaker["sources"] = sorted(speaker["sources"])
            ledger_speakers.append(speaker)
        ledger = {
            "schema_version": 1,
            "corpus": manifest["name"],
            "sources": ledger_sources,
            "speakers": ledger_speakers,
            "notes": [
                "Audio and transcripts remain local under the private corpus root.",
                "No upload or redistribution is performed by this importer.",
                "Only train-split clips contribute rows to train.jsonl; eval clips stay held out.",
            ],
        }
        if allow_train_only:
            ledger["notes"].append(
                "Train-only corpus: add a speaker-disjoint eval speaker and validate before benchmarking."
            )
        (staging / "LICENSE_LEDGER.json").write_text(
            json.dumps(ledger, indent=2, ensure_ascii=False) + "\n", encoding="utf-8"
        )

        try:
            load_manifest(staging / "manifest.json")
        except ManifestError as error:
            missing_eval = error.errors == ["manifest must contain at least one clip with split 'eval'"]
            if not (allow_train_only and missing_eval):
                raise ValueError("imported manifest is invalid: " + "; ".join(error.errors)) from error

        if out_dir.exists():
            out_dir.rmdir()
        staging.rename(out_dir)
        return {
            "clips": len(clips),
            "rows": len(rows),
            "speakers": len(ledger_speakers),
            "out_dir": str(out_dir),
        }
    except Exception:
        shutil.rmtree(staging, ignore_errors=True)
        raise


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--metadata", required=True, type=Path)
    parser.add_argument("--out-dir", required=True, type=Path)
    parser.add_argument(
        "--consent",
        action="store_true",
        help="required explicit confirmation that consenting speakers approved this corpus",
    )
    parser.add_argument("--name", default=None)
    parser.add_argument(
        "--allow-train-only",
        action="store_true",
        help="allow a single-speaker train shard before an eval speaker is available",
    )
    args = parser.parse_args()
    if not args.consent:
        parser.error("--consent is required: do not import recordings without explicit consent")
    try:
        result = import_bundle(
            args.metadata,
            args.out_dir,
            args.consent,
            name=args.name,
            allow_train_only=args.allow_train_only,
        )
    except ValueError as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    print(
        f"imported {result['clips']} clips / {result['rows']} train rows / "
        f"{result['speakers']} speakers under {result['out_dir']}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
