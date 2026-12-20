// SPDX-License-Identifier: Apache-2.0

#if canImport(NIOCore)
import FP
import ReactiveConcurrency
import ReactiveConcurrencyTransformers

/// What serving one request does: read the environment, then publish the response or fail.
public typealias RouteEffect<Env: Sendable, O: Sendable> =
    ReactiveConcurrencyTransformers.ReaderTPublisher<Env, ResponseError, O>
#endif
