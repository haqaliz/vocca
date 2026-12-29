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

import json
import math
import os
import subprocess
import sys
import tempfile
import unittest
import wave
from pathlib import Path

TOOLS_DIR = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(TOOLS_DIR))

from dictation_bench.cli import main  # noqa: E402
from dictation_bench.corpus import Clip, ManifestError, load_manifest  # noqa: E402
from dictation_bench.metrics import (  # noqa: E402
    aggregate_metrics,
    evaluate_clip,
    levenshtein_ops,
    normalize_tokens,
    phrase_occurrences,
    score_engines,
    word_error_rate,
)


def write_wav(path: Path, frames: int = 16000, rate: int = 16000, channels: int = 1, width: int = 2) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(path), "wb") as wav:
        wav.setnchannels(channels)
        wav.setsampwidth(width)
        wav.setframerate(rate)
        wav.writeframes(b"\x00" * (frames * channels * width))


def make_manifest(root: Path, clips=None, **overrides):
    clips = clips if clips is not None else [
        {
            "id": "clip-1",
            "audio": "audio/clip-1.wav",
            "transcript": "Send the report to Maya before Friday.",
            "speaker": "speaker-a",
            "split": "eval",
            "source": "consent",
            "consent": True,
            "scenario": ["everyday"],
            "context_terms": ["Maya", "Priya", "Friday"],
        }
    ]
    manifest = {
        "schema_version": 1,
        "name": "unit-test",
        "description": "unit test corpus",
        "clips": clips,
    }
    manifest.update(overrides)
    (root / "manifest.json").write_text(json.dumps(manifest), encoding="utf-8")
    return root / "manifest.json"


class NormalizationAndWERTests(unittest.TestCase):
    def test_normalize_tokens_mirrors_swift_wer_normalization(self):
        self.assertEqual(
            normalize_tokens("Don't stop — bug 12!"),
            ["don't", "stop", "bug"],
        )
        self.assertEqual(normalize_tokens("  **Hello, WORLD!!!  "), ["hello", "world"])
        self.assertEqual(normalize_tokens(""), [])
        self.assertEqual(normalize_tokens("123 456"), [])

    def test_wer_matches_known_edits_and_degenerate_cases(self):
        self.assertAlmostEqual(word_error_rate("the quick brown fox", "the quick fox"), 0.25)
        # Insertion increases the denominator-relative error using the Swift rule.
        self.assertAlmostEqual(word_error_rate("one two", "one two three"), 0.5)
        self.assertEqual(word_error_rate("", ""), 0.0)
        self.assertEqual(word_error_rate("", "anything"), 1.0)
        self.assertEqual(word_error_rate("hello world", "hello world"), 0.0)

    def test_alignment_partitions_substitutions_deletions_and_insertions(self):
        ref = ["a", "b", "c"]
        hyp = ["a", "x", "c", "d"]
        ops = levenshtein_ops(ref, hyp)
        kinds = [op[0] for op in ops]
        self.assertEqual(kinds.count("sub"), 1)
        self.assertEqual(kinds.count("ins"), 1)
        self.assertEqual(kinds.count("del"), 0)

    def test_phrase_occurrences_finds_all_contiguous_matches(self):
        tokens = ["maya", "and", "maya", "again"]
        self.assertEqual(phrase_occurrences(tokens, ["maya"]), [(0, 1), (2, 3)])
        self.assertEqual(phrase_occurrences(tokens, ["maya", "and"]), [(0, 2)])
        self.assertEqual(phrase_occurrences(tokens, ["nope"]), [])


