// Disk images as the suites make, open and let go of them: every hdiutil call of a suite's goes through here, the app's own included.
//
// macOS mounts and lets go of an image through daemons that are busy now and then (often on a shared CI machine): hdiutil then fails with
// "Resource busy", or with no word at all, and the same call a second later works. Those failures, and only those, are tried again: seven
// tries at most, half a second to eight seconds apart. A refusal of the app's, a wrong password or a full disk is what it is at once.
//
// The app detaches an image with one try and one forced one. In a suite the app's way out is `Images.detach` instead (put in place by the
// first image a suite makes or opens), so a busy moment leaves no image attached. What a program that was stopped leaves is
// Checks/run.sh's to let go of (support/images.sh).
import Foundation
@testable import UsageDockChecks

enum Images {
    /// The waits between tries, in seconds.
    nonisolated(unsafe) static var waits: [Double] = [0.5, 1, 2, 4, 8, 8]
    /// A check's stand-in for hdiutil.
    nonisolated(unsafe) static var tool = "/usr/bin/hdiutil"

    /// Whether what hdiutil said, or what the app made of it, is one of the failures that pass.
    static func passes(_ said: String) -> Bool {
        let s = said.lowercased()
        return ["resource busy", "temporarily unavailable", "device not configured", "no mountable file systems", "gave no reason", "hdiutil couldn't start"].contains { s.contains($0) }
    }

    /// What a failed hdiutil said; with no word at all, that it gave none, as the app puts it (SessionsExport, SessionsImport).
    static func said(_ r: Tool.Output?) -> String {
        guard let r else { return "hdiutil couldn't start" }
        let words = (r.err + r.out).trimmingCharacters(in: .whitespacesAndNewlines)
        return words.isEmpty ? "hdiutil gave no reason, status \(r.status)" : words
    }

    /// hdiutil, tried again while it fails with one of those. `before`: what a try that failed left, taken away.
    static func hdiutil(_ args: [String], stdin: Data? = nil, secret: String? = nil, before: () -> Void = {}) -> Tool.Output? {
        var r = Tool.run(tool, args, stdin: stdin, secret: secret)
        for wait in waits {
            guard r?.status != 0, passes(said(r)) else { break }
            before()
            Thread.sleep(forTimeInterval: wait)
            r = Tool.run(tool, args, stdin: stdin, secret: secret)
        }
        return r
    }

    /// The devices of the images in `hdiutil info`'s answer whose file is `filePath`, or an export's `.<name>.partial-<tag>.dmg` beside
    /// it (an attachment can stay under the name from before the rename): each such block's first device (the whole image), once, in
    /// order. (support/images.sh's images_let_go reads the same blocks; macOS says a path in /private with it or without.)
    static func devices(in infoOutput: String, for filePath: String) -> [String] {
        func bare(_ path: String) -> String { path.hasPrefix("/private/") ? String(path.dropFirst("/private".count)) : path }
        func forms(_ path: String) -> Set<String> {
            var out: Set<String> = [bare(path)]
            if let real = Darwin.realpath(path, nil) {
                out.insert(bare(String(cString: real)))
                free(real)
            }
            return out
        }
        let wanted = forms(filePath)
        let targetDirForms = forms((filePath as NSString).deletingLastPathComponent)
        let partialPrefix = ".\((filePath as NSString).lastPathComponent).partial-"
        func isPartial(_ path: String) -> Bool {
            let base = (path as NSString).lastPathComponent
            return base.hasPrefix(partialPrefix) && base.hasSuffix(".dmg") && base.count > partialPrefix.count + 4
                && !targetDirForms.isDisjoint(with: forms((path as NSString).deletingLastPathComponent))
        }
        var found: [String] = []
        var path: String?, device: String?
        func endBlock() {
            if let path, let device, !wanted.isDisjoint(with: forms(path)) || isPartial(path), !found.contains(device) { found.append(device) }
            path = nil; device = nil
        }
        for line in infoOutput.split(separator: "\n").map(String.init) {
            if line.allSatisfy({ $0 == "=" }) {
                endBlock()
            } else if line.hasPrefix("image-path"), let colon = line.firstIndex(of: ":"),
                      line[line.index(line.startIndex, offsetBy: "image-path".count)..<colon].allSatisfy({ $0 == " " }) {
                let rest = line[line.index(after: colon)...]
                path = String(rest.hasPrefix(" ") ? rest.dropFirst() : rest)
            } else if device == nil, line.hasPrefix("/dev/disk") {
                device = line.split(separator: "\t").first.map { $0.trimmingCharacters(in: .whitespaces) }
            }
        }
        endBlock()
        return found
    }

