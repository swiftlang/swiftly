import Foundation
import Subprocess
@testable import Swiftly
@testable import SwiftlyCore
import SystemPackage
import Testing
#if canImport(Darwin)
import Darwin
#endif

@Suite struct PlatformTests {
    func mockToolchainDownload(version: String) async throws -> (FilePath, ToolchainVersion, FilePath) {
        let mockDownloader = MockToolchainDownloader(executables: ["swift"])
        let version = try! ToolchainVersion(parsing: version)
        let ext = Swiftly.currentPlatform.toolchainFileExtension
        let tmpDir = fs.mktemp()
        try! await fs.mkdir(.parents, atPath: tmpDir)
        let mockedToolchainFile = tmpDir / "swift-\(version).\(ext)"
        let mockedToolchain = try await mockDownloader.makeMockedToolchain(toolchain: version, name: tmpDir.lastComponent!.string)
        try mockedToolchain.write(to: mockedToolchainFile)

        return (mockedToolchainFile, version, tmpDir)
    }

    @Test(.testHome(), .mockedSwiftlyVersion()) func install() async throws {
        // GIVEN: a toolchain has been downloaded
        var (mockedToolchainFile, version, tmpDir) = try await self.mockToolchainDownload(version: "5.7.1")
        var cleanup = [tmpDir]
        defer {
            for dir in cleanup {
                try? FileManager.default.removeItem(atPath: dir)
            }
        }

        // WHEN: the platform installs the toolchain
        try await Swiftly.currentPlatform.install(SwiftlyTests.ctx, from: mockedToolchainFile, version: version, verbose: true)
        // THEN: the toolchain is extracted in the toolchains directory
        var toolchains = try await fs.ls(atPath: Swiftly.currentPlatform.swiftlyToolchainsDir(SwiftlyTests.ctx))
        #expect(1 == toolchains.count)

        // GIVEN: a second toolchain has been downloaded
        (mockedToolchainFile, version, tmpDir) = try await self.mockToolchainDownload(version: "5.8.0")
        cleanup += [tmpDir]
        // WHEN: the platform installs the toolchain
        try await Swiftly.currentPlatform.install(SwiftlyTests.ctx, from: mockedToolchainFile, version: version, verbose: true)
        // THEN: the toolchain is added to the toolchains directory
        toolchains = try await fs.ls(atPath: Swiftly.currentPlatform.swiftlyToolchainsDir(SwiftlyTests.ctx))
        #expect(2 == toolchains.count)

        // GIVEN: an identical toolchain has been downloaded
        (mockedToolchainFile, version, tmpDir) = try await self.mockToolchainDownload(version: "5.8.0")
        cleanup += [tmpDir]
        // WHEN: the platform installs the toolchain
        try await Swiftly.currentPlatform.install(SwiftlyTests.ctx, from: mockedToolchainFile, version: version, verbose: true)
        // THEN: the toolchains directory remains the same
        toolchains = try await fs.ls(atPath: Swiftly.currentPlatform.swiftlyToolchainsDir(SwiftlyTests.ctx))
        #expect(2 == toolchains.count)
    }

    @Test(.testHome(), .mockedSwiftlyVersion()) func uninstall() async throws {
        // GIVEN: toolchains have been downloaded, and installed
        var (mockedToolchainFile, version, tmpDir) = try await self.mockToolchainDownload(version: "5.8.0")
        var cleanup = [tmpDir]
        defer {
            for dir in cleanup {
                try? FileManager.default.removeItem(atPath: dir)
            }
        }
        try await Swiftly.currentPlatform.install(SwiftlyTests.ctx, from: mockedToolchainFile, version: version, verbose: true)
        (mockedToolchainFile, version, tmpDir) = try await self.mockToolchainDownload(version: "5.6.3")
        cleanup += [tmpDir]
        try await Swiftly.currentPlatform.install(SwiftlyTests.ctx, from: mockedToolchainFile, version: version, verbose: true)
        // WHEN: one of the toolchains is uninstalled
        try await Swiftly.currentPlatform.uninstall(SwiftlyTests.ctx, version, verbose: true)
        // THEN: there is only one remaining toolchain installed
        var toolchains = try await fs.ls(atPath: Swiftly.currentPlatform.swiftlyToolchainsDir(SwiftlyTests.ctx))
        #expect(1 == toolchains.count)

        // GIVEN; there is only one toolchain installed
        // WHEN: a non-existent toolchain is uninstalled
        try? await Swiftly.currentPlatform.uninstall(SwiftlyTests.ctx, ToolchainVersion(parsing: "5.9.1"), verbose: true)
        // THEN: there is the one remaining toolchain that is still installed
        toolchains = try await fs.ls(atPath: Swiftly.currentPlatform.swiftlyToolchainsDir(SwiftlyTests.ctx))
        #expect(1 == toolchains.count)

        // GIVEN: there is only one toolchain installed
        // WHEN: the last toolchain is uninstalled
        try await Swiftly.currentPlatform.uninstall(SwiftlyTests.ctx, ToolchainVersion(parsing: "5.8.0"), verbose: true)
        // THEN: there are no toolchains installed
        toolchains = try await fs.ls(atPath: Swiftly.currentPlatform.swiftlyToolchainsDir(SwiftlyTests.ctx))
        #expect(0 == toolchains.count)
    }

#if os(macOS)
    @Test(.mockedSwiftlyVersion(), .testHome(), arguments: ["swift", "lldb-dap"])
    func findXcodeTools(_ tool: String) async throws {
        // Command Line Tools installations may not include lldb-dap.
        let location = try await run(.path(FilePath("/usr/bin/xcrun")), arguments: ["--find", tool], output: .string(limit: 1024 * 10))
        guard location.terminationStatus.isSuccess else { return }

        let toolchainBin = try await Swiftly.currentPlatform.findToolchainLocation(SwiftlyTests.ctx, .xcode) / "usr/bin"
        let environment = try await Swiftly.currentPlatform.updateEnvironmentWithToolchain(
            SwiftlyTests.ctx,
            .custom(["PATH": toolchainBin.string]),
            .xcode,
            path: toolchainBin.string
        )

        let result = try await run(.path(FilePath("/usr/bin/which")), arguments: [tool], environment: environment, output: .string(limit: 1024 * 10))
        #expect(result.terminationStatus.isSuccess)
        #expect(result.standardOutput == location.standardOutput)
    }

