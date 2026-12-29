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

# Runs the Dictation Bench Python tests (M0/C15). Not part of the Swift test floor, but kept
# runnable so the harness cannot rot silently.
set -euo pipefail

cd "$(dirname "$0")/../Tools/DictationBench"
PYTHONPATH=. python3 -m unittest discover -s tests -v
