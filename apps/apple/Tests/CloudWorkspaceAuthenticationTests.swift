import Foundation
import Testing

@testable import SillKit

extension CloudWorkspaceTests {
  // @wu-test type=boundary | scope=CloudWorkspace | protects=Reject invalid account identity
  @Test func unauthenticatedAndOwnerMismatchInvalidateIdentity() async throws {
    var failure = 0
    var requests = 0
    let store = make { request in
      if let result = auth(request) { return result }
      requests += 1
      if failure != 0 {
        #expect(request.value(forHTTPHeaderField: "X-Sill-Owner") == "synthetic-owner")
        return (failure, [:], .object(["error": .object(["code": .string("forbidden")])]))
      }
      return (200, [:], withSession(empty, request: request))
    }
    _ = try await store.login(email: "synthetic@example.com", password: "synthetic")
    failure = 403
    await #expect(throws: CloudWorkspaceError.service("forbidden", 403)) { try await store.read() }
    let afterForbidden = requests
    await #expect(throws: CloudWorkspaceError.unauthenticated) { try await store.read() }
    #expect(requests == afterForbidden)
    failure = 0
    _ = try await store.login(email: "synthetic@example.com", password: "synthetic")
    failure = 401
    await #expect(throws: CloudWorkspaceError.unauthenticated) { try await store.read() }
    let afterUnauthorized = requests
    await #expect(throws: CloudWorkspaceError.unauthenticated) { try await store.read() }
    #expect(requests == afterUnauthorized)
  }

