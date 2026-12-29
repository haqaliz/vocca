// Copyright 2026 The Vocca Authors
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

// swift-tools-version: 6.0

import PackageDescription

/// Standalone M0 helper: runs a real shipped Vocca engine over a Dictation Bench manifest and
/// writes the hypotheses JSON the Python scorer consumes. Deliberately not a root package target
/// so the app and its test suite carry no evaluation-only dependency.
let package = Package(
    name: "EngineRunner",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(path: "../../..")
    ],
    targets: [
        .executableTarget(
            name: "EngineRunner",
            dependencies: [
                .product(name: "VoccaCore", package: "Vocca"),
                .product(name: "VoccaASR", package: "Vocca"),
            ],
            swiftSettings: [.swiftLanguageMode(.v6)]
        )
    ]
)
