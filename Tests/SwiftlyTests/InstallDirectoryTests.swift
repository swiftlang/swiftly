import Foundation
@testable import Swiftly
@testable import SwiftlyCore
import SystemPackage
import Testing

@Suite struct InstallDirectoryTests {
    @Test(.testHome(), .enabled(if: geteuid() != 0, "Root can bypass directory permissions"))
    func rejectsReadOnlyDirectoryBeforeDownload() async throws {
        let directory = Swiftly.currentPlatform.swiftlyToolchainsDir(SwiftlyTests.ctx)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.string)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.string) }
        #expect(!FileManager.default.isWritableFile(atPath: directory.string))

        try await self.expectFailureBeforeDownload()
    }

    @Test(.testHome())
    func rejectsFileInsteadOfDirectoryBeforeDownload() async throws {
        let directory = Swiftly.currentPlatform.swiftlyToolchainsDir(SwiftlyTests.ctx)
        try await fs.remove(atPath: directory)
        try "existing file".write(to: directory, atomically: true, encoding: .utf8)

        try await self.expectFailureBeforeDownload()
        #expect(try String(contentsOf: directory, encoding: .utf8) == "existing file")
    }

    @Test(.testHome(), .enabled(if: geteuid() != 0, "Root can bypass directory permissions"))
    func rejectsReadOnlyPartialInstallationBeforeDownload() async throws {
        let directory = try await Swiftly.currentPlatform.findToolchainLocation(SwiftlyTests.ctx, .oldStable)
        try await fs.mkdir(.parents, atPath: directory)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.string)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.string) }

        try await self.expectFailureBeforeDownload()
    }

    @Test(.testHome())
    func writablePartialInstallationWithReadOnlyParent() async throws {
        let downloader = MockToolchainDownloader()
        var context = SwiftlyTests.ctx
        context.httpClient = SwiftlyHTTPClient(httpRequestExecutor: downloader)
        let parent = Swiftly.currentPlatform.swiftlyToolchainsDir(context)
        let directory = try await Swiftly.currentPlatform.findToolchainLocation(context, .oldStable)
        try await fs.mkdir(.parents, atPath: directory)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: parent.string)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: parent.string) }
        var config = try await Config.load(context)

        _ = try await Install.execute(
            context, version: .oldStable, &config, useInstalledToolchain: false,
            verifySignature: false, verbose: false, assumeYes: true
        )

        let downloads = await downloader.toolchainDownloadCount
        #expect(downloads == 1)
        #expect(config.installedToolchains.contains(.oldStable))
        let contents = try await fs.ls(atPath: directory)
        #expect(!contents.contains { $0.hasPrefix(".swiftly-write-check-") })
    }

    @Test(.testHome())
    func writableDirectoryInstallsWithoutLeavingProbe() async throws {
        let downloader = MockToolchainDownloader()
        var context = SwiftlyTests.ctx
        context.httpClient = SwiftlyHTTPClient(httpRequestExecutor: downloader)
        var config = try await Config.load(context)

        _ = try await Install.execute(
            context, version: .oldStable, &config, useInstalledToolchain: false,
            verifySignature: false, verbose: false, assumeYes: true
        )

        let downloads = await downloader.toolchainDownloadCount
        #expect(downloads == 1)
        #expect(config.installedToolchains.contains(.oldStable))
        let contents = try await fs.ls(atPath: Swiftly.currentPlatform.swiftlyToolchainsDir(context))
        #expect(!contents.contains { $0.hasPrefix(".swiftly-write-check-") })
    }

    @Test(.testHome())
    func alreadyInstalledToolchainNeedsNoWriteAccess() async throws {
        let downloader = MockToolchainDownloader()
        var context = SwiftlyTests.ctx
        context.httpClient = SwiftlyHTTPClient(httpRequestExecutor: downloader)
        let directory = Swiftly.currentPlatform.swiftlyToolchainsDir(context)
        let bin = try await Swiftly.currentPlatform.findToolchainBinDir(context, .oldStable)
        try await fs.mkdir(.parents, atPath: bin)
        var config = try await Config.load(context)
        config.installedToolchains.insert(.oldStable)
        try config.save(context)
        let original = config
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.string)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.string) }

        _ = try await Install.execute(
            context, version: .oldStable, &config, useInstalledToolchain: false,
            verifySignature: false, verbose: false, assumeYes: true
        )

        let downloads = await downloader.toolchainDownloadCount
        #expect(downloads == 0)
        #expect(config == original)
    }

    private func expectFailureBeforeDownload() async throws {
        let directory = Swiftly.currentPlatform.swiftlyToolchainsDir(SwiftlyTests.ctx)
        let downloader = MockToolchainDownloader()
        var context = SwiftlyTests.ctx
        context.httpClient = SwiftlyHTTPClient(httpRequestExecutor: downloader)
        var config = try await Config.load(context)
        let original = config

        do {
            _ = try await Install.execute(
                context, version: .oldStable, &config, useInstalledToolchain: false,
                verifySignature: false, verbose: false, assumeYes: true
            )
            Issue.record("Installation should reject an unusable toolchain directory")
        } catch {
            if let failure = error as? SwiftlyError {
                #expect(failure.message.contains("Unable to write to toolchain directory"))
                #expect(failure.message.contains(directory.string))
            } else {
                Issue.record("Expected a contextual toolchain directory error, received: \(error)")
            }
        }

        let downloads = await downloader.toolchainDownloadCount
        #expect(downloads == 0)
        #expect(config == original)
        #expect(try await Config.load(context) == original)
    }
}
