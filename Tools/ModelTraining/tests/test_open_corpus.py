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

import random
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from evaluate_cuda_checkpoint import (  # noqa: E402
    attach_context_terms,
    normalize_tokens,
    phrase_in,
    summarize,
    wer,
)
from prepare_open_corpus import (  # noqa: E402
    build_training_rows,
    build_word_pool,
    choose_context_terms,
    normalize_target,
)


class PrepareOpenCorpusTests(unittest.TestCase):
    def test_normalize_target_case_and_terminal_punctuation(self):
        self.assertEqual(normalize_target("  CHAPTER ONE OF THE BOOK  "), "Chapter one of the book.")
        self.assertEqual(normalize_target("WHO GOES THERE?"), "Who goes there?")
        self.assertEqual(normalize_target(""), "")

    def test_word_pool_and_context_terms_are_deterministic(self):
        transcripts = [
            "Marguerite wondered about the letter.",
            "The letter arrived from Marguerite.",
            "Another sentence about something.",
        ]
        pool = build_word_pool(transcripts)
        self.assertIn("marguerite", pool)
        self.assertIn("letter", pool)
        oracle, distractors = choose_context_terms(
            normalize_target(transcripts[0]), pool, random.Random(1)
        )
        self.assertIn(oracle.lower(), transcripts[0].lower())
        self.assertNotIn(oracle.lower(), distractors)

    def test_training_rows_emit_no_context_and_context(self):
        clips = [
            {"id": "a", "audio": "/tmp/a.wav", "text": "Marguerite sent the letter.", "speaker": "s1"},
            {"id": "b", "audio": "/tmp/b.wav", "text": "Marguerite sent the letter.", "speaker": "s1"},
            {"id": "c", "audio": "/tmp/c.wav", "text": "Something else entirely.", "speaker": "s2"},
        ]
        rows, pool_size = build_training_rows(clips, seed=7)
        self.assertEqual(len(rows), 6)
        self.assertGreater(pool_size, 0)
        self.assertEqual({row["condition"] for row in rows}, {"no_context", "context"})
        self.assertTrue(any(row["prompt"] for row in rows if row["condition"] == "context"))
        self.assertTrue(all(row["text"].startswith("language English<asr_text>") for row in rows))

    def test_five_condition_mixture_emits_all_conditions(self):
        clips = [
            {"id": "a", "audio": "/tmp/a.wav", "text": "Marguerite sent the letter.", "speaker": "s1"},
            {"id": "b", "audio": "/tmp/b.wav", "text": "Marguerite sent the letter.", "speaker": "s1"},
        ]
        rows, _ = build_training_rows(clips, seed=7, conditions="five")
        self.assertEqual(len(rows), 10)
        self.assertEqual(
            {row["condition"] for row in rows},
            {"no_context", "oracle_only", "oracle_plus_distractors",
             "distractor_only", "partial_oracle"},
        )

    def test_repeat_no_context_duplicates_only_no_context_rows(self):
        clips = [
            {"id": "a", "audio": "/tmp/a.wav", "text": "Marguerite sent the letter.", "speaker": "s1"},
        ]
        rows, _ = build_training_rows(clips, seed=7, conditions="five", repeat_no_context=2)
        self.assertEqual(len(rows), 6)
        no_context = [row for row in rows if row["condition"] == "no_context"]
        self.assertEqual([row["id"] for row in no_context], ["a__no_context", "a__no_context_2"])


class EvaluateCheckpointTests(unittest.TestCase):
    def test_wer_and_phrase_helpers(self):
        score, edits, ref = wer("send it to claude", "send it to cloud")
        self.assertEqual((edits, ref), (1, 4))
        self.assertAlmostEqual(score, 0.25)
        self.assertEqual(normalize_tokens("Hello, Maya!"), ["hello", "maya"])
        self.assertTrue(phrase_in(["send", "to", "maya"], "Maya"))
        self.assertFalse(phrase_in(["send", "to", "maya"], "Priya"))

    def test_summarize_context_metrics(self):
        clean = [{"transcript": "hello world"}]
        seed_items = [{"transcript": "send it to Maya", "context_terms": ["Maya", "Priya"]}]
        summary = summarize(
            ["hello world"], clean, {"no_context": ["send it to Maya"]}, seed_items
        )
        self.assertEqual(summary["clean"]["wer"], 0.0)
        self.assertEqual(summary["no_context"]["wer"], 0.0)
        self.assertEqual(summary["no_context"]["entity_recall"], 1.0)
        self.assertEqual(summary["no_context"]["false_flip_rate"], 0.0)

    def test_attach_context_terms_and_clean_context_summary(self):
        clean = attach_context_terms(
            [
                {"transcript": "The river ran past the village."},
                {"transcript": "The village market sold apples and bread."},
            ]
        )
        self.assertEqual(len(clean), 2)
        self.assertEqual(clean[0]["context_terms"][0], "village")
        self.assertTrue(all(len(item["context_terms"]) <= 4 for item in clean))
        second = attach_context_terms(
            [
                {"transcript": "The river ran past the village."},
                {"transcript": "The village market sold apples and bread."},
            ]
        )
        self.assertEqual(clean, second)
        summary = summarize(
            ["the river ran past the village", "the village market sold apples and bread"],
            clean,
            {},
            [],
            clean_context_hyps=[
                "the river ran past the village",
                "the village market sold apples and bread",
            ],
        )
        self.assertEqual(summary["clean_context"]["wer"], 0.0)
        self.assertEqual(summary["clean_context"]["entity_recall"], 1.0)


if __name__ == "__main__":
    unittest.main()
