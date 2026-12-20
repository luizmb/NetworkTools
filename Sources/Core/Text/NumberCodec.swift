// SPDX-License-Identifier: Apache-2.0

import FP

/// A text codec: one description that both parses a `Substring` and prints it, failing with FP's
/// `ParseError` at a string index. It is FP's `StringCodec` with that error; Core adds number syntax.
public typealias TextCodec<A: Sendable> = StringCodec<A, ParseError<String.Index>>

public extension Biparser where Input == Substring, E == ParseError<String.Index>, U == V, V: FixedWidthInteger & Sendable {
    /// An integer in `radix`: an optional `-` (signed types only), then at least one digit. Values
    /// that don't fit `V` fail. Prints the shortest form, lower-case digits, `-` only when negative.
    /// - Parameter radix: The base, 2 to 36.
    /// - Returns: A codec of the integer.
    static func integer(radix: Int = 10) -> TextCodec<V> {
        TextCodec<V>(
            parser: Parser { input in
                let start = input.startIndex
                let signLength = V.isSigned && input.first == "-" ? 1 : 0
                let digits = input.dropFirst(signLength).prefix { $0.isNumberDigit(radix: radix) }
                guard !digits.isEmpty, let value = V(input[start ..< digits.endIndex], radix: radix) else {
                    return .failure(ParseError(at: start, expected: ["\(V.self) in base \(radix)"]))
                }
                input = input[digits.endIndex...]
                return .success(value)
            },
            printer: Printer { value in
                Printer<Substring, ParseError<String.Index>, V, V>.write(value) { $0.append(contentsOf: String(value, radix: radix)) }
            }
        )
    }
}

public extension Biparser where Input == Substring, E == ParseError<String.Index>, U == Double, V == Double {
    /// A finite decimal number: an optional `-`, digits, an optional fraction and an optional exponent
    /// (`-12.5e3`). Infinities and NaN neither parse nor print. Prints the shortest text that reads
    /// back as the same `Double`.
    static var decimal: TextCodec<Double> {
        TextCodec<Double>(
            parser: Parser { input in
                let start = input.startIndex
                let length = DecimalSyntax.length(of: input)
                guard length > 0, let value = Double(String(input.prefix(length))), value.isFinite else {
                    return .failure(ParseError(at: start, expected: ["decimal number"]))
                }
                input = input.dropFirst(length)
                return .success(value)
            },
            printer: Printer { value in
                typealias Print = Printer<Substring, ParseError<String.Index>, Double, Double>
                return value.isFinite
                    ? Print.write(value) { $0.append(contentsOf: DecimalSyntax.text(value)) }
                    : Print.failing(ParseError(expected: ["a finite number"]))
            }
        )
    }
}

private extension Character {
    /// Whether this is one digit in `radix` (`0`–`9`, then `a`–`z` either case).
    func isNumberDigit(radix: Int) -> Bool {
        isASCII && Int(String(self), radix: radix) != nil
    }
}

private enum DecimalSyntax {
    /// The length of the longest prefix that is decimal syntax, or 0.
    static func length(of text: Substring) -> Int {
        let chars = Array(text.prefix(512))
        var index = chars.first == "-" ? 1 : 0
        let integerStart = index
        while index < chars.count, chars[index].isASCII, chars[index].isNumber {
            index += 1
        }
        guard index > integerStart else { return 0 }
        if index + 1 < chars.count, chars[index] == ".", chars[index + 1].isASCII, chars[index + 1].isNumber {
            index += 1
            while index < chars.count, chars[index].isASCII, chars[index].isNumber {
                index += 1
            }
        }
        if index < chars.count, chars[index] == "e" || chars[index] == "E" {
            var exponent = index + 1
            if exponent < chars.count, chars[exponent] == "-" || chars[exponent] == "+" { exponent += 1 }
            let digitsStart = exponent
            while exponent < chars.count, chars[exponent].isASCII, chars[exponent].isNumber {
                exponent += 1
            }
            if exponent > digitsStart { index = exponent }
        }
        return index
    }

    /// Swift's shortest round-tripping form, without a `.0` on whole numbers.
    static func text(_ value: Double) -> String {
        let shortest = "\(value)"
        return shortest.hasSuffix(".0") ? String(shortest.dropLast(2)) : shortest
    }
}
