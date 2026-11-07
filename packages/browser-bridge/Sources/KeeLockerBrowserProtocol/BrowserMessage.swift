import Foundation

public enum BrowserCommand: String, Codable, Sendable {
    case pair, status, find, credential, disconnect
}

public struct BrowserRequest: Codable, Sendable {
    public var version: Int
    public var id: UUID
    public var command: BrowserCommand
    public var token: String
    public var origin: String?
    public var selection: UUID?
    // Set by the native host from the browser-supplied process argument.
    public var browser: String?

    public init(command: BrowserCommand, token: String, origin: String? = nil, selection: UUID? = nil) {
        version = 1
        id = UUID()
        self.command = command
        self.token = token
        self.origin = origin
        self.selection = selection
    }

    public var isValid: Bool {
        version == 1 && token.count == 64 && token.utf8.allSatisfy {
            (48...57).contains($0) || (97...102).contains($0)
        }
    }

    public var pairingCode: String { String(token.prefix(8)).uppercased() }
}

public enum BrowserResult: String, Codable, Sendable {
    case ok, unpaired, denied, locked, noVault, busy, stale, unsupportedOrigin, unavailable, invalidRequest
}

public struct BrowserMatch: Codable, Sendable {
    public let selection: UUID
    public let title: String
    public let username: String

    public init(selection: UUID, title: String, username: String) {
        self.selection = selection
        self.title = title
        self.username = username
    }
}

public struct BrowserCredential: Codable, Sendable {
    public let username: String
    public let password: String

    public init(username: String, password: String) {
        self.username = username
        self.password = password
    }
}

public struct BrowserResponse: Codable, Sendable {
    public let version: Int
    public let id: UUID
    public let result: BrowserResult
    public var matches: [BrowserMatch]?
    public var credential: BrowserCredential?

    public init(id: UUID, result: BrowserResult, matches: [BrowserMatch]? = nil, credential: BrowserCredential? = nil) {
        version = 1
        self.id = id
        self.result = result
        self.matches = matches
        self.credential = credential
    }
}

public enum BrowserOrigin {
    // HTTP is permitted only for local development forms. No parent-domain matching.
    public static func canonical(_ text: String) -> String? {
        guard text.utf8.count <= 4096,
              let parts = URLComponents(string: text),
              let scheme = parts.scheme?.lowercased(), let host = parts.host?.lowercased(),
              !host.isEmpty, parts.user == nil, parts.password == nil,
              scheme == "https" || (scheme == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host))
        else { return nil }
        var origin = URLComponents()
        origin.scheme = scheme
        origin.host = host
        if let port = parts.port, port != (scheme == "https" ? 443 : 80) { origin.port = port }
        return origin.string
    }
}
