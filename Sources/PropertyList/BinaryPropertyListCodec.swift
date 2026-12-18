// SPDX-License-Identifier: Apache-2.0

import Core
import FP
import FPMacros

/// Why bytes are not a binary property list this codec reads.
@Prisms([.prisms])
public enum PropertyListDecodingError: Error, Sendable, Hashable {
    /// A field ran past the end of its region.
    case binary(BinaryParseError)
    /// The bytes don't start with `bplist00`, or are too short to hold the trailer.
    case notBinaryPropertyList
    /// The trailer's sizes or offsets don't fit the file.
    case invalidTrailer
    /// An object's offset points outside the object area.
    case invalidOffset(object: Int)
    /// A container refers to an object that doesn't exist.
    case invalidReference(Int)
    /// An object of a kind this codec doesn't read (null, sets, unsigned 128-bit integers…).
    case unsupportedObject(marker: UInt8, offset: Int)
    /// A string object isn't valid ASCII or UTF-16.
    case invalidString(offset: Int)
    /// A dictionary key isn't a string.
    case nonStringKey(object: Int)
    /// An object contains itself.
    case cycle(object: Int)
    /// Containers are nested deeper than ``BinaryPropertyListCodec/maximumDepth``.
    case tooDeep
}

/// Apple's binary property list format (`bplist00`), kept apart from the ``PropertyList`` model.
public enum BinaryPropertyListCodec {
    /// How deeply containers may nest before decoding gives up, so hostile input can't exhaust
    /// the stack (Swift concurrency threads have small ones). Real property lists are far
    /// shallower.
    public static let maximumDepth = 128

    /// Decodes a binary property list's top object.
    public static let decoder: Convert<[UInt8], PropertyList, PropertyListDecodingError> =
        BinaryPropertyListReader.signature >>> BinaryPropertyListReader.document >>> BinaryPropertyListReader.root

    /// Encodes a value as a binary property list: one object per value (no sharing), dictionary
    /// keys in sorted order, so equal values always give the same bytes.
    public static let encoder: Convert<PropertyList, [UInt8], Never> = BinaryPropertyListWriter.encoder
}

// MARK: - Reading

/// The fixed 32 bytes at the end of the file.
struct BinaryPropertyListTrailer: Sendable {
    let offsetSize: Int
    let referenceSize: Int
    let objectCount: Int
    let topObject: Int
    let offsetTableOffset: Int
}

/// An object as stored: a finished value, or a container still holding object references.
enum StoredObject: Sendable {
    case value(PropertyList)
    case array([Int])
    case dictionary(keys: [Int], values: [Int])
}

typealias PlistParser<A> = ByteParser<A, PropertyListDecodingError>

enum BinaryPropertyListReader {
    static let magic = Array("bplist00".utf8)
    static let trailerSize = 32

    /// Accepts the bytes when they start with `bplist00` and can hold a trailer.
    static let signature = Convert<[UInt8], [UInt8], PropertyListDecodingError> { bytes in
        bytes.count >= magic.count + trailerSize && Array(bytes.prefix(magic.count)) == magic
            ? .success(bytes)
            : .failure(.notBinaryPropertyList)
    }

    /// Reads the trailer and the offset table: where every object starts.
    static let document = Convert<[UInt8], Document, PropertyListDecodingError> { bytes in
        trailer(bytes).flatMap { trailer in
            offsets(bytes, trailer).map { Document(bytes: bytes, trailer: trailer, offsets: $0) }
        }
    }

    /// Resolves the top object and everything it references.
    static let root = Convert<Document, PropertyList, PropertyListDecodingError> { document in
        resolve(document.trailer.topObject, in: document, path: [])
    }

    static func unsigned(size: Int) -> BinaryParser<Int> {
        BinaryParser<[UInt8]>.bytes(count: size).map { $0.reduce(0) { $0 << 8 | Int($1) } }
    }

    static func trailer(_ bytes: [UInt8]) -> Result<BinaryPropertyListTrailer, PropertyListDecodingError> {
        let word = BinaryParser<UInt64>.integer(.big).map { Int(clamping: $0) }
        let fields = BinaryParser<Void>.skip(6)
            *> (curry(BinaryPropertyListTrailer.init)
                <£> BinaryParser<UInt8>.byte.map(Int.init)
                <*> BinaryParser<UInt8>.byte.map(Int.init)
                <*> word
                <*> word
                <*> word)
        return fields.parseAll(bytes.suffix(trailerSize))
            .mapError(PropertyListDecodingError.binary)
            .flatMap { trailer in valid(trailer, size: bytes.count) ? .success(trailer) : .failure(.invalidTrailer) }
    }