    /// Lets go of whatever still has the image's file attached: a create or a look that failed can leave its device behind, and every
    /// later call on the file is then "Resource temporarily unavailable" until it is detached.
    static func detachImage(_ filePath: String) {
        guard let info = Tool.run(tool, ["info"]) else { return }
        for dev in devices(in: info.out, for: filePath) {
            var r = Tool.run(tool, ["detach", dev, "-quiet"])
            if r?.status != 0 { r = Tool.run(tool, ["detach", dev, "-force", "-quiet"]) }
            if r?.status == 0 { fputs("images: detached stuck \(dev) for \((filePath as NSString).lastPathComponent)\n", stderr) }
        }
    }

    /// An image of what `folder` holds, at `file` (one that is there goes first). `password` nil: not encrypted. `volume`: a name no other
    /// suite or checkout uses at the same moment (two images made under one name at once collide).
    static func make(_ file: String, of folder: String, volume: String, password: String?) -> Tool.Output? {
        try? FileManager.default.removeItem(atPath: file)
        let locked = password == nil ? [] : ["-encryption", "AES-256", "-stdinpass"]
        return hdiutil(["create", "-srcfolder", folder, "-volname", volume, "-fs", "APFS", "-format", "UDZO"] + locked + ["-quiet", file],
                       stdin: password.map { Data($0.utf8) }, secret: password, before: {
                           detachImage(file)
                           try? FileManager.default.removeItem(atPath: file)
                       })
    }

    /// Whether something is mounted at the folder: it is on another volume than the one that holds it.
    static func isMounted(_ at: String) -> Bool {
        var here = stat(), above = stat()
        return lstat(at, &here) == 0 && lstat((at as NSString).deletingLastPathComponent, &above) == 0 && here.st_dev != above.st_dev
    }

    /// Lets go of the image mounted at `at`: asked until it is gone, and by force once asking didn't help. Whether it is gone.
    @discardableResult
    static func detach(_ at: String) -> Bool {
        guard isMounted(at) else { return true }
        if hdiutil(["detach", at, "-quiet"])?.status == 0, !isMounted(at) { return true }
        _ = hdiutil(["detach", at, "-force", "-quiet"])
        return !isMounted(at)
    }

    /// (once: a suite that puts a detach of its own in the app's place after that keeps it)
    private static let appDetaches: Void = { SessionsImport.detach = { detach($0.path) } }()

    /// The app's call again while it fails with one of those. What a failed try made is the app's to take away, and it does. Each failure
    /// tried again is printed: a later try can fail another way, and only the last one's words reach the check. `onRetry`: what clears
    /// the way for the next try.
    private static func again<T>(_ body: () throws -> T, onRetry: () -> Void = {}) throws -> T {
        _ = appDetaches
        for wait in waits {
            do { return try body() } catch {
                guard passes("\(error)") else { throw error }
                fputs("images: tried again in \(wait) s after: \(error)\n", stderr)
            }
            onRetry()
            Thread.sleep(forTimeInterval: wait)
        }
        return try body()
    }

    /// SessionsExport.run
    static func export(_ job: SessionsExport.Job, cancel: @escaping () -> Bool = { false }, progress: ((String, Double) -> Void)? = nil) throws -> SessionsExport.Outcome {
        try again({ try SessionsExport.run(job, cancel: cancel, progress: progress) }, onRetry: { detachImage(job.destination.path) })
    }

    /// SessionsImport.open
    static func open(_ file: URL, password: String?, place: URL = BackupPrefs.placeURL) throws -> SessionsImport.Opened {
        try again({ try SessionsImport.open(file, password: password, place: place) }, onRetry: { detachImage(file.path) })
    }
}
