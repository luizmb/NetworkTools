// SPDX-License-Identifier: Apache-2.0

@testable import Core
import FP
import Testing

@Suite("Convert arrow composition")
struct ConvertCategoryTests {
    enum Failure: Error, Equatable { case negative, odd }

    let nonNegative = Convert<Int, Int, Failure> { $0 >= 0 ? .success($0) : .failure(.negative) }
    let half = Convert<Int, Int, Failure> { $0.isMultiple(of: 2) ? .success($0 / 2) : .failure(.odd) }
    let describe = Convert<Int, String, Failure> { .success(String($0)) }

    @Test("runs left to right, feeding each output to the next")
    func composes() {
        #expect((nonNegative >>> half >>> describe).run(8) == .success("4"))
        #expect((describe <<< half <<< nonNegative).run(8) == .success("4"))
    }

    @Test("stops at the first failure")
    func firstFailureWins() {
        #expect((nonNegative >>> half).run(-3) == .failure(.negative))
        #expect((nonNegative >>> half).run(3) == .failure(.odd))
    }

    @Test("is associative, with the identity conversion as unit")
    func laws() {
        let identity = Convert<Int, Int, Failure>(Result.success)
        for value in [-4, -1, 0, 3, 10] {
            #expect(((nonNegative >>> half) >>> describe).run(value) == (nonNegative >>> (half >>> describe)).run(value))
            #expect((identity >>> half).run(value) == half.run(value))
            #expect((half >>> identity).run(value) == half.run(value))
        }
    }
}
