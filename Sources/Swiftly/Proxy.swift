import ArgumentParser
import Foundation
import Subprocess
import SwiftlyCore
import SystemPackage
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

@main
public enum Proxy {
    static let proxyInProgressEnvKey: Environment.Key = "SWIFTLY_PROXY_IN_PROGRESS"
    static let maxProxyDepth = 16

    static func makeProxyConfiguration(
        _ ctx: SwiftlyCoreContext,
        toolchain: ToolchainVersion,
        binName: String,
        arguments: [String],
        baseEnvironment: Environment = .inherit,
        incomingProxyEnv: String? = ProcessInfo.processInfo.environment[Proxy.proxyInProgressEnvKey.rawValue],
        currentExecutable: FilePath? = nil,
        maxProxyDepth: Int = Proxy.maxProxyDepth
    ) async throws -> Configuration {
        var proxyPath = incomingProxyEnv?
            .split(separator: ":")
            .map(String.init) ?? []
        proxyPath.append(binName)

        guard proxyPath.count <= maxProxyDepth else {
            throw SwiftlyError(
                message: "Circular swiftly proxy invocation: exceeded maximum proxy depth of \(maxProxyDepth). Cycle list: \(proxyPath.joined(separator: " -> "))"
            )
        }

        let env = try await Swiftly.currentPlatform.proxyEnvironment(ctx, env: baseEnvironment, toolchain: toolchain)
        let resolvedPath = try await Executable.name(binName).resolveExecutableFilePath(in: env)

        let selfExecutable: FilePath?
        if let currentExecutable {
            selfExecutable = currentExecutable
        } else {
            selfExecutable = await Self.currentExecutablePath(ctx)
        }

        if let selfExecutable, Self.refersToSameFile(resolvedPath, selfExecutable) {
            throw SwiftlyError(
                message: "Circular swiftly proxy invocation: '\(binName)' resolved to swiftly itself (\(resolvedPath)). Cycle list: \(proxyPath.joined(separator: " -> "))"
            )
        }

        return Configuration(
            executable: .path(resolvedPath),
            arguments: Arguments(arguments),
            environment: env.updating([
                Self.proxyInProgressEnvKey: proxyPath.joined(separator: ":"),
            ])
        )
    }

    static func currentExecutablePath(_ ctx: SwiftlyCoreContext) async -> FilePath? {
#if os(Linux)
        let procSelfExe = FilePath("/proc/self/exe")
        if (try? await fs.exists(atPath: procSelfExe)) == true {
            return procSelfExe
        }
#endif
        if let executablePath = Bundle.main.executablePath {
            return FilePath(executablePath)
        }
        return try? await Swiftly.currentPlatform.findSwiftlyBin(ctx)
    }

    static func fileIdentity(at path: FilePath) -> (device: UInt64, inode: UInt64)? {
#if canImport(Darwin) || canImport(Glibc) || canImport(Musl)
        var status = stat()
        guard path.string.withCString({ stat($0, &status) == 0 }) else {
            return nil
        }
        return (
            device: UInt64(truncatingIfNeeded: status.st_dev),
            inode: UInt64(truncatingIfNeeded: status.st_ino)
        )
#else
        return nil
#endif
    }

    static func refersToSameFile(_ lhs: FilePath, _ rhs: FilePath) -> Bool {
        if let lhsID = Self.fileIdentity(at: lhs),
           let rhsID = Self.fileIdentity(at: rhs)
        {
            return lhsID == rhsID
        }

        let resolvedLhs = URL(fileURLWithPath: lhs.string).resolvingSymlinksInPath().standardizedFileURL.path
        let resolvedRhs = URL(fileURLWithPath: rhs.string).resolvingSymlinksInPath().standardizedFileURL.path
        return resolvedLhs == resolvedRhs
    }

    static func main() async throws {
        let ctx = SwiftlyCoreContext()

        do {
            let zero = CommandLine.arguments[0]
            guard let binName = zero.components(separatedBy: "/").last else {
                fatalError("Could not determine the binary name for proxying")
            }

            guard binName != "swiftly" else {
                // Treat this as a swiftly invocation, but first check that we are installed, bootstrapping
                //  the installation process if we aren't.
                let configResult: Result<Config, any Error>
                do {
                    configResult = Result<Config, any Error>.success(try await Config.load(ctx))
                } catch {
                    configResult = Result<Config, any Error>.failure(error)
                }

                switch configResult {
                case .success:
                    await Swiftly.main()
                    return
                case let .failure(err):
                    guard CommandLine.arguments.count > 0 else { fatalError("argv is not set") }

                    if CommandLine.arguments.count == 1 {
                        // User ran swiftly with no extra arguments in an uninstalled environment, so we jump directly into
                        //  a simple init.
                        try await Init.execute(ctx, assumeYes: false, noModifyProfile: false, overwrite: false, platform: nil, verbose: false, skipInstall: false, quietShellFollowup: false)
                        return
                    } else if CommandLine.arguments.count >= 2 && ["init", "--generate-completion-script"].contains(CommandLine.arguments[1]) {
                        // Let the user run the init command or completion script generation with arguments, if any.
                        await Swiftly.main()
                        return
                    } else if CommandLine.arguments.count == 2 && ["--help", "--experimental-dump-help"].contains(CommandLine.arguments[1]) {
                        // Just print help information.
                        await Swiftly.main()
                        return
                    } else {
                        // This will throw if the configuration couldn't be loaded and give the user an actionable message.
                        throw err
                    }
                }
            }

            var config = try await Config.load(ctx)

            let (toolchain, result) = try await selectToolchain(ctx, config: &config)

            // Abort on any errors relating to swift version files
            if case let .swiftVersionFile(_, _, error) = result, let error = error {
                throw error
            }

            guard let toolchain = toolchain else {
                throw SwiftlyError(message: "No installed swift toolchain is selected from either from a .swift-version file, or the default. You can try using one that's already installed with `swiftly use <toolchain version>` or install a new toolchain to use with `swiftly install --use <toolchain version>`.")
            }

            let cmdConfig = try await Self.makeProxyConfiguration(
                ctx,
                toolchain: toolchain,
                binName: binName,
                arguments: Array(CommandLine.arguments[1...])
            )

            let cmdResult = try await Subprocess.run(
                cmdConfig,
                input: .currentStandardInput,
                output: .currentStandardOutput,
                error: .currentStandardError
            )

            if !cmdResult.terminationStatus.isSuccess {
                throw RunProgramError(terminationStatus: cmdResult.terminationStatus, config: cmdConfig)
            }
        } catch let terminated as RunProgramError {
            switch terminated.terminationStatus {
            case let .exited(code):
                exit(code)
            case .signaled:
                exit(1)
            }
        } catch let error as SwiftlyError {
            await ctx.message(error.message)
            exit(1)
        } catch {
            await ctx.message("\(error)")
            exit(1)
        }
    }
}
