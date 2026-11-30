import Foundation
import Observation
import Testing

@testable import Sill
@testable import SillKit

@MainActor struct SettingsTests {

  // @wu-test type=behavior | scope=Appearance preview | protects=Draw choices before the network receipt and keep the newest choice through old receipts
  @Test func layoutPreviewsImmediatelyAndOlderReceiptsKeepTheNewestChoice() async throws {
    let (workspace, backend) = await ready()
    await backend.slowWrites(.milliseconds(20))
    let old = try await backend.snapshot()
    var firstFinished = false
    workspace.setPreferences([
      "cardTextSize": .string("large"), "cardPadding": .string("roomy"),
    ]) { success in
      #expect(success)
      #expect(workspace.preferences.cardTextSize == .small)
      #expect(workspace.preferences.cardPadding == .roomy)
      firstFinished = true
    }
    workspace.setPreference("cardTextSize", .string("small"))
    #expect(workspace.preferences.cardTextSize == .small)
    #expect(workspace.preferences.cardPadding == .roomy)
    #expect(workspace.storedPreferences["cardTextSize"] == nil)
    await withCheckedContinuation { continuation in
      workspace.accept(old) { continuation.resume() }
    }
    #expect(workspace.preferences.cardTextSize == .small)
    await until { workspace.queue.idle }
    #expect(firstFinished)
    #expect(workspace.preferences.cardTextSize == .small)
    #expect(workspace.storedPreferences["cardTextSize"] == .string("small"))
  }

  // @wu-test type=behavior | scope=Appearance failure | protects=An older failed write cannot clear a newer preview and a final failure restores saved layout
  @Test func failedPreferenceWritesRestoreOnlyTheirOwnPreview() async {
    let (workspace, backend) = await ready()
    await backend.failNextWrite(URLError(.notConnectedToInternet))
    var firstFinished = false
    workspace.setPreference("density", .string("compact")) { success in
      #expect(!success)
      #expect(workspace.preferences.density == .roomy)
      firstFinished = true
    }
    workspace.setPreference("density", .string("roomy"))
    await until { workspace.queue.idle }
    #expect(firstFinished)
    #expect(workspace.preferences.density == .roomy)
    await backend.failNextWrite(URLError(.notConnectedToInternet))
    workspace.setPreference("density", .string("compact"))
    #expect(workspace.preferences.density == .compact)
    await until { workspace.queue.idle }
    #expect(workspace.preferences.density == .roomy)
    #expect(workspace.notice?.isFailure == true)
  }

  // @wu-test type=behavior | scope=Account preference isolation | protects=An old account's late preference receipt cannot alter the new account
  @Test func accountChangeDropsPendingAppearance() async {
    let (workspace, backend) = await ready()
    await backend.slowWrites(.milliseconds(30))
    workspace.setPreference("cardTextSize", .string("large"))
    workspace.signOutLocally()
    workspace.connect(FakeBackend(ids: ["new-account"]))
    await waitForWorkspace(workspace)
    await until { workspace.queue.idle }
    #expect(workspace.preferences.cardTextSize == .standard)
    #expect(workspace.storedPreferences.isEmpty)
  }

  // @wu-test type=behavior | scope=Feed sorting preferences | protects=Use time sorting when timely promotion is disabled
  @Test func timelyOffSortsByTime() async {
    let (workspace, _) = await ready()
    workspace.setPreference("floatTimely", .bool(false))
    await until { !workspace.preferences.floatTimely }
    #expect(workspace.preferences.feedSort == .time)
  }

  // @wu-test type=integration | scope=Clear all cards | protects=Remove every card from the workspace and backend
  @Test func clearAllRemovesEveryCard() async throws {
    let (workspace, backend) = await ready()
    let marked = await withCheckedContinuation { continuation in
      workspace.change("a", ["read": .bool(true)]) { continuation.resume(returning: $0) }
    }
    #expect(marked)
    let cleared = await withCheckedContinuation { continuation in
      workspace.clearAll { continuation.resume(returning: $0) }
    }
    #expect(cleared)
    #expect(workspace.cards.isEmpty)
    let saved = try await backend.read()
    #expect(saved.cards.isEmpty)
    #expect(saved.items.isEmpty)
  }
}
