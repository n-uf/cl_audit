// What the widget may know, and the one folder it may read: usage-n-uf/public-summaries/. The sandboxed widget has a read-only
// exception for that folder and nothing else (Widget/widget.entitlements), so the profiles file, the records, the backups and the
// transcripts beside it are closed to it. This file is the format and its reader, compiled into the widget and the app alike; the app and
// the agent write it (PublicSummariesWriter.swift), and nothing else does.
//
//   public-summaries/                 0700
//     capacity.json                   the Capacity widget's frames (CapacityWidgetWriter)
//     widget.json                     the widgets' look (WidgetLook)
//     surfaces/                       0700
//       index.json                    the enabled profiles' keys in their order, and whether every profile is disabled
//       p-<32 hex>.json               what may be shown of one enabled profile (Surface), named by its key
//
// A profile's key is made from its id and doesn't say it (PublicSummaries.surfaceKey(for:), the writer's): an id is made from the
// profile's name, which may be an address. No file here holds an address, a profile's id, a folder, an account's or an organisation's id, or
// a token, and no file's name does (but for capacity.json, whose names follow Show emails, as ever). Every file is 0600, written whole, and
// read under a cap and never through a link: anything else counts as not there.
//
// Foundation only: the widget compiles this file.

import Foundation

enum PublicSummaries {
    static let folderName = "public-summaries", surfacesName = "surfaces", indexName = "index.json"
    static let capacityName = "capacity.json", lookName = "widget.json"
    static let schemaVersion = 1
    /// The most of each file that is read, and the most profiles.
    static let maxIndex = 256 << 10, maxSurface = 64 << 10, maxLook = 16 << 10, maxProfiles = 500

    /// The folder, in cl_audit's own (`base`).
    static func folder(in base: URL) -> URL { base.appendingPathComponent(folderName, isDirectory: true) }

    /// surfaces/index.json.
    struct Index: Codable, Equatable {
        var schemaVersion = PublicSummaries.schemaVersion
        /// There are profiles, and every one is disabled.
        var allDisabled: Bool
        /// The enabled profiles' keys, in the profiles' order.
        var order: [String]
    }

    /// surfaces/p-<32 hex>.json: a profile's name and colour, and its numbers as far as they may show. Whose the numbers are was judged as it was
    /// written (the split, a stale or unconfirmed reading, an expired sign-in, an ended plan: PublicSummaries.surface(_:record:)). What only time
    /// changes (a reset that passes, numbers that get old) is the reader's to judge, from the times kept here.
    struct Surface: Codable, Equatable {
        var schemaVersion = PublicSummaries.schemaVersion
        /// The profile's key, never its id.
        var id: String
        /// The profile's name; "hidden address" for one that is an address or an account's id.
        var name: String
        var accent: String
        var pollMinutes: Int
        var showFable: Bool
        var updatedAt: Date?
        var plan: String?
        /// The plan has no 5-hour limit.
        var noFiveHour: Bool?
        /// The account's plan has ended.
        var ended: Bool?
        var fiveHour: Double?
        var fiveHourResets: Date?
        var weekly: Double?
        var weeklyResets: Date?
        /// Fable's own week, only when the profile shows it.
        var fable: Double?
        var fableResets: Date?

        init(id: String, name: String, accent: String, pollMinutes: Int, showFable: Bool) {
            self.id = id; self.name = name; self.accent = accent; self.pollMinutes = pollMinutes; self.showFable = showFable
        }

        /// Only numbers a view can draw, as the records' own reader has it (StatusCodec.drawable).
        func drawable(now: Date) -> Surface {
            func percent(_ p: Double?) -> Double? { p.flatMap { $0.isFinite && $0 >= 0 && $0 <= 1000 ? $0 : nil } }
            func time(_ d: Date?) -> Date? { d.flatMap { abs($0.timeIntervalSince(now)) < 100 * 365 * 86400 ? $0 : nil } }
            var s = self
            s.fiveHour = percent(fiveHour); s.weekly = percent(weekly); s.fable = percent(fable)
            s.fiveHourResets = time(fiveHourResets); s.weeklyResets = time(weeklyResets); s.fableResets = time(fableResets)
            s.updatedAt = time(updatedAt)
            return s
        }
    }

    // MARK: names

