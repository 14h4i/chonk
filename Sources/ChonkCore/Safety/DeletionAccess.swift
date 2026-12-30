import Foundation
import Darwin

/// Explains why macOS would refuse (or did refuse) to remove an item. The system uses one message
/// for root-owned items, locked items and privacy blocks, so the cause has to be worked out here.
public enum DeletionAccess {
    /// True when the current user lacks the POSIX rights to move `path`, so only an administrator can.
    public static func requiresAdministrator(_ path: String) -> Bool {
        var item = stat()
        guard lstat(path, &item) == 0 else { return false }

        let parent = (path as NSString).deletingLastPathComponent
        if isWriteDenied(parent) { return true }

        var parentStat = stat()
        if lstat(parent, &parentStat) == 0, (parentStat.st_mode & S_ISVTX) != 0 {
            let uid = getuid()
            if uid != 0 && item.st_uid != uid && parentStat.st_uid != uid { return true }
        }

        // Moving a directory rewrites its ".." entry, which needs write access to the directory itself.
        return (item.st_mode & S_IFMT) == S_IFDIR && isWriteDenied(path)
    }

    static func classify(
        _ error: Error, path: String, mode: DeletionMode, allowingDockerData: Bool = false
    ) -> (kind: DeletionSkipKind, reason: String) {
        let chain = errorChain(error as NSError)
        func has(_ domain: String, _ codes: Int...) -> Bool {
            chain.contains { $0.domain == domain && codes.contains($0.code) }
        }

        if has(NSCocoaErrorDomain, NSFileWriteOutOfSpaceError)
            || has(NSPOSIXErrorDomain, Int(ENOSPC), Int(EDQUOT))
            || has(NSOSStatusErrorDomain, -34) { // dskFulErr
            return (.noSpace, "Not enough free space to move this to the Trash")
        }

        let permissionDenied = has(NSCocoaErrorDomain, NSFileWriteNoPermissionError, NSFileReadNoPermissionError)
            || has(NSPOSIXErrorDomain, Int(EACCES), Int(EPERM))
            || has(NSOSStatusErrorDomain, -5000) // afpAccessDenied
        guard permissionDenied else { return (.failed, error.localizedDescription) }

        // A permanent delete can also stop on an item owned by someone else deeper in the folder (EACCES).
        let deniedInside = mode == .permanent && has(NSPOSIXErrorDomain, Int(EACCES))
        if requiresAdministrator(path) || deniedInside {
            return administratorRequirement(for: path, allowingDockerData: allowingDockerData)
        }
        if isLocked(path) {
            return (.blockedBySystem, "Locked — clear “Locked” in Finder › Get Info first")
        }
        return (.blockedBySystem, privacyBlockReason)
    }

    static let privacyBlockReason = "Blocked by macOS privacy protection — allow Chonk under App Management or Full Disk Access"

    /// Only offers the administrator route where the administrator route is allowed to act.
    static func administratorRequirement(for path: String, allowingDockerData: Bool = false) -> (kind: DeletionSkipKind, reason: String) {
        switch PathSafetyValidator.validateForAdministratorDeletion(path, allowingDockerData: allowingDockerData) {
        case .allowed:
            return (.needsAdministrator, "Owned by the system or another user — needs an administrator")
        case .refused(let reason):
            return (.blockedBySystem, reason)
        }
    }

    private static func isWriteDenied(_ path: String) -> Bool {
        if access(path, W_OK) == 0 { return false }
        if errno == EACCES { return true }
        // For other vendors' apps macOS answers EPERM before it looks at ownership, which would hide that
        // the app belongs to root. Work the ownership out from the file itself in that case.
        guard errno == EPERM else { return false }
        var st = stat()
        guard lstat(path, &st) == 0 else { return false }
        return !ownershipAllowsWrite(owner: st.st_uid, group: st.st_gid, mode: st.st_mode, uid: getuid(), groups: currentGroups())
    }

    static func ownershipAllowsWrite(owner: uid_t, group: gid_t, mode: mode_t, uid: uid_t, groups: Set<gid_t>) -> Bool {
        if uid == 0 { return true }
        if owner == uid { return mode & S_IWUSR != 0 }
        if groups.contains(group) { return mode & S_IWGRP != 0 }
        return mode & S_IWOTH != 0
    }

    private static func currentGroups() -> Set<gid_t> {
        let count = getgroups(0, nil)
        guard count > 0 else { return [getgid()] }
        var groups = [gid_t](repeating: 0, count: Int(count))
        let filled = getgroups(count, &groups)
        return Set(groups.prefix(Int(max(0, filled)))).union([getgid()])
    }

    private static func isLocked(_ path: String) -> Bool {
        var st = stat()
        guard lstat(path, &st) == 0 else { return false }
        return st.st_flags & UInt32(UF_IMMUTABLE | SF_IMMUTABLE) != 0
    }

    private static func errorChain(_ error: NSError) -> [NSError] {
        var chain: [NSError] = []
        var next: NSError? = error
        while let current = next, chain.count < 6 {
            chain.append(current)
            next = current.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return chain
    }
}
