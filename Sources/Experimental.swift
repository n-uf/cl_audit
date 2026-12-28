// Experimental: what the app does when a risky run is agreed to. The warning, the request and the consent sheet are audit_ui's
// (Experimental.swift): Continue, with its box ticked, appends one line to consent.log in cl_audit's own folder and then starts the run.

import AppKit
import audit_ui
import os

extension ConsentRequest {
    /// Continue: only with the box ticked. The line goes into consent.log first, then the run starts. Returns whether it ran.
    @discardableResult
    func proceed(understood: Bool, now: Date = Date()) -> Bool { proceed(understood: understood) { ConsentLog.accepted($0, now: now) } }
}

extension ConsentApp {
    static let license = URL(string: "https://github.com/n-uf/cl_audit/blob/main/LICENSE")!
    /// The consent sheet as every page of the app opens it.
    @preconcurrency @MainActor static let audit = ConsentApp(face: { FacePrefs.shared.face }, readLicense: { NSWorkspace.shared.open(license) }, note: { ConsentLog.accepted($0) })
}

extension ExperimentalConsent {
    init(flow: String, plural: Bool = false, onCancel: @escaping () -> Void, onContinue: @escaping (_ understood: Bool) -> Void, understood: Bool = false) {
        self.init(flow: flow, plural: plural, readLicense: { NSWorkspace.shared.open(ConsentApp.license) }, onCancel: onCancel,
                  onContinue: onContinue, understood: understood)
    }
}

/// consent.log in cl_audit's own folder (Store.folder): one line per Continue, "<UTC date>\t<flow>\t<version>\taccepted".
/// No address, account id or path. Owner-only (0600), appended, never through a link (O_NOFOLLOW) and only into a plain
/// file of this user's.
enum ConsentLog {
    static var url: URL { Store.folder.appendingPathComponent("consent.log") }

    static func line(_ flow: String, now: Date = Date(), version: String = Store.version) -> String {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]
        // the flow is one of the app's own names; tabs and line breaks can't come in
        let clean = flow.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ")
        return "\(f.string(from: now))\t\(clean)\t\(version)\taccepted\n"
    }

    static func accepted(_ flow: String, now: Date = Date()) {
        let fm = FileManager.default
        try? fm.createDirectory(at: Store.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fd = Darwin.open(url.path, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { Logger(subsystem: "local.usage-n-uf", category: "consent").error("consent.log not written: \(errno, privacy: .public)"); return }
        defer { close(fd) }
        var st = stat()
        // one name only: a hard link made to another of this user's files would have it appended to
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_uid == getuid(), st.st_nlink == 1 else { return }
        _ = fchmod(fd, 0o600)
        let data = Array(line(flow, now: now).utf8)
        _ = data.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
    }
}
