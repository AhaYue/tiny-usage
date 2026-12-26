import Foundation
import XCTest
@testable import TinyUsageCore

final class AntigravityAccountTests: XCTestCase {
    private var home: URL { LiveUsageDataSource.userHome }
    private var query: AntigravityQuery { AntigravityQuery(binary: home.appendingPathComponent("fake-agy").path) }

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TINY_USAGE_TEST_HOME"]?.isEmpty == false,
                          "Run with scripts/test.sh for an isolated HOME")
        try write("a@example.com", to: "shared")
        try write("A@EXAMPLE.COM", to: "next")
        // The fake CLI accepts only --status in the shared environment. Real credentials,
        // browser launch and network access are never needed.
        let script = #"""
        #!/bin/sh
        set -eu
        root=$(dirname "$0")
        if [ "$1" = "--version" ]; then echo 1.5.30; exit; fi
        if [ "$HOME" = "$root" ]; then
          [ "$*" = "login --status" ] || { touch "$root/unsafe"; exit 2; }
          [ ! -f "$root/offline" ] || { echo 'Error: could not verify saved credentials: Post "https://oauth2.googleapis.com/token": EOF' >&2; exit 1; }
          [ -f "$root/shared" ] || { echo "Error: not signed in" >&2; exit 1; }
          echo "Signed in as $(cat "$root/shared") (Google OAuth)."
          exit
        fi
        [ "$AGY_CLI_FORCE_FILE_TOKEN_STORAGE" = 1 ] && [ "$AGY_CLI_DISABLE_AUTO_UPDATE" = true ] || exit 2
        dir="$HOME/.gemini/antigravity-cli"
        if [ "$*" = "login" ]; then
          touch "$root/started"
          [ ! -e "$dir/antigravity-oauth-token" ] && [ ! -e "$dir/antigravity-oauth-token-unified" ] || exit 2
          umask 077
          mkdir -p "$dir"
          # agy 1.5.30 writes only the unified token file.
          touch "$dir/antigravity-oauth-token-unified"
          cp "$root/next" "$HOME/email"
          echo "Waiting for sign-in to complete..."
          echo "Signed in as $(cat "$root/next") (Google AI Pro)."
          exit
        fi
        if [ "$*" = "login --status" ]; then
          if [ -d "$dir/antigravity-oauth-token" ]; then
            if [ -f "$root/wrong-folder" ]; then dir="$root/unrelated"; fi
            echo "Error: failed to read token from file: read $dir/antigravity-oauth-token: is a directory" >&2
            exit 1
          fi
          if [ -f "$root/leak" ]; then
            echo "Signed in as $(cat "$root/shared") (Google OAuth)."
            exit 0
          fi
          [ -f "$HOME/email" ] || { echo "Error: not signed in" >&2; exit 1; }
          [ ! -f "$root/offline" ] || { echo 'Error: could not verify saved credentials: Post "https://oauth2.googleapis.com/token": EOF' >&2; exit 1; }
          echo "Signed in as $(cat "$HOME/email") (Google OAuth)."
          exit
        fi
        [ "$1" = "--log-file" ] && [ "$3" = usage ] && [ "$4" = --json ] || exit 2
        [ -x "$BROWSER" ] || exit 2
        email=$(cat "$HOME/email")
        echo "$email" >> "$root/requests"
        if [ -f "$HOME/switch" ]; then cp "$HOME/switch" "$HOME/email"; fi
        if [ -f "$HOME/markers" ]; then
          cp "$HOME/markers" "$2"
        else
          echo "applyAuthResult: email=$email, authMethod=consumer" > "$2"
        fi
        case "$email" in
          A@*) fraction=0.17; sleep 0.15;;
          *) fraction=0.93;;
        esac
        echo '{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini","buckets":[{"id":"gemini-5h","remaining_fraction":'"${fraction}"',"reset_time":"2099-01-01T00:00:00Z"}]}]}}}'
        """#
        try write(script, to: "fake-agy")
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: query.binary)
    }

    override func tearDownWithError() throws {
        guard ProcessInfo.processInfo.environment["TINY_USAGE_TEST_HOME"]?.isEmpty == false else { return }
        for file in ["fake-agy", "shared", "next", "requests", "leak", "unsafe", "started", "wrong-folder", "offline"] {
            try? FileManager.default.removeItem(at: home.appendingPathComponent(file))
        }
        for slot in 1...2 {
            try? FileManager.default.removeItem(at: LiveUsageDataSource().snapshotURL(for: "Antigravity \(slot)"))
        }
        try? FileManager.default.removeItem(at: AntigravityAccount.root)
    }

    private func write(_ text: String, to path: String) throws {
        try text.write(to: home.appendingPathComponent(path), atomically: true, encoding: .utf8)
    }

    func testAddingAccountDoesNotRequireSharedLogin() async throws {
        try FileManager.default.removeItem(at: home.appendingPathComponent("shared"))
        let a = try await query.connect()
        let current = await query.loginStatus()
        XCTAssertEqual(current, .signedOut)
        XCTAssertEqual(a.email, "a@example.com")
        XCTAssertEqual(a.plan, "Pro")
        XCTAssertEqual(AntigravityAccount.load().first?.plan, "Pro")
        let result = try await query.read(a)
        XCTAssertTrue(a.matches(result))
        XCTAssertEqual(result.account?.plan, "Pro")
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("unsafe").path))
    }

    func testLoginPlanAndRecordsWithoutPlan() throws {
        func plan(_ text: String) -> String? { AntigravityQuery.loginPlan(Data(text.utf8), email: "a@example.com") }
        XCTAssertEqual(plan("Waiting...\nSigned in as A@example.com (Google AI Pro).\n"), "Pro")
        XCTAssertEqual(plan("Signed in as a@example.com (Google AI Ultra)."), "Ultra")
        XCTAssertNil(plan("Signed in as a@example.com (Google OAuth)."))
        XCTAssertNil(plan("Signed in as b@example.com (Google AI Pro)."))
        XCTAssertNil(plan("Signed in as a@example.com."))
        let old = Data(#"{"slot":1,"email":"a@example.com","id":"E50E7131-8C32-46A1-822B-7E31C6FE342D"}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(AntigravityAccount.self, from: old).plan)
    }

    func testWrongStoragePathAndSharedFallbackBothStopBeforeSignIn() async throws {
        try write("yes", to: "wrong-folder")
        do { _ = try await query.connect(); XCTFail("Wrong storage folder accepted") }
        catch { XCTAssertEqual(error as? AntigravityQuery.Failure, .storage) }
        try FileManager.default.removeItem(at: home.appendingPathComponent("wrong-folder"))
        try write("yes", to: "leak")
        do { _ = try await query.connect(); XCTFail("Nonempty login accepted") }
        catch { XCTAssertEqual(error as? AntigravityQuery.Failure, .isolation) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("started").path))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: AntigravityAccount.root.path).isEmpty)
    }

    func testTwoIsolatedAccountsAndExternalSwitch() async throws {
        let query = query
        let a = try await query.connect()
        try write("b@example.com", to: "next")
        let b = try await query.connect()
        XCTAssertNotEqual(a.home, b.home)
        XCTAssertEqual(AntigravityAccount.load(), [a, b])
        XCTAssertEqual(a.email, "a@example.com")
        let current = await query.loginStatus()
        XCTAssertEqual(current, .signedIn(a.email))

        let onlyB = try await query.read(b)
        XCTAssertEqual(onlyB.sessionRemainingPercent, 93)
        XCTAssertEqual(try String(contentsOf: home.appendingPathComponent("requests"), encoding: .utf8), "b@example.com\n")
        let unchanged = await query.loginStatus()
        XCTAssertEqual(unchanged, .signedIn(a.email))

        async let first = query.read(a)
        async let second = query.read(b)
        try write("b@example.com", to: "shared")
        let (cardA, cardB) = try await (first, second)
        let active = await query.loginStatus()
        XCTAssertEqual(active, .signedIn(b.email))
        XCTAssertTrue(a.matches(cardA))
        XCTAssertTrue(b.matches(cardB))
        XCTAssertEqual(cardA.sessionRemainingPercent, 17)
        XCTAssertEqual(cardB.sessionRemainingPercent, 93)
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("unsafe").path))
        await MainActor.run {
            for email in [a.email, b.email, "other@example.com", nil] {
                let store = UsageStore(services: [cardA, cardB], accounts: [a, b], currentAgyEmail: email)
                XCTAssertEqual(store.menuBarServices.map(\.name), [a, b].filter { $0.email == email }.map(\.name))
                XCTAssertEqual(store.services.map(\.sessionRemainingPercent), [17, 93])
            }
        }
    }

    func testIsolationFailureAndDuplicateCannotChangeExistingAccount() async throws {
        let a = try await query.connect()
        do { _ = try await query.connect(); XCTFail("Duplicate e-mail accepted") }
        catch { XCTAssertEqual(error as? AntigravityQuery.Failure, .duplicate) }
        try write("yes", to: "leak")
        do { _ = try await query.connect(); XCTFail("Shared login in empty profile") }
        catch { XCTAssertEqual(error as? AntigravityQuery.Failure, .isolation) }
        do { _ = try await query.read(a); XCTFail("An agy update fell back to the matching shared account") }
        catch { XCTAssertEqual(error as? AntigravityQuery.Failure, .isolation) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("requests").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("unsafe").path))
        XCTAssertEqual(AntigravityAccount.load(), [a])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: AntigravityAccount.root.path).count, 1)
    }

    @MainActor
    func testCardRefreshAndBackgroundChecksStayBoundAcrossSwitch() async throws {
        let cli = query
        let a = try await cli.connect()
        try write("b@example.com", to: "next")
        let b = try await cli.connect()
        let suite = "AntigravitySchedule.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = UsageStore(services: [a.cachedStatus(), b.cachedStatus()], accounts: [a, b],
                               agyQuery: { cli }, schedule: AdaptiveUsageSchedule(defaults: defaults))
        func waitUntil(_ ready: () -> Bool) async throws {
            for _ in 0..<300 {
                if ready() { return }
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTFail("Timed out waiting for account refresh")
        }

        store.checkCurrentAgy(due: [a.name, b.name])
        store.checkCurrentAgy() // Open the panel while the startup check is running.
        try await waitUntil { store.currentAgyEmail == a.email && store.refreshingAgy.isEmpty }
        XCTAssertEqual(store.services.map(\.sessionRemainingPercent), [17, nil])
        store.refreshAccount(b)
        store.refreshAccount(b) // Coalesce double-clicks.
        try await waitUntil { store.currentAgyEmail == a.email && store.refreshingAgy.isEmpty }
        XCTAssertEqual(store.services.map(\.sessionRemainingPercent), [17, 93])
        XCTAssertEqual(store.menuBarServices.map(\.name), [a.name])
        XCTAssertEqual(store.sortedForDisplay(store.services).map(\.name), [a.name, b.name])
        XCTAssertEqual(store.linkedAccounts(connected: []).map(\.id), [PanelCardID.service(a.name), PanelCardID.service(b.name)])
        let requests = home.appendingPathComponent("requests")
        XCTAssertEqual(try String(contentsOf: requests, encoding: .utf8), "A@EXAMPLE.COM\nb@example.com\n")

        store.refreshAccount(a)
        try await waitUntil { (try? String(contentsOf: requests, encoding: .utf8).split(separator: "\n").count) == 3 }
        try write(b.email, to: "shared")
        store.checkCurrentAgy()
        // Keep the previous menu-bar entry while re-checking so opening the panel never collapses Antigravity.
        XCTAssertEqual(store.menuBarServices.map(\.name), [a.name])
        try await waitUntil { store.currentAgyEmail == b.email && store.refreshingAgy.isEmpty }
        XCTAssertEqual(store.menuBarServices.map(\.sessionRemainingPercent), [93])
        XCTAssertEqual(store.services.map(\.sessionRemainingPercent), [17, 93])
        let all = [
            ServiceStatus(name: OpenCodeGoConfiguration.name, iconName: OpenCodeGoConfiguration.iconName,
                          sessionResetAt: nil, weeklyResetAt: nil, models: [], isAvailable: true, statusNote: nil),
            ServiceStatus(name: "Claude", iconName: "claude",
                          sessionResetAt: nil, weeklyResetAt: nil, models: [], isAvailable: true, statusNote: nil),
            ServiceStatus(name: "Codex", iconName: "codex",
                          sessionResetAt: nil, weeklyResetAt: nil, models: [], isAvailable: true, statusNote: nil)
        ] + store.services
        XCTAssertEqual(store.sortedForDisplay(all).map(\.name),
                       ["Claude", "Codex", b.name, a.name, OpenCodeGoConfiguration.name])
        XCTAssertEqual(store.linkedAccounts(connected: []).map(\.id), [PanelCardID.service(b.name), PanelCardID.service(a.name)])

        try "applyAuthResult: email=a@example.com".write(to: b.home.appendingPathComponent("markers"),
                                                         atomically: true, encoding: .utf8)
        store.refreshAccount(b)
        try await waitUntil { store.currentAgyEmail == b.email && store.refreshingAgy.isEmpty }
        XCTAssertTrue(store.services[1].isStale)
        XCTAssertEqual(store.services[1].account?.email, b.email)
        XCTAssertEqual(b.cachedStatus().sessionRemainingPercent, 93)
    }

    func testIdentityMustAgreeBeforeDuringAndAfterQuotaRequest() async throws {
        let a = try await query.connect()
        let good = try await query.read(a)
        LiveUsageDataSource().saveSnapshot(good)
        let markers = a.home.appendingPathComponent("markers")
        let other = "applyAuthResult: email=b@example.com, authMethod=consumer"
        for text in ["", other, other + "\napplyAuthResult: email=a@example.com"] {
            try text.write(to: markers, atomically: true, encoding: .utf8)
            do { _ = try await query.read(a); XCTFail("Unverified log accepted") }
            catch { XCTAssertEqual(error as? AntigravityQuery.Failure, .identity) }
        }
        try FileManager.default.removeItem(at: markers)
        try "b@example.com".write(to: a.home.appendingPathComponent("switch"), atomically: true, encoding: .utf8)
        do { _ = try await query.read(a); XCTFail("Identity changed mid-request") }
        catch { XCTAssertEqual(error as? AntigravityQuery.Failure, .identity) }
        let requests = home.appendingPathComponent("requests")
        let before = try Data(contentsOf: requests)
        do { _ = try await query.read(a); XCTFail("Wrong identity before request") }
        catch { XCTAssertEqual(error as? AntigravityQuery.Failure, .identity) }
        XCTAssertEqual(try Data(contentsOf: requests), before)
        XCTAssertTrue(a.cachedStatus().isStale)
        XCTAssertEqual(a.cachedStatus().sessionRemainingPercent, 17)
    }

    @MainActor
    func testOfflineIsNeitherSignedOutNorUnverified() async throws {
        let cli = query
        let a = try await cli.connect()
        let store = UsageStore(services: [a.cachedStatus()], accounts: [a], currentAgyEmail: a.email, agyQuery: { cli })
        try write("yes", to: "offline")
        let offline = await cli.loginStatus()
        XCTAssertEqual(offline, .unknown)
        do { _ = try await cli.read(a); XCTFail("Read without a verified login") }
        catch { XCTAssertEqual(error as? AntigravityQuery.Failure, .usage) }
        store.checkCurrentAgy(due: [a.name])
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(store.currentAgyEmail, a.email)
        XCTAssertEqual(store.menuBarServices.map(\.name), [a.name])
        // Really signed out: then it goes.
        try FileManager.default.removeItem(at: home.appendingPathComponent("offline"))
        try FileManager.default.removeItem(at: home.appendingPathComponent("shared"))
        store.checkCurrentAgy()
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertNil(store.currentAgyEmail)
    }

    func testReusingSlotNeverInheritsAnotherLoginOrItsSnapshot() async throws {
        let a = try await query.connect()
        let old = try await query.read(a)
        try a.disconnect()
        try write("b@example.com", to: "next")
        let b = try await query.connect()
        XCTAssertEqual(a.slot, b.slot)
        LiveUsageDataSource().saveSnapshot(old)
        XCTAssertNil(b.cachedStatus().sessionRemainingPercent)
        XCTAssertEqual(b.cachedStatus().account?.email, b.email)
        LiveUsageDataSource().saveSnapshot(old.withSourceID(b.id.uuidString))
        XCTAssertNil(b.cachedStatus().sessionRemainingPercent)
        XCTAssertFalse(FileManager.default.fileExists(atPath: a.home.path))
        let stale = try await query.read(b)
        LiveUsageDataSource().saveSnapshot(stale.withSourceID(a.id.uuidString))
        XCTAssertNil(b.cachedStatus().sessionRemainingPercent)
        let token = b.home.appendingPathComponent(".gemini/antigravity-cli/antigravity-oauth-token-unified")
        try FileManager.default.removeItem(at: token)
        do { _ = try await query.read(b); XCTFail("Missing private login used shared account") }
        catch { XCTAssertEqual(error as? AntigravityQuery.Failure, .identity) }
    }
}
