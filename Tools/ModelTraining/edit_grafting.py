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

"""Edit-grafting for opt-in corrections (P6 M6/C21).

Turns a noisy (raw hypothesis -> user corrected text) pair into a training reference that grafts
only edits likely to be ASR errors, leaving user rewrites/mind-changes alone. Pure stdlib; unit
tested. Optional forced-aligner word confidences can be supplied to strengthen the decision; the
smoke path uses character-similarity and span-size heuristics when no aligner is available.
"""

from __future__ import annotations

import difflib
import re
from dataclasses import dataclass, field
from typing import List, Optional, Sequence, Tuple

MAX_GRAFT_SPAN_TOKENS = 3


@dataclass
class EditSpan:
    kind: str  # replace | delete | insert
    raw_start: int
    raw_end: int
    corrected_tokens: List[str]
    raw_tokens: List[str]
    accepted: bool
    reason: str


@dataclass
class GraftResult:
    grafted_reference: str
    accepted: List[EditSpan] = field(default_factory=list)
    rejected: List[EditSpan] = field(default_factory=list)


def normalize_tokens(text: str) -> List[str]:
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


def _char_similarity(a: str, b: str) -> float:
    return difflib.SequenceMatcher(a=a.lower(), b=b.lower()).ratio()


def _likely_asr_error(
    raw_tokens: Sequence[str],
    corrected_tokens: Sequence[str],
    raw_span_start: int,
    raw_span_end: int,
    word_confidences: Optional[Sequence[float]] = None,
) -> Tuple[bool, str]:
    span_len = max(raw_span_end - raw_span_start, len(corrected_tokens)) if (
        raw_span_end > raw_span_start or corrected_tokens
    ) else 0
    if span_len > MAX_GRAFT_SPAN_TOKENS:
        return False, "edit span larger than max graft span"
    raw_text = " ".join(raw_tokens[raw_span_start:raw_span_end])
    corr_text = " ".join(corrected_tokens)
    similarity = _char_similarity(raw_text, corr_text) if raw_text and corr_text else 0.0
    low_confidence = False
    if word_confidences is not None and raw_span_end > raw_span_start:
        span_conf = word_confidences[raw_span_start:raw_span_end]
        if span_conf and min(span_conf) < 0.75:
            low_confidence = True
    if low_confidence:
        return True, "low forced-alignment/confidence on raw span"
    # Small surface edits (typos, casing, homophones, names) are accepted; larger paraphrase
    # rewrites are rejected as likely user rewrites.
    if raw_text and corr_text:
        if similarity >= 0.5:
            return True, f"character similarity {similarity:.2f} on small span"
        if len(raw_text.split()) == len(corr_text.split()) and similarity >= 0.38:
            return True, f"same-length near spelling {similarity:.2f}"
        return False, f"unrelated rewrite similarity {similarity:.2f}"
    if raw_text and not corr_text:
        # Deletion: accept only a short deletion (e.g. an extra filler/false-start word).
        return True, "short deletion"
    if corr_text and not raw_text:
        # Insertion: accept short insertion (a missed small word/name).
        return True, "short insertion"
    return False, "empty edit"


def graft_correction(
    raw_hypothesis: str,
    corrected_text: str,
    word_confidences: Optional[Sequence[float]] = None,
    max_span: int = MAX_GRAFT_SPAN_TOKENS,
) -> GraftResult:
    """Graft likely ASR corrections onto the raw hypothesis tokens.

    The edit script comes from ``difflib.SequenceMatcher`` over lowercase token sequences; each
    non-equal opcode is classified by ``_likely_asr_error`` and either kept or reverted to raw.
    Rebuilds the reference text in original raw token casing where possible (corrections use the
    user's corrected spelling for accepted spans).
    """
    raw_tokens_original = re.findall(r"[A-Za-z0-9']+|[^\sA-Za-z0-9']", raw_hypothesis)
    corrected_tokens_original = re.findall(r"[A-Za-z0-9']+|[^\sA-Za-z0-9']", corrected_text)
    raw_norm = normalize_tokens(raw_hypothesis)
    corr_norm = normalize_tokens(corrected_text)
    # Use normalized token counts to index; punctuation keeps simple spacing via normalized text
    # when exact original casing is unavailable. For smoke/reference purposes whitespace-joined
    # corrected/raw words are sufficient.
    matcher = difflib.SequenceMatcher(a=raw_norm, b=corr_norm, autojunk=False)
    accepted: List[EditSpan] = []
    rejected: List[EditSpan] = []
    output: List[str] = []
    for tag, i1, i2, j1, j2 in matcher.get_opcodes():
        if tag == "equal":
            output.extend(raw_norm[i1:i2])
            continue
        corr_slice = corr_norm[j1:j2]
        raw_slice = raw_norm[i1:i2]
        span_len = max(i2 - i1, len(corr_slice))
        if span_len > max_span:
            ok, reason = False, "edit span larger than max graft span"
        else:
            ok, reason = _likely_asr_error(
                raw_norm, corr_slice, i1, i2, word_confidences=word_confidences)
        span = EditSpan(
            kind=tag, raw_start=i1, raw_end=i2, corrected_tokens=list(corr_slice),
            raw_tokens=list(raw_slice), accepted=ok, reason=reason)
        if ok:
            accepted.append(span)
            output.extend(corr_slice)
        else:
            rejected.append(span)
            output.extend(raw_slice)
    return GraftResult(
        grafted_reference=" ".join(output),
        accepted=accepted,
        rejected=rejected,
    )
