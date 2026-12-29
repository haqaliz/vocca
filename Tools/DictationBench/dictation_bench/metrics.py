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

"""Metric definitions for the Vocca Dictation Bench (M0/C15).

WER normalization is a Python mirror of `Tests/HarnessTests/WER.swift`: lowercase, split on any
character that is not a letter or apostrophe. The existing Swift scorer is the project's
convention; this tool must not drift from it. English-only letter checks are intentionally the
same character predicate; tests pin the mirror against known examples.
"""

from __future__ import annotations

import math
from dataclasses import dataclass, field
from typing import Any, Dict, Iterable, List, Optional, Sequence, Tuple

from .corpus import Clip, Manifest


def normalize_tokens(text: str) -> List[str]:
    """Mirror of the Swift WER normalization (WER.swift) and keep tokens as a list."""
    tokens: List[str] = []
    current: List[str] = []
    for char in text.lower():
        if char.isalpha() or char == "'":
            current.append(char)
        elif current:
            tokens.append("".join(current))
            current = []
    if current:
        tokens.append("".join(current))
    return tokens


def levenshtein_ops(
    reference: Sequence[str], hypothesis: Sequence[str]
) -> List[Tuple[str, Optional[int], Optional[int]]]:
    """Return a deterministic edit script: ('match'|'sub'|'del'|'ins', ref_index, hyp_index)."""
    rows = len(reference) + 1
    columns = len(hypothesis) + 1
    matrix = [[0] * columns for _ in range(rows)]
    for i in range(1, rows):
        matrix[i][0] = i
    for j in range(1, columns):
        matrix[0][j] = j
    for i in range(1, rows):
        for j in range(1, columns):
            cost = 0 if reference[i - 1] == hypothesis[j - 1] else 1
            matrix[i][j] = min(
                matrix[i - 1][j - 1] + cost,
                matrix[i - 1][j] + 1,
                matrix[i][j - 1] + 1,
            )

    ops: List[Tuple[str, Optional[int], Optional[int]]] = []
    i, j = len(reference), len(hypothesis)
    while i > 0 or j > 0:
        if i > 0 and j > 0:
            cost = 0 if reference[i - 1] == hypothesis[j - 1] else 1
            if matrix[i][j] == matrix[i - 1][j - 1] + cost:
                ops.append(("match" if cost == 0 else "sub", i - 1, j - 1))
                i -= 1
                j -= 1
                continue
        if i > 0 and matrix[i][j] == matrix[i - 1][j] + 1:
            ops.append(("del", i - 1, None))
            i -= 1
            continue
        ops.append(("ins", None, j - 1))
        j -= 1
    ops.reverse()
    return ops


def word_error_rate(reference: str, hypothesis: str) -> float:
    """Corpus-aggregate helper: same degenerate-case rule as the Swift WER enum."""
    ref_tokens = normalize_tokens(reference)
    hyp_tokens = normalize_tokens(hypothesis)
    if not ref_tokens:
        return 0.0 if not hyp_tokens else 1.0
    ops = levenshtein_ops(ref_tokens, hyp_tokens)
    errors = sum(1 for op in ops if op[0] != "match")
    return errors / len(ref_tokens)


def phrase_occurrences(tokens: Sequence[str], phrase: Sequence[str]) -> List[Tuple[int, int]]:
    """All contiguous occurrences of ``phrase`` in ``tokens`` as (start, end) half-open spans."""
    if not phrase or len(phrase) > len(tokens):
        return []
    result: List[Tuple[int, int]] = []
    max_start = len(tokens) - len(phrase)
    for start in range(max_start + 1):
        if list(tokens[start : start + len(phrase)]) == list(phrase):
            result.append((start, start + len(phrase)))
    return result


def _contains_phrase(tokens: Sequence[str], phrase: Sequence[str]) -> bool:
    return bool(phrase_occurrences(tokens, phrase))


def _normalized_phrase(term: str) -> List[str]:
    return normalize_tokens(term)


def _percentile(values: Sequence[float], percentile: float) -> Optional[float]:
    if not values:
        return None
    ordered = sorted(float(v) for v in values)
    if len(ordered) == 1:
        return ordered[0]
    position = (len(ordered) - 1) * percentile / 100.0
    lower = math.floor(position)
    upper = math.ceil(position)
    if lower == upper:
        return ordered[lower]
    weight = position - lower
    return ordered[lower] * (1.0 - weight) + ordered[upper] * weight


