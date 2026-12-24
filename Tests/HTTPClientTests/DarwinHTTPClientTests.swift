//===----------------------------------------------------------------------===//
//
// This source file is part of the Swift HTTP API Proposal open source project
//
// Copyright (c) 2025 Apple Inc. and the Swift HTTP API Proposal project authors
// Licensed under Apache License v2.0
//
// See LICENSE.txt for license information
//
// SPDX-License-Identifier: Apache-2.0
//
//===----------------------------------------------------------------------===//

import HTTPClient
import HTTPClientConformance
import HTTPTypes
import Synchronization
import Testing

#if canImport(Darwin)
import Darwin
#endif

let testsEnabled: Bool = {
    #if canImport(Darwin)
    true
    #else
    false
    #endif
}()

@Suite
struct DarwinHTTPClientTests {
    @Test(.enabled(if: testsEnabled))
    @available(anyAppleOS 27.0, *)
    func conformance() async throws {
        try await runConformanceTests(excluding: [
            // TODO: URLSession client does not correctly handle cached response updates during revalidation.
            .testETag,

            // TODO: URLSession client hangs because of a bug where single bytes cannot be sent.
            .testEchoInterleave,

            // TODO: URLSession client hangs because of a bug where single bytes cannot be sent and requests cannot outlive responses.
            .testSpeakInterleave,

            // TODO: Writing just an empty span causes an indefinite stall. The terminating chunk (size 0) is not written out on the wire.
            .testEmptyChunkedBody,

            // TODO: Trailer writes are not supported by URLSession
            .testTrailerWrite,
        ]) {
            return DefaultHTTPClient.shared
        }
    }

    #if canImport(Darwin)
    @Test(.timeLimit(.minutes(1)))
    @available(anyAppleOS 27.0, *)
    func moreThan255ConcurrentRequests() async throws {
        // A listening socket that never answers keeps every request in flight.
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        try #require(listener >= 0)
        defer { close(listener) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = UInt32(0x7F00_0001).bigEndian
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let result = unsafe withUnsafeMutablePointer(to: &address) { pointer in
            unsafe pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { pointer in
                guard unsafe bind(listener, pointer, length) == 0, listen(listener, 128) == 0 else {
                    return Int32(-1)
                }
                return unsafe getsockname(listener, pointer, &length)
            }
        }
        try #require(result == 0)
        let port = UInt16(bigEndian: address.sin_port)

        let requestCount = 300
        let started = Mutex(0)
        await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<requestCount {
                group.addTask {
                    started.withLock { $0 += 1 }
                    let request = HTTPRequest(method: .get, scheme: "http", authority: "127.0.0.1:\(port)", path: "/")
                    var client = DefaultHTTPClient.shared
                    do {
                        try await client.perform(request: request) { _, _ in }
                        return false
                    } catch {
                        return true
                    }
                }
            }

            while started.withLock({ $0 }) < requestCount {
                try? await Task.sleep(for: .milliseconds(10))
            }
            try? await Task.sleep(for: .milliseconds(500))
            group.cancelAll()

            var cancelled = 0
            for await failed in group where failed {
                cancelled += 1
            }
            #expect(cancelled == requestCount)
        }
    }
    #endif
}
