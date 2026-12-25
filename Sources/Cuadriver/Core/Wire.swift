//
//  Wire.swift
//  Cuadriver
//
//  What the cua-driver daemon says over its socket, decoded. One JSON object
//  per line: `{"ok":true,"result":…}` or `{"ok":false,"error":…,"exit_code":…}`.
//
//  Every field is optional. A field that is missing means "not known", never
//  "no": an older or newer daemon must not make the droplet claim something
//  the daemon did not say.
//

import Foundation

/// One reply line.
struct WireReply<Result: Decodable>: Decodable {
    let ok: Bool
    let result: Result?
    let error: String?
    let exitCode: Int?

    private enum CodingKeys: String, CodingKey {
        case ok, result, error
        case exitCode = "exit_code"
    }
}

/// Decodes to nil instead of failing the whole list when one row is odd.
struct Lossy<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}

struct WireSessionList: Decodable {
    let sessions: [Lossy<WireSession>]
    var rows: [WireSession] { sessions.compactMap(\.value) }
}

/// One row of `sessions_list`. An agent often owns several.
public struct WireSession: Decodable, Equatable, Sendable {
    /// The public label, shortened for display by the daemon. Not a key.
    public var session: String?
    public var state: String?
    public var clientKind: String?
    public var ownerShortID: String?
    public var recordingActive: Bool?
    public var startedSecondsAgo: Double?
    public var idleSeconds: Double?

    public init(
        session: String? = nil,
        state: String? = "active",
        clientKind: String? = "mcp",
        ownerShortID: String? = nil,
        recordingActive: Bool? = false,
        startedSecondsAgo: Double? = nil,
        idleSeconds: Double? = nil
    ) {
        self.session = session
        self.state = state
        self.clientKind = clientKind
        self.ownerShortID = ownerShortID
        self.recordingActive = recordingActive
        self.startedSecondsAgo = startedSecondsAgo
        self.idleSeconds = idleSeconds
    }

    private enum CodingKeys: String, CodingKey {
        case session, state
        case clientKind = "client_kind"
        case ownerShortID = "owner_short_id"
        case recordingActive = "recording_active"
        case startedSecondsAgo = "started_seconds_ago"
        case idleSeconds = "idle_seconds"
    }
}

struct WireMetadata: Decodable {
    var driverVersion: String?
    var pid: Int32?
    var embedded: Bool?
    var permissionsPending: Bool?

    private enum CodingKeys: String, CodingKey {
        case pid, embedded
        case driverVersion = "driver_version"
        case permissionsPending = "permissions_pending"
    }
}

struct WireAuthorization: Decodable {
    var permissionMode: String?

    private enum CodingKeys: String, CodingKey {
        case permissionMode = "permission_mode"
    }
}

/// The reply to `check_permissions`, the one tool the droplet ever calls: it
/// reads, it leaves no session behind, and while agents are blocked its
/// refusal is the only place the daemon says so.
struct WirePermissionCheck: Decodable {
    struct Refusal: Decodable { var code: String? }
    struct Content: Decodable {
        var accessibility: Bool?
        var screenRecording: Bool?
        var refusal: Refusal?

        private enum CodingKeys: String, CodingKey {
            case accessibility, refusal
            case screenRecording = "screen_recording"
        }
    }

    var structuredContent: Content?
}

/// A reply whose contents do not matter.
struct WireAny: Decodable { init(from decoder: Decoder) throws {} }

/// The few requests the droplet can send. Nothing here can start a session,
/// grant a permission, or touch the desktop.
enum WireRequest: Sendable {
    case sessions
    case metadata
    case authorization
    case checkPermissions
    case revokeAll
    case shutdown(pid: Int32)

    var line: Data {
        let body: String
        switch self {
        case .sessions: body = #"{"method":"sessions_list"}"#
        case .metadata: body = #"{"method":"metadata"}"#
        case .authorization: body = #"{"method":"authorization_status"}"#
        case .checkPermissions: body = #"{"method":"call","name":"check_permissions","args":{}}"#
        case .revokeAll: body = #"{"method":"revoke_authorization","args":{"all":true}}"#
        case .shutdown(let pid): body = #"{"method":"shutdown_if_pid","args":{"expected_pid":\#(pid)}}"#
        }
        return Data((body + "\n").utf8)
    }
}