@dataclass
class ClipMetrics:
    clip_id: str
    reference_tokens: int
    errors: int
    wer: float
    oracle_tokens: int
    b_errors: int
    u_errors: int
    b_wer: Optional[float]
    u_wer: Optional[float]
    oracle_occurrences: int
    recovered_occurrences: int
    entity_recall: Optional[float]
    distractors_supplied: int
    false_flips: int
    context_hallucinated: bool
    context_dump: bool
    context_terms_supplied: int
    exact_match: bool
    ready_to_send: Optional[bool]
    first_partial_ms: Optional[float]
    final_ms: Optional[float]
    revision_count: Optional[int]
    load_ms: Optional[float]
    hypothesis_text: str

    def as_dict(self) -> Dict[str, Any]:
        return {
            "reference_tokens": self.reference_tokens,
            "errors": self.errors,
            "wer": self.wer,
            "oracle_tokens": self.oracle_tokens,
            "b_errors": self.b_errors,
            "u_errors": self.u_errors,
            "b_wer": self.b_wer,
            "u_wer": self.u_wer,
            "oracle_occurrences": self.oracle_occurrences,
            "recovered_occurrences": self.recovered_occurrences,
            "entity_recall": self.entity_recall,
            "distractors_supplied": self.distractors_supplied,
            "false_flips": self.false_flips,
            "context_hallucinated": self.context_hallucinated,
            "context_dump": self.context_dump,
            "context_terms_supplied": self.context_terms_supplied,
            "exact_match": self.exact_match,
            "ready_to_send": self.ready_to_send,
            "first_partial_ms": self.first_partial_ms,
            "final_ms": self.final_ms,
            "revision_count": self.revision_count,
            "load_ms": self.load_ms,
        }


def _number_or_none(value: Any) -> Optional[float]:
    if isinstance(value, bool) or value is None:
        return None
    if isinstance(value, (int, float)):
        return float(value)
    return None


def _int_or_none(value: Any) -> Optional[int]:
    if isinstance(value, bool) or value is None:
        return None
    if isinstance(value, int):
        return value
    return None


def _is_context_dump(hyp_tokens: Sequence[str], context_terms: Sequence[str]) -> bool:
    """Context dump: >= 3 consecutive supplied context entries written in order, adjacent in hyp.

    This is deliberately conservative and deterministic: it flags a run of at least three
    consecutive list entries whose normalized tokens appear contiguously in the hypothesis, in
    the order they were supplied. A single stray distractor is a context hallucination, not a dump.
    """
    if len(context_terms) < 3:
        return False
    normalized = [(_normalized_phrase(term), term) for term in context_terms]
    for start in range(len(normalized)):
        concatenated: List[str] = []
        for end in range(start, len(normalized)):
            phrase, _ = normalized[end]
            if not phrase:
                break
            concatenated.extend(phrase)
            if end - start + 1 >= 3 and _contains_phrase(hyp_tokens, concatenated):
                return True
    return False


