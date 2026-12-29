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

"""Manifest loading and validation for the Vocca Dictation Bench.

The private corpus (real dictations) lives outside git. This module owns the checked-in
schema contract and refuses malformed, leaking, or non-consented manifests loudly.
"""

from __future__ import annotations

import json
import re
import wave
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

SCHEMA_VERSION = 1
VALID_SPLITS = ("train", "dev", "eval")
VALID_SOURCES = ("synthetic", "public", "consent")


class ManifestError(ValueError):
    """Raised when a manifest fails validation; carries every finding, not just the first."""

    def __init__(self, errors: List[str]):
        self.errors = errors
        super().__init__("\n".join(errors))


@dataclass
class Clip:
    id: str
    audio: str
    audio_path: Path
    transcript: str
    speaker: str
    split: str
    source: str
    license: Optional[str]
    consent: bool
    scenario: List[str]
    context_terms: List[str] = field(default_factory=list)
    duration_seconds: float = 0.0
    language: str = "en"
    notes: Optional[str] = None
    raw: Dict[str, Any] = field(default_factory=dict)


@dataclass
class Manifest:
    name: str
    description: str
    path: Path
    root: Path
    clips: List[Clip]
    raw: Dict[str, Any] = field(default_factory=dict)

    @property
    def total_duration_seconds(self) -> float:
        return sum(c.duration_seconds for c in self.clips)

    def clip_by_id(self) -> Dict[str, Clip]:
        return {clip.id: clip for clip in self.clips}

    def tags(self) -> List[str]:
        tags = set()
        for clip in self.clips:
            tags.update(clip.scenario)
        return sorted(tags)


def _is_relative_safe_path(path_text: str) -> bool:
    path = Path(path_text)
    if path.is_absolute():
        return False
    return ".." not in path.parts


def _resolve_inside(root: Path, relative: str) -> Optional[Path]:
    if not _is_relative_safe_path(relative):
        return None
    root_resolved = root.resolve()
    candidate = (root_resolved / relative).resolve()
    try:
        candidate.relative_to(root_resolved)
    except ValueError:
        return None
    return candidate


def _read_wav_info(path: Path) -> Tuple[Optional[Dict[str, Any]], Optional[str]]:
    try:
        with wave.open(str(path), "rb") as wav:
            channels = wav.getnchannels()
            sample_width = wav.getsampwidth()
            sample_rate = wav.getframerate()
            frames = wav.getnframes()
    except (wave.Error, EOFError, OSError) as exc:
        return None, f"unreadable WAV: {exc}"
    info = {
        "channels": channels,
        "sample_width": sample_width,
        "sample_rate": sample_rate,
        "frames": frames,
        "duration_seconds": frames / float(sample_rate) if sample_rate else 0.0,
    }
    if channels != 1:
        return info, f"expected mono audio, found {channels} channels"
    if sample_width != 2:
        return info, f"expected 16-bit PCM WAV, found {sample_width * 8}-bit"
    if sample_rate != 16000:
        return info, f"expected 16 kHz WAV, found {sample_rate} Hz"
    if frames <= 0:
        return info, "WAV has no frames"
    return info, None


