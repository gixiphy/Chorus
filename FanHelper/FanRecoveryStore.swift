import ChorusCore
import Darwin
import Foundation

struct FanRecoveryRecord: Codable, Equatable, Sendable {
    static let currentVersion = 1
    var version: Int
    var bootSession: String?
    var model: String
    var fanCount: Int
}

enum FanRecoveryLoad: Equatable {
    case absent
    case record(FanRecoveryRecord, bytes: Data)
    case unreadable(bytes: Data)
}

protocol FanRecoveryStoring: AnyObject {
    func load() -> FanRecoveryLoad
    /// Returns false when the record could not be saved. Leftover temporary files are removed when possible.
    func save(_ record: FanRecoveryRecord) -> Bool
    func delete() -> Bool
    func rawBytes() -> Data?
}

enum FanRecoveryStoreError: Error {
    case unsafe
}

/// Recovery record under the fan helper directory. Root-only, no symlink following, temporary file then rename.
final class FanRecoveryStore: FanRecoveryStoring, @unchecked Sendable {
    struct Policy: Sendable {
        var requiredOwner: UInt32
        static let production = Policy(requiredOwner: 0)
        static func testing(_ uid: UInt32 = getuid()) -> Policy { Policy(requiredOwner: uid) }
    }

    static let fileName = "recovery.json"

    private let directoryPath: String
    private let policy: Policy

    init(
        directoryPath: String = FanHelperConstants.debugRecoveryDirectory,
        policy: Policy = .production
    ) {
        self.directoryPath = directoryPath
        self.policy = policy
    }

    func load() -> FanRecoveryLoad {
        guard let data = rawBytes() else {
            if fileExists() { return .unreadable(bytes: Data()) }
            return .absent
        }
        guard let record = try? JSONDecoder().decode(FanRecoveryRecord.self, from: data) else {
            return .unreadable(bytes: data)
        }
        return .record(record, bytes: data)
    }

    func rawBytes() -> Data? {
        guard let dirFD = openDirectory(create: false) else { return nil }
        defer { close(dirFD) }
        var st = stat()
        if fstatat(dirFD, Self.fileName, &st, AT_SYMLINK_NOFOLLOW) != 0 { return nil }
        guard (st.st_mode & S_IFMT) == S_IFREG else { return nil }
        let fd = openat(dirFD, Self.fileName, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var fileStat = stat()
        guard fstat(fd, &fileStat) == 0,
              (fileStat.st_mode & S_IFMT) == S_IFREG,
              fileStat.st_uid == policy.requiredOwner,
              (fileStat.st_mode & 0o022) == 0
        else { return nil }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = read(fd, &buffer, buffer.count)
            if count < 0 { return nil }
            if count == 0 { break }
            data.append(buffer, count: count)
            if data.count > 65_536 { return nil }
        }
        return data
    }

    private func fileExists() -> Bool {
        var st = stat()
        if lstat(directoryPath, &st) != 0 { return false }
        let path = (directoryPath as NSString).appendingPathComponent(Self.fileName)
        return lstat(path, &st) == 0
    }

    func save(_ record: FanRecoveryRecord) -> Bool {
        guard let data = try? JSONEncoder().encode(record) else { return false }
        guard let dirFD = openDirectory(create: true) else { return false }
        defer { close(dirFD) }
        let tmp = ".\(Self.fileName).tmp.\(getpid()).\(UInt64(MonotonicTime.seconds() * 1_000_000))"
        let fd = openat(dirFD, tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return false }
        var ok = true
        data.withUnsafeBytes { buffer in
            var written = 0
            while written < buffer.count {
                let n = Darwin.write(fd, buffer.baseAddress!.advanced(by: written), buffer.count - written)
                if n <= 0 { ok = false; break }
                written += n
            }
        }
        if ok, fsync(fd) != 0 { ok = false }
        close(fd)
        if ok {
            if renameat(dirFD, tmp, dirFD, Self.fileName) != 0 {
                ok = false
            } else {
                _ = fsync(dirFD)
            }
        }
        if !ok {
            if unlinkat(dirFD, tmp, 0) != 0 {
                // A leftover temporary file does not replace the record. Takeover stays refused by the caller.
            }
        }
        return ok
    }

    func delete() -> Bool {
        var dirStat = stat()
        if lstat(directoryPath, &dirStat) != 0 {
            return errno == ENOENT
        }
        guard let dirFD = openDirectory(create: false) else { return false }
        defer { close(dirFD) }
        if unlinkat(dirFD, Self.fileName, 0) != 0 {
            return errno == ENOENT
        }
        _ = fsync(dirFD)
        // Remove temporary leftovers from failed saves.
        return true
    }

    private func openDirectory(create: Bool) -> Int32? {
        var st = stat()
        if lstat(directoryPath, &st) != 0 {
            guard errno == ENOENT, create else { return nil }
            if mkdir(directoryPath, 0o700) != 0 && errno != EEXIST { return nil }
            if lstat(directoryPath, &st) != 0 { return nil }
        }
        if (st.st_mode & S_IFMT) == S_IFLNK { return nil }
        guard (st.st_mode & S_IFMT) == S_IFDIR else { return nil }
        let fd = open(directoryPath, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        var opened = stat()
        guard fstat(fd, &opened) == 0,
              (opened.st_mode & S_IFMT) == S_IFDIR,
              opened.st_uid == policy.requiredOwner,
              (opened.st_mode & 0o022) == 0
        else {
            close(fd)
            return nil
        }
        return fd
    }
}