def evaluate_clip(clip: Clip, hypothesis: Dict[str, Any]) -> ClipMetrics:
    """Score one clip against a result object from the hypotheses JSON."""
    hypothesis_text = hypothesis.get("text")
    if not isinstance(hypothesis_text, str):
        raise ValueError(f"clip {clip.id!r}: hypothesis 'text' must be a string")

    ref_tokens = normalize_tokens(clip.transcript)
    hyp_tokens = normalize_tokens(hypothesis_text)
    ops = levenshtein_ops(ref_tokens, hyp_tokens)
    errors = sum(1 for op in ops if op[0] != "match")
    if ref_tokens:
        wer = errors / len(ref_tokens)
    else:
        wer = 0.0 if not hyp_tokens else 1.0

    normalized_terms = [(term, _normalized_phrase(term)) for term in clip.context_terms]
    oracle_terms: List[Tuple[str, List[str]]] = []
    distractor_terms: List[Tuple[str, List[str]]] = []
    for term, phrase in normalized_terms:
        if not phrase:
            continue
        if _contains_phrase(ref_tokens, phrase):
            oracle_terms.append((term, phrase))
        else:
            distractor_terms.append((term, phrase))

    oracle_ref_positions = set()
    oracle_occurrence_spans: List[Tuple[int, int]] = []
    for term, phrase in oracle_terms:
        for start, end in phrase_occurrences(ref_tokens, phrase):
            oracle_occurrence_spans.append((start, end))
            oracle_ref_positions.update(range(start, end))

    oracle_tokens = len(oracle_ref_positions)
    b_errors = 0
    u_errors = 0
    for op, ref_index, _hyp_index in ops:
        if op == "match":
            continue
        if op in ("sub", "del") and ref_index is not None and ref_index in oracle_ref_positions:
            b_errors += 1
        else:
            u_errors += 1

    b_wer = b_errors / oracle_tokens if oracle_tokens else None
    u_denominator = len(ref_tokens) - oracle_tokens
    u_wer = u_errors / u_denominator if u_denominator > 0 else None

    recovered = 0
    for start, end in oracle_occurrence_spans:
        phrase = list(ref_tokens[start:end])
        if _contains_phrase(hyp_tokens, phrase):
            recovered += 1
    entity_recall = recovered / len(oracle_occurrence_spans) if oracle_occurrence_spans else None

    false_flips = sum(1 for _term, phrase in distractor_terms if _contains_phrase(hyp_tokens, phrase))
    context_hallucinated = bool(distractor_terms) and false_flips > 0
    context_dump = _is_context_dump(hyp_tokens, clip.context_terms)

    ready_value = hypothesis.get("ready_to_send")
    ready_to_send = ready_value if isinstance(ready_value, bool) else None
    first_partial_ms = _number_or_none(hypothesis.get("first_partial_ms"))
    final_ms = _number_or_none(hypothesis.get("final_ms"))
    load_ms = _number_or_none(hypothesis.get("load_ms"))
    revision_count = _int_or_none(hypothesis.get("revision_count"))

    return ClipMetrics(
        clip_id=clip.id,
        reference_tokens=len(ref_tokens),
        errors=errors,
        wer=wer,
        oracle_tokens=oracle_tokens,
        b_errors=b_errors,
        u_errors=u_errors,
        b_wer=b_wer,
        u_wer=u_wer,
        oracle_occurrences=len(oracle_occurrence_spans),
        recovered_occurrences=recovered,
        entity_recall=entity_recall,
        distractors_supplied=len(distractor_terms),
        false_flips=false_flips,
        context_hallucinated=context_hallucinated,
        context_dump=context_dump,
        context_terms_supplied=len([term for term, phrase in normalized_terms if phrase]),
        exact_match=ref_tokens == hyp_tokens,
        ready_to_send=ready_to_send,
        first_partial_ms=first_partial_ms,
        final_ms=final_ms,
        revision_count=revision_count,
        load_ms=load_ms,
        hypothesis_text=hypothesis_text,
    )


