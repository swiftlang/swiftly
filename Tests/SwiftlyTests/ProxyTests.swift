import Foundation
import Subprocess
@testable import Swiftly
@testable import SwiftlyCore
import SystemPackage
import Testing

#if canImport(Darwin)
import Darwin
#endif

@Suite struct ProxyTests {
    private static func clearMacOSToolchainEnv() {
#if os(macOS)
        // Prevent platform environment variables from affecting the tests
        unsetenv("TOOLCHAINS")
        unsetenv("DEVELOPER_DIR")
#endif
    }

    private static func writeExecutableScript(at path: FilePath, body: String) async throws {
        try Data(body.utf8).write(to: path)
        try await fs.chmod(atPath: path, mode: 0o755)
    }

    /// Issue #272: nested proxy invocation of a different tool (e.g. clang -> ld.lld) succeeds.
    @Test(.mockedSwiftlyVersion(), .mockHomeToolchains()) func nestedDifferentToolSucceeds() async throws {
        Self.clearMacOSToolchainEnv()

        let tcBinDir = try await Swiftly.currentPlatform.findToolchainBinDir(SwiftlyTests.ctx, .newStable)
        let lldPath = tcBinDir / "ld.lld"
        try await Self.writeExecutableScript(
            at: lldPath,
            body: """
            #!/usr/bin/env sh
            echo "ld.lld:$SWIFTLY_PROXY_IN_PROGRESS"
            """
        )

        let mockSwiftly = Swiftly.currentPlatform.swiftlyBinDir(SwiftlyTests.ctx) / "swiftly"
        try await Self.writeExecutableScript(at: mockSwiftly, body: "#!/usr/bin/env sh\nexit 0\n")

        let cmdConfig = try await Proxy.makeProxyConfiguration(
            SwiftlyTests.ctx,
            toolchain: .newStable,
            binName: "ld.lld",
            arguments: ["--version"],
            incomingProxyEnv: "clang",
            currentExecutable: mockSwiftly
        )

        let result = try await Subprocess.run(cmdConfig, output: .string(limit: 4096))
        #expect(result.terminationStatus.isSuccess)
        #expect(result.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines) == "ld.lld:clang:ld.lld")
    }

    /// Issue #589: nested proxy invocation of the same tool name (e.g. swift -> child swift) succeeds below max depth.
    @Test(.mockedSwiftlyVersion(), .mockHomeToolchains()) func nestedSameToolSucceedsWithinDepthLimit() async throws {
        Self.clearMacOSToolchainEnv()

        let tcBinDir = try await Swiftly.currentPlatform.findToolchainBinDir(SwiftlyTests.ctx, .newStable)
        let swiftPath = tcBinDir / "swift"
        try await Self.writeExecutableScript(
            at: swiftPath,
            body: """
            #!/usr/bin/env sh
            echo "swift:$SWIFTLY_PROXY_IN_PROGRESS"
            """
        )

        let mockSwiftly = Swiftly.currentPlatform.swiftlyBinDir(SwiftlyTests.ctx) / "swiftly"
        try await Self.writeExecutableScript(at: mockSwiftly, body: "#!/usr/bin/env sh\nexit 0\n")

        let cmdConfig = try await Proxy.makeProxyConfiguration(
            SwiftlyTests.ctx,
            toolchain: .newStable,
            binName: "swift",
            arguments: ["--version"],
            incomingProxyEnv: "swift",
            currentExecutable: mockSwiftly
        )

        let result = try await Subprocess.run(cmdConfig, output: .string(limit: 4096))
        #expect(result.terminationStatus.isSuccess)
        #expect(result.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines) == "swift:swift:swift")
    }

