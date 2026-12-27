// FileLock: the exclusive lock whoever changes a file of cl_audit's own holds meanwhile (the profiles file, the widget's summaries).

import Foundation

/// An exclusive lock on a file of cl_audit's own (a flock: one holder at a time, in this process or another), or an error: whoever can't have
/// it does without the change, never without the lock.
final class FileLock {
    enum Refused: Error, Equatable, CustomStringConvertible {
        case unopenable                     // the lock file can't be made or opened, is a link, or isn't a plain file
        case held                           // someone else had it all the while
        var description: String {
            switch self {
            case .unopenable: return "its lock file can't be opened, so nothing was written"
            case .held: return "another cl_audit is still writing it, so nothing was written; try again"
            }
        }
    }

    private var fd: Int32

    /// Waits up to `wait` seconds for it, looking `every` so often.
    init(_ url: URL, wait: TimeInterval, every: TimeInterval) throws {
        fd = Darwin.open(url.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Refused.unopenable }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { release(); throw Refused.unopenable }
        let deadline = Date().addingTimeInterval(wait)
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            let why = errno
            guard why == EWOULDBLOCK || why == EINTR else { release(); throw Refused.unopenable }
            guard Date() < deadline else { release(); throw Refused.held }
            Thread.sleep(forTimeInterval: every)
        }
    }

    func release() { if fd >= 0 { flock(fd, LOCK_UN); Darwin.close(fd); fd = -1 } }
    deinit { release() }
}
