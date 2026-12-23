import Foundation
@testable import Swiftly
@testable import SwiftlyCore
import Testing

@Suite struct LinkTests {
    enum ExistingLink: CaseIterable, Equatable, Sendable {
        case absent, live, dangling, danglingDeclined
    }

    /// Tests that enabling swiftly results in swiftlyBinDir being populated with symlinks.
    @Test(.testHomeMockedToolchain(), arguments: ExistingLink.allCases)
    func testLink(existingLink: ExistingLink) async throws {
        try await SwiftlyTests.withTestHome {
            let swiftlyBinDir = Swiftly.currentPlatform.swiftlyBinDir(SwiftlyTests.ctx)
            let swiftlyBinaryPath = swiftlyBinDir / "swiftly"
            let swiftVersionFilename = SwiftlyTests.ctx.currentDirectory / ".swift-version"

            // Configure a mock toolchain
            let versionString = "6.0.3"
            let toolchainVersion = try ToolchainVersion(parsing: versionString)
            try versionString.write(to: swiftVersionFilename, atomically: true, encoding: .utf8)

            // And start creating a mock folder structure for that toolchain.
            try "swiftly binary".write(to: swiftlyBinaryPath, atomically: true, encoding: .utf8)

            let toolchainDir = try await Swiftly.currentPlatform.findToolchainLocation(SwiftlyTests.ctx, toolchainVersion) / "usr" / "bin"
            try await fs.mkdir(.parents, atPath: toolchainDir)

            let proxies = ["swift-build", "swift-test", "swift-run"]
            let legacyTarget = SwiftlyTests.ctx.currentDirectory / "legacy-swift"
            if existingLink == .live {
                try "legacy tool".write(to: legacyTarget, atomically: true, encoding: .utf8)
            }
            for proxy in proxies {
                let proxyPath = toolchainDir / proxy
                try await fs.symlink(atPath: proxyPath, linkPath: swiftlyBinaryPath)
                if existingLink != .absent {
                    try await fs.symlink(atPath: swiftlyBinDir / proxy, linkPath: legacyTarget)
                }
            }

            if existingLink == .danglingDeclined {
                let output = try await SwiftlyTests.runWithMockedIO(Link.self, ["link"], input: ["n"], throws: SwiftlyError.self)
                #expect(output.contains("The following existing executables will be overwritten:"))
            } else {
                _ = try await SwiftlyTests.runWithMockedIO(Link.self, ["link", "--assume-yes"])
            }

            let enabledSwiftlyBinDirContents = try await fs.ls(atPath: swiftlyBinDir).sorted()
            let expectedProxies = (["swiftly"] + proxies).sorted()
            #expect(enabledSwiftlyBinDirContents == expectedProxies)
            for proxy in proxies {
                let expectedTarget = existingLink == .danglingDeclined ? legacyTarget : swiftlyBinaryPath
                #expect(try await fs.readlink(atPath: swiftlyBinDir / proxy) == expectedTarget)
            }
            if existingLink == .live {
                #expect(try String(contentsOf: legacyTarget, encoding: .utf8) == "legacy tool")
            }
        }
    }
}
