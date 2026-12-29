#!/bin/bash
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

# Developer-preview provisioning for the P6 M4 experimental Qwen3-ASR tier.
# Copies the local M3 smoke checkpoint into the Vocca model store and writes the local runtime
# configuration for the MLX bridge. Weights are dev-only TTS-provenance and are NOT published.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="${1:-$REPO_ROOT/.build/m3-output/lora-clean-decoder-1ep/merged}"
PYTHON_BIN="${VOCCA_MLX_PYTHON:-$REPO_ROOT/.build/ml-venv/bin/python}"
BRIDGE="${VOCCA_MLX_BRIDGE:-$REPO_ROOT/Tools/ModelEval/transcribe_bridge.py}"
DEST="$HOME/Library/Application Support/Vocca/models/qwen3-asr-contextual-0.6b-lora/1"
RUNTIME="$HOME/Library/Application Support/Vocca/experimental-asr-runtime.json"

[ -f "$SRC/model.safetensors" ] || { echo "missing checkpoint at $SRC (run M3 training first)" >&2; exit 1; }
[ -x "$PYTHON_BIN" ] || { echo "missing python at $PYTHON_BIN" >&2; exit 1; }
[ -f "$BRIDGE" ] || { echo "missing bridge at $BRIDGE" >&2; exit 1; }

mkdir -p "$DEST"
for file in chat_template.json config.json generation_config.json merges.txt model.safetensors preprocessor_config.json tokenizer_config.json vocab.json; do
  cp "$SRC/$file" "$DEST/$file"
done
: > "$DEST/verified"

python3 - "$PYTHON_BIN" "$BRIDGE" "$RUNTIME" <<'PY'
import json, sys
from pathlib import Path
python_bin, bridge, runtime = sys.argv[1:4]
Path(runtime).parent.mkdir(parents=True, exist_ok=True)
Path(runtime).write_text(json.dumps({"python": python_bin, "bridge": bridge}, indent=2) + "\n")
print(f"wrote {runtime}")
PY
echo "provisioned experimental model at $DEST (dev-only, not for redistribution)"