    /// Deeply nested proxy chains succeed up to maxProxyDepth and fail closed with the trace once exceeded.
    @Test(.mockedSwiftlyVersion(), .mockHomeToolchains()) func proxyDepthLimitBoundary() async throws {
        Self.clearMacOSToolchainEnv()

        let tcBinDir = try await Swiftly.currentPlatform.findToolchainBinDir(SwiftlyTests.ctx, .newStable)
        let swiftPath = tcBinDir / "swift"
        try await Self.writeExecutableScript(
            at: swiftPath,
            body: """
            #!/usr/bin/env sh
            echo "$SWIFTLY_PROXY_IN_PROGRESS"
            """
        )

        let mockSwiftly = Swiftly.currentPlatform.swiftlyBinDir(SwiftlyTests.ctx) / "swiftly"
        try await Self.writeExecutableScript(at: mockSwiftly, body: "#!/usr/bin/env sh\nexit 0\n")

        let maxDepth = 4
        let atLimitIncoming = Array(repeating: "swift", count: maxDepth - 1).joined(separator: ":")
        let atLimitConfig = try await Proxy.makeProxyConfiguration(
            SwiftlyTests.ctx,
            toolchain: .newStable,
            binName: "swift",
            arguments: [],
            incomingProxyEnv: atLimitIncoming,
            currentExecutable: mockSwiftly,
            maxProxyDepth: maxDepth
        )
        let atLimitResult = try await Subprocess.run(atLimitConfig, output: .string(limit: 4096))
        #expect(atLimitResult.terminationStatus.isSuccess)
        #expect(
            atLimitResult.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines)
                == Array(repeating: "swift", count: maxDepth).joined(separator: ":")
        )

        let overLimitIncoming = ["swift", "clang", "swift", "ld.lld"].joined(separator: ":")
        do {
            _ = try await Proxy.makeProxyConfiguration(
                SwiftlyTests.ctx,
                toolchain: .newStable,
                binName: "swift",
                arguments: [],
                incomingProxyEnv: overLimitIncoming,
                currentExecutable: mockSwiftly,
                maxProxyDepth: maxDepth
            )
            Issue.record("Expected circular proxy error when exceeding maxProxyDepth")
        } catch let error as SwiftlyError {
            #expect(error.message.contains("Circular swiftly proxy invocation"))
            #expect(error.message.contains("maximum proxy depth of \(maxDepth)"))
            #expect(error.message.contains("swift -> clang -> swift -> ld.lld -> swift"))
        }
    }

    /// Direct self-execution via symlink, chained symlink, or hard link fails closed at depth 1.
    @Test(.mockedSwiftlyVersion(), .mockHomeToolchains()) func directSelfTargetFailsAtDepthOne() async throws {
        Self.clearMacOSToolchainEnv()

        let tcBinDir = try await Swiftly.currentPlatform.findToolchainBinDir(SwiftlyTests.ctx, .newStable)
        let swiftlyBinDir = Swiftly.currentPlatform.swiftlyBinDir(SwiftlyTests.ctx)
        let mockSwiftly = swiftlyBinDir / "swiftly"
        try await Self.writeExecutableScript(at: mockSwiftly, body: "#!/usr/bin/env sh\nexit 0\n")

        let directSymlink = tcBinDir / "self-symlink"
        try await fs.symlink(atPath: directSymlink, linkPath: mockSwiftly)

        let midSymlink = swiftlyBinDir / "self-mid"
        try await fs.symlink(atPath: midSymlink, linkPath: mockSwiftly)
        let chainedSymlink = tcBinDir / "self-chain"
        try await fs.symlink(atPath: chainedSymlink, linkPath: midSymlink)

        let hardlink = tcBinDir / "self-hardlink"
        try FileManager.default.linkItem(atPath: mockSwiftly.string, toPath: hardlink.string)

        for tool in ["self-symlink", "self-chain", "self-hardlink"] {
            do {
                _ = try await Proxy.makeProxyConfiguration(
                    SwiftlyTests.ctx,
                    toolchain: .newStable,
                    binName: tool,
                    arguments: [],
                    incomingProxyEnv: nil,
                    currentExecutable: mockSwiftly
                )
                Issue.record("Expected circular proxy error for self-targeting tool '\(tool)'")
            } catch let error as SwiftlyError {
                #expect(error.message.contains("Circular swiftly proxy invocation"))
                #expect(error.message.contains("resolved to swiftly itself"))
                #expect(error.message.contains(tool))
            }
        }
    }

    /// Direct file-identity comparison handles symlinks, hard links, and distinct files.
    @Test(.testHome("proxyFileIdentity")) func refersToSameFileChecks() async throws {
        let dir = SwiftlyTests.ctx.mockedHomeDir! / "identity"
        try await fs.mkdir(.parents, atPath: dir)

        let target = dir / "swiftly"
        let other = dir / "other"
        try await Self.writeExecutableScript(at: target, body: "#!/usr/bin/env sh\nexit 0\n")
        try await Self.writeExecutableScript(at: other, body: "#!/usr/bin/env sh\nexit 0\n")

        let symlink = dir / "symlink"
        try await fs.symlink(atPath: symlink, linkPath: target)

        let hardlink = dir / "hardlink"
        try FileManager.default.linkItem(atPath: target.string, toPath: hardlink.string)

        #expect(Proxy.refersToSameFile(target, target))
        #expect(Proxy.refersToSameFile(symlink, target))
        #expect(Proxy.refersToSameFile(hardlink, target))
        #expect(!Proxy.refersToSameFile(other, target))
    }
}
