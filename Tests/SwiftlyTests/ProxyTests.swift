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

    @Test(.mockedSwiftlyVersion(), .mockHomeToolchains()) func nestedDifferentToolSucceeds() async throws {
        Self.clearMacOSToolchainEnv()

        let tcBinDir = try await Swiftly.currentPlatform.findToolchainBinDir(SwiftlyTests.ctx, .newStable)
        let lldPath = tcBinDir / "ld.lld"
        let script = """
        #!/usr/bin/env sh
        echo "ld.lld:$SWIFTLY_PROXY_IN_PROGRESS"
        """
        try Data(script.utf8).write(to: lldPath)
        try await fs.chmod(atPath: lldPath, mode: 0o755)

        let cmdConfig = try await Proxy.proxyConfiguration(
            SwiftlyTests.ctx,
            toolchain: .newStable,
            binName: "ld.lld",
            arguments: ["--version"],
            proxyEnv: "clang"
        )

        let result = try await Subprocess.run(cmdConfig, output: .string(limit: 4096))
        #expect(result.terminationStatus.isSuccess)
        #expect(result.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines) == "ld.lld:clang:ld.lld")
    }

    @Test(
        .mockedSwiftlyVersion(),
        .mockHomeToolchains(),
        arguments: [
            ("swift", "swift", "swift -> swift"),
            ("clang:ld.lld", "clang", "clang -> ld.lld -> clang"),
        ]
    ) func repeatedToolCycleRejected(
        incomingProxyEnv: String,
        binName: String,
        expectedCycleList: String
    ) async throws {
        Self.clearMacOSToolchainEnv()

        do {
            _ = try await Proxy.proxyConfiguration(
                SwiftlyTests.ctx,
                toolchain: .newStable,
                binName: binName,
                arguments: ["--version"],
                proxyEnv: incomingProxyEnv
            )
            Issue.record("Expected circular proxy error for \(expectedCycleList)")
        } catch let error as SwiftlyError {
            #expect(error.message == "Circular swiftly proxy invocation: Cycle list: \(expectedCycleList)")
        }
    }
}
