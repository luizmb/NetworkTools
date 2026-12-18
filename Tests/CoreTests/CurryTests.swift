// SPDX-License-Identifier: Apache-2.0

import Core
import Testing

@Suite struct CurryTests {
    @Test func curriesEveryArity() {
        #expect(curry { (a: Int, b: Int, c: Int) in [a, b, c] }(1)(2)(3) == [1, 2, 3])
        #expect(curry { (a: Int, b: Int, c: Int, d: Int) in [a, b, c, d] }(1)(2)(3)(4) == [1, 2, 3, 4])
        #expect(curry { (a: Int, b: Int, c: Int, d: Int, e: Int) in [a, b, c, d, e] }(1)(2)(3)(4)(5) == [1, 2, 3, 4, 5])
        #expect(curry { (a: Int, b: Int, c: Int, d: Int, e: Int, f: Int) in [a, b, c, d, e, f] }(1)(2)(3)(4)(5)(6) == [1, 2, 3, 4, 5, 6])
        #expect(curry { (a: Int, b: Int, c: Int, d: Int, e: Int, f: Int, g: Int) in [a, b, c, d, e, f, g] }(1)(2)(3)(4)(5)(6)(7) == [
            1,
            2,
            3,
            4,
            5,
            6,
            7
        ])
    }
}