    @Test(
        .mockedSwiftlyVersion(), .testHome(),
        arguments: [
            "/existing/tools:/usr/bin",
            "/existing tools/bin::/usr/bin:",
            "DEVELOPER_BIN:/existing/tools",
            "/existing/tools:DEVELOPER_BIN",
        ]
    )
    func xcodeDeveloperToolsPreservePath(_ originalPath: String) async throws {
        let developer = try await run(.path(FilePath("/usr/bin/xcode-select")), arguments: ["--print-path"], output: .string(limit: 1024 * 10))
        #expect(developer.terminationStatus.isSuccess)
        let directory = developer.standardOutput.trimmingCharacters(in: .newlines)
        let developerBin = (FilePath(directory) / "usr/bin").string
        let path = originalPath.replacingOccurrences(of: "DEVELOPER_BIN", with: developerBin)

        let environment = try await Swiftly.currentPlatform.updateEnvironmentWithToolchain(
            SwiftlyTests.ctx, .custom(["PATH": path]), .xcode, path: path
        )
        let result = try await run(.path(FilePath("/usr/bin/printenv")), arguments: ["PATH"], environment: environment, output: .string(limit: 1024 * 10))

        let expected = originalPath.contains("DEVELOPER_BIN") ? path : "\(path):\(developerBin)"
        #expect(result.terminationStatus.isSuccess)
        #expect(result.standardOutput == expected + "\n")
    }

    @Test(.mockedSwiftlyVersion(), .testHome()) func findXcodeToolchainLocation() async throws {
        // GIVEN: the xcode toolchain
        // AND there is xcode installed
        guard let swiftLocation = try? await run(.name("xcrun"), arguments: ["-f", "swift"], output: .string(limit: 1024 * 10)).standardOutput, swiftLocation != "" else {
            return
        }

        // WHEN: the location of the xcode toolchain can be found
        let toolchainLocation = try await Swiftly.currentPlatform.findToolchainLocation(SwiftlyTests.ctx, .xcodeVersion)

        // THEN: the xcode toolchain matches the currently selected xcode toolchain
        #expect(toolchainLocation.string == swiftLocation.replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: "/usr/bin/swift", with: ""))
    }
#endif

#if os(macOS) || os(Linux)
    @Test(
        .mockedSwiftlyVersion(),
        .mockHomeToolchains(),
        arguments: [
            "/a/b/c:SWIFTLY_BIN_DIR:/d/e/f",
            "SWIFTLY_BIN_DIR:/abcde",
            "/defgh:SWIFTLY_BIN_DIR",
            "/xyzabc:/1/3/4",
            "",
        ]
    ) func proxyEnv(_ path: String) async throws {
#if os(macOS)
        // Prevent platform environment variable from affecting the tests
        unsetenv("TOOLCHAINS")
        unsetenv("DEVELOPER_DIR")
#endif

        // GIVEN: a PATH that may contain the swiftly bin directory
        let env: Environment = .custom(["PATH": path.replacing("SWIFTLY_BIN_DIR", with: Swiftly.currentPlatform.swiftlyBinDir(SwiftlyTests.ctx).string)])

        // WHEN: proxying to an installed toolchain
        let newEnv = try await Swiftly.currentPlatform.proxyEnvironment(SwiftlyTests.ctx, env: env, toolchain: .newStable)

        // THEN: the toolchain's bin directory is added to the beginning of the PATH
        // #expect(newEnv.description == "")
        #expect(newEnv.description.contains("PATH: \"\((try await Swiftly.currentPlatform.findToolchainLocation(SwiftlyTests.ctx, .newStable)) / "usr/bin"):"))

        // AND: the swiftly bin directory is removed from the PATH
        #expect(!newEnv.description.contains(Swiftly.currentPlatform.swiftlyBinDir(SwiftlyTests.ctx).string))
        #expect(!newEnv.description.contains(Swiftly.currentPlatform.swiftlyBinDir(SwiftlyTests.ctx).string))
    }
#endif
}
