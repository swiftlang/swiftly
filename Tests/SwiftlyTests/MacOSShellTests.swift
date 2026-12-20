//===----------------------------------------------------------------------===//
//
// This source file is part of the Swift.org open source project
//
// Copyright (c) 2026 Apple Inc. and the Swift project authors
// Licensed under Apache License v2.0 with Runtime Library Exception
//
// See https://swift.org/LICENSE.txt for license information
// See https://swift.org/CONTRIBUTORS.txt for the list of Swift project authors
//
//===----------------------------------------------------------------------===//

#if os(macOS)
import Foundation
@testable import MacOSPlatform
import Subprocess
@testable import SwiftlyCore
import SystemPackage
import Testing

@Suite struct MacOSShellTests {
    private func withDscl(_ script: String, body: (Executable) async throws -> Void) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let executable = directory.appendingPathComponent("dscl")
        try Data(("#!/bin/sh\n" + script + "\n").utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        try await body(.path(FilePath(executable.path)))
    }

    @Test(arguments: ["root", "swiftly"]) func readsAccountRecord(userName: String) async throws {
        // Directory Service record paths are based on account names, not home directories.
        try await self.withDscl("""
        [ "$#" -eq 4 ] || exit 185
        [ "$1" = . ] || exit 185
        [ "$2" = -read ] || exit 185
        [ "$3" = /Users/\(userName) ] || exit 185
        [ "$4" = UserShell ] || exit 185
        printf 'UserShell: /bin/bash\\n'
        """) { executable in
            let shell = try await MacOS().getShell(userName: userName, executable: executable)
            #expect(shell == "/bin/bash")
        }
    }

    @Test func failedLookupFallsBackToZsh() async throws {
        try await self.withDscl("exit 185") { executable in
            let shell = try await MacOS().getShell(userName: "root", executable: executable)
            #expect(shell == "/bin/zsh")
        }
    }

    @Test(arguments: [
        "",
        "UserShell: ",
        "UserShell:    ",
        "Unexpected: /bin/bash",
        "malformed output",
    ]) func unusableLookupFallsBackToZsh(output: String) async throws {
        try await self.withDscl("printf '%s\\n' '\(output)'") { executable in
            let shell = try await MacOS().getShell(userName: "root", executable: executable)
            #expect(shell == "/bin/zsh")
        }
    }

    @Test func launchFailureIsNotHidden() async throws {
        let executable = Executable.path(FilePath("/nonexistent-\(UUID().uuidString)/dscl"))
        await #expect(throws: (any Error).self) {
            try await MacOS().getShell(userName: "root", executable: executable)
        }
    }
}
#endif
