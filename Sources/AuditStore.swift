// AuditStore: the profile list's file as a store of its own, off the main thread. Nothing in the app uses it yet.
//
// - AuditJSONValue: any JSON, kept exactly (a number's own text too), so what this version doesn't know survives a rewrite.
// - AuditStoreDocument, AuditStoreRecord: the file and one profile in it. Both keep the JSON they came from and read the known fields
//   out of it, so a field nobody changed goes back as it was: absent, of another type, or a word a later version added.
// - mergeThreeWay: only what the caller changed goes onto what the file holds now.
// - AuditFileStore: reads without writing anything, decodes only a file that changed, and writes under a lock or not at all.
//
// Foundation and Darwin only: Checks/tools/audit_store_check.swift compiles this file alone, in the Swift 6 mode.

import Darwin
import Foundation

// MARK: - Errors

enum AuditStoreError: Error, Equatable, CustomStringConvertible {
    /// The file, its lock file or their folder is a symbolic link.
    case symlinkRefused(String)
    case notRegularFile(String)
    /// Someone else held the lock all the while. Nothing was written.
    case lockTimeout(TimeInterval)
    case fileTooLarge(Int)
    /// Not JSON, or not a profile list.
    case malformed(String)
    case futureSchemaVersion(found: Int, supported: Int)
    /// Something that doesn't take the lock wrote the file meanwhile. Nothing was written: read again and try again.
    case changedMeanwhile
    case io(String, Int32)

    var description: String {
        switch self {
        case .symlinkRefused(let name): return "\(name) is a symbolic link"
        case .notRegularFile(let name): return "\(name) isn't a plain file"
        case .lockTimeout(let seconds): return "the lock wasn't free within \(seconds) s"
        case .fileTooLarge(let size): return "too large (\(size) bytes)"
        case .malformed(let why): return "can't be read: \(why)"
        case .futureSchemaVersion(let found, let supported): return "written by a later version (schema \(found), this one knows \(supported))"
        case .changedMeanwhile: return "the file changed meanwhile"
        case .io(let what, let code): return "\(what): \(String(cString: strerror(code)))"
        }
    }
}

// MARK: - Lossless JSON