    /// A profile's key: "p-" and 32 of 0-9 and a-f, byte for byte. So a key is one plain component that never leads out of the folder, never
    /// is the index's name, and never is another key's to a disk that takes either case, or two spellings of an accent, for one name.
    static func validSurfaceKey(_ key: String) -> Bool {
        let bytes = Array(key.utf8)
        return bytes.count == 34 && bytes[0] == 0x70 && bytes[1] == 0x2D
            && bytes[2...].allSatisfy { (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }
    }

    /// The file of the profile with `key`, or nil when that is no key.
    static func surfaceName(_ key: String) -> String? { validSurfaceKey(key) ? "\(key).json" : nil }

    // MARK: reading

    /// The index in `folder` (public-summaries), or nil: not there, not ours, or of a version this build doesn't know.
    static func index(in folder: URL) -> Index? {
        guard let i: Index = decode([surfacesName, indexName], in: folder, max: maxIndex), i.schemaVersion == schemaVersion else { return nil }
        return i
    }

    /// The summary of the profile with `key`, or nil likewise.
    static func surface(_ key: String, in folder: URL, now: Date = Date()) -> Surface? {
        guard let name = surfaceName(key), let s: Surface = decode([surfacesName, name], in: folder, max: maxSurface),
              s.schemaVersion == schemaVersion, s.id == key else { return nil }
        return s.drawable(now: now)
    }

    private static func decode<T: Decodable>(_ path: [String], in folder: URL, max: Int) -> T? {
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .secondsSince1970
        return read(path, in: folder, max: max).flatMap { try? dec.decode(T.self, from: $0) }
    }

    /// The bytes of the file `path` leads to from `folder`: a regular file of at most `max` bytes, with no link at `folder`, at the file or on
    /// the way between them, and never waited for (a FIFO). nil otherwise.
    static func read(_ path: [String], in folder: URL, max: Int) -> Data? {
        guard let name = path.last else { return nil }
        var dir = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard dir >= 0 else { return nil }
        defer { close(dir) }
        for step in path.dropLast() {
            let next = openat(dir, step, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard next >= 0 else { return nil }
            close(dir)
            dir = next
        }
        let fd = openat(dir, name, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_size <= off_t(max) else { return nil }
        var out = Data(), buffer = [UInt8](repeating: 0, count: 64 << 10)
        while true {
            let n = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            if n < 0 && errno == EINTR { continue }
            guard n >= 0, out.count + n <= max else { return nil }
            if n == 0 { return out }
            out.append(contentsOf: buffer[0..<n])
        }
    }
}

/// widget.json: the look the widgets share, chosen in Settings ▸ General ▸ Widget. The widget draws by it (Widget/WidgetViews.swift).
struct WidgetLook: Codable, Equatable {
    enum Plate: String, Codable, CaseIterable, Identifiable {
        case system, std, black, silver
        var id: String { rawValue }
        var title: String { self == .system ? "System" : rawValue.capitalized }
    }
    enum Design: String, Codable, CaseIterable, Identifiable {
        case glow, rings, numbers, segments, pace
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
        var round: Bool { self == .rings || self == .numbers }
    }

    /// How Pace and Segments draw how much of a limit's window has gone ("Time gone"): the tick across the bar, or a thin bar
    /// above it. (The widget is its own build, so it has its own copy of the app's TimeGone; the same raw values.)
    enum TimeGone: String, Codable, CaseIterable, Identifiable {
        case mark, bar
        var id: String { rawValue }
        var title: String { self == .mark ? "Mark" : "Bar" }
    }

    var plate: Plate = .system
    var design: Design = .glow
    var timeGone: TimeGone = .mark
    /// The Time gone picker was used (`pickTimeGone`). A file that holds a Bar without this was written by a version that saved the
    /// default Bar whatever was picked: it reads as Mark, the default now, so only a Bar picked since stays Bar.
    var timeGoneChosen = false

    init(plate: Plate = .system, design: Design = .glow, timeGone: TimeGone = .mark, timeGoneChosen: Bool = false) {
        self.plate = plate; self.design = design; self.timeGone = timeGone; self.timeGoneChosen = timeGoneChosen
    }

    /// The picker's choice: the one place that records it.
    mutating func pickTimeGone(_ t: TimeGone) { timeGone = t; timeGoneChosen = true }

    private enum Keys: String, CodingKey { case plate, design, timeGone, timeGoneChosen }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        plate = (try? c.decodeIfPresent(Plate.self, forKey: .plate)) ?? .system
        design = (try? c.decodeIfPresent(Design.self, forKey: .design)) ?? .glow
        timeGoneChosen = (try? c.decodeIfPresent(Bool.self, forKey: .timeGoneChosen)) ?? false
        timeGone = timeGoneChosen ? (try? c.decodeIfPresent(TimeGone.self, forKey: .timeGone)) ?? .mark : .mark
    }
}