    static func valid(_ trailer: BinaryPropertyListTrailer, size: Int) -> Bool {
        let objectArea = size - trailerSize
        return (1...8).contains(trailer.offsetSize)
            && (1...8).contains(trailer.referenceSize)
            && trailer.objectCount >= 1
            && trailer.topObject < trailer.objectCount
            && trailer.offsetTableOffset >= magic.count
            && trailer.objectCount <= (objectArea - trailer.offsetTableOffset) / trailer.offsetSize
    }

    static func offsets(_ bytes: [UInt8], _ trailer: BinaryPropertyListTrailer) -> Result<[Int], PropertyListDecodingError> {
        let table = bytes[trailer.offsetTableOffset ..< trailer.offsetTableOffset + trailer.objectCount * trailer.offsetSize]
        return ByteParsers.count(trailer.objectCount, unsigned(size: trailer.offsetSize))
            .parse(table)
            .map(\.value)
            .mapError(PropertyListDecodingError.binary)
            .flatMap { offsets in
                offsets.firstIndex { !(magic.count ..< trailer.offsetTableOffset).contains($0) }
                    .map { .failure(.invalidOffset(object: $0)) }
                    ?? .success(offsets)
            }
    }

    struct Document: Sendable {
        let bytes: [UInt8]
        let trailer: BinaryPropertyListTrailer
        let offsets: [Int]
    }

    /// The object at `index` with every reference resolved; `path` is the chain of containers
    /// being resolved, to catch cycles.
    static func resolve(_ index: Int, in document: Document, path: [Int]) -> Result<PropertyList, PropertyListDecodingError> {
        guard document.offsets.indices.contains(index) else { return .failure(.invalidReference(index)) }
        guard !path.contains(index) else { return .failure(.cycle(object: index)) }
        guard path.count <= BinaryPropertyListCodec.maximumDepth else { return .failure(.tooDeep) }
        let region = document.bytes[document.offsets[index] ..< document.trailer.offsetTableOffset]
        return object(referenceSize: document.trailer.referenceSize).parse(region).map(\.value).flatMap { stored in
            switch stored {
            case let .value(value):
                .success(value)
            case let .array(references):
                children(references, in: document, path: path + [index]).map(PropertyList.array)
            case let .dictionary(keys, values):
                children(keys, in: document, path: path + [index]).flatMap { keys in
                    strings(keys, object: index).flatMap { names in
                        children(values, in: document, path: path + [index]).map { values in
                            .dictionary(Dictionary(zip(names, values), uniquingKeysWith: { _, last in last }))
                        }
                    }
                }
            }
        }
    }

    static func children(_ references: [Int], in document: Document, path: [Int]) -> Result<[PropertyList], PropertyListDecodingError> {
        references.reduce(.success([])) { result, reference in
            result.flatMap { values in resolve(reference, in: document, path: path).map { values + [$0] } }
        }
    }

    static func strings(_ keys: [PropertyList], object: Int) -> Result<[String], PropertyListDecodingError> {
        let names = keys.compactMap(PropertyList.prism.string.preview)
        return names.count == keys.count ? .success(names) : .failure(.nonStringKey(object: object))
    }

    // MARK: Objects

    static func object(referenceSize: Int) -> PlistParser<StoredObject> {
        PlistParser<Int>.offset >>- { offset in
            BinaryParser<UInt8>.byte.embed(PropertyListDecodingError.prism.binary) >>- { marker in
                body(marker: marker, offset: offset, referenceSize: referenceSize)
            }
        }
    }

    static func body(marker: UInt8, offset: Int, referenceSize: Int) -> PlistParser<StoredObject> {
        let info = Int(marker & 0x0F)
        let references: @Sendable (Int) -> PlistParser<[Int]> = { count in
            ByteParsers.count(count, unsigned(size: referenceSize)).embed(PropertyListDecodingError.prism.binary)
        }
        return switch marker >> 4 {
        case 0x4: count(info) >>- { lifted(BinaryParser<[UInt8]>.bytes(count: $0).map(PropertyList.data)) }
        case 0x5: count(info) >>- { ascii(count: $0, offset: offset) }
        case 0x6: count(info) >>- { utf16(count: $0, offset: offset) }
        case 0xA: count(info) >>- { references($0).map(StoredObject.array) }
        case 0xD: count(info) >>- { dictionary(references($0)) }
        default: scalar(marker: marker, info: info).map(lifted) ?? .fail(.unsupportedObject(marker: marker, offset: offset))
        }
    }

