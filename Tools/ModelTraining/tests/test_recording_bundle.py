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

import io
import json
import sys
import tempfile
import unittest
import wave
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from import_recording_bundle import import_bundle  # noqa: E402

REPO_ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(REPO_ROOT / "Tools" / "DictationBench"))
from dictation_bench.corpus import load_manifest  # noqa: E402


def make_wav_bytes(samples=16000) -> bytes:
    buffer = io.BytesIO()
    with wave.open(buffer, "wb") as wav:
        wav.setnchannels(1)
        wav.setsampwidth(2)
        wav.setframerate(16000)
        wav.writeframes(b"\x00\x00" * samples)
    return buffer.getvalue()


def write_clip_audio(root: Path, relative: str) -> None:
    path = root / relative
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(make_wav_bytes())


def make_metadata(root: Path, records) -> Path:
    path = root / "clips.jsonl"
    path.write_text(
        "\n".join(json.dumps(record) for record in records) + "\n", encoding="utf-8"
    )
    return path


def record(clip_id, audio, transcript, speaker, split, **overrides):
    row = {
        "id": clip_id,
        "audio": audio,
        "transcript": transcript,
        "speaker": speaker,
        "split": split,
        "source": "consent",
        "consent": True,
        "scenario": ["coding"],
    }
    row.update(overrides)
    return row