/// Any JSON value. `init(parsing:)` and `serialized()` lose nothing: 1 stays 1, 1.0 stays 1.0, and a number that neither Int nor Double
/// writes back the same (a 64-bit unsigned one, 1.50, 1e400) keeps its text.
///
/// Codable is there for use inside other Codable types. It goes through the coder's own numbers, and Foundation's JSON coder writes and reads
/// 1.0 as 1, so the store itself never uses it.
enum AuditJSONValue: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    /// A number kept as its text, because `int` or `double` would write it differently.
    case numberText(String)
    case string(String)
    case array([AuditJSONValue])
    case object([String: AuditJSONValue])

    /// How deep values may nest, read or written: the parser is recursive, and the store runs on a small stack.
    static let maxDepth = 128

    init(parsing data: Data) throws {
        var parser = Parser(data)
        self = try parser.document()
    }

    /// The value a JSON number's text stands for, or nil when the text isn't one.
    static func number(_ text: String) -> AuditJSONValue? {
        var parser = Parser(Data(text.utf8))
        guard let value = try? parser.document() else { return nil }
        switch value {
        case .int, .double, .numberText: return value
        default: return nil
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let i = try? c.decode(Int.self) { self = .int(i) }
        else if let u = try? c.decode(UInt64.self) { self = .numberText(String(u)) }
        else if let x = try? c.decode(Double.self) { self = .double(x) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([AuditJSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: AuditJSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .int(let i): try c.encode(i)
        case .double(let x): try c.encode(x)
        case .numberText(let text):
            if let u = UInt64(text) { try c.encode(u) }
            else if let x = Double(text), x.isFinite { try c.encode(x) }
            else { throw EncodingError.invalidValue(text, .init(codingPath: c.codingPath, debugDescription: "no number this coder can write")) }
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }

    var boolValue: Bool? { if case .bool(let b) = self { return b }; return nil }
    var stringValue: String? { if case .string(let s) = self { return s }; return nil }
    var objectValue: [String: AuditJSONValue]? { if case .object(let o) = self { return o }; return nil }
    var arrayValue: [AuditJSONValue]? { if case .array(let a) = self { return a }; return nil }
    /// A whole number, also one written as 5.0 or 1e1; never a boolean. It is the number the file's text says, to the last digit: nil for a
    /// fraction, and for one past Int.
    var intValue: Int? {
        switch self {
        case .int(let i): return i
        // (by its text, which is what the file has: past 2^53 a double may stand for a neighbour of the number written)
        case .double(let x): return AuditJSONValue.wholeNumber("\(x)")
        case .numberText(let text): return AuditJSONValue.wholeNumber(text)
        default: return nil
        }
    }

    /// The Int a JSON number's text stands for, worked out on its digits alone.
    private static func wholeNumber(_ text: String) -> Int? {
        guard number(text) != nil else { return nil }
        let zero = UInt8(ascii: "0"), minus = UInt8(ascii: "-")
        let parts = text.utf8.split(maxSplits: 1) { $0 == UInt8(ascii: "e") || $0 == UInt8(ascii: "E") }
        let negative = parts[0].first == minus
        let halves = (negative ? parts[0].dropFirst() : parts[0]).split(separator: UInt8(ascii: "."))
        let fractionDigits = halves.count == 2 ? halves[1].count : 0

        var digits = halves.flatMap { Array($0) }.drop { $0 == zero }
        guard !digits.isEmpty else { return 0 }   // (whatever its exponent)
        var shift = -fractionDigits
        while digits.last == zero { digits.removeLast(); shift += 1 }
        if parts.count == 2 {
            // (an exponent this far out makes a fraction or an overflow of any text that fits in memory)
            guard let exponent = Int(String(decoding: parts[1], as: UTF8.self)), exponent.magnitude < 1 << 62 else { return nil }
            shift += exponent
        }
        // The last digit isn't 0 now, so a negative shift leaves a fraction. Int.max has 19 digits.
        guard shift >= 0, shift <= 19, digits.count + shift <= 19 else { return nil }
        return Int((negative ? "-" : "") + String(decoding: digits, as: UTF8.self) + String(repeating: "0", count: shift))
    }

    /// The value as JSON text, keys sorted and indented as the app's other files are.
    func serialized() throws -> Data {
        var out: [UInt8] = []
        try write(to: &out, depth: 0)
        out.append(UInt8(ascii: "\n"))
        return Data(out)
    }

    private func write(to out: inout [UInt8], depth: Int) throws {
        func newline(_ level: Int) {
            out.append(UInt8(ascii: "\n"))
            out.append(contentsOf: repeatElement(UInt8(ascii: " "), count: level * 2))
        }
        switch self {
        case .null: out.append(contentsOf: "null".utf8)
        case .bool(let b): out.append(contentsOf: (b ? "true" : "false").utf8)
        case .int(let i): out.append(contentsOf: String(i).utf8)
        case .double(let x):
            guard x.isFinite else { throw AuditStoreError.malformed("JSON has no number for \(x)") }
            out.append(contentsOf: "\(x)".utf8)
        case .numberText(let text):
            // (only text that reads back as this same value: anything else would make the file say something else, or no JSON at all)
            guard AuditJSONValue.number(text) == self else { throw AuditStoreError.malformed("not a number's text") }
            out.append(contentsOf: text.utf8)
        case .string(let s): AuditJSONValue.write(s, to: &out)
        case .array(let items):
            guard depth < AuditJSONValue.maxDepth else { throw AuditStoreError.malformed("nested too deep") }
            out.append(UInt8(ascii: "["))
            for (i, item) in items.enumerated() {
                if i > 0 { out.append(UInt8(ascii: ",")) }
                newline(depth + 1)
                try item.write(to: &out, depth: depth + 1)
            }
            if !items.isEmpty { newline(depth) }
            out.append(UInt8(ascii: "]"))
        case .object(let fields):
            guard depth < AuditJSONValue.maxDepth else { throw AuditStoreError.malformed("nested too deep") }
            out.append(UInt8(ascii: "{"))
            for (i, field) in fields.sorted(by: { $0.key < $1.key }).enumerated() {
                if i > 0 { out.append(UInt8(ascii: ",")) }
                newline(depth + 1)
                AuditJSONValue.write(field.key, to: &out)
                out.append(contentsOf: " : ".utf8)
                try field.value.write(to: &out, depth: depth + 1)
            }
            if !fields.isEmpty { newline(depth) }
            out.append(UInt8(ascii: "}"))
        }
    }

    private static func write(_ text: String, to out: inout [UInt8]) {
        let hex = Array("0123456789abcdef".utf8)
        out.append(UInt8(ascii: "\""))
        for byte in text.utf8 {
            switch byte {
            case UInt8(ascii: "\""), UInt8(ascii: "\\"): out.append(UInt8(ascii: "\\")); out.append(byte)
            case 0x0A: out.append(contentsOf: "\\n".utf8)
            case 0x0D: out.append(contentsOf: "\\r".utf8)
            case 0x09: out.append(contentsOf: "\\t".utf8)
            case 0..<0x20:
                out.append(contentsOf: "\\u00".utf8)
                out.append(hex[Int(byte >> 4)])
                out.append(hex[Int(byte & 15)])
            default: out.append(byte)
            }
        }
        out.append(UInt8(ascii: "\""))
    }
}

extension AuditJSONValue {
    /// Reads strict JSON. What it couldn't keep is an error, never a guess: a key given twice, half a surrogate pair, text that isn't UTF-8.
    private struct Parser {
        private let bytes: [UInt8]
        private var at = 0

        init(_ data: Data) { bytes = [UInt8](data) }

        mutating func document() throws -> AuditJSONValue {
            guard String(bytes: bytes, encoding: .utf8) != nil else { throw AuditStoreError.malformed("not UTF-8") }
            let value = try self.value(depth: 0)
            skipSpace()
            guard at == bytes.count else { throw wrong("text after the value") }
            return value
        }

        private func wrong(_ what: String) -> AuditStoreError { .malformed("\(what) at byte \(at)") }
        private var next: UInt8? { at < bytes.count ? bytes[at] : nil }

        private mutating func skipSpace() {
            while let b = next, b == 0x20 || b == 0x0A || b == 0x0D || b == 0x09 { at += 1 }
        }

        private mutating func take(_ character: Unicode.Scalar) -> Bool {
            guard next == UInt8(ascii: character) else { return false }
            at += 1
            return true
        }

        private mutating func word(_ word: StaticString, _ value: AuditJSONValue) throws -> AuditJSONValue {
            let end = at + word.utf8CodeUnitCount
            guard end <= bytes.count, bytes[at..<end].elementsEqual(word.description.utf8) else { throw wrong("an unknown word") }
            at = end
            return value
        }

        private mutating func value(depth: Int) throws -> AuditJSONValue {
            skipSpace()
            switch next {
            case UInt8(ascii: "{"): return try object(depth: depth)
            case UInt8(ascii: "["): return try array(depth: depth)
            case UInt8(ascii: "\""): return .string(try string())
            case UInt8(ascii: "t"): return try word("true", .bool(true))
            case UInt8(ascii: "f"): return try word("false", .bool(false))
            case UInt8(ascii: "n"): return try word("null", .null)
            case nil: throw wrong("the text ends too early")
            default: return try number()
            }
        }

        private mutating func object(depth: Int) throws -> AuditJSONValue {
            guard depth < AuditJSONValue.maxDepth else { throw wrong("nested too deep") }
            at += 1
            var fields: [String: AuditJSONValue] = [:]
            skipSpace()
            if take("}") { return .object(fields) }
            while true {
                skipSpace()
                guard next == UInt8(ascii: "\"") else { throw wrong("no key") }
                let key = try string()
                skipSpace()
                guard take(":") else { throw wrong("no colon") }
                guard fields.updateValue(try value(depth: depth + 1), forKey: key) == nil else { throw wrong("a key given twice") }
                skipSpace()
                if take("}") { return .object(fields) }
                guard take(",") else { throw wrong("no comma") }
            }
        }

        private mutating func array(depth: Int) throws -> AuditJSONValue {
            guard depth < AuditJSONValue.maxDepth else { throw wrong("nested too deep") }
            at += 1
            var items: [AuditJSONValue] = []
            skipSpace()
            if take("]") { return .array(items) }
            while true {
                items.append(try value(depth: depth + 1))
                skipSpace()
                if take("]") { return .array(items) }
                guard take(",") else { throw wrong("no comma") }
            }
        }

        private mutating func digits() throws {
            let start = at
            while let b = next, (0x30...0x39).contains(b) { at += 1 }
            guard at > start else { throw wrong("no digit") }
        }

        private mutating func number() throws -> AuditJSONValue {
            let start = at
            _ = take("-")
            if !take("0") { try digits() }
            if take(".") { try digits() }
            if take("e") || take("E") {
                if !take("+") { _ = take("-") }
                try digits()
            }
            let text = String(decoding: bytes[start..<at], as: UTF8.self)
            if let i = Int(text), String(i) == text { return .int(i) }
            if let x = Double(text), x.isFinite, "\(x)" == text { return .double(x) }
            return .numberText(text)
        }

        private mutating func string() throws -> String {
            at += 1
            var text: [UInt8] = []
            while let b = next {
                at += 1
                switch b {
                case UInt8(ascii: "\""): return String(decoding: text, as: UTF8.self)
                case UInt8(ascii: "\\"): try escape(into: &text)
                case 0..<0x20: throw wrong("a control character in a string")
                default: text.append(b)
                }
            }
            throw wrong("a string without its end")
        }

        private mutating func escape(into text: inout [UInt8]) throws {
            guard let b = next else { throw wrong("a string without its end") }
            at += 1
            switch b {
            case UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "/"): text.append(b)
            case UInt8(ascii: "b"): text.append(0x08)
            case UInt8(ascii: "f"): text.append(0x0C)
            case UInt8(ascii: "n"): text.append(0x0A)
            case UInt8(ascii: "r"): text.append(0x0D)
            case UInt8(ascii: "t"): text.append(0x09)
            case UInt8(ascii: "u"):
                var code = try hex4()
                if (0xD800..<0xDC00).contains(code) {
                    guard take("\\"), take("u") else { throw wrong("half a surrogate pair") }
                    let low = try hex4()
                    guard (0xDC00..<0xE000).contains(low) else { throw wrong("half a surrogate pair") }
                    code = 0x10000 + (code - 0xD800) << 10 + (low - 0xDC00)
                }
                guard let scalar = Unicode.Scalar(code) else { throw wrong("half a surrogate pair") }
                text.append(contentsOf: String(Character(scalar)).utf8)
            default: throw wrong("an unknown escape")
            }
        }

        private mutating func hex4() throws -> UInt32 {
            var code: UInt32 = 0
            for _ in 0..<4 {
                guard let b = next, let digit = Character(Unicode.Scalar(b)).hexDigitValue else { throw wrong("a bad \\u escape") }
                code = code << 4 + UInt32(digit)
                at += 1
            }
            return code
        }
    }
}

// MARK: - One profile

/// Which Claude window a record stands for. A word this version doesn't know reads as `standard`; the file keeps it.
enum AuditRecordMode: String, CaseIterable, Sendable {
    case standard, separate
}

/// One entry of `accounts`: its JSON, and the fields this version knows read out of it.
///
/// A field that is absent, or holds something of another type, reads as its default and stays in the file as it is. Giving a field the value
/// it already reads as changes nothing, so a form that hands back every field it showed changes only those the person changed.
struct AuditStoreRecord: Equatable, Identifiable, Sendable {
    enum Field: String, CaseIterable, Sendable {
        case id, name, accent, enabled, pollMinutes, iconHidden, showFable, seatEmail, plan, mode
        static let names = Set(allCases.map(\.rawValue))
    }

    let id: String
    /// Every field but the id, as the file has it.
    fileprivate(set) var fields: [String: AuditJSONValue]

    fileprivate init(id: String, fields: [String: AuditJSONValue]) { self.id = id; self.fields = fields }

    /// A new record. What is left out stays out of the file and reads as its default.
    init(id: String, name: String, accent: String? = nil, enabled: Bool? = nil, pollMinutes: Int? = nil, iconHidden: Bool? = nil,
         showFable: Bool? = nil, seatEmail: String? = nil, plan: String? = nil, mode: AuditRecordMode? = nil,
         unknownFields: [String: AuditJSONValue] = [:]) {
        self.id = id
        fields = unknownFields.filter { !Field.names.contains($0.key) }
        put(.name, .string(name))
        put(.accent, accent.map(AuditJSONValue.string))
        put(.enabled, enabled.map(AuditJSONValue.bool))
        put(.pollMinutes, pollMinutes.map(AuditJSONValue.int))
        put(.iconHidden, iconHidden.map(AuditJSONValue.bool))
        put(.showFable, showFable.map(AuditJSONValue.bool))
        put(.seatEmail, seatEmail.map(AuditJSONValue.string))
        put(.plan, plan.map(AuditJSONValue.string))
        put(.mode, mode.map { .string($0.rawValue) })
    }

    init(json: AuditJSONValue) throws {
        guard var all = json.objectValue else { throw AuditStoreError.malformed("an account that isn't an object") }
        guard let id = all.removeValue(forKey: Field.id.rawValue)?.stringValue, !id.isEmpty else {
            throw AuditStoreError.malformed("an account without an id")
        }
        self.init(id: id, fields: all)
    }

    var json: AuditJSONValue {
        var all = fields
        all[Field.id.rawValue] = .string(id)
        return .object(all)
    }

    private func value(_ field: Field) -> AuditJSONValue? { fields[field.rawValue] }
    private mutating func put(_ field: Field, _ value: AuditJSONValue?) { fields[field.rawValue] = value }

    var name: String {
        get { value(.name)?.stringValue ?? "" }
        set { if newValue != name { put(.name, .string(newValue)) } }
    }
    var accent: String? {
        get { value(.accent)?.stringValue }
        set { if newValue != accent { put(.accent, newValue.map(AuditJSONValue.string)) } }
    }
    var enabled: Bool {
        get { value(.enabled)?.boolValue ?? true }
        set { if newValue != enabled { put(.enabled, .bool(newValue)) } }
    }
    /// As the file has it: whoever polls by it applies the bounds.
    var pollMinutes: Int {
        get { value(.pollMinutes)?.intValue ?? 5 }
        set { if newValue != pollMinutes { put(.pollMinutes, .int(newValue)) } }
    }
    var iconHidden: Bool {
        get { value(.iconHidden)?.boolValue ?? false }
        set { if newValue != iconHidden { put(.iconHidden, .bool(newValue)) } }
    }
    var showFable: Bool {
        get { value(.showFable)?.boolValue ?? true }
        set { if newValue != showFable { put(.showFable, .bool(newValue)) } }
    }
    var seatEmail: String? {
        get { value(.seatEmail)?.stringValue }
        set { if newValue != seatEmail { put(.seatEmail, newValue.map(AuditJSONValue.string)) } }
    }
    var plan: String? {
        get { value(.plan)?.stringValue }
        set { if newValue != plan { put(.plan, newValue.map(AuditJSONValue.string)) } }
    }
    var mode: AuditRecordMode {
        get { modeText.flatMap(AuditRecordMode.init(rawValue:)) ?? .standard }
        set { if newValue != mode { put(.mode, .string(newValue.rawValue)) } }
    }
    /// The mode's word in the file, known or not. Set it to replace an unknown word by the default one, which `mode` leaves alone.
    var modeText: String? {
        get { value(.mode)?.stringValue }
        set { if newValue != modeText { put(.mode, newValue.map(AuditJSONValue.string)) } }
    }

    /// The fields this version has no name for. A known field's name in a new value is left out: it has its own property.
    var unknownFields: [String: AuditJSONValue] {
        get { fields.filter { !Field.names.contains($0.key) } }
        set {
            fields = fields.filter { Field.names.contains($0.key) }
                .merging(newValue.filter { !Field.names.contains($0.key) }) { known, _ in known }
        }
    }
}

// MARK: - The file

/// The whole file: a schema version, the accounts in their order, and whatever else stands at the top.
///
/// An account that isn't an object, has no id, or has another's id is an error for the whole file: a merge knows an account by its id, so
/// such a file is left as it is.
struct AuditStoreDocument: Equatable, Sendable {
    static let supportedSchemaVersion = 1
    private static let versionKey = "schemaVersion", accountsKey = "accounts"

    var accounts: [AuditStoreRecord]
    /// Everything at the top but the accounts, as the file has it.
    private var top: [String: AuditJSONValue]

    init(accounts: [AuditStoreRecord] = [], unknownTopLevel: [String: AuditJSONValue] = [:]) {
        self.accounts = accounts
        top = [:]
        self.unknownTopLevel = unknownTopLevel
    }

    init(parsing data: Data) throws {
        guard var all = try AuditJSONValue(parsing: data).objectValue else { throw AuditStoreError.malformed("not an object") }
        if let accounts = all.removeValue(forKey: Self.accountsKey) {
            guard let items = accounts.arrayValue else { throw AuditStoreError.malformed("accounts isn't a list") }
            self.accounts = try items.map(AuditStoreRecord.init(json:))
        } else {
            accounts = []
        }
        if let version = all[Self.versionKey] {
            guard version.intValue != nil else { throw AuditStoreError.malformed("no schema version this could be") }
        }
        top = all
        try validate()
    }

    func serialized() throws -> Data {
        try validate()
        var all = top
        all[Self.accountsKey] = .array(accounts.map(\.json))
        return try AuditJSONValue.object(all).serialized()
    }

    func validate() throws {
        guard schemaVersion >= 1 else { throw AuditStoreError.malformed("no schema version this could be") }
        var seen = Set<String>()
        for account in accounts {
            guard !account.id.isEmpty else { throw AuditStoreError.malformed("an account without an id") }
            guard seen.insert(account.id).inserted else { throw AuditStoreError.malformed("two accounts with one id") }
        }
    }

    /// 1 when the file doesn't say; it is written only when it was there or was changed.
    var schemaVersion: Int {
        get { top[Self.versionKey]?.intValue ?? 1 }
        set { if newValue != schemaVersion { top[Self.versionKey] = .int(newValue) } }
    }

    /// What stands at the top that this version has no name for. `accounts` and `schemaVersion` in a new value are left out.
    var unknownTopLevel: [String: AuditJSONValue] {
        get { top.filter { $0.key != Self.versionKey } }
        set {
            let version = top[Self.versionKey]
            top = newValue.filter { $0.key != Self.accountsKey }
            top[Self.versionKey] = version
        }
    }

    subscript(id id: String) ->AuditStoreRecord? { accounts.first { $0.id == id } }

    // MARK: Three-way merge

    /// `disk` with what `local` changed since `base`, and nothing else of `local`'s.
    ///
    /// The unit is one key: at the top, or in one account (known or not; a nested value counts as a whole).
    /// - A key changed on one side only: that change. Changed on both: `local`'s. A key taken out is a change too.
    /// - An account added on either side stays; added on both with one id, its keys are merged as above.
    /// - An account removed on either side is gone, even when the other side changed it: an edit never brings a removed account back.
    /// - The order is `disk`'s, unless `local` moved accounts around: then it is `local`'s. An account only the other side has comes right
    ///   after the one it followed there, or first.
    static func mergeThreeWay(base: AuditStoreDocument, local: AuditStoreDocument, disk: AuditStoreDocument) -> AuditStoreDocument {
        let before = base.byID, mine = local.byID, theirs = disk.byID
        var merged: [String: AuditStoreRecord] = [:]
        for id in Set(mine.keys).union(theirs.keys) {
            switch (before[id], mine[id], theirs[id]) {
            case (let b, let l?, let d?):
                merged[id] = AuditStoreRecord(id: id, fields: mergeKeys(base: b?.fields ?? [:], local: l.fields, disk: d.fields))
            case (nil, let l?, nil): merged[id] = l
            case (nil, nil, let d?): merged[id] = d
            default: break
            }
        }

        let baseOrder = base.accounts.map(\.id).filter { mine[$0] != nil }
        let localOrder = local.accounts.map(\.id).filter { before[$0] != nil }
        let moved = baseOrder != localOrder
        let first = moved ? local : disk, second = moved ? disk : local
        var order = first.accounts.map(\.id).filter { merged[$0] != nil }
        var placed = Set(order)
        var previous: String?
        for id in second.accounts.map(\.id) where merged[id] != nil {
            if placed.insert(id).inserted {
                let place = previous.flatMap { order.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
                order.insert(id, at: place)
            }
            previous = id
        }

        var result = disk
        result.top = mergeKeys(base: base.top, local: local.top, disk: disk.top)
        result.accounts = order.compactMap { merged[$0] }
        return result
    }

    private var byID: [String: AuditStoreRecord] { Dictionary(accounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }) }

    private static func mergeKeys(base: [String: AuditJSONValue], local: [String: AuditJSONValue],
                                  disk: [String: AuditJSONValue]) -> [String: AuditJSONValue] {
        var merged = disk
        for key in Set(base.keys).union(local.keys) where base[key] != local[key] { merged[key] = local[key] }
        return merged
    }
}

// MARK: - The store

/// The file on the disk. An actor, so its reads and writes are never on the main thread.
///
/// A read opens the file and compares its identity, time and size with the copy in memory, and decodes only when they differ. It creates
/// nothing: no folder, no lock file. A change takes the lock (`accounts.lock` for `accounts.json`, the one the app's other writers take),
/// reads what the file holds now, and puts a whole new file in its place, or throws and leaves the file as it was.
///
/// Links are refused for the file, the lock file and the folder they are in, however the folder's path is spelled (`link/`, `link/.`,
/// `link/sub/..`); folders above that one may be links.
actor AuditFileStore {
    static let maxBytes = 4 * 1024 * 1024
    private static let lockPoll: Duration = .milliseconds(10)

    /// Which bytes a file holds, without reading them.
    private struct Generation: Equatable {
        let device: dev_t, inode: ino_t, seconds: Int, nanoseconds: Int, size: off_t
        init(_ st: stat) {
            device = st.st_dev; inode = st.st_ino
            seconds = st.st_mtimespec.tv_sec; nanoseconds = st.st_mtimespec.tv_nsec
            size = st.st_size
        }
    }

    nonisolated let fileURL: URL
    nonisolated let lockTimeout: TimeInterval
    private let folder: String, fileName: String, lockName: String
    private var cached: (generation: Generation, document: AuditStoreDocument)?
    /// How often the file's bytes were decoded, and how often the file was replaced (for the checks).
    private(set) var decodeCount = 0
    private(set) var writeCount = 0

    /// `lockTimeout` is how long a change waits for the lock, at most a minute.
    init(fileURL: URL, lockTimeout: TimeInterval = 5) {
        self.fileURL = fileURL
        self.lockTimeout = lockTimeout.isFinite ? min(max(lockTimeout, 0), 60) : 5
        folder = Self.plainPath(fileURL.deletingLastPathComponent().path)
        fileName = fileURL.lastPathComponent
        lockName = (fileName.hasSuffix(".json") ? String(fileName.dropLast(5)) : fileName) + ".lock"
    }

    /// `path` without empty, `.` and `..` parts and without a slash at its end, worked out on the text alone. O_NOFOLLOW and lstat look at a
    /// path's last part only: after `link/`, `link/.` or `link/sub/..` they would already be past the link.
    static func plainPath(_ path: String) -> String {
        let isAbsolute = path.utf8.first == UInt8(ascii: "/")
        var parts: [String] = []
        // (split by bytes, as the system does: a combining mark after a slash makes another Character of it)
        for part in path.utf8.split(separator: UInt8(ascii: "/")).map({ String(decoding: $0, as: UTF8.self) }) where part != "." {
            if part != ".." { parts.append(part) }
            else if let last = parts.last, last != ".." { parts.removeLast() }
            else if !isAbsolute { parts.append(part) }
        }
        let joined = parts.joined(separator: "/")
        return isAbsolute ? "/" + joined : joined.isEmpty ? "." : joined
    }

    /// What the file holds; an empty document when there is no file.
    func load() throws -> AuditStoreDocument {
        guard let dir = try openFolder(create: false) else { cached = nil; return AuditStoreDocument() }
        defer { _ = close(dir) }
        return try read(in: dir).document
    }

    /// Changes the file: `change` gets what it holds now, under the lock. Returns what it holds after. No difference, no write.
    @discardableResult
    func edit(_ change: @Sendable (inout AuditStoreDocument) throws -> Void) async throws -> AuditStoreDocument {
        try await transact { disk in
            var next = disk
            try change(&next)
            return next
        }
    }

    /// Puts onto the file only what `local` changed since `base` (AuditStoreDocument.mergeThreeWay). Returns what the file holds after.
    @discardableResult
    func patch(base: AuditStoreDocument, local: AuditStoreDocument) async throws -> AuditStoreDocument {
        try base.validate()
        try local.validate()
        return try await transact { AuditStoreDocument.mergeThreeWay(base: base, local: local, disk: $0) }
    }

    private func transact(_ change: @Sendable (AuditStoreDocument) throws -> AuditStoreDocument) async throws -> AuditStoreDocument {
        guard let dir = try openFolder(create: true) else { throw AuditStoreError.io("opening the folder", ENOENT) }
        defer { _ = close(dir) }
        let lock = try await takeLock(in: dir)
        defer { _ = flock(lock, LOCK_UN); _ = close(lock) }
        // Nothing below waits (no await), so no other call on this actor comes between the read and the write.
        let (disk, generation) = try read(in: dir)
        try Self.refuseFuture(disk)
        let next = try change(disk)
        guard next != disk else { return disk }
        try Self.refuseFuture(next)
        let data = try next.serialized()
        guard data.count <= Self.maxBytes else { throw AuditStoreError.fileTooLarge(data.count) }
        try replace(with: data, holding: next, over: generation, in: dir)
        return next
    }

    private static func refuseFuture(_ document: AuditStoreDocument) throws {
        let supported = AuditStoreDocument.supportedSchemaVersion
        guard document.schemaVersion <= supported else {
            throw AuditStoreError.futureSchemaVersion(found: document.schemaVersion, supported: supported)
        }
    }

    // MARK: Folder and lock

    /// The folder's descriptor, which everything else is opened from. nil: there is no folder (only without `create`).
    private func openFolder(create: Bool) throws -> Int32? {
        func attempt() -> Int32 { Self.retrying { open(folder, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC) } }
        var fd = attempt()
        if fd < 0, errno == ENOENT {
            guard create else { return nil }
            guard mkdir(folder, 0o700) == 0 || errno == EEXIST else { throw AuditStoreError.io("making the folder", errno) }
            fd = attempt()
        }
        guard fd < 0 else { return fd }
        let code = errno
        var st = stat()
        if lstat(folder, &st) == 0, Self.isKind(st, S_IFLNK) { throw AuditStoreError.symlinkRefused("the folder") }
        throw AuditStoreError.io("opening the folder", code)
    }

    /// Takes the lock or throws. The wait is a suspension, so it holds no thread, and reads go on meanwhile.
    private func takeLock(in dir: Int32) async throws -> Int32 {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(lockTimeout)
        var openAttempts = 0
        while true {
            let fd = openat(dir, lockName, O_CREAT | O_RDWR | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0o600 as mode_t)
            if fd < 0 {
                let code = errno
                if code == ELOOP { throw AuditStoreError.symlinkRefused(lockName) }
                if code == EISDIR { throw AuditStoreError.notRegularFile(lockName) }
                // (several makers of one new file at once: APFS answers some of them with these for a moment)
                openAttempts += 1
                guard [EINTR, ENOENT, EEXIST].contains(code), openAttempts < 10 else { throw AuditStoreError.io("opening \(lockName)", code) }
            } else {
                do {
                    if try tryLock(fd, in: dir) { return fd }
                } catch {
                    _ = close(fd)
                    throw error
                }
                _ = close(fd)
            }
            guard clock.now < deadline else { throw AuditStoreError.lockTimeout(lockTimeout) }
            try await Task.sleep(for: Self.lockPoll)
        }
    }

    /// Whether `fd` now holds the lock: also not when the lock file was replaced meanwhile, since others would lock the new one.
    private func tryLock(_ fd: Int32, in dir: Int32) throws -> Bool {
        var st = stat()
        guard fstat(fd, &st) == 0 else { throw AuditStoreError.io("reading \(lockName)", errno) }
        guard Self.isKind(st, S_IFREG) else { throw AuditStoreError.notRegularFile(lockName) }
        if st.st_mode & 0o777 != 0o600, fchmod(fd, 0o600) != 0 { throw AuditStoreError.io("protecting \(lockName)", errno) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            let code = errno
            guard code == EWOULDBLOCK || code == EINTR else { throw AuditStoreError.io("locking \(lockName)", code) }
            return false
        }
        var now = stat()
        return fstatat(dir, lockName, &now, AT_SYMLINK_NOFOLLOW) == 0 && now.st_dev == st.st_dev && now.st_ino == st.st_ino
    }

    // MARK: Reading

    private func read(in dir: Int32) throws -> (document: AuditStoreDocument, generation: Generation?) {
        // (O_NONBLOCK: a named pipe in the file's place is refused below, not waited for)
        let fd = Self.retrying { openat(dir, fileName, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC) }
        guard fd >= 0 else {
            let code = errno
            cached = nil
            if code == ENOENT { return (AuditStoreDocument(), nil) }
            if code == ELOOP { throw AuditStoreError.symlinkRefused(fileName) }
            throw AuditStoreError.io("opening \(fileName)", code)
        }
        defer { _ = close(fd) }
        // (more than once only when someone writes into the file in place while it is read)
        for _ in 0..<4 {
            let generation = try generation(of: fd)
            if let cached, cached.generation == generation { return (cached.document, generation) }
            cached = nil
            let data = try bytes(of: fd, expecting: Int(generation.size))
            guard data.count == Int(generation.size), try self.generation(of: fd) == generation else { continue }
            decodeCount += 1
            let document = try AuditStoreDocument(parsing: data)
            cached = (generation, document)
            return (document, generation)
        }
        throw AuditStoreError.changedMeanwhile
    }

    private func generation(of fd: Int32) throws -> Generation {
        var st = stat()
        guard fstat(fd, &st) == 0 else { throw AuditStoreError.io("reading \(fileName)", errno) }
        guard Self.isKind(st, S_IFREG) else { throw AuditStoreError.notRegularFile(fileName) }
        guard st.st_size <= off_t(Self.maxBytes) else { throw AuditStoreError.fileTooLarge(Int(st.st_size)) }
        return Generation(st)
    }

    /// The file's bytes: `size` of them and one more if there is one, so a file that grew shows.
    private func bytes(of fd: Int32, expecting size: Int) throws -> Data {
        var buffer = [UInt8](repeating: 0, count: size + 1)
        var count = 0
        while count < buffer.count {
            let n = buffer.withUnsafeMutableBytes { pread(fd, $0.baseAddress! + count, $0.count - count, off_t(count)) }
            if n == 0 { break }
            if n < 0 {
                if errno == EINTR { continue }
                throw AuditStoreError.io("reading \(fileName)", errno)
            }
            count += n
        }
        return Data(buffer[..<count])
    }

    // MARK: Writing

    /// A new file with `data` in the place of the one that was read (`old`; nil: there was none). Only ever called under the lock.
    private func replace(with data: Data, holding document: AuditStoreDocument, over old: Generation?, in dir: Int32) throws {
        let temp = ".\(fileName).\(UUID().uuidString).tmp"
        let fd = Self.retrying { openat(dir, temp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600 as mode_t) }
        guard fd >= 0 else { throw AuditStoreError.io("making a new \(fileName)", errno) }
        var isOpen = true, isTemp = true
        defer {
            if isOpen { _ = close(fd) }
            if isTemp { _ = unlinkat(dir, temp, 0) }
        }
        guard fchmod(fd, 0o600) == 0 else { throw AuditStoreError.io("protecting the new \(fileName)", errno) }
        try Self.writeAll(data, to: fd)
        try Self.flush(fd)
        // (taken from the new file itself: whatever stands at its name later is someone else's, and decoded then)
        let generation = try generation(of: fd)
        isOpen = false
        guard close(fd) == 0 || errno == EINTR else { throw AuditStoreError.io("closing the new \(fileName)", errno) }

        try expect(old, in: dir)
        guard renameat(dir, temp, dir, fileName) == 0 else { throw AuditStoreError.io("replacing \(fileName)", errno) }
        isTemp = false
        cached = (generation, document)
        writeCount += 1
        // The new file is in place by now. This error says only that a power cut could still bring the old one back.
        if Self.retrying({ fsync(dir) }) != 0, !Self.unsupported(errno) { throw AuditStoreError.io("flushing the folder", errno) }
    }

    /// Throws unless the file is still the one that was read: some writer may not take the lock.
    private func expect(_ old: Generation?, in dir: Int32) throws {
        var st = stat()
        guard fstatat(dir, fileName, &st, AT_SYMLINK_NOFOLLOW) == 0 else {
            guard errno == ENOENT else { throw AuditStoreError.io("reading \(fileName)", errno) }
            if old != nil { throw AuditStoreError.changedMeanwhile }
            return
        }
        if Self.isKind(st, S_IFLNK) { throw AuditStoreError.symlinkRefused(fileName) }
        guard Self.isKind(st, S_IFREG) else { throw AuditStoreError.notRegularFile(fileName) }
        guard Generation(st) == old else { throw AuditStoreError.changedMeanwhile }
    }

    private static func writeAll(_ data: Data, to fd: Int32) throws {
        try data.withUnsafeBytes { buffer in
            var done = 0
            while done < buffer.count {
                let n = Darwin.write(fd, buffer.baseAddress! + done, buffer.count - done)
                if n < 0, errno == EINTR { continue }
                guard n > 0 else { throw AuditStoreError.io("writing", n < 0 ? errno : EIO) }
                done += n
            }
        }
    }

    /// Down to the disk itself (F_FULLFSYNC), or as far as the file system can (fsync).
    private static func flush(_ fd: Int32) throws {
        if retrying({ fcntl(fd, F_FULLFSYNC) }) != -1 { return }
        guard unsupported(errno) else { throw AuditStoreError.io("flushing", errno) }
        guard retrying({ fsync(fd) }) == 0 else { throw AuditStoreError.io("flushing", errno) }
    }

    private static func unsupported(_ code: Int32) -> Bool { [ENOTSUP, EOPNOTSUPP, EINVAL, ENOTTY].contains(code) }

    private static func isKind(_ st: stat, _ kind: mode_t) -> Bool { st.st_mode & S_IFMT == kind }

    private static func retrying(_ call: () -> Int32) -> Int32 {
        while true {
            let result = call()
            if result != -1 || errno != EINTR { return result }
        }
    }
}
