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

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from edit_grafting import graft_correction, normalize_tokens  # noqa: E402


class EditGraftingTests(unittest.TestCase):
    def test_normalize_tokens_mirrors_wer_rules(self):
        self.assertEqual(normalize_tokens("Hello, cloud!"), ["hello", "cloud"])
        self.assertEqual(normalize_tokens("Claude's 12 bugs"), ["claude's", "bugs"])

    def test_small_spelling_correction_is_grafted(self):
        result = graft_correction("Send it to cloud tomorrow", "Send it to Claude tomorrow")
        self.assertEqual(result.grafted_reference, "send it to claude tomorrow")
        self.assertEqual(len(result.accepted), 1)
        self.assertEqual(result.rejected, [])

    def test_short_false_start_deletion_is_grafted(self):
        result = graft_correction("meet on Tuesday Thursday", "meet on Thursday")
        self.assertEqual(result.grafted_reference, "meet on thursday")
        self.assertTrue(any(span.kind == "delete" for span in result.accepted))

    def test_large_rewrite_is_rejected_and_raw_kept(self):
        result = graft_correction(
            "we should go tomorrow because the weather is nice",
            "actually cancel the whole trip and stay home instead",
        )
        self.assertEqual(
            result.grafted_reference, "we should go tomorrow because the weather is nice")
        self.assertEqual(result.accepted, [])
        self.assertTrue(result.rejected)

    def test_low_confidence_span_can_be_grafted(self):
        result = graft_correction(
            "send it to maya", "send it to miriam",
            word_confidences=[0.9, 0.9, 0.9, 0.4],
        )
        self.assertEqual(result.grafted_reference, "send it to miriam")
        self.assertIn("confidence", result.accepted[0].reason)

    def test_mixed_correction_and_rewrite_only_grafts_the_correction(self):
        result = graft_correction(
            "cloud report is done", "Claude report is done and I will send it",
        )
        self.assertEqual(result.grafted_reference, "claude report is done")
        self.assertEqual(len(result.accepted), 1)
        self.assertGreaterEqual(len(result.rejected), 1)


if __name__ == "__main__":
    unittest.main()
