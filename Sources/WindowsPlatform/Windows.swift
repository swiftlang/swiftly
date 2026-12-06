import Foundation
import Subprocess
import SwiftlyCore
import SystemPackage
import WinSDK

/// `Platform` implementation for Windows systems.
public struct Windows: Platform {
    public init() {}

    public var defaultSwiftlyHomeDir: FilePath {
        // The Local AppData folder, the one %LOCALAPPDATA% normally points to.
        Self.knownFolder(FOLDERID_LocalAppData, name: "Local AppData") / "swiftly"
    }

    /// The path of one of Windows' known folders, such as `FOLDERID_LocalAppData`.
    private static func knownFolder(_ id: KNOWNFOLDERID, name: String) -> FilePath {
        var path: PWSTR?
        defer { CoTaskMemFree(path) }
        let result = withUnsafePointer(to: id) {
            SHGetKnownFolderPath($0, DWORD(KF_FLAG_DEFAULT.rawValue), nil, &path)
        }
        guard result == S_OK, let path else {
            fatalError("Couldn't find the \(name) folder (HRESULT \(result))")
        }
        return FilePath(platformString: path)
    }

    public func swiftlyBinDir(_ ctx: SwiftlyCoreContext) -> FilePath {
        ctx.mockedHomeDir.map { $0 / "bin" }
            ?? ProcessInfo.processInfo.environment["SWIFTLY_BIN_DIR"].map { FilePath($0) }
            ?? self.defaultSwiftlyHomeDir / "bin"
    }

    public func swiftlyToolchainsDir(_ ctx: SwiftlyCoreContext) -> FilePath {
        ctx.mockedHomeDir.map { $0 / "toolchains" }
            ?? ProcessInfo.processInfo.environment["SWIFTLY_TOOLCHAINS_DIR"].map { FilePath($0) }
            ?? self.defaultSwiftlyHomeDir / "toolchains"
    }

    public func escapePathForShell(_ path: FilePath) -> String {
        // Double quotes work for both cmd and PowerShell, and neither allows them inside a path.
        "\"\(path.string)\""
    }

    public var toolchainFileExtension: String {
        "exe"
    }

    public func install(
        _: SwiftlyCoreContext, from _: FilePath, version _: ToolchainVersion, verbose _: Bool
    ) async throws {
        throw Self.notSupportedYet("Installing toolchains")
    }

    public func extractSwiftlyAndInstall(_: SwiftlyCoreContext, from _: FilePath) async throws {
        throw Self.notSupportedYet("Installing swiftly")
    }

    public func uninstall(_: SwiftlyCoreContext, _: ToolchainVersion, verbose _: Bool) async throws {
        throw Self.notSupportedYet("Uninstalling toolchains")
    }

    public func getExecutableName() -> String {
        "swiftly-\(cpuArch)-unknown-windows-msvc.exe"
    }

    public func verifySwiftlySystemPrerequisites() async throws {
        // Nothing beyond Windows itself is needed to run swiftly.
    }

    public func verifySystemPrerequisitesForInstall(
        _: SwiftlyCoreContext, platformName _: String, version _: ToolchainVersion,
        requireSignatureValidation _: Bool
    ) async throws -> String? {
        throw Self.notSupportedYet("Installing toolchains")
    }

    public func verifyToolchainSignature(
        _: SwiftlyCoreContext, toolchainFile _: ToolchainFile, archive _: FilePath, verbose _: Bool
    ) async throws {
        throw Self.notSupportedYet("Verifying toolchain signatures")
    }

    public func verifySwiftlySignature(
        _: SwiftlyCoreContext, archiveDownloadURL _: URL, archive _: FilePath, verbose _: Bool
    ) async throws {
        throw Self.notSupportedYet("Verifying swiftly signatures")
    }

    public func detectPlatform(
        _: SwiftlyCoreContext, disableConfirmation _: Bool, platform _: String?
    ) async throws -> PlatformDefinition {
        PlatformDefinition(name: "win10", nameFull: "windows10", namePretty: "Windows 10")
    }

    public func getShell() async throws -> String {
        (Self.knownFolder(FOLDERID_System, name: "System") / "cmd.exe").string
    }

    public func discoverInstalledToolchains(_ ctx: SwiftlyCoreContext) async throws -> Set<ToolchainVersion>? {
        // Tests keep mocked toolchains in a mocked home and mustn't see what this machine has installed.
        guard ctx.mockedHomeDir == nil else {
            return nil
        }
        // TODO: Config.load calls this for every command, so even `swiftly --version` asks Windows
        // Installer. Commands that don't use toolchains shouldn't.
        return Set(self.installedToolchains(ctx).map(\.version))
    }

    public func findToolchainLocation(_ ctx: SwiftlyCoreContext, _ toolchain: ToolchainVersion) async throws -> FilePath {
        guard ctx.mockedHomeDir == nil else {
            return self.swiftlyToolchainsDir(ctx) / toolchain.identifier
        }
        guard let installed = self.installedToolchains(ctx).first(where: { $0.version == toolchain }) else {
            throw SwiftlyError(message: "Toolchain \(toolchain) isn't installed.")
        }
        return installed.root
    }

    /// The Swift versions Windows Installer has a toolchain registered for, with each toolchain's root.
    /// Versions that don't parse as a `ToolchainVersion` are left out.
    private func installedToolchains(_ ctx: SwiftlyCoreContext) -> [(version: ToolchainVersion, root: FilePath)] {
        MsiEnumeration.installed(cacheFile: self.swiftlyHomeDir(ctx) / "msi-cache.json").compactMap { swift in
            guard let root = swift.toolchain, let version = try? ToolchainVersion(parsing: swift.version) else {
                return nil
            }
            return (version, root)
        }
    }

    public func findToolchainBinDir(_ ctx: SwiftlyCoreContext, _ toolchain: ToolchainVersion) async throws -> FilePath {
        try await self.findToolchainLocation(ctx, toolchain) / "usr" / "bin"
    }

    public func updateEnvironmentWithToolchain(
        _: SwiftlyCoreContext, _ environment: Environment, _: ToolchainVersion, path _: String
    ) async throws -> Environment {
        environment
    }

    private static func notSupportedYet(_ operation: String) -> SwiftlyError {
        SwiftlyError(message: "\(operation) isn't supported on Windows yet.")
    }

    public static let currentPlatform: any Platform = Windows()
}
