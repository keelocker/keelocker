import Foundation

public enum BrowserCommand: String, Codable, Sendable {
    case pair, status, find, credential, username, details, field, copyField, disconnect
}

public struct BrowserRequest: Codable, Sendable {
    public var version: Int
    public var id: UUID
    public var command: BrowserCommand
    public var token: String
    public var origin: String?
    public var selection: UUID?
    public var field: String?
    // Set by the native host from the browser-supplied process argument.
    public var browser: String?

    public init(command: BrowserCommand, token: String, origin: String? = nil, selection: UUID? = nil, field: String? = nil) {
        version = 1
        id = UUID()
        self.command = command
        self.token = token
        self.origin = origin
        self.selection = selection
        self.field = field
    }

    public var isValid: Bool {
        version == 1 && token.count == 64 && token.utf8.allSatisfy {
            (48...57).contains($0) || (97...102).contains($0)
        }
    }

    public var pairingCode: String { String(token.prefix(8)).uppercased() }
}

public enum BrowserResult: String, Codable, Sendable {
    case ok, unpaired, denied, locked, noVault, busy, stale, unsupportedOrigin, unavailable, invalidRequest, tooLarge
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

public struct BrowserEntryField: Codable, Sendable {
    public let id: String
    public let name: String
    public var value: String?
    public let isSensitive: Bool
    public let canCopy: Bool
    public let expiresAt: Double?

    public init(id: String, name: String, value: String?, isSensitive: Bool = false, canCopy: Bool = true, expiresAt: Double? = nil) {
        self.id = id
        self.name = name
        self.value = value
        self.isSensitive = isSensitive
        self.canCopy = canCopy && value?.isEmpty == false
        self.expiresAt = expiresAt
    }
}

public struct BrowserEntryDetails: Codable, Sendable {
    public let title: String
    public var fields: [BrowserEntryField]

    public init(title: String, fields: [BrowserEntryField]) {
        self.title = title
        self.fields = fields
    }
}

public struct BrowserResponse: Codable, Sendable {
    public let version: Int
    public let id: UUID
    public let result: BrowserResult
    public var matches: [BrowserMatch]?
    public var credential: BrowserCredential?
    public var username: String?
    public var entry: BrowserEntryDetails?
    public var selection: UUID?
    public var value: String?
    public var expiresAt: Double?
    public var canViewDetails: Bool?

    public init(id: UUID, result: BrowserResult, matches: [BrowserMatch]? = nil, credential: BrowserCredential? = nil, username: String? = nil,
                entry: BrowserEntryDetails? = nil, selection: UUID? = nil, value: String? = nil, expiresAt: Double? = nil,
                canViewDetails: Bool? = nil) {
        version = 1
        self.id = id
        self.result = result
        self.matches = matches
        self.credential = credential
        self.username = username
        self.entry = entry
        self.selection = selection
        self.value = value
        self.expiresAt = expiresAt
        self.canViewDetails = canViewDetails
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
