import Foundation
import Security

public enum CloudWorkspaceError: Error, Equatable, Sendable {
  case unauthenticated
  case service(String, Int)
  case invalidResponse
  case sessionStorage
  case unknownWrite
}

public struct CloudWorkspaceState: Sendable {
  public let owner: String
  public let json: JSONValue
  public let needsPasswordSetup: Bool
  public var displayName: String = ""
  /// `json` already validated, so the app does not parse the same workspace a second time.
  public var snapshot: Snapshot? = nil
  public var revision: JSONValue? { json["revision"] }
}

private final class CloudRedirectPolicy: NSObject, URLSessionTaskDelegate, Sendable {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) { completionHandler(nil) }
}

public actor CloudWorkspace {
  private static let cookieNames = [
    "__Host-sill-access", "__Host-sill-refresh",
    "__Host-sill-pkce", "__Host-sill-login-until", "__Host-sill-password-setup",
  ]
  public static let origin = URL(string: "https://sill-web-preview.scs1213-temp-email.workers.dev")!
  private let origin = CloudWorkspace.origin
  private let session: URLSession
  private let vault: any CloudSessionVault
  private var cookies: [String: String] = [:]
  private var expirations: [String: Double] = [:]
  private var owner: String?
  private var displayName = ""
  private var needsPasswordSetup = false
  private var busy = false
  private var pending: (key: String, body: JSONValue, baseline: JSONValue)?
  /// The workspace as the server last returned it to this session (a read or a write answer).
  /// Periodic reads send its revision and receive only "unchanged" until something changes.
  private var known: CloudWorkspaceState?
  public var pendingWriteKey: String? { pending?.key }

  public init(
    vault: any CloudSessionVault = KeychainCloudSessionVault(),
    configuration: URLSessionConfiguration = .ephemeral
  ) {
    self.vault = vault
    configuration.httpCookieStorage = nil
    configuration.urlCache = nil
    configuration.httpShouldSetCookies = false
    configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
    configuration.timeoutIntervalForRequest = 20
    self.session = URLSession(
      configuration: configuration, delegate: CloudRedirectPolicy(),
      delegateQueue: nil)
  }

  public func login(email: String, password: String) async throws -> CloudWorkspaceState {
    guard !busy else { throw CloudWorkspaceError.service("busy", 409) }
    busy = true
    defer { busy = false }
    guard pending == nil else { throw CloudWorkspaceError.unknownWrite }
    try clearSession()
    _ = try await request(
      "/auth/password", method: "POST",
      body: .object(["email": .string(email), "password": .string(password)]))
    return try await fetchSessionWorkspace()
  }

  public func requestLoginLink(email: String, setupPassword: Bool = false) async throws -> JSONValue
  {
    guard !busy else { throw CloudWorkspaceError.service("busy", 409) }
    guard pending == nil else { throw CloudWorkspaceError.unknownWrite }
    busy = true
    defer { busy = false }
    return try await request(
      "/auth/login", method: "POST",
      body: .object([
        "email": .string(email), "setupPassword": .bool(setupPassword), "client": .string("macos"),
      ]))
  }

  public func completeLogin(url: URL) async throws -> CloudWorkspaceState {
    guard !busy else { throw CloudWorkspaceError.service("busy", 409) }
    guard pending == nil else { throw CloudWorkspaceError.unknownWrite }
    guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
      components.scheme == "sill", components.host == "auth", components.path == "/callback",
      components.user == nil, components.password == nil, components.port == nil,
      components.fragment == nil, let queries = components.queryItems, queries.count == 1,
      queries[0].name == "code", let code = queries[0].value, !code.isEmpty, code.utf8.count <= 4096
    else { throw CloudWorkspaceError.invalidResponse }
    busy = true
    defer { busy = false }
    if cookies["__Host-sill-pkce"] == nil, let data = try vault.load(),
      let stored = try JSONValue.decode(data).object
    {
      restoreCookies(stored)
    }
    guard cookies["__Host-sill-pkce"] != nil else { throw CloudWorkspaceError.unauthenticated }
    var callback = URLComponents(
      url: origin.appendingPathComponent("auth/callback"), resolvingAgainstBaseURL: false)!
    callback.queryItems = [
      URLQueryItem(name: "client", value: "macos"), URLQueryItem(name: "code", value: code),
    ]
    owner = nil
    displayName = ""
    _ = try await request(
      callback.url!.path + "?" + callback.percentEncodedQuery!, nativeCallback: true)
    return try await fetchSessionWorkspace()
  }

  public func setPassword(password: String) async throws -> CloudWorkspaceState {
    guard !busy else { throw CloudWorkspaceError.service("busy", 409) }
    guard pending == nil else { throw CloudWorkspaceError.unknownWrite }
    guard owner != nil, needsPasswordSetup else { throw CloudWorkspaceError.unauthenticated }
    busy = true
    defer { busy = false }
    _ = try await request(
      "/auth/password/update", method: "POST",
      body: .object([
        "password": .string(password)
      ]))
    needsPasswordSetup = false
    return try await fetchWorkspace()
  }

  /// Signed-in password change. The server checks the current password before saving.
  public func changePassword(current: String, password: String) async throws {
    guard !busy else { throw CloudWorkspaceError.service("busy", 409) }
    guard pending == nil else { throw CloudWorkspaceError.unknownWrite }
    guard owner != nil else { throw CloudWorkspaceError.unauthenticated }
    busy = true
    defer { busy = false }
    _ = try await request(
      "/auth/password/update", method: "POST",
      body: .object(["currentPassword": .string(current), "password": .string(password)]))
  }

  /// Whether this server sends reset and login emails. Unknown counts as unavailable.
  public func emailLoginAvailable() async -> Bool {
    (try? await request("/auth/options"))?["emailLogin"]?.bool == true
  }

  public func restoreSession() async throws -> CloudWorkspaceState? {
    guard pending == nil else { throw CloudWorkspaceError.unknownWrite }
    guard !busy else { throw CloudWorkspaceError.service("busy", 409) }
    busy = true
    defer { busy = false }
    guard let data = try vault.load() else { return nil }
    guard let values = try JSONValue.decode(data).object else {
      try clearSession()
      throw CloudWorkspaceError.sessionStorage
    }
    restoreCookies(values)
    guard cookies["__Host-sill-access"] != nil || cookies["__Host-sill-refresh"] != nil else {
      return nil
    }
    do {
      return try await fetchSessionWorkspace()
    } catch CloudWorkspaceError.unauthenticated {
      return nil
    }
  }

  public func discardPendingWrite() throws {
    guard !busy else { throw CloudWorkspaceError.service("busy", 409) }
    pending = nil
  }

  /// Backup settings use this account's HTTP session. Credentials never pass through MCP.
  public func backupRequest(_ path: String, method: String, body: JSONValue?, expectedOwner: String)
    async throws -> JSONValue
  {
    guard owner == expectedOwner else { throw CloudWorkspaceError.unauthenticated }
    guard !busy else { throw CloudWorkspaceError.service("busy", 409) }
    guard pending == nil else { throw CloudWorkspaceError.unknownWrite }
    guard
      path.range(of: #"^/api/v1/backups(?:/[A-Za-z0-9_-]+)*$"#, options: .regularExpression) != nil,
      ["GET", "POST"].contains(method)
    else { throw CloudWorkspaceError.invalidResponse }
    busy = true
    defer { busy = false }
    let value = try await request(path, method: method, body: body)
    guard owner == expectedOwner else { throw CloudWorkspaceError.unauthenticated }
    return value
  }

  public func logout(everywhere: Bool = false) async throws {
    guard pending == nil else { throw CloudWorkspaceError.unknownWrite }
    guard !busy else { throw CloudWorkspaceError.service("busy", 409) }
    busy = true
    defer { busy = false }
    do {
      let result = try await request(
        "/auth/logout", method: "POST",
        body: everywhere ? .object(["scope": .string("global")]) : nil)
      try clearSession()
      if result["revoked"]?.bool != true {
        throw CloudWorkspaceError.service("logout_unconfirmed", 503)
      }
    } catch {
      try clearSession()
      throw error
    }
  }

  public func read() async throws -> CloudWorkspaceState {
    guard !busy else { throw CloudWorkspaceError.service("busy", 409) }
    busy = true
    defer { busy = false }
    let value = try await fetchWorkspace(conditional: true)
    if let pending,
      CloudWriteReconciliation.matches(pending.body, baseline: pending.baseline, actual: value.json)
    {
      self.pending = nil
    }
    return value
  }

  public func apply(operations: [JSONValue], expectedRevision: JSONValue? = nil) async throws
    -> CloudWorkspaceState
  {
    guard !busy else { throw CloudWorkspaceError.service("busy", 409) }
    guard pending == nil else { throw CloudWorkspaceError.unknownWrite }
    guard !operations.isEmpty, operations.count <= 5000 else {
      throw CloudWorkspaceError.service("invalid_request", 400)
    }
    busy = true
    defer { busy = false }
    let baseline = try await writeBaseline(expectedRevision)
    var body: JSONValue = .object(["operations": .array(operations)])
    body["expectedRevision"] = expectedRevision ?? baseline.revision
    let key = UUID().uuidString
    pending = (key, body, baseline.json)
    do {
      let json = try await request(
        "/api/v1/workspace/operations", method: "POST", body: body, key: key)
      let result = try state(json)
      pending = nil
      return result
    } catch let error as CloudWorkspaceError {
      if case .service(_, let status) = error, (400...499).contains(status) {
        pending = nil
        throw error
      }
      if error == .unauthenticated {
        pending = nil
        throw error
      }
    } catch {}
    if let result = try? await fetchWorkspace(),
      CloudWriteReconciliation.matches(body, baseline: baseline.json, actual: result.json)
    {
      pending = nil
      return result
    }
    throw CloudWorkspaceError.unknownWrite
  }

  private func identify() async throws {
    let identity = try await request("/auth/session")
    try acceptIdentity(identity)
  }

  private func acceptIdentity(_ identity: JSONValue) throws {
    guard let id = identity["userId"]?.string, !id.isEmpty,
      identity["workspaceRead"]?.bool == true
    else {
      owner = nil
      displayName = ""
      known = nil
      throw CloudWorkspaceError.unauthenticated
    }
    if let owner, owner != id {
      self.owner = nil
      displayName = ""
      known = nil
      throw CloudWorkspaceError.service("forbidden", 403)
    }
    if owner != id {
      pending = nil
      known = nil
    }
    owner = id
    displayName = identity["name"]?.string ?? identity["email"]?.string ?? ""
    needsPasswordSetup = cookies["__Host-sill-password-setup"] == "1"
  }

  /// Startup binds the account and its workspace in one authenticated response. An older server
  /// omits session metadata; discard that unbound workspace and repeat the owner-checked read.
  private func fetchSessionWorkspace() async throws -> CloudWorkspaceState {
    var json = try await request("/api/v1/workspace", includeSession: true)
    guard let identity = json["session"] else {
      try await identify()
      return try await fetchWorkspace()
    }
    try acceptIdentity(identity)
    json["session"] = nil
    return try state(json)
  }
  /// A conditional read sends the known revision; the server then answers "unchanged" without
  /// the cards, instead of the whole workspace every few seconds.
  private func fetchWorkspace(conditional: Bool = false) async throws -> CloudWorkspaceState {
    guard let owner else { throw CloudWorkspaceError.unauthenticated }
    let held = known?.owner == owner ? known : nil
    let json = try await request(
      "/api/v1/workspace", revision: conditional ? held?.snapshot?.revision : nil)
    guard json["unchanged"]?.bool == true else { return try state(json) }
    guard let held, let snapshot = held.snapshot, owner == self.owner,
      json["revision"]?.number == Double(snapshot.revision)
    else { throw CloudWorkspaceError.invalidResponse }
    return CloudWorkspaceState(
      owner: owner, json: held.json, needsPasswordSetup: needsPasswordSetup,
      displayName: displayName, snapshot: snapshot)
  }
  /// The state a write with an unknown result is checked against. The known workspace is what
  /// the server returned at that revision, and the write succeeds only at that revision, so it is
  /// not downloaded again before every write.
  private func writeBaseline(_ expectedRevision: JSONValue?) async throws -> CloudWorkspaceState {
    if let expectedRevision, let known, known.owner == owner, known.revision == expectedRevision {
      return known
    }
    return try await fetchWorkspace()
  }
  private func state(_ json: JSONValue) throws -> CloudWorkspaceState {
    guard let owner else { throw CloudWorkspaceError.unauthenticated }
    let snapshot = try Snapshot(json: json)
    let result = CloudWorkspaceState(
      owner: owner, json: json, needsPasswordSetup: needsPasswordSetup, displayName: displayName,
      snapshot: snapshot)
    known = result
    return result
  }
  private func clearSession() throws {
    cookies = [:]
    expirations = [:]
    owner = nil
    displayName = ""
    needsPasswordSetup = false
    pending = nil
    known = nil
    try vault.clear()
  }
  private func pruneCookies() {
    for (name, expiry) in expirations where expiry <= Date().timeIntervalSince1970 {
      cookies[name] = nil
      expirations[name] = nil
    }
  }
  private func restoreCookies(_ stored: [String: JSONValue]) {
    for name in Self.cookieNames { cookies[name] = stored[name]?.string }
    expirations = stored["__expires"]?.object?.compactMapValues(\.number) ?? [:]
    pruneCookies()
  }
  private func persistCookies() throws {
    pruneCookies()
    guard !cookies.isEmpty else {
      try vault.clear()
      return
    }
    var stored = cookies.mapValues(JSONValue.string)
    stored["__expires"] = .object(expirations.mapValues(JSONValue.number))
    try vault.save(JSONValue.object(stored).encoded())
  }

  private func request(
    _ path: String, method: String = "GET", body: JSONValue? = nil,
    key: String? = nil, nativeCallback: Bool = false, revision: Int? = nil,
    includeSession: Bool = false
  ) async throws -> JSONValue {
    guard let target = URL(string: path, relativeTo: origin)?.absoluteURL,
      target.scheme == origin.scheme, target.host == origin.host, target.port == origin.port,
      target.user == nil, target.password == nil
    else { throw CloudWorkspaceError.invalidResponse }
    var request = URLRequest(url: target)
    request.httpMethod = method
    if nativeCallback { request.setValue("macos", forHTTPHeaderField: "X-Sill-Client") }
    request.setValue(origin.absoluteString, forHTTPHeaderField: "Origin")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    if let owner { request.setValue(owner, forHTTPHeaderField: "X-Sill-Owner") }
    if let key { request.setValue(key, forHTTPHeaderField: "Idempotency-Key") }
    if let revision { request.setValue(String(revision), forHTTPHeaderField: "X-Sill-Revision") }
    if includeSession { request.setValue("1", forHTTPHeaderField: "X-Sill-Session") }
    pruneCookies()
    if !cookies.isEmpty {
      request.setValue(
        cookies.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "; "),
        forHTTPHeaderField: "Cookie")
    }
    request.httpBody = try body?.encoded()
    let (data, response) = try await session.data(for: request)
    guard let response = response as? HTTPURLResponse, response.url?.scheme == "https",
      response.url?.host == origin.host, response.url?.port == nil,
      !(300...399).contains(response.statusCode)
        || (nativeCallback && response.statusCode == 303
          && [origin.absoluteString + "/", origin.absoluteString + "/auth/password/new"]
            .contains(response.value(forHTTPHeaderField: "Location") ?? ""))
    else { throw CloudWorkspaceError.invalidResponse }
    if let header = response.value(forHTTPHeaderField: "Set-Cookie") {
      let regex = try NSRegularExpression(
        pattern: "(__Host-sill-(?:access|refresh|pkce|login-until|password-setup))=([^;,\\s]*)")
      let string = header as NSString
      let matches = regex.matches(in: header, range: NSRange(location: 0, length: string.length))
      for (index, match) in matches.enumerated() {
        let name = string.substring(with: match.range(at: 1))
        let value = string.substring(with: match.range(at: 2))
        cookies[name] = value.isEmpty ? nil : value
        let start = NSMaxRange(match.range)
        let end = index + 1 < matches.count ? matches[index + 1].range.location : string.length
        let attributes = string.substring(with: NSRange(location: start, length: end - start))
        let age = try NSRegularExpression(pattern: "(?i)Max-Age=(-?[0-9]+)")
        if let duration = age.firstMatch(
          in: attributes, range: NSRange(location: 0, length: (attributes as NSString).length)),
          let seconds = Double((attributes as NSString).substring(with: duration.range(at: 1)))
        {
          expirations[name] = Date().timeIntervalSince1970 + seconds
        }
        if value.isEmpty { expirations[name] = nil }
      }
      try persistCookies()
    }
    if nativeCallback && response.statusCode == 303 {
      needsPasswordSetup =
        response.value(forHTTPHeaderField: "Location") == origin.absoluteString
        + "/auth/password/new"
      return .object([:])
    }
    if response.statusCode == 401 {
      owner = nil
      displayName = ""
      for name in ["__Host-sill-access", "__Host-sill-refresh"] {
        cookies[name] = nil
        expirations[name] = nil
      }
      try persistCookies()
      throw CloudWorkspaceError.unauthenticated
    }
    let json = try JSONValue.decode(data)
    if response.statusCode == 403 && json["error"]?["code"]?.string != "backup_auth_failed" {
      owner = nil
      displayName = ""
    }
    guard (200...299).contains(response.statusCode) else {
      throw CloudWorkspaceError.service(
        json["error"]?["code"]?.string ?? "unavailable", response.statusCode)
    }
    return json
  }

}
