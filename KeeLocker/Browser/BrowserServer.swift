import Darwin
import Foundation
import KeeLockerBrowserProtocol

final class BrowserServer: @unchecked Sendable {
    typealias Handler = @MainActor @Sendable (BrowserRequest) async -> BrowserResponse
    private let source: DispatchSourceRead
    private let capacity = DispatchSemaphore(value: 4)
    private let path: String
    private var stopped = false

    init(directory: URL = BrowserTransport.directory(), handler: @escaping Handler) throws {
        try BrowserTransport.prepareDirectory(directory)
        let socketPath = BrowserTransport.socketPath(in: directory)
        path = socketPath
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw BrowserTransportError.io }
        do {
            // A second running KeeLocker must not replace the first process's endpoint.
            var info = stat()
            if lstat(socketPath, &info) == 0 {
                guard info.st_uid == getuid(), info.st_mode & S_IFMT == S_IFSOCK else {
                    throw BrowserTransportError.unsafeDirectory
                }
                let probe = socket(AF_UNIX, SOCK_STREAM, 0)
                guard probe >= 0 else { throw BrowserTransportError.io }
                var endpoint = try BrowserTransport.address(path: socketPath)
                let connected = withUnsafePointer(to: &endpoint) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        Darwin.connect(probe, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                    }
                }
                let failure = errno
                close(probe)
                guard connected != 0, failure == ECONNREFUSED || failure == ENOENT else {
                    throw BrowserTransportError.unavailable
                }
                guard unlink(socketPath) == 0 else { throw BrowserTransportError.io }
            }
            var address = try BrowserTransport.address(path: socketPath)
            let result = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            guard result == 0 else { throw BrowserTransportError.io }
            guard chmod(socketPath, 0o600) == 0, listen(descriptor, 4) == 0,
                  fcntl(descriptor, F_SETFL, O_NONBLOCK) == 0 else {
                unlink(socketPath)
                throw BrowserTransportError.io
            }
        } catch {
            close(descriptor)
            throw error
        }
        source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: .global(qos: .userInitiated))
        source.setEventHandler { [weak self] in
            guard let self else { return }
            while true {
                let client = accept(descriptor, nil, nil)
                guard client >= 0 else { break }
                guard self.capacity.wait(timeout: .now()) == .success else { close(client); continue }
                guard fcntl(client, F_SETFL, fcntl(client, F_GETFL) & ~O_NONBLOCK) == 0 else {
                    close(client)
                    self.capacity.signal()
                    continue
                }
                BrowserTransport.configure(client)
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        guard BrowserTransport.sameUser(client), let data = try BrowserTransport.readFrame(client) else {
                            throw BrowserTransportError.io
                        }
                        let request = try JSONDecoder().decode(BrowserRequest.self, from: data)
                        Task { @MainActor in
                            let response = await handler(request)
                            DispatchQueue.global(qos: .userInitiated).async {
                                defer { close(client); self.capacity.signal() }
                                if let data = try? JSONEncoder().encode(response) {
                                    try? BrowserTransport.writeFrame(data, to: client)
                                }
                            }
                        }
                    } catch {
                        close(client)
                        self.capacity.signal()
                    }
                }
            }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        source.cancel()
        unlink(path)
    }

    deinit { stop() }
}