    static func lifted(_ parser: BinaryParser<PropertyList>) -> PlistParser<StoredObject> {
        parser.map(StoredObject.value).embed(PropertyListDecodingError.prism.binary)
    }

    /// A fixed-size object's parser, or `nil` for a marker this codec doesn't read.
    static func scalar(marker: UInt8, info: Int) -> BinaryParser<PropertyList>? {
        switch marker >> 4 {
        case 0x0 where marker == 0x08: .pure(.boolean(false))
        case 0x0 where marker == 0x09: .pure(.boolean(true))
        case 0x1 where info <= 3: integer(sizeExponent: info).map(PropertyList.integer)
        case 0x2 where info == 2 || info == 3: real(sizeExponent: info).map(PropertyList.real)
        case 0x3 where info == 3: real(sizeExponent: 3).map { .date(secondsSinceReferenceDate: $0) }
        case 0x8 where info <= 7: BinaryParser<[UInt8]>.bytes(count: info + 1).map(uid)
        default: nil
        }
    }

    static func uid(_ bytes: [UInt8]) -> PropertyList {
        .uid(bytes.reduce(UInt64.zero) { $0 << 8 | UInt64($1) })
    }

    static func dictionary(_ references: PlistParser<[Int]>) -> PlistParser<StoredObject> {
        curry { keys, values in StoredObject.dictionary(keys: keys, values: values) } <£> references <*> references
    }

    /// An integer object's value: 1, 2 or 4 bytes unsigned, 8 bytes signed.
    static func integer(sizeExponent: Int) -> BinaryParser<Int64> {
        switch sizeExponent {
        case 0: BinaryParser<UInt8>.integer(.big).map(Int64.init)
        case 1: BinaryParser<UInt16>.integer(.big).map(Int64.init)
        case 2: BinaryParser<UInt32>.integer(.big).map(Int64.init)
        default: BinaryParser<UInt64>.integer(.big).map { Int64(bitPattern: $0) }
        }
    }

    static func real(sizeExponent: Int) -> BinaryParser<Double> {
        sizeExponent == 2
            ? BinaryParser<UInt32>.integer(.big).map { Double(Float(bitPattern: $0)) }
            : BinaryParser<UInt64>.integer(.big).map(Double.init(bitPattern:))
    }

    /// A length: the marker's low nibble, or the integer object after it when that is `0xF`.
    static func count(_ info: Int) -> PlistParser<Int> {
        guard info == 0x0F else { return .pure(info) }
        return PlistParser<Int>.offset >>- { offset in
            BinaryParser<UInt8>.byte.embed(PropertyListDecodingError.prism.binary) >>- { marker in
                marker >> 4 == 0x1 && marker & 0x0F <= 3
                    ? integer(sizeExponent: Int(marker & 0x0F)).embed(PropertyListDecodingError.prism.binary) >>- { value in
                        value >= 0 ? .pure(Int(value)) : .fail(.unsupportedObject(marker: marker, offset: offset))
                    }
                    : .fail(.unsupportedObject(marker: marker, offset: offset))
            }
        }
    }

    static func ascii(count: Int, offset: Int) -> PlistParser<StoredObject> {
        BinaryParser<[UInt8]>.bytes(count: count).embed(PropertyListDecodingError.prism.binary) >>- { bytes in
            bytes.allSatisfy { $0 < 0x80 }
                ? .pure(.value(.string(String(bytes.map { Character(Unicode.Scalar($0)) }))))
                : .fail(.invalidString(offset: offset))
        }
    }

    static func utf16(count: Int, offset: Int) -> PlistParser<StoredObject> {
        ByteParsers.count(count, BinaryParser<UInt16>.integer(.big)).embed(PropertyListDecodingError.prism.binary) >>- { units in
            var scalars = String.UnicodeScalarView()
            let failed = transcode(units.makeIterator(), from: UTF16.self, to: UTF32.self, stoppingOnError: true) { code in
                Unicode.Scalar(code).map { scalars.append($0) }
            }
            return failed ? .fail(.invalidString(offset: offset)) : .pure(.value(.string(String(scalars))))
        }
    }
}
