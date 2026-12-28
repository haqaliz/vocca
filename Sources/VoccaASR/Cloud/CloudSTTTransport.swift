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

import Foundation
import VoccaCore

/// One frame received from a cloud STT WebSocket.
public enum CloudSTTIncoming: Sendable, Equatable {
    case text(String)
    case binary(Data)
}

/// The cloud STT transport seam: a test injects a scripted transport; the product injects the
/// one real `URLSession`-backed adapter. No network decision lives above this seam.
public protocol CloudSTTTransport: Sendable {
    func connect(url: URL, headers: [String: String]) async throws -> any CloudSTTConnection
}

/// One open connection of a cloud STT session.
public protocol CloudSTTConnection: Sendable {
    func sendText(_ text: String) async throws
    func sendBinary(_ data: Data) async throws
    /// The next incoming frame; `nil` means the peer closed the socket cleanly.
    func receive() async throws -> CloudSTTIncoming?
    func close() async
}

/// The real transport: `URLSessionWebSocketTask`. The only new file permitted to name
/// `URLSession` (the H8 URLSession permit list, reviewed amendment in
/// `ModelDownloaderSeamTests`).
///
/// `connect` waits for the WebSocket handshake (up to 10 s): an HTTP 401/403 is reported as
/// ``CloudSTTError/unauthorized`` before any audio is sent, so the session can fall back to
/// local dictation instead of streaming into a rejected socket.
public struct DefaultCloudSTTTransport: CloudSTTTransport {
    public init() {}

    public func connect(url: URL, headers: [String: String]) async throws -> any CloudSTTConnection {
        var request = URLRequest(url: url)
        for (field, value) in headers {
            request.setValue(value, forHTTPHeaderField: field)
        }
        let delegate = WebSocketHandshakeDelegate()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        let task = session.webSocketTask(with: request)
        task.resume()
        do {
            try await delegate.waitForOpen(timeout: .seconds(10))
        } catch {
            session.invalidateAndCancel()
            throw error
        }
        return URLSessionCloudSTTConnection(task: task, session: session)
    }
}

/// Waits for one WebSocket handshake: resolves on `didOpenWithProtocol`, or on the first
/// completion/close error (HTTP 401/403 maps to `.unauthorized`).
final class WebSocketHandshakeDelegate: NSObject, URLSessionWebSocketDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?
    private var result: Result<Void, Error>?
    private var settled = false

    func waitForOpen(timeout: Duration) async throws {
        let timeoutTask = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            self?.complete(.failure(CloudSTTError.timeout))
        }
        defer { timeoutTask.cancel() }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            lock.lock()
            if let result {
                lock.unlock()
                continuation.resume(with: result)
                return
            }
            self.continuation = continuation
            lock.unlock()
        }
    }

    func urlSession(
        _ session: URLSession, webSocketTask: URLSessionWebSocketTask,
        didOpenWithProtocol protocol: String?
    ) {
        complete(.success(()))
    }

    func urlSession(
        _ session: URLSession, webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?
    ) {
        complete(.failure(CloudSTTError.network))
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?
    ) {
        if let response = task.response as? HTTPURLResponse,
            response.statusCode == 401 || response.statusCode == 403
        {
            complete(.failure(CloudSTTError.unauthorized))
        } else {
            complete(.failure(CloudSTTError.network))
        }
    }

    private func complete(_ outcome: Result<Void, Error>) {
        lock.lock()
        if settled {
            lock.unlock()
            return
        }
        settled = true
        let waiter = continuation
        continuation = nil
        result = outcome
        lock.unlock()
        waiter?.resume(with: outcome)
    }
}

/// A thin `URLSessionWebSocketTask` connection: translation only.
final class URLSessionCloudSTTConnection: CloudSTTConnection, @unchecked Sendable {
    private let task: URLSessionWebSocketTask
    private let session: URLSession?

    init(task: URLSessionWebSocketTask, session: URLSession? = nil) {
        self.task = task
        self.session = session
    }

    func sendText(_ text: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            task.send(.string(text)) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    func sendBinary(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            task.send(.data(data)) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    func receive() async throws -> CloudSTTIncoming? {
        do {
            let message = try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<URLSessionWebSocketTask.Message, Error>) in
                task.receive { result in
                    continuation.resume(with: result)
                }
            }
            switch message {
            case .string(let text): return .text(text)
            case .data(let data): return .binary(data)
            @unknown default: return nil
            }
        } catch let error as URLError where error.code == .cancelled {
            return nil
        } catch let error as NSError
            where error.domain == NSPOSIXErrorDomain && (error.code == 57 || error.code == 54)
        {
            return nil
        }
    }

    func close() async {
        task.cancel(with: .normalClosure, reason: nil)
        session?.invalidateAndCancel()
    }
}
