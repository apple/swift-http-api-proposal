//===----------------------------------------------------------------------===//
//
// This source file is part of the Swift HTTP API Proposal open source project
//
// Copyright (c) 2026 Apple Inc. and the Swift HTTP API Proposal project authors
// Licensed under Apache License v2.0
//
// See LICENSE.txt for license information
//
// SPDX-License-Identifier: Apache-2.0
//
//===----------------------------------------------------------------------===//

import BasicContainers
import HTTPAPIs
import Logging
import Synchronization
import Testing

@testable import MiddlewareServer

private final class LogRecorder: Sendable {
    let messages = Mutex<[String]>([])
}

private struct RecordingLogHandler: LogHandler {
    let recorder: LogRecorder
    var logLevel: Logger.Level = .info
    var metadata: Logger.Metadata = [:]
    var metadataProvider: Logger.MetadataProvider?

    subscript(metadataKey key: String) -> Logger.Metadata.Value? {
        get { self.metadata[key] }
        set { self.metadata[key] = newValue }
    }

    func log(event: LogEvent) {
        self.recorder.messages.withLock { $0.append(event.message.description) }
    }
}

@Suite
struct MiddlewareServerTests {
    @Test
    @available(anyAppleOS 27.0, *)
    func loggingMiddlewareRunsBeforeEcho() async throws {
        let recorder = LogRecorder()
        let logger = Logger(label: "MiddlewareServerTests") { _ in
            RecordingLogHandler(recorder: recorder)
        }
        let clientAndServer = TestClientAndServer()
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                try await MiddlewareServer.serve(server: clientAndServer, logger: logger)
            }
            let request = HTTPRequest(method: .post, scheme: "http", authority: nil, path: "/echo")
            var client = clientAndServer
            try await client.perform(
                request: request,
                body: .restartable { writer in
                    var body = UniqueArray<UInt8>(copying: "Hello".utf8)
                    try await writer.finish(buffer: &body, finalElement: [.date: "test"])
                }
            ) { response, reader in
                #expect(response.status == .ok)
                var responseBody = UniqueArray<UInt8>(minimumCapacity: 100)
                let trailer = try await reader.collect(into: &responseBody)
                let isEqual = responseBody == UniqueArray(copying: "Hello".utf8)
                #expect(isEqual)
                #expect(trailer == [.date: "test"])
            }
            group.cancelAll()
        }
        let messages = recorder.messages.withLock { $0 }
        #expect(messages.first == "Received request /echo POST")
        #expect(messages.contains { $0.hasPrefix("Sending response") })
        #expect(messages.last == "Finished request /echo POST")
    }
}
