// SPDX-License-Identifier: Apache-2.0

#if canImport(ImageCaptureCore)
@testable import PTPIP
import TCP
import Testing

@Suite struct PTPImageCaptureTests {
    @Test func anEmptyResponseIsTheCamerasOperationNotSupported() {
        let result = PTPImageCapture.result(dataIn: [], response: [], error: nil)
        #expect(result.map(\.response.code) == .success(.operationNotSupported))
        #expect(result.map(\.data) == .success([]))
    }

    @Test func aResponseContainerKeepsItsCodeAndTheDataIn() {
        let response: [UInt8] = [0x0C, 0, 0, 0, 3, 0, 0x01, 0x20, 2, 0, 0, 0]
        let result = PTPImageCapture.result(dataIn: [1, 2, 3], response: response, error: nil)
        #expect(result.map(\.response.code) == .success(.ok))
        #expect(result.map(\.data) == .success([1, 2, 3]))
    }
}
#endif
