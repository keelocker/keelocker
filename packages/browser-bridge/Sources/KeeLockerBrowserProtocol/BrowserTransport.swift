import Darwin
import Foundation

public enum BrowserTransportError: Error {
    case io, invalidFrame, unsafeDirectory, unavailable, untrustedPeer
}

public enum BrowserTransport {
    public static let maximumBytes = 65_536
    public static let hostName = "com.keelocker.browser"
    public static let firefoxID = "browser@keelocker.app"

    public static func directory() -> URL {
        // Keep sockaddr_un below its macOS path limit, independent of username length.
        URL(fileURLWithPath: "/tmp/keelocker-browser-\(getuid())", isDirectory: true)
    }

    public static func socketPath(in directory: URL = directory()) -> String { directory.appendingPathComponent("bridge.sock").path }

    public static func prepareDirectory(_ directory: URL = directory()) throws {
        let path = directory.path
        if mkdir(path, 0o700) != 0 && errno != EEXIST { throw BrowserTransportError.io }
        var info = stat()
        guard lstat(path, &info) == 0, info.st_uid == getuid(),
              info.st_mode & S_IFMT == S_IFDIR, info.st_mode & 0o777 == 0o700 else {
            throw BrowserTransportError.unsafeDirectory
        }
    }

    public static func address(path: String = socketPath()) throws -> sockaddr_un {
        let bytes = Array(path.utf8) + [0]
        var value = sockaddr_un()
        guard bytes.count <= MemoryLayout.size(ofValue: value.sun_path) else { throw BrowserTransportError.io }
        value.sun_family = sa_family_t(AF_UNIX)
        value.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &value.sun_path) { $0.copyBytes(from: bytes) }
        return value
    }

    public static func configure(_ descriptor: Int32, timeout: Int = 5) {
        var duration = timeval(tv_sec: timeout, tv_usec: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &duration, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &duration, socklen_t(MemoryLayout<timeval>.size))
        var enabled: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
    }

    public static func sameUser(_ descriptor: Int32) -> Bool {
        var uid: uid_t = 0
        var gid: gid_t = 0
        return getpeereid(descriptor, &uid, &gid) == 0 && uid == getuid()
    }

    public static func readFrame(_ descriptor: Int32) throws -> Data? {
        guard let header = try readExact(descriptor, count: 4, allowsEOF: true) else { return nil }
        let count = header.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        guard count > 0, count <= maximumBytes else { throw BrowserTransportError.invalidFrame }
        return try readExact(descriptor, count: Int(count), allowsEOF: false)
    }

    public static func writeFrame(_ data: Data, to descriptor: Int32) throws {
        guard !data.isEmpty, data.count <= maximumBytes else { throw BrowserTransportError.invalidFrame }
        var size = UInt32(data.count)
        let header = withUnsafeBytes(of: &size) { Data($0) }
        try writeAll(header, descriptor)
        try writeAll(data, descriptor)
    }

    public static func exchange(_ request: BrowserRequest, directory: URL = directory()) throws -> BrowserResponse {
        try prepareDirectory(directory)
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw BrowserTransportError.io }
        defer { close(descriptor) }
        configure(descriptor, timeout: request.command == .pair ? 60 : 10)
        var endpoint = try address(path: socketPath(in: directory))
        let connected = withUnsafePointer(to: &endpoint) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else { throw BrowserTransportError.unavailable }
        guard sameUser(descriptor) else { throw BrowserTransportError.untrustedPeer }
        try writeFrame(JSONEncoder().encode(request), to: descriptor)
        guard let data = try readFrame(descriptor) else { throw BrowserTransportError.io }
        let response = try JSONDecoder().decode(BrowserResponse.self, from: data)
        guard response.version == 1, response.id == request.id else { throw BrowserTransportError.invalidFrame }
        return response
    }

    private static func readExact(_ descriptor: Int32, count: Int, allowsEOF: Bool) throws -> Data? {
        var data = Data(count: count)
        var offset = 0
        while offset < count {
            let received = data.withUnsafeMutableBytes {
                Darwin.read(descriptor, $0.baseAddress!.advanced(by: offset), count - offset)
            }
            if received < 0 && errno == EINTR { continue }
            if received == 0 && offset == 0 && allowsEOF { return nil }
            guard received > 0 else { throw BrowserTransportError.io }
            offset += received
        }
        return data
    }

    private static func writeAll(_ data: Data, _ descriptor: Int32) throws {
        var offset = 0
        while offset < data.count {
            let sent = data.withUnsafeBytes {
                Darwin.write(descriptor, $0.baseAddress!.advanced(by: offset), data.count - offset)
            }
            if sent < 0 && errno == EINTR { continue }
            guard sent > 0 else { throw BrowserTransportError.io }
            offset += sent
        }
    }
}
