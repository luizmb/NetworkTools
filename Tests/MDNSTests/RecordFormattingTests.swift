// SPDX-License-Identifier: Apache-2.0

import MDNS
import Testing

@Suite struct RecordFormattingTests {
    @Test(arguments: [
        ("00000000000000000000000000000001", "::1"),
        ("00000000000000000000000000000000", "::"),
        ("fe800000000000000000000000000001", "fe80::1"),
        ("fd000000000000000000000000000002", "fd00::2"),
        ("20010db8000000000001000000000001", "2001:db8::1:0:0:1"),
        ("20010db8000000010001000100010001", "2001:db8:0:1:1:1:1:1"),
        ("20010db8000000000001000000000000", "2001:db8:0:0:1::"),
        ("20010db8000100000000000100000000", "2001:db8:1::1:0:0"),
    ])
    func ipv6Text(hex: String, text: String) {
        #expect(RecordFormatting.ipv6String(bytes(hex)) == text)
    }

    @Test func ipv4Text() {
        #expect(RecordFormatting.ipv4String([192, 168, 1, 20]) == "192.168.1.20")
        #expect(RecordFormatting.ipv4String([1, 2, 3]) == nil)
    }

    @Test func linkLocal() {
        #expect(RecordFormatting.isLinkLocalIPv6(bytes("fe800000000000000000000000000001")))
        #expect(RecordFormatting.isLinkLocalIPv6(bytes("febf0000000000000000000000000001")))
        #expect(!RecordFormatting.isLinkLocalIPv6(bytes("fd000000000000000000000000000002")))
    }

    @Test func txtDictionary() {
        let strings = ["model=B520AP", "flag", "", "=orphan", "MODEL=ignored", "empty="].map { Array($0.utf8) }
        #expect(RecordFormatting.txtDictionary(strings) == ["model": "B520AP", "flag": "", "empty": ""])
    }

    @Test func txtValueWithEqualsSign() {
        #expect(RecordFormatting.txtDictionary([Array("fex=AB==".utf8)]) == ["fex": "AB=="])
    }

    @Test func txtSkipsNonUTF8Values() {
        #expect(RecordFormatting.txtDictionary([Array("k=".utf8) + [0xFF], Array("ok=1".utf8)]) == ["ok": "1"])
    }
}

@Suite struct ListChangeTests {
    struct Item: Equatable {
        let id: Int
        let value: String
    }

    @Test func addedRemovedChanged() {
        let old = [Item(id: 1, value: "a"), Item(id: 2, value: "b"), Item(id: 3, value: "c")]
        let new = [Item(id: 3, value: "c"), Item(id: 2, value: "B"), Item(id: 4, value: "d")]
        #expect(ListChange.changes(from: old, to: new, id: \.id) == [
            .removed(Item(id: 1, value: "a")),
            .changed(from: Item(id: 2, value: "b"), to: Item(id: 2, value: "B")),
            .added(Item(id: 4, value: "d")),
        ])
    }

    @Test func identicalSnapshotsHaveNoChanges() {
        let items = [Item(id: 1, value: "a")]
        #expect(ListChange.changes(from: items, to: items, id: \.id).isEmpty)
    }
}

extension ListChangeTests.Item: Sendable {}
