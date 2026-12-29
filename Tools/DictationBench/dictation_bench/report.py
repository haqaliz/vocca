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

"""Render a Dictation Bench report dictionary as deterministic Markdown."""

from __future__ import annotations

from typing import Any, Dict, List, Optional


def _fmt(value: Any, digits: int = 4) -> str:
    if value is None:
        return "—"
    if isinstance(value, bool):
        return "yes" if value else "no"
    if isinstance(value, float):
        return f"{value:.{digits}f}"
    return str(value)


def _metric_row(name: str, m: Dict[str, Any]) -> str:
    return (
        f"| {name} | {m.get('clips', 0)} | {_fmt(m.get('wer'))} | "
        f"{_fmt(m.get('b_wer'))} | {_fmt(m.get('u_wer'))} | "
        f"{_fmt(m.get('entity_recall'))} | {_fmt(m.get('false_flip_rate'))} | "
        f"{_fmt(m.get('context_hallucination_rate'))} | {_fmt(m.get('context_dump_clips'))} | "
        f"{_fmt(m.get('ready_to_send_rate'))} | "
        f"{_fmt(m.get('first_partial_ms_p50'), 1)} | {_fmt(m.get('final_ms_p50'), 1)} |"
    )


def render_markdown(report: Dict[str, Any], title: Optional[str] = None) -> str:
    corpus = report.get("corpus", {})
    engines = report.get("engines", {})
    lines: List[str] = []
    lines.append(f"# {title or 'Vocca Dictation Bench report'}")
    lines.append("")
    lines.append(f"- **Corpus:** `{corpus.get('name', 'unknown')}` — {corpus.get('clips', 0)} clips, "
                 f"{_fmt(corpus.get('duration_seconds'), 1)} s")
    if corpus.get("description"):
        lines.append(f"- **Description:** {corpus.get('description')}")
    splits = corpus.get("splits", {})
    lines.append(
        "- **Splits:** "
        + ", ".join(f"{key}={value}" for key, value in splits.items())
    )
    tags = corpus.get("tags", {})
    if tags:
        lines.append("")
        lines.append("**Tags:** " + ", ".join(f"{key}={value}" for key, value in tags.items()))
    lines.append("")
    lines.append("## Comparison")
    lines.append("")
    lines.append(
        "| Engine | Clips | WER | B-WER | U-WER | Entity recall | False-flip | "
        "Context halluc. | Dumps | Ready-to-send | First-partial p50 ms | Final p50 ms |"
    )
    lines.append("|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|")
    for label in sorted(engines):
        overall = engines[label].get("overall", {})
        lines.append(_metric_row(label, overall))
    lines.append("")
    lines.append(
        "Definitions: WER/B-WER/U-WER are micro-averaged over normalized tokens; B-WER is over "
        "oracle (context terms present in the reference) tokens, U-WER over the rest. Entity recall "
        "is recovered/total oracle phrase occurrences. False-flip = distractor phrases written / "
        "distractor phrases supplied. Context hallucination = clip rate (`clips with any distractor "
        "written / clips with distractors`). Dumps = clips writing ≥3 consecutive supplied context "
        "entries in order. Ready-to-send is the judged clip rate when labels are supplied."
    )
    lines.append("")
    for label in sorted(engines):
        lines.append(f"## Engine: {label}")
        lines.append("")
        by_tag = engines[label].get("by_tag", {})
        if by_tag:
            lines.append(
                "| Slice | Clips | WER | B-WER | U-WER | Entity recall | False-flip | "
                "Context halluc. | Dumps | Ready-to-send | First-partial p50 ms | Final p50 ms |"
            )
            lines.append("|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|")
            lines.append(_metric_row("all", engines[label].get("overall", {})))
            for tag in sorted(by_tag):
                lines.append(_metric_row(f"tag:{tag}", by_tag[tag]))
            lines.append("")
        lines.append(
            "| Clip | WER | B-WER | U-WER | Recall | False-flip | Halluc. | Dump | "
            "Exact | Final ms | Hypothesis |"
        )
        lines.append("|---|---:|---:|---:|---:|---:|---|---:|---|---:|---|")
        for clip in engines[label].get("clips", []):
            hypothesis = str(clip.get("hypothesis", "")).replace("|", "\\|").replace("\n", " ")
            lines.append(
                f"| {clip.get('id')} | {_fmt(clip.get('wer'))} | {_fmt(clip.get('b_wer'))} | "
                f"{_fmt(clip.get('u_wer'))} | {_fmt(clip.get('entity_recall'))} | "
                f"{_fmt(clip.get('false_flips'))}/{_fmt(clip.get('distractors_supplied'))} | "
                f"{_fmt(clip.get('context_hallucinated'))} | {_fmt(clip.get('context_dump'))} | "
                f"{_fmt(clip.get('exact_match'))} | {_fmt(clip.get('final_ms'), 1)} | {hypothesis} |"
            )
        lines.append("")
    return "\n".join(lines).rstrip() + "\n"