  // @wu-test type=boundary | scope=CloudWorkspace | protects=Keep login; reject other backup owners
  @Test func backupCredentialFailureKeepsTheSillAccountAndRejectsAnotherOwner() async throws {
    var calls = 0
    let store = make { request in
      if let result = auth(request) { return result }
      if request.url?.path == "/api/v1/backups/targets" {
        calls += 1
        #expect(request.value(forHTTPHeaderField: "X-Sill-Owner") == "synthetic-owner")
        return (403, [:], .object(["error": .object(["code": .string("backup_auth_failed")])]))
      }
      return (200, [:], withSession(empty, request: request))
    }
    _ = try await store.login(email: "synthetic@example.com", password: "synthetic")
    await #expect(throws: CloudWorkspaceError.service("backup_auth_failed", 403)) {
      try await store.backupRequest(
        "/api/v1/backups/targets", method: "POST", body: .object([:]),
        expectedOwner: "synthetic-owner")
    }
    #expect(try await store.read().owner == "synthetic-owner")
    await #expect(throws: CloudWorkspaceError.unauthenticated) {
      try await store.backupRequest(
        "/api/v1/backups/targets", method: "POST", body: .object([:]), expectedOwner: "other-owner")
    }
    #expect(calls == 1)
  }
  // @wu-test type=boundary | scope=CloudWorkspace | protects=Bind callbacks to login verifier
  @Test func nativeEmailRetainsPKCEAndRedeemsOnlyFixedCallback() async throws {
    let vault = MemoryCloudVault()
    var redeemed = false
    var workspaceReads = 0
    var sessionReads = 0
    let store = make(
      { request in
        switch request.url?.path {
        case "/auth/login":
          return (
            202,
            [
              "Set-Cookie":
                "__Host-sill-pkce=synthetic-verifier; Secure; Path=/, __Host-sill-login-until=123; Secure; Path=/"
            ], .object(["retryAfter": .number(60)])
          )
        case "/auth/callback":
          #expect(
            request.value(forHTTPHeaderField: "Cookie")?.contains(
              "__Host-sill-pkce=synthetic-verifier") == true)
          #expect(request.value(forHTTPHeaderField: "X-Sill-Client") == "macos")
          #expect(
            URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.contains(
              URLQueryItem(name: "client", value: "macos")) == true)
          redeemed = true
          return (
            303,
            [
              "Location": "https://sill-web-preview.scs1213-temp-email.workers.dev/",
              "Set-Cookie":
                "__Host-sill-access=synthetic; Secure; Path=/, __Host-sill-refresh=synthetic-refresh; Secure; Path=/, __Host-sill-pkce=; Max-Age=0; Secure; Path=/",
            ], .object([:])
          )
        default:
          if request.url?.path == "/auth/session" { sessionReads += 1 }
          if let result = auth(request) { return result }
          if request.url?.path == "/api/v1/workspace" { workspaceReads += 1 }
          return (200, [:], withSession(empty, request: request))
        }
      }, vault: vault)
    let link = try await store.requestLoginLink(email: "synthetic@example.com")
    #expect(link["retryAfter"] == .number(60))
    #expect(
      try JSONValue.decode(#require(try vault.load()))["__Host-sill-pkce"]
        == .string("synthetic-verifier"))
    for invalid in [
      "https://evil.example/auth/callback?code=synthetic", "sill://evil/callback?code=synthetic",
      "sill://auth/callback?code=one&code=two",
      "sill://auth/callback?code=synthetic&redirect=https://evil.example",
    ] {
      await #expect(throws: CloudWorkspaceError.invalidResponse) {
        try await store.completeLogin(url: URL(string: invalid)!)
      }
    }
    let resumedConfiguration = URLSessionConfiguration.ephemeral
    resumedConfiguration.protocolClasses = [CloudProtocol.self]
    let resumed = CloudWorkspace(vault: vault, configuration: resumedConfiguration)
    let restored = try await resumed.restoreSession()
    #expect(restored?.owner == nil)
    let result = try await resumed.completeLogin(
      url: URL(string: "sill://auth/callback?code=synthetic-code")!)
    #expect(redeemed)
    #expect(result.owner == "synthetic-owner")
    #expect(workspaceReads == 1 && sessionReads == 0)
    #expect(try JSONValue.decode(#require(try vault.load()))["__Host-sill-pkce"] == nil)
  }
  // @wu-test type=boundary | scope=CloudWorkspace | protects=Reject expired login verifiers
  @Test func expiredPKCECannotBeSentAfterRestart() async throws {
    let vault = MemoryCloudVault()
    try vault.save(
      JSONValue.object([
        "__Host-sill-pkce": .string("expired-synthetic-verifier"),
        "__expires": .object(["__Host-sill-pkce": .number(1)]),
      ]).encoded())
    let store = make(
      { _ in
        Issue.record("An expired verifier must not trigger a callback request")
        return (500, [:], .object([:]))
      }, vault: vault)
    await #expect(throws: CloudWorkspaceError.unauthenticated) {
      try await store.completeLogin(url: URL(string: "sill://auth/callback?code=synthetic")!)
    }
  }
  // @wu-test type=integration | scope=CloudWorkspace | protects=Finish email password setup
  @Test func passwordSetupContinuesAfterEmailAndUsesExistingUpdateEndpoint() async throws {
    var updated = false
    let store = make { request in
      switch request.url?.path {
      case "/auth/login":
        return (
          202,
          [
            "Set-Cookie":
              "__Host-sill-pkce=synthetic-verifier; Secure; Path=/, __Host-sill-password-setup=1; Secure; Path=/"
          ], .object(["retryAfter": .number(60)])
        )
      case "/auth/callback":
        return (
          303,
          [
            "Location": "https://sill-web-preview.scs1213-temp-email.workers.dev/auth/password/new",
            "Set-Cookie":
              "__Host-sill-access=synthetic; Secure; Path=/, __Host-sill-refresh=synthetic-refresh; Secure; Path=/",
          ], .object([:])
        )
      case "/auth/password/update":
        #expect(request.httpMethod == "POST")
        #expect(
          request.value(forHTTPHeaderField: "Cookie")?.contains("__Host-sill-password-setup=1")
            == true)
        updated = true
        return (
          200, ["Set-Cookie": "__Host-sill-password-setup=; Secure; Path=/; Max-Age=0"],
          .object(["location": .string("https://sill-web-preview.scs1213-temp-email.workers.dev/")])
        )
      default:
        if let result = auth(request) { return result }
        return (200, [:], withSession(empty, request: request))
      }
    }
    _ = try await store.requestLoginLink(email: "synthetic@example.com", setupPassword: true)
    let recovered = try await store.completeLogin(
      url: URL(string: "sill://auth/callback?code=synthetic-code")!)
    #expect(recovered.needsPasswordSetup)
    let completed = try await store.setPassword(password: "synthetic-new-password")
    #expect(updated)
    #expect(!completed.needsPasswordSetup)
  }
}
