import Foundation

/// The OS the capability table is looked up against.
public struct OSInfo: Equatable, Sendable {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init(major: Int, minor: Int, patch: Int) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    public static func current() -> OSInfo {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return OSInfo(major: v.majorVersion, minor: v.minorVersion, patch: v.patchVersion)
    }

    public var shortString: String { "\(major).\(minor).\(patch)" }
}