def aggregate_metrics(clips: Sequence[Clip], clip_metrics: Sequence[ClipMetrics]) -> Dict[str, Any]:
    """Aggregate a subset of clip scores. WER/B-WER/U-WER are micro-averaged."""
    n = len(clip_metrics)
    ref_tokens = sum(m.reference_tokens for m in clip_metrics)
    errors = sum(m.errors for m in clip_metrics)
    oracle_tokens = sum(m.oracle_tokens for m in clip_metrics)
    b_errors = sum(m.b_errors for m in clip_metrics)
    u_errors = sum(m.u_errors for m in clip_metrics)
    oracle_occurrences = sum(m.oracle_occurrences for m in clip_metrics)
    recovered = sum(m.recovered_occurrences for m in clip_metrics)
    distractors_supplied = sum(m.distractors_supplied for m in clip_metrics)
    false_flips = sum(m.false_flips for m in clip_metrics)
    context_clips = sum(1 for clip in clips if clip.context_terms)
    distractor_clips = sum(1 for m in clip_metrics if m.distractors_supplied > 0)
    hallucinated_clips = sum(1 for m in clip_metrics if m.context_hallucinated)
    dump_clips = sum(1 for m in clip_metrics if m.context_dump)
    judged = [m.ready_to_send for m in clip_metrics if m.ready_to_send is not None]
    exact_matches = sum(1 for m in clip_metrics if m.exact_match)

    def p50(key: str) -> Optional[float]:
        values = [getattr(m, key) for m in clip_metrics if getattr(m, key) is not None]
        return _percentile(values, 50.0)

    def p95(key: str) -> Optional[float]:
        values = [getattr(m, key) for m in clip_metrics if getattr(m, key) is not None]
        return _percentile(values, 95.0)

    load_values = [m.load_ms for m in clip_metrics if m.load_ms is not None]
    revision_values = [m.revision_count for m in clip_metrics if m.revision_count is not None]

    return {
        "clips": n,
        "reference_tokens": ref_tokens,
        "errors": errors,
        "wer": (errors / ref_tokens) if ref_tokens else None,
        "oracle_tokens": oracle_tokens,
        "b_errors": b_errors,
        "u_errors": u_errors,
        "b_wer": (b_errors / oracle_tokens) if oracle_tokens else None,
        "u_wer": (u_errors / (ref_tokens - oracle_tokens)) if (ref_tokens - oracle_tokens) > 0 else None,
        "oracle_occurrences": oracle_occurrences,
        "recovered_occurrences": recovered,
        "entity_recall": (recovered / oracle_occurrences) if oracle_occurrences else None,
        "distractors_supplied": distractors_supplied,
        "false_flips": false_flips,
        "false_flip_rate": (false_flips / distractors_supplied) if distractors_supplied else None,
        "distractor_clips": distractor_clips,
        "context_hallucinated_clips": hallucinated_clips,
        "context_hallucination_rate": (hallucinated_clips / distractor_clips) if distractor_clips else None,
        "context_clips": context_clips,
        "context_dump_clips": dump_clips,
        "context_dump_rate": (dump_clips / context_clips) if context_clips else None,
        "exact_match_clips": exact_matches,
        "exact_match_rate": (exact_matches / n) if n else None,
        "ready_to_send_judged": len(judged),
        "ready_to_send_rate": (sum(1 for value in judged if value) / len(judged)) if judged else None,
        "first_partial_ms_p50": p50("first_partial_ms"),
        "first_partial_ms_p95": p95("first_partial_ms"),
        "final_ms_p50": p50("final_ms"),
        "final_ms_p95": p95("final_ms"),
        "revision_count_mean": (sum(revision_values) / len(revision_values)) if revision_values else None,
        "load_ms": load_values[0] if load_values else None,
    }


def score_engines(
    manifest: Manifest,
    engines: Dict[str, Dict[str, Dict[str, Any]]],
) -> Dict[str, Any]:
    """Score one or more engines. ``engines`` maps label -> clip_id -> hypothesis object."""
    clip_by_id = manifest.clip_by_id()
    expected_ids = set(clip_by_id)
    report: Dict[str, Any] = {
        "schema_version": 1,
        "corpus": {
            "name": manifest.name,
            "description": manifest.description,
            "clips": len(manifest.clips),
            "duration_seconds": round(manifest.total_duration_seconds, 3),
            "splits": {
                split: sum(1 for clip in manifest.clips if clip.split == split)
                for split in ("train", "dev", "eval")
            },
            "tags": {
                tag: sum(1 for clip in manifest.clips if tag in clip.scenario)
                for tag in manifest.tags()
            },
        },
        "engines": {},
    }

    for label, hypotheses in engines.items():
        if not isinstance(hypotheses, dict):
            raise ValueError(f"engine {label!r}: hypotheses must be an object keyed by clip id")
        given_ids = set(hypotheses)
        missing = sorted(expected_ids - given_ids)
        extra = sorted(given_ids - expected_ids)
        if missing:
            raise ValueError(f"engine {label!r}: missing hypotheses for clips: {', '.join(missing)}")
        if extra:
            raise ValueError(f"engine {label!r}: unknown clip ids in hypotheses: {', '.join(extra)}")

        per_clip: List[ClipMetrics] = []
        for clip in manifest.clips:
            entry = hypotheses[clip.id]
            if not isinstance(entry, dict):
                raise ValueError(f"engine {label!r} clip {clip.id!r}: hypothesis must be an object")
            per_clip.append(evaluate_clip(clip, entry))

        by_tag: Dict[str, Any] = {}
        for tag in manifest.tags():
            subset_clips = [clip for clip in manifest.clips if tag in clip.scenario]
            subset_metrics = [
                metric
                for clip, metric in zip(manifest.clips, per_clip)
                if tag in clip.scenario
            ]
            by_tag[tag] = aggregate_metrics(subset_clips, subset_metrics)

        report["engines"][label] = {
            "overall": aggregate_metrics(manifest.clips, per_clip),
            "by_tag": by_tag,
            "clips": [
                {"id": metric.clip_id, **metric.as_dict(), "hypothesis": metric.hypothesis_text}
                for metric in per_clip
            ],
        }
    return report
