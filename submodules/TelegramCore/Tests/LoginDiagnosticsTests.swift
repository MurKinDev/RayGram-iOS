import Foundation
import XCTest
@testable import TelegramCore

final class LoginDiagnosticsTests: XCTestCase {
    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        self.addTeardownBlock {
            try FileManager.default.removeItem(at: root)
        }
        return root
    }

    private func report(_ diagnostics: LoginDiagnostics) throws -> String {
        let url = try XCTUnwrap(diagnostics.exportReport())
        defer {
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        }
        XCTAssertEqual(url.lastPathComponent, "raygram-login-diagnostics.txt")
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func stages(_ report: String) -> [String] {
        return report.split(separator: "\n").dropFirst().compactMap { $0.split(separator: " ").dropFirst().first.map(String.init) }
    }

    func testPasswordRequiredIsNotAuthorization() throws {
        let root = try self.makeRoot()
        let diagnostics = LoginDiagnostics()
        diagnostics.configure(rootPath: root.path, appVersion: "13.2", buildVersion: "1")
        diagnostics.record(.codeCheckStarted)
        diagnostics.recordCodeCheckFailure(rpcCode: 401, description: "SESSION_PASSWORD_NEEDED", datacenterId: 2, engine: .mtProtoKit)
        XCTAssertEqual(self.stages(try self.report(diagnostics)), ["codeCheckStarted", "passwordRequired"])
        diagnostics.record(.passwordCheckStarted)
        diagnostics.record(.serverAuthorized)
        diagnostics.record(.postboxCommitFinished)
        diagnostics.record(.accountPromoted)
        diagnostics.record(.chatsReady)
        // Wait for pending writes before creating a new recorder with the same storage.
        _ = try self.report(diagnostics)
        let reopened = LoginDiagnostics()
        reopened.configure(rootPath: root.path, appVersion: "13.2", buildVersion: "2")
        reopened.record(.appStarted)
        let report = try self.report(reopened)
        XCTAssertEqual(self.stages(report), ["codeCheckStarted", "passwordRequired", "passwordCheckStarted", "serverAuthorized", "postboxCommitFinished", "accountPromoted", "chatsReady", "appStarted"])
        XCTAssertTrue(report.contains("version=13.2 build=1"))
        XCTAssertTrue(report.contains("appStarted version=13.2 build=2"))
    }

    func testNetworkRejectionAndLogoutAreSeparateAndBurstIsBounded() throws {
        let root = try self.makeRoot()
        let diagnostics = LoginDiagnostics(now: { Date(timeIntervalSince1970: 1_800_000_000) })
        diagnostics.configure(rootPath: root.path, appVersion: "13.2", buildVersion: "42")
        diagnostics.record(.codeCheckStarted)
        for _ in 0 ..< 250 {
            diagnostics.record(.networkAuthorizationRejected, datacenterId: 2, engine: .mtProtoKit, failure: .authKeyUnregistered)
        }
        let beforeLogout = try self.report(diagnostics)
        XCTAssertEqual(self.stages(beforeLogout), ["codeCheckStarted", "networkAuthorizationRejected"])
        XCTAssertTrue(beforeLogout.contains("dc=2 engine=mtProtoKit error=401 AUTH_KEY_UNREGISTERED"))
        diagnostics.record(.accountLoggedOut)
        diagnostics.record(.loginScreenShown)
        XCTAssertEqual(self.stages(try self.report(diagnostics)), ["codeCheckStarted", "networkAuthorizationRejected", "accountLoggedOut", "loginScreenShown"])
    }

    func testReportEnforcesAllowlist() throws {
        let root = try self.makeRoot()
        let diagnostics = LoginDiagnostics()
        diagnostics.configure(rootPath: root.path, appVersion: "phone=0000000", buildVersion: "1\nprivate-token")
        diagnostics.recordCodeCheckFailure(rpcCode: 401, description: "AUTH_KEY_UNREGISTERED private-token", datacenterId: -1, engine: .rust)
        diagnostics.recordCodeCheckFailure(rpcCode: 420, description: "FLOOD_WAIT_12345", datacenterId: 2, engine: .rust)
        let report = try self.report(diagnostics)
        XCTAssertTrue(report.contains("error=UNKNOWN"))
        XCTAssertTrue(report.contains("error=FLOOD_WAIT"))
        for value in ["0000000", "private-token", "12345", "AUTH_KEY_UNREGISTERED", "dc=-1"] {
            XCTAssertFalse(report.contains(value))
        }
    }

    func testOldEventsExpireAndOnlyLastEntriesAreRetained() throws {
        let root = try self.makeRoot()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let diagnostics = LoginDiagnostics(now: { start }, maxEntries: 2, retention: 60)
        diagnostics.configure(rootPath: root.path, appVersion: nil, buildVersion: nil)
        XCTAssertNil(try diagnostics.exportReport())
        diagnostics.record(.codeCheckStarted)
        diagnostics.record(.serverAuthorized)
        diagnostics.record(.chatsReady)
        XCTAssertEqual(self.stages(try self.report(diagnostics)), ["serverAuthorized", "chatsReady"])
        let later = LoginDiagnostics(now: { start.addingTimeInterval(61) }, maxEntries: 2, retention: 60)
        later.configure(rootPath: root.path, appVersion: nil, buildVersion: nil)
        XCTAssertNil(try later.exportReport())
    }
}
