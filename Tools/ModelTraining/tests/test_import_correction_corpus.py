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

import base64
import io
import json
import sys
import tempfile
import unittest
import wave
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from import_correction_corpus import import_exports, mixture_rows  # noqa: E402

REPO_ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(REPO_ROOT / "Tools" / "DictationBench"))
from dictation_bench.corpus import load_manifest  # noqa: E402


def make_wav_bytes(samples=(0, 1000, -1000, 0)):
    buffer = io.BytesIO()
    with wave.open(buffer, "wb") as wav:
        wav.setnchannels(1)
        wav.setsampwidth(2)
        wav.setframerate(16000)
        wav.writeframes(b"".join(int(s).to_bytes(2, "little", signed=True) for s in samples))
    return buffer.getvalue()


def make_record(record_id="rec-1", corrected="Send the invoice to Aria on Wednesday.",
                raw="send the invoice to aria on wednesday"):
    return {
        "id": record_id,
        "created_at": 1700000000,
        "engine_id": "parakeet-tdt-0.6b-v3",
        "raw_transcript": raw,
        "corrected_text": corrected,
        "audio_wav_base64": base64.b64encode(make_wav_bytes()).decode("ascii"),
    }


def write_export(path: Path, records):
    path.write_text(
        "\n".join(json.dumps(record) for record in records) + "\n", encoding="utf-8"
    )


class ImportCorrectionCorpusTests(unittest.TestCase):
    def test_import_writes_manifest_training_rows_ledger_and_validates(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            export = root / "export.jsonl"
            out = root / "corpus"
            write_export(export, [make_record()])
            result = import_exports(
                [export], out, "founder", "eval", True,
                ["dictation"], ["Aria", "Maya", "Priya", "Wednesday", "Friday"],
            )
            self.assertEqual(result["clips"], 1)
            self.assertEqual(result["rows"], 5)

            manifest = load_manifest(out / "manifest.json")
            self.assertEqual(len(manifest.clips), 1)
            clip = manifest.clips[0]
            self.assertEqual(clip.transcript, "Send the invoice to Aria on Wednesday.")
            self.assertEqual(clip.source, "consent")
            self.assertTrue(clip.consent)
            self.assertEqual(clip.speaker, "founder")
            self.assertEqual(clip.split, "eval")
            self.assertEqual(clip.context_terms, ["Aria", "Maya", "Priya", "Wednesday", "Friday"])
            self.assertEqual((out / "audio" / "rec-1.wav").read_bytes(), make_wav_bytes())

            rows = [json.loads(line) for line in (out / "train.jsonl").read_text().splitlines()]
            conditions = {row["condition"]: row for row in rows}
            self.assertEqual(
                set(conditions),
                {"no_context", "oracle_only", "oracle_plus_distractors",
                 "distractor_only", "partial_oracle"},
            )
            self.assertEqual(conditions["no_context"]["prompt"], "")
            self.assertEqual(conditions["oracle_only"]["prompt"], "Aria Wednesday")
            self.assertEqual(conditions["distractor_only"]["prompt"], "Maya Priya Friday")
            self.assertEqual(
                conditions["oracle_plus_distractors"]["prompt"],
                "Aria Wednesday Maya Priya Friday",
            )
            self.assertTrue(
                conditions["oracle_only"]["text"].startswith(
                    "language English<asr_text>Send the invoice"
                )
            )
            ledger = json.loads((out / "LICENSE_LEDGER.json").read_text())
            self.assertEqual(ledger["sources"][0]["clips"], 1)
            self.assertIn("Explicit speaker consent", ledger["sources"][0]["license"])

    def test_reimport_is_idempotent_and_requires_consent(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            export = root / "export.jsonl"
            out = root / "corpus"
            write_export(export, [make_record("rec-1")])
            with self.assertRaises(ValueError):
                import_exports([export], out, "founder", "eval", False, ["dictation"], [])
            first = import_exports([export], out, "founder", "eval", True, ["dictation"], [])
            second = import_exports([export], out, "founder", "eval", True, ["dictation"], [])
            self.assertEqual(first["clips"], 1)
            self.assertEqual(second["clips"], 0)
            self.assertEqual(second["skipped"], 1)
            self.assertEqual(len(load_manifest(out / "manifest.json").clips), 1)
            self.assertEqual(len((out / "train.jsonl").read_text().splitlines()), 1)

    def test_no_context_terms_emits_one_no_context_row(self):
        self.assertEqual(mixture_rows("Hello world.", []), [{"condition": "no_context", "prompt": ""}])

    def test_invalid_audio_fails_before_writing(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            export = root / "export.jsonl"
            out = root / "corpus"
            bad = make_record()
            bad["audio_wav_base64"] = base64.b64encode(b"not a wav").decode("ascii")
            write_export(export, [bad])
            with self.assertRaises(ValueError):
                import_exports([export], out, "founder", "eval", True, ["dictation"], [])
            self.assertFalse((out / "manifest.json").exists())

    def test_speaker_disjoint_split_guard(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            export = root / "export.jsonl"
            out = root / "corpus"
            write_export(export, [make_record("rec-1")])
            import_exports([export], out, "founder", "train", True, ["dictation"], [])
            write_export(export, [make_record("rec-2")])
            with self.assertRaises(ValueError):
                import_exports([export], out, "founder", "eval", True, ["dictation"], [])


if __name__ == "__main__":
    unittest.main()