def load_manifest(manifest_path: str | Path, root: Optional[str | Path] = None) -> Manifest:
    """Load and validate a manifest. Raises ManifestError with every finding."""

    path = Path(manifest_path)
    errors: List[str] = []
    try:
        raw = json.loads(path.read_text(encoding="utf-8"))
    except OSError as exc:
        raise ManifestError([f"cannot read manifest {path}: {exc}"]) from exc
    except json.JSONDecodeError as exc:
        raise ManifestError([f"manifest is not valid JSON: {exc}"]) from exc

    if not isinstance(raw, dict):
        raise ManifestError(["manifest root must be a JSON object"])

    if raw.get("schema_version") != SCHEMA_VERSION:
        errors.append(f"schema_version must be {SCHEMA_VERSION} (got {raw.get('schema_version')!r})")
    name = raw.get("name")
    if not isinstance(name, str) or not name.strip():
        errors.append("name must be a non-empty string")
    description = raw.get("description", "")
    if not isinstance(description, str):
        errors.append("description must be a string when present")

    corpus_root = Path(root) if root is not None else path.parent
    if not corpus_root.is_dir():
        errors.append(f"corpus root does not exist or is not a directory: {corpus_root}")

    raw_clips = raw.get("clips")
    if not isinstance(raw_clips, list) or not raw_clips:
        errors.append("clips must be a non-empty array")
        raise ManifestError(errors)

    clips: List[Clip] = []
    seen_ids: Dict[str, int] = {}
    speaker_by_split: Dict[str, set] = {split: set() for split in VALID_SPLITS}

    for index, item in enumerate(raw_clips):
        prefix = f"clips[{index}]"
        if not isinstance(item, dict):
            errors.append(f"{prefix}: must be an object")
            continue

        clip_id = item.get("id")
        if not isinstance(clip_id, str) or not clip_id.strip():
            errors.append(f"{prefix}: id must be a non-empty string")
            clip_id = f"<missing-{index}>"
        elif clip_id in seen_ids:
            errors.append(f"{prefix}: duplicate clip id {clip_id!r} (first at clips[{seen_ids[clip_id]}])")
        else:
            seen_ids[clip_id] = index
        prefix = f"clips[{index}] ({clip_id})"

        audio = item.get("audio")
        resolved_audio: Optional[Path] = None
        if not isinstance(audio, str) or not audio.strip():
            errors.append(f"{prefix}: audio must be a non-empty relative path")
        else:
            resolved_audio = _resolve_inside(corpus_root, audio)
            if resolved_audio is None:
                errors.append(f"{prefix}: audio path escapes corpus root or is absolute: {audio!r}")
            elif not resolved_audio.is_file():
                errors.append(f"{prefix}: audio file missing: {resolved_audio}")

        transcript = item.get("transcript")
        if not isinstance(transcript, str) or not transcript.strip():
            errors.append(f"{prefix}: transcript must be a non-empty string")
            transcript = ""

        speaker = item.get("speaker")
        if not isinstance(speaker, str) or not speaker.strip():
            errors.append(f"{prefix}: speaker must be a non-empty string")
            speaker = f"<missing-{index}>"

        split = item.get("split")
        if split not in VALID_SPLITS:
            errors.append(f"{prefix}: split must be one of {VALID_SPLITS} (got {split!r})")
            split = "eval"
        else:
            speaker_by_split[split].add(speaker)

        source = item.get("source")
        if source not in VALID_SOURCES:
            errors.append(f"{prefix}: source must be one of {VALID_SOURCES} (got {source!r})")
            source = "consent"

        license_value = item.get("license")
        if source in ("synthetic", "public"):
            if not isinstance(license_value, str) or not license_value.strip():
                errors.append(f"{prefix}: {source} clip must name its license")
        elif license_value is not None and not isinstance(license_value, str):
            errors.append(f"{prefix}: license must be a string when present")

        consent = item.get("consent", False)
        if not isinstance(consent, bool):
            errors.append(f"{prefix}: consent must be a boolean when present")
            consent = False
        if source == "consent" and consent is not True:
            errors.append(f"{prefix}: consent clip requires consent: true")

        scenario = item.get("scenario")
        if not isinstance(scenario, list) or not scenario:
            errors.append(f"{prefix}: scenario must be a non-empty array of tags")
            scenario = []
        else:
            cleaned_scenario: List[str] = []
            for tag in scenario:
                if not isinstance(tag, str) or not tag.strip():
                    errors.append(f"{prefix}: scenario tags must be non-empty strings")
                    continue
                if tag in cleaned_scenario:
                    errors.append(f"{prefix}: duplicate scenario tag {tag!r}")
                    continue
                cleaned_scenario.append(tag)
            scenario = cleaned_scenario

        context_terms = item.get("context_terms", [])
        if context_terms is None:
            context_terms = []
        if not isinstance(context_terms, list):
            errors.append(f"{prefix}: context_terms must be an array when present")
            context_terms = []
        else:
            cleaned_terms: List[str] = []
            seen_terms = set()
            if len(context_terms) > 2000:
                errors.append(f"{prefix}: context_terms exceeds the 2000-entry cap")
            for term_index, term in enumerate(context_terms):
                if not isinstance(term, str) or not term.strip():
                    errors.append(f"{prefix}: context_terms[{term_index}] must be a non-empty string")
                    continue
                if len(term) > 256:
                    errors.append(f"{prefix}: context_terms[{term_index}] exceeds 256 characters")
                    continue
                key = re.sub(r"\s+", " ", term.strip().casefold())
                if key in seen_terms:
                    errors.append(f"{prefix}: duplicate context term {term!r}")
                    continue
                seen_terms.add(key)
                cleaned_terms.append(term.strip())
            context_terms = cleaned_terms

        duration_seconds = item.get("duration_seconds")
        computed_duration = 0.0
        if resolved_audio is not None and resolved_audio.is_file():
            wav_info, wav_error = _read_wav_info(resolved_audio)
            if wav_error:
                errors.append(f"{prefix}: {wav_error}")
            elif wav_info is not None:
                computed_duration = wav_info["duration_seconds"]
                if duration_seconds is not None:
                    if not isinstance(duration_seconds, (int, float)) or isinstance(duration_seconds, bool):
                        errors.append(f"{prefix}: duration_seconds must be a number when present")
                    elif abs(float(duration_seconds) - computed_duration) > 0.5:
                        errors.append(
                            f"{prefix}: duration_seconds {duration_seconds} differs from WAV duration "
                            f"{computed_duration:.3f}s by more than 0.5s"
                        )
        elif duration_seconds is not None and (
            not isinstance(duration_seconds, (int, float)) or isinstance(duration_seconds, bool)
        ):
            errors.append(f"{prefix}: duration_seconds must be a number when present")

        language = item.get("language", "en")
        if not isinstance(language, str) or not language.strip():
            errors.append(f"{prefix}: language must be a non-empty string when present")
            language = "en"
        notes = item.get("notes")
        if notes is not None and not isinstance(notes, str):
            errors.append(f"{prefix}: notes must be a string when present")

        if (
            resolved_audio is not None
            and resolved_audio.is_file()
            and isinstance(clip_id, str)
            and clip_id.strip()
            and isinstance(transcript, str)
            and transcript.strip()
        ):
            clips.append(
                Clip(
                    id=clip_id,
                    audio=audio,
                    audio_path=resolved_audio,
                    transcript=transcript.strip(),
                    speaker=speaker,
                    split=split,
                    source=source,
                    license=license_value if isinstance(license_value, str) else None,
                    consent=consent,
                    scenario=list(scenario),
                    context_terms=list(context_terms),
                    duration_seconds=computed_duration,
                    language=language,
                    notes=notes if isinstance(notes, str) else None,
                    raw=item,
                )
            )

    # Speaker-disjoint splits: no speaker may appear in more than one split.
    splits_with_speakers = [split for split in VALID_SPLITS if speaker_by_split[split]]
    for i, split_a in enumerate(splits_with_speakers):
        for split_b in splits_with_speakers[i + 1 :]:
            overlap = speaker_by_split[split_a] & speaker_by_split[split_b]
            if overlap:
                errors.append(
                    f"speaker leakage across splits {split_a}/{split_b}: "
                    + ", ".join(sorted(overlap))
                )

    if not any(clip.split == "eval" for clip in clips):
        errors.append("manifest must contain at least one clip with split 'eval'")

    if errors:
        raise ManifestError(errors)

    return Manifest(
        name=str(name).strip(),
        description=description.strip(),
        path=path,
        root=corpus_root.resolve(),
        clips=clips,
        raw=raw,
    )
