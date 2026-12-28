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

import Darwin
import VoccaCore

/// One process in the local process tree: its pid and parent pid. Raw, no executable name yet —
/// names are only read for the descendants actually walked.
public struct HarnessProcessEntry: Equatable, Sendable {
    public let pid: pid_t
    public let parentPID: pid_t

    public init(pid: pid_t, parentPID: pid_t) {
        self.pid = pid
        self.parentPID = parentPID
    }
}

/// One named descendant process, ready for pure harness matching.
public struct HarnessNamedProcess: Equatable, Sendable {
    public let pid: pid_t
    public let name: String

    public init(pid: pid_t, name: String) {
        self.pid = pid
        self.name = name
    }
}

/// Local libproc reads for harness detection: the process tree, descendants in breadth-first
/// order, and a process's invoked executable name. No network, no process spawning.
public enum HarnessProcessRead {
    /// Every descendant of `root` in breadth-first order, children sorted by pid. The root is
    /// never included; malformed cycles are ignored by the visited set.
    public static func descendants(
        of root: pid_t, in entries: [HarnessProcessEntry]
    ) -> [HarnessProcessEntry] {
        var childrenByParent: [pid_t: [HarnessProcessEntry]] = [:]
        for entry in entries where entry.pid > 0 && entry.pid != root {
            childrenByParent[entry.parentPID, default: []].append(entry)
        }
        for parent in childrenByParent.keys {
            childrenByParent[parent]?.sort { $0.pid < $1.pid }
        }

        var result: [HarnessProcessEntry] = []
        var queue: [pid_t] = [root]
        var visited: Set<pid_t> = [root]
        var cursor = 0
        while cursor < queue.count {
            let current = queue[cursor]
            cursor += 1
            for child in childrenByParent[current] ?? [] where visited.insert(child.pid).inserted {
                result.append(child)
                queue.append(child.pid)
            }
        }
        return result
    }

    /// The local process table (pid + parent pid) via libproc. `[]` on any failure.
    public static func libprocEntries() -> [HarnessProcessEntry] {
        let estimated = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard estimated > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(estimated) + 64)
        let bytes = pids.withUnsafeMutableBufferPointer { buffer in
            proc_listpids(
                UInt32(PROC_ALL_PIDS), 0, buffer.baseAddress,
                Int32(buffer.count * MemoryLayout<pid_t>.size))
        }
        guard bytes > 0 else { return [] }
        let count = min(Int(bytes) / MemoryLayout<pid_t>.size, pids.count)
        var entries: [HarnessProcessEntry] = []
        entries.reserveCapacity(count)
        let bsdInfoSize = Int32(MemoryLayout<proc_bsdinfo>.size)
        for index in 0..<count {
            let pid = pids[index]
            guard pid > 0 else { continue }
            var info = proc_bsdinfo()
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, bsdInfoSize) == bsdInfoSize else {
                continue
            }
            entries.append(
                HarnessProcessEntry(pid: pid, parentPID: pid_t(info.pbi_ppid)))
        }
        return entries
    }

    /// The invoked executable name for `pid`: `argv[0]`'s last path component (so a symlinked or
    /// versioned binary still answers the name the user launched), falling back to libproc's
    /// executable path, then the process name. `nil` on any failure — never a throw.
    public static func executableName(pid: pid_t) -> String? {
        if let arg0 = argv0(pid: pid), let name = lastPathComponent(arg0), !name.isEmpty {
            return name
        }
        var pathBuffer = [CChar](repeating: 0, count: 4096)
        if proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count)) > 0 {
            let path = string(fromCStringBuffer: pathBuffer)
            if let name = lastPathComponent(path), !name.isEmpty { return name }
        }
        var nameBuffer = [CChar](repeating: 0, count: 256)
        if proc_name(pid, &nameBuffer, UInt32(nameBuffer.count)) > 0 {
            let name = string(fromCStringBuffer: nameBuffer)
            return name.isEmpty ? nil : name
        }
        return nil
    }

    private static func string(fromCStringBuffer buffer: [CChar]) -> String {
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// `argv[0]` via `KERN_PROCARGS2`: a leading int32 argc, the executable path and padding,
    /// then the NUL-terminated argument strings.
    static func argv0(pid: pid_t) -> String? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0,
            size > MemoryLayout<Int32>.size
        else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > 0 else { return nil }
        let argc = buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        guard argc > 0 else { return nil }

        var index = MemoryLayout<Int32>.size
        while index < size, buffer[index] != 0 { index += 1 }
        while index < size, buffer[index] == 0 { index += 1 }
        let start = index
        while index < size, buffer[index] != 0 { index += 1 }
        guard index > start else { return nil }
        return String(decoding: buffer[start..<index], as: UTF8.self)
    }

    private static func lastPathComponent(_ path: String) -> String? {
        path.split(separator: "/").last.map(String.init)
    }
}

/// Pure harness recognition over named descendants. The first descendant whose executable name
/// matches a known CLI wins (breadth-first: nearest process wins).
public enum HarnessDetector {
    private static let executableNames: [String: HarnessFlavor] = [
        "claude": .claudeCode,
        "codex": .codex,
        "opencode": .openCode,
    ]

    public static func flavor(forExecutableName name: String) -> HarnessFlavor? {
        executableNames[name.lowercased()]
    }

    public static func detect(descendants: [HarnessNamedProcess]) -> (flavor: HarnessFlavor, pid: pid_t)? {
        detectAll(descendants: descendants).first
    }

    /// Every harness process under the focused app, in breadth-first (nearest-first) order.
    static func detectAll(descendants: [HarnessNamedProcess]) -> [(flavor: HarnessFlavor, pid: pid_t)] {
        descendants.compactMap { process in
            guard let flavor = flavor(forExecutableName: process.name) else { return nil }
            return (flavor, process.pid)
        }
    }
}