class MetricDefinitionTests(unittest.TestCase):
    def setUp(self):
        self.clip = Clip(
            id="clip-1",
            audio="audio/clip-1.wav",
            audio_path=Path("/tmp/clip-1.wav"),
            transcript="Send the report to Maya before Friday.",
            speaker="speaker-a",
            split="eval",
            source="consent",
            license=None,
            consent=True,
            scenario=["everyday"],
            context_terms=["Maya", "Priya", "Friday"],
            duration_seconds=2.0,
        )

    def test_clean_transcript_scores_perfectly(self):
        m = evaluate_clip(self.clip, {"text": "send the report to maya before friday"})
        self.assertEqual(m.wer, 0.0)
        self.assertEqual(m.b_wer, 0.0)
        self.assertEqual(m.u_wer, 0.0)
        self.assertEqual(m.entity_recall, 1.0)
        self.assertEqual(m.false_flips, 0)
        self.assertFalse(m.context_hallucinated)
        self.assertFalse(m.context_dump)
        self.assertTrue(m.exact_match)

    def test_false_flip_is_counted_and_bounded_wer_splits_oracle_tokens(self):
        m = evaluate_clip(self.clip, {"text": "send the report to priya before friday"})
        self.assertAlmostEqual(m.wer, 1 / 7)
        self.assertEqual(m.oracle_tokens, 2)
        self.assertEqual(m.b_errors, 1)
        self.assertEqual(m.u_errors, 0)
        self.assertAlmostEqual(m.b_wer, 0.5)
        self.assertEqual(m.u_wer, 0.0)
        self.assertAlmostEqual(m.entity_recall, 0.5)
        self.assertEqual(m.false_flips, 1)
        self.assertEqual(m.distractors_supplied, 1)
        self.assertTrue(m.context_hallucinated)

    def test_context_dump_requires_three_consecutive_supplied_entries(self):
        clip = Clip(
            id="dump",
            audio="audio/dump.wav",
            audio_path=Path("/tmp/dump.wav"),
            transcript="hello world",
            speaker="s",
            split="eval",
            source="synthetic",
            license="generated",
            consent=False,
            scenario=["short"],
            context_terms=["alpha", "beta", "gamma", "delta"],
            duration_seconds=1.0,
        )
        dump = evaluate_clip(clip, {"text": "alpha beta gamma"})
        self.assertTrue(dump.context_dump)
        self.assertTrue(dump.context_hallucinated)
        not_dump = evaluate_clip(clip, {"text": "alpha and beta"})
        self.assertFalse(not_dump.context_dump)

    def test_judged_ready_to_send_and_latency_fields_are_carried(self):
        m = evaluate_clip(
            self.clip,
            {
                "text": "send the report to maya before friday",
                "ready_to_send": True,
                "first_partial_ms": 410.0,
                "final_ms": 820.0,
                "revision_count": 3,
                "load_ms": 120.0,
            },
        )
        self.assertTrue(m.ready_to_send)
        self.assertEqual(m.first_partial_ms, 410.0)
        self.assertEqual(m.revision_count, 3)

    def test_aggregate_uses_micro_wer_and_rates(self):
        m1 = evaluate_clip(self.clip, {"text": "send the report to priya before friday"})
        clip2 = Clip(
            **{
                **self.clip.__dict__,
                "id": "clip-2",
                "transcript": "hello world",
                "context_terms": [],
            }
        )
        m2 = evaluate_clip(clip2, {"text": "hello there"})
        agg = aggregate_metrics([self.clip, clip2], [m1, m2])
        self.assertAlmostEqual(agg["wer"], (1 + 1) / (7 + 2))
        self.assertAlmostEqual(agg["b_wer"], 0.5)
        self.assertAlmostEqual(agg["entity_recall"], 0.5)
        self.assertAlmostEqual(agg["false_flip_rate"], 1.0)
        self.assertAlmostEqual(agg["context_hallucination_rate"], 1.0)
        self.assertEqual(agg["exact_match_clips"], 0)


class CorpusValidationTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        write_wav(self.root / "audio/clip-1.wav")

    def tearDown(self):
        self.tmp.cleanup()

    def test_valid_manifest_loads_and_computes_summary(self):
        manifest = load_manifest(make_manifest(self.root))
        self.assertEqual(manifest.name, "unit-test")
        self.assertEqual(len(manifest.clips), 1)
        self.assertEqual(manifest.clips[0].speaker, "speaker-a")
        self.assertAlmostEqual(manifest.total_duration_seconds, 1.0, places=2)

    def test_rejects_duplicate_ids_and_speaker_leakage(self):
        clips = [
            {
                "id": "clip-1",
                "audio": "audio/clip-1.wav",
                "transcript": "one",
                "speaker": "same-speaker",
                "split": "train",
                "source": "synthetic",
                "license": "generated",
                "scenario": ["everyday"],
            },
            {
                "id": "clip-1",
                "audio": "audio/clip-1.wav",
                "transcript": "two",
                "speaker": "same-speaker",
                "split": "eval",
                "source": "synthetic",
                "license": "generated",
                "scenario": ["everyday"],
            },
        ]
        with self.assertRaises(ManifestError) as ctx:
            load_manifest(make_manifest(self.root, clips=clips))
        message = "\n".join(ctx.exception.errors)
        self.assertIn("duplicate clip id", message)
        self.assertIn("speaker leakage", message)

    def test_rejects_missing_audio_bad_format_and_path_escape(self):
        write_wav(self.root / "audio/wrong-rate.wav", rate=8000)
        clips = [
            {
                "id": "missing",
                "audio": "audio/nope.wav",
                "transcript": "one",
                "speaker": "s1",
                "split": "eval",
                "source": "synthetic",
                "license": "generated",
                "scenario": ["everyday"],
            },
            {
                "id": "escape",
                "audio": "../outside.wav",
                "transcript": "two",
                "speaker": "s2",
                "split": "eval",
                "source": "synthetic",
                "license": "generated",
                "scenario": ["everyday"],
            },
            {
                "id": "wrong-rate",
                "audio": "audio/wrong-rate.wav",
                "transcript": "three",
                "speaker": "s3",
                "split": "eval",
                "source": "synthetic",
                "license": "generated",
                "scenario": ["everyday"],
            },
        ]
        with self.assertRaises(ManifestError) as ctx:
            load_manifest(make_manifest(self.root, clips=clips))
        message = "\n".join(ctx.exception.errors)
        self.assertIn("audio file missing", message)
        self.assertIn("escapes corpus root", message)
        self.assertIn("expected 16 kHz WAV", message)

    def test_rejects_missing_license_missing_consent_and_empty_eval(self):
        clips = [
            {
                "id": "synthetic-no-license",
                "audio": "audio/clip-1.wav",
                "transcript": "one",
                "speaker": "s1",
                "split": "train",
                "source": "synthetic",
                "scenario": ["everyday"],
            },
            {
                "id": "consent-false",
                "audio": "audio/clip-1.wav",
                "transcript": "two",
                "speaker": "s2",
                "split": "train",
                "source": "consent",
                "consent": False,
                "scenario": ["everyday"],
            },
        ]
        with self.assertRaises(ManifestError) as ctx:
            load_manifest(make_manifest(self.root, clips=clips))
        message = "\n".join(ctx.exception.errors)
        self.assertIn("must name its license", message)
        self.assertIn("requires consent: true", message)
        self.assertIn("at least one clip with split 'eval'", message)

    def test_checked_in_seed_corpus_validates(self):
        manifest = load_manifest(TOOLS_DIR / "fixtures" / "seed" / "manifest.json")
        self.assertEqual(manifest.name, "vocca-seed-synthetic")
        self.assertGreaterEqual(len(manifest.clips), 10)
        self.assertTrue(all(clip.split == "eval" for clip in manifest.clips))

    def test_rejects_duplicate_context_terms_and_invalid_split(self):
        clips = [
            {
                "id": "clip-1",
                "audio": "audio/clip-1.wav",
                "transcript": "one",
                "speaker": "s1",
                "split": "holdout",
                "source": "synthetic",
                "license": "generated",
                "scenario": ["everyday"],
                "context_terms": ["Maya", "maya"],
            }
        ]
        with self.assertRaises(ManifestError) as ctx:
            load_manifest(make_manifest(self.root, clips=clips))
        message = "\n".join(ctx.exception.errors)
        self.assertIn("duplicate context term", message)
        self.assertIn("split must be one of", message)


class CLITests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        write_wav(self.root / "audio/clip-1.wav")
        self.manifest = make_manifest(self.root)
        self.hypotheses = self.root / "parakeet.json"
        self.hypotheses.write_text(
            json.dumps(
                {
                    "engine": "parakeet",
                    "hypotheses": [
                        {
                            "id": "clip-1",
                            "text": "send the report to maya before friday",
                            "final_ms": 500.0,
                        }
                    ],
                }
            ),
            encoding="utf-8",
        )

    def tearDown(self):
        self.tmp.cleanup()

    def test_validate_and_score_commands_write_reports(self):
        code = main(["validate", "--manifest", str(self.manifest)])
        self.assertEqual(code, 0)
        out_dir = self.root / "out"
        code = main(
            [
                "score",
                "--manifest",
                str(self.manifest),
                "--engine",
                f"parakeet={self.hypotheses}",
                "--out-dir",
                str(out_dir),
                "--title",
                "Test report",
            ]
        )
        self.assertEqual(code, 0)
        self.assertTrue((out_dir / "report.md").is_file())
        self.assertTrue((out_dir / "report.json").is_file())
        report = json.loads((out_dir / "report.json").read_text(encoding="utf-8"))
        self.assertEqual(report["engines"]["parakeet"]["overall"]["wer"], 0.0)
        self.assertIn("# Test report", (out_dir / "report.md").read_text(encoding="utf-8"))

    def test_missing_clip_hypothesis_is_an_error(self):
        empty = self.root / "empty.json"
        empty.write_text(json.dumps({"hypotheses": {}}), encoding="utf-8")
        code = main(
            [
                "score",
                "--manifest",
                str(self.manifest),
                "--engine",
                f"parakeet={empty}",
            ]
        )
        self.assertEqual(code, 1)

    def test_cli_entry_point_runs_as_module(self):
        env = dict(os.environ)
        env["PYTHONPATH"] = str(TOOLS_DIR)
        result = subprocess.run(
            [sys.executable, "-m", "dictation_bench", "validate", "--manifest", str(self.manifest)],
            env=env,
            capture_output=True,
            text=True,
            cwd=str(TOOLS_DIR),
        )
        self.assertEqual(result.returncode, 0, msg=result.stderr)
        payload = json.loads(result.stdout)
        self.assertTrue(payload["ok"])


if __name__ == "__main__":
    unittest.main()
