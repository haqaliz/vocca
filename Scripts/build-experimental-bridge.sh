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

# Builds the self-contained experimental MLX bridge executable for local macOS use.
# Output: .build/bridge-dist/vocca-experimental-bridge/vocca-experimental-bridge (plus _internal/)
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PYTHON_BIN="${VOCCA_MLX_PYTHON:-$REPO_ROOT/.build/ml-venv/bin/python}"
BRIDGE="$REPO_ROOT/Tools/ModelEval/transcribe_bridge.py"
DIST_DIR="$REPO_ROOT/.build/bridge-dist"
WORK_DIR="$REPO_ROOT/.build/bridge-build"
SPEC_DIR="$REPO_ROOT/.build/bridge-spec"

[ -x "$PYTHON_BIN" ] || { echo "missing python at $PYTHON_BIN" >&2; exit 1; }
[ -f "$BRIDGE" ] || { echo "missing bridge at $BRIDGE" >&2; exit 1; }

if ! "$PYTHON_BIN" -c 'import PyInstaller' >/dev/null 2>&1; then
  echo "PyInstaller is not installed in $PYTHON_BIN; install pyinstaller first" >&2
  exit 1
fi

"$PYTHON_BIN" -m PyInstaller --noconfirm --clean --onedir \
  --name vocca-experimental-bridge \
  --distpath "$DIST_DIR" --workpath "$WORK_DIR" --specpath "$SPEC_DIR" \
  --collect-all mlx --collect-all mlx_qwen3_asr --collect-all qwen3_asr_mlx \
  "$BRIDGE"

echo "built $DIST_DIR/vocca-experimental-bridge/vocca-experimental-bridge"
