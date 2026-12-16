import CryptoKit
import Foundation
import Testing

@testable import MacxCore

private func version(_ major: Int, _ minor: Int = 0, _ patch: Int = 0) -> OperatingSystemVersion {
    OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: patch)
}

private let list = SecurityReleases(date: "2026-12-14", latest: ["15": "15.8.4", "26": "26.7.4", "27": "27.3"])

@Suite("Behind on macOS security updates")
struct SecurityReleasesTests {
    @Test func currentWhenOnTheLatestOrNewer() {
        #expect(list.status(for: version(15, 8, 4)) == .current)
        #expect(list.status(for: version(27, 3)) == .current)
        #expect(list.status(for: version(27, 4)) == .current)
    }

    @Test func behindNamesTheUpdateForThatMajorVersion() {
        #expect(list.status(for: version(15, 8, 1)) == .behind(latest: "15.8.4"))
        #expect(list.status(for: version(15, 7, 9)) == .behind(latest: "15.8.4"))
        #expect(list.status(for: version(27, 2, 1)) == .behind(latest: "27.3"))
    }

    @Test func versionsAppleLeftOutAreNoLongerPatched() {
        for major in 11...14 {
            #expect(list.status(for: version(major)) == .noLongerPatched, "macOS \(major)")
        }
    }

    @Test func versionsNewerThanTheListSayNothing() {
        #expect(list.status(for: version(28)) == .current)
    }

    @Test func anEmptyListNeverCallsAMacOutOfDate() {
        #expect(SecurityReleases(date: "2026-12-14", latest: [:]).status(for: version(13)) == .current)
    }

    @Test func warnsInPlainWords() {
        #expect(list.warning(for: version(27, 3)) == nil)
        let behind = list.warning(for: version(15, 8, 1))
        #expect(behind?.contains("15.8.1") == true)
        #expect(behind?.contains("15.8.4") == true)
        #expect(behind?.contains("Software Update") == true)
        let old = list.warning(for: version(13, 7, 8))
        #expect(old?.contains("2026-12-14") == true)
        #expect(old?.contains("macOS 13") == true)
    }

    /// A Mac that stopped getting fixes should still be on the last ones it got.
    @Test func anOldMacBehindItsOwnLastUpdateIsToldSo() {
        #expect(list.warning(for: version(14, 2))?.contains("14.8.9") == true)
        #expect(list.warning(for: version(14, 8, 9))?.contains("14.8.9") == false)
    }

    @Test func theBuiltInListIsTheDecember2026One() {
        #expect(SecurityReleases.builtIn.latest == ["15": "15.8.4", "26": "26.7.4", "27": "27.3"])
        #expect(SecurityReleases.builtIn.date == "2026-12-14")
    }

    /// The file the channel is built from and the list built into macx must not drift apart.
    @Test func theBuiltInListMatchesTheDataFile() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../data/security-releases.json")
        let read = try JSONDecoder().decode(SecurityReleases.self, from: Data(contentsOf: file))
        #expect(read == SecurityReleases.builtIn)
    }
}

@Suite("Security releases from the signed channel")
struct SecurityReleasesChannelTests {
    let key = Curve25519.Signing.PrivateKey()

    private func save(_ releases: String, signedBy: Curve25519.Signing.PrivateKey, in folder: URL) throws {
        let json = Data(
            """
            {"schema":1,"sequence":5,"published":"2027-01-01T00:00:00Z","expires":"2027-04-01T00:00:00Z",
             "latest":{"version":"0.6.0","url":"https://example.invalid/m.tar.gz","sha256":"00"}\(releases)}
            """.utf8)
        try json.write(to: folder.appendingPathComponent(HashFeed.channelName))
        try signedBy.signature(for: json).write(to: folder.appendingPathComponent(HashFeed.channelName + ".sig"))
    }

    private func load(_ folder: URL) -> SecurityReleases {
        SecurityReleases.load(from: folder, verifier: ChannelVerifier(publicKeys: [key.publicKey.rawRepresentation]))
    }

    private func folder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("macx-releases-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func aNewerSignedListReplacesTheBuiltInOne() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        try save(#","securityReleases":{"date":"2027-01-20","latest":{"27":"27.4"}}"#, signedBy: key, in: dir)
        #expect(load(dir) == SecurityReleases(date: "2027-01-20", latest: ["27": "27.4"]))
    }

    @Test func anOlderSignedListDoesNot() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        try save(#","securityReleases":{"date":"2026-01-01","latest":{"27":"27.0"}}"#, signedBy: key, in: dir)
        #expect(load(dir) == SecurityReleases.builtIn)
    }

    @Test func aListSignedBySomeoneElseIsIgnored() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        try save(#","securityReleases":{"date":"2030-01-01","latest":{}}"#, signedBy: Curve25519.Signing.PrivateKey(), in: dir)
        #expect(load(dir) == SecurityReleases.builtIn)
    }

    @Test func aChannelWithoutTheListKeepsTheBuiltInOne() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        try save("", signedBy: key, in: dir)
        #expect(load(dir) == SecurityReleases.builtIn)
        #expect(load(try self.folder()) == SecurityReleases.builtIn)
    }
}

@Suite("Scan warns about missing macOS updates")
struct ScanSecurityUpdateTests {
    private func report(_ warning: String?) -> ScanReport {
        ScanReport(
            protections: Protections(sip: .on, gatekeeper: .on, fileVault: .on, firewall: .on), topProcesses: [], disk: nil,
            thermal: .nominal, systemUpdate: warning)
    }

    @Test func theWarningIsListedWithTheOthers() {
        #expect(report("macOS is behind.").warnings == ["macOS is behind."])
        #expect(report("macOS is behind.").render().contains("! macOS is behind."))
        #expect(report(nil).warnings.isEmpty)
    }
}
