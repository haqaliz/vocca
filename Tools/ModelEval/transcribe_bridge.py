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

"""One-shot stdin/stdout bridge for the M4/P6 experimental Qwen3-ASR engine.

The Swift ExperimentalModelEngine spawns this with a local MLX Python interpreter. It reads one
JSON request from stdin:
  {"wav_base64": "...", "context": "Maya Priya", "language": null}
and writes {"text": "...", "language": "..."} to stdout. Development/experimental tier only.
"""

from __future__ import annotations

import argparse
import base64
import json
import os
import sys
import tempfile
from pathlib import Path


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--model-dir", required=True)
    args = parser.parse_args()
    try:
        payload = json.loads(sys.stdin.read() or "{}")
        wav_bytes = base64.b64decode(payload["wav_base64"])
        context = payload.get("context") or ""
        language = payload.get("language")
        os.environ.setdefault("HF_HUB_DISABLE_PROGRESS_BARS", "1")
        from mlx_qwen3_asr import Session

        temp_path = None
        try:
            with tempfile.NamedTemporaryFile(suffix=".wav", delete=False) as handle:
                handle.write(wav_bytes)
                temp_path = handle.name
            session = Session(model=args.model_dir)
            result = session.transcribe(
                temp_path, context=context, language=language, verbose=False
            )
            output = {"text": result.text, "language": getattr(result, "language", None)}
        finally:
            if temp_path:
                try:
                    Path(temp_path).unlink()
                except OSError:
                    pass
            try:
                session.close()  # type: ignore[attr-defined]
            except Exception:
                pass
        sys.stdout.write(json.dumps(output, ensure_ascii=False))
        sys.stdout.flush()
        return 0
    except Exception as exc:  # report the failure to the Swift side; never fabricate a transcript
        sys.stderr.write(f"{type(exc).__name__}: {exc}\n")
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