class RecordingBundleTests(unittest.TestCase):
    def test_valid_bundle_writes_manifest_train_only_rows_and_ledger(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_clip_audio(root, "recordings/dev-a/coding-01.wav")
            write_clip_audio(root, "recordings/dev-b/everyday-01.wav")
            metadata = make_metadata(
                root,
                [
                    record(
                        "dev-a-coding-01",
                        "recordings/dev-a/coding-01.wav",
                        "Rename the config loader before opening the pull request.",
                        "dev-a",
                        "train",
                        context_terms=["config loader", "merge strategy", "Aria"],
                    ),
                    record(
                        "dev-b-everyday-01",
                        "recordings/dev-b/everyday-01.wav",
                        "Send the report to Maya before Friday.",
                        "dev-b",
                        "eval",
                        scenario=["everyday"],
                        context_terms=["Maya", "Friday"],
                    ),
                ],
            )
            out = root / "corpus"
            result = import_bundle(metadata, out, True, name="owned-test")
            self.assertEqual((result["clips"], result["rows"], result["speakers"]), (2, 5, 2))
            manifest = load_manifest(out / "manifest.json")
            self.assertEqual(len(manifest.clips), 2)
            self.assertEqual({clip.speaker for clip in manifest.clips}, {"dev-a", "dev-b"})
            self.assertTrue((out / "audio" / "dev-a-coding-01.wav").is_file())
            self.assertTrue((out / "audio" / "dev-b-everyday-01.wav").is_file())

            rows = [json.loads(line) for line in (out / "train.jsonl").read_text().splitlines()]
            self.assertEqual(len(rows), 5)
            self.assertTrue(all(row["speaker"] == "dev-a" for row in rows))
            conditions = {row["condition"]: row for row in rows}
            self.assertEqual(
                set(conditions),
                {
                    "no_context",
                    "oracle_only",
                    "oracle_plus_distractors",
                    "distractor_only",
                    "partial_oracle",
                },
            )
            self.assertEqual(conditions["oracle_only"]["prompt"], "config loader")
            self.assertEqual(conditions["distractor_only"]["prompt"], "merge strategy Aria")
            self.assertTrue(
                conditions["no_context"]["text"].startswith(
                    "language English<asr_text>Rename the config loader"
                )
            )
            ledger = json.loads((out / "LICENSE_LEDGER.json").read_text())
            self.assertEqual(sum(source["clips"] for source in ledger["sources"]), 2)
            self.assertEqual(len(ledger["speakers"]), 2)
            self.assertIn("Explicit speaker consent", ledger["sources"][0]["license"])
            self.assertEqual(
                {speaker["split"] for speaker in ledger["speakers"]}, {"train", "eval"}
            )

    def test_train_only_bundle_requires_explicit_flag(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_clip_audio(root, "recordings/dev-a/coding-01.wav")
            metadata = make_metadata(
                root,
                [record("dev-a-coding-01", "recordings/dev-a/coding-01.wav", "Hello there.", "dev-a", "train")],
            )
            out = root / "strict"
            with self.assertRaises(ValueError):
                import_bundle(metadata, out, True)
            self.assertFalse(out.exists())
            out2 = root / "train-only"
            result = import_bundle(metadata, out2, True, allow_train_only=True)
            self.assertEqual(result["clips"], 1)
            ledger = json.loads((out2 / "LICENSE_LEDGER.json").read_text())
            self.assertIn("Train-only corpus", " ".join(ledger["notes"]))
            with self.assertRaises(Exception):
                load_manifest(out2 / "manifest.json")

    def test_requires_explicit_consent_flag_and_per_clip_consent(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_clip_audio(root, "a.wav")
            metadata = make_metadata(
                root,
                [
                    record("a-1", "a.wav", "Hello there.", "a", "eval"),
                ],
            )
            with self.assertRaises(ValueError):
                import_bundle(metadata, root / "corpus", False)

            no_consent = record("a-1", "a.wav", "Hello there.", "a", "eval", consent=False)
            metadata = make_metadata(root, [no_consent])
            with self.assertRaises(ValueError):
                import_bundle(metadata, root / "corpus", True)
            self.assertFalse((root / "corpus").exists())

    def test_rejects_speaker_leakage_across_splits(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_clip_audio(root, "a.wav")
            write_clip_audio(root, "b.wav")
            metadata = make_metadata(
                root,
                [
                    record("a-1", "a.wav", "Hello there.", "a", "train"),
                    record("a-2", "b.wav", "Goodbye now.", "a", "eval"),
                ],
            )
            with self.assertRaises(ValueError) as context:
                import_bundle(metadata, root / "corpus", True)
            self.assertIn("speaker leakage", str(context.exception))
            self.assertFalse((root / "corpus").exists())

    def test_rejects_bad_audio_and_absolute_paths(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "bad.wav").write_bytes(b"not a wav")
            metadata = make_metadata(
                root,
                [record("bad-1", "bad.wav", "Hello there.", "a", "eval")],
            )
            with self.assertRaises(ValueError):
                import_bundle(metadata, root / "corpus", True)

            write_clip_audio(root, "good.wav")
            absolute = record("abs-1", str((root / "good.wav").resolve()), "Hello.", "a", "eval")
            metadata = make_metadata(root, [absolute])
            with self.assertRaises(ValueError):
                import_bundle(metadata, root / "corpus", True)
            self.assertFalse((root / "corpus").exists())

    def test_public_source_requires_license_and_records_it(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_clip_audio(root, "a.wav")
            missing_license = record(
                "pub-1", "a.wav", "Licensed talk transcript.", "speaker-x", "eval",
                source="public", consent=False,
            )
            metadata = make_metadata(root, [missing_license])
            with self.assertRaises(ValueError):
                import_bundle(metadata, root / "corpus", True)

            licensed = dict(missing_license)
            licensed["license"] = "CC BY 4.0"
            licensed["license_url"] = "https://example.test/license-snapshot"
            metadata = make_metadata(root, [licensed])
            out = root / "corpus"
            result = import_bundle(metadata, out, True)
            self.assertEqual(result["clips"], 1)
            manifest = load_manifest(out / "manifest.json")
            self.assertEqual(manifest.clips[0].license, "CC BY 4.0")
            ledger = json.loads((out / "LICENSE_LEDGER.json").read_text())
            self.assertEqual(ledger["sources"][0]["license_url"], "https://example.test/license-snapshot")

    def test_rejects_non_empty_output_directory(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_clip_audio(root, "a.wav")
            metadata = make_metadata(root, [record("a-1", "a.wav", "Hello there.", "a", "eval")])
            out = root / "corpus"
            out.mkdir()
            (out / "existing.txt").write_text("keep", encoding="utf-8")
            with self.assertRaises(ValueError):
                import_bundle(metadata, out, True)
            self.assertTrue((out / "existing.txt").is_file())

    def test_recording_kit_prompts_are_well_formed(self):
        kit = Path(__file__).resolve().parents[1] / "recording_kit"
        data = json.loads((kit / "prompts.json").read_text())
        prompts = data["prompts"]
        ids = [prompt["id"] for prompt in prompts]
        self.assertEqual(len(ids), len(set(ids)))
        self.assertGreaterEqual(len(prompts), 30)
        self.assertTrue(all(prompt["text"].strip() for prompt in prompts))
        self.assertTrue(all(prompt["scenario"] for prompt in prompts))
        self.assertTrue((kit / "consent_form_template.md").is_file())
        self.assertTrue((kit / "clips.template.jsonl").is_file())
        session_rows = [
            json.loads(line)
            for line in (kit / "session_30min.jsonl").read_text().splitlines()
            if line.strip()
        ]
        self.assertEqual(len(session_rows), 288)
        self.assertEqual(len({row["id"] for row in session_rows}), 288)
        self.assertEqual(len({row["transcript"].lower() for row in session_rows}), 288)
        self.assertEqual({row["section"] for row in session_rows}, set(range(1, 13)))
        session_text = (kit / "session_30min.txt").read_text()
        self.assertIn("SECTION 12", session_text)
        self.assertIn("Record ONE audio file", session_text)
        holdout_rows = [
            json.loads(line)
            for line in (kit / "holdout_15min.jsonl").read_text().splitlines()
            if line.strip()
        ]
        self.assertEqual(len(holdout_rows), 168)
        self.assertEqual(len({row["id"] for row in holdout_rows}), 168)
        self.assertEqual(len({row["transcript"].lower() for row in holdout_rows}), 168)
        session_texts = {row["transcript"].lower() for row in session_rows}
        self.assertFalse(session_texts & {row["transcript"].lower() for row in holdout_rows})
        self.assertIn("SECTION 07", (kit / "holdout_15min.txt").read_text())


if __name__ == "__main__":
    unittest.main()
