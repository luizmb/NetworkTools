// SPDX-License-Identifier: Apache-2.0

@testable import Core
import FP
import Testing

@Suite("Convert guarded")
struct ConvertGuardedTests {
    enum Failure: Error, Equatable { case negative, odd }

    let half = Convert<Int, Int, Failure> { $0.isMultiple(of: 2) ? .success($0 / 2) : .failure(.odd) }
        .guarded { $0 < 0 ? .negative : nil }

    @Test("runs the conversion when the check passes")
    func passes() {
        #expect(half.run(8) == .success(4))
        #expect(half.run(3) == .failure(.odd))
    }

    @Test("fails with the check's error before the conversion runs")
    func refuses() {
        #expect(half.run(-3) == .failure(.negative))
    }
}
