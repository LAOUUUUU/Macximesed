import Foundation
import Testing

@testable import MacxCore

private func os(_ major: Int) -> OperatingSystemVersion { OperatingSystemVersion(majorVersion: major, minorVersion: 0, patchVersion: 0) }

@Suite("What older macOS can't do")
struct RequirementTests {
    /// eslogger arrived with macOS 13, the chamber's VM calls with 12.
    @Test func theLiveWatchNeedsMacOS13() {
        #expect(Requirements.liveWatch(os(11))?.contains("macOS 13") == true)
        #expect(Requirements.liveWatch(os(12))?.contains("macOS 13") == true)
        #expect(Requirements.liveWatch(os(13)) == nil)
        #expect(Requirements.liveWatch(os(27)) == nil)
    }

    @Test func theChamberNeedsMacOS12() {
        #expect(Requirements.chamber(os(11))?.contains("macOS 12") == true)
        #expect(Requirements.chamber(os(12)) == nil)
    }

    /// `sfltool dumpbtm` is new in macOS 13: before that it isn't called, and the scan says what it left out.
    @Test func loginItemsAreNotAskedForBeforeMacOS13() {
        struct NeverRun: CommandRunner {
            func run(_ tool: String, _ arguments: [String]) throws -> String {
                Issue.record("ran \(tool)")
                return ""
            }
        }
        let (records, note) = BTMParser.currentWithNote(runner: NeverRun(), isRoot: true, os: os(12))
        #expect(records.isEmpty)
        #expect(note?.contains("macOS 13") == true)
    }
}

@Suite("Updates on macOS 11 and 12")
struct CommandLineOnlyUpdateTests {
    private func release(commandLineOnly: UpdateChannel.Asset?) -> UpdateChannel {
        var c = channel(latest: "0.6.0", minimumSafe: "0.6.0")
        c.latest.commandLineOnly = commandLineOnly
        return c
    }

    private func decide(_ c: UpdateChannel, commandLineOnly: Bool, beta: BetaChannel? = nil) -> UpdateDecision {
        var state = UpdateState()
        if beta != nil { state.channel = .beta }
        return UpdateDecision.decide(
            stable: c, beta: beta, installed: .release(SemVer("0.5.0")!), state: state, now: Date(), commandLineOnly: commandLineOnly)
    }

    private let small = UpdateChannel.Asset(url: "https://example.invalid/macx-cli.tar.gz", sha256: "def")

    @Test func takesItsOwnDownload() {
        let d = decide(release(commandLineOnly: small), commandLineOnly: true)
        #expect(d.target?.url == small.url)
        #expect(d.target?.sha256 == small.sha256)
        #expect(d.target?.app == nil)
    }

    /// The full build doesn't start on these systems: better no update than that one.
    @Test func isNeverGivenTheFullBuild() {
        let d = decide(release(commandLineOnly: nil), commandLineOnly: true)
        #expect(d.target == nil)
        #expect(d.action == .none)
    }

    @Test func theFullBuildIsUnaffected() {
        let c = release(commandLineOnly: small)
        #expect(decide(c, commandLineOnly: false).target?.url == c.latest.url)
    }

    /// Beta files only name the full build.
    @Test func cannotSwitchToBeta() throws {
        var state = UpdateState()
        #expect(throws: UpdateError.betaNeedsFullBuild) { try state.switchChannel(to: .beta, commandLineOnly: true) }
        #expect(state.channel == .stable)
        try state.switchChannel(to: .stable, commandLineOnly: true)
    }

    @Test func theSignedChannelCarriesIt() throws {
        let signer = TestSigner()
        let (json, signature) = try signer.sign(release(commandLineOnly: small))
        let read = try ChannelVerifier(publicKeys: [signer.publicKey]).verify(json: json, signature: signature)
        #expect(read.latest.commandLineOnly == small)
    }
}
