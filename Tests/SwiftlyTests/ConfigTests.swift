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

import Foundation
import SystemPackage
import Testing

@testable import Swiftly
@testable import SwiftlyCore

@Suite struct ConfigTests {
    @Test(.testHome("configSortedKeys"))
    func saveUsesSortedObjectKeys() async throws {
        var config = try await Config.load()
        config.inUse = .oldStable
        config.installedToolchains = [.oldStable]
        config.latestSwiftlyVersion = SwiftlyCore.version
        config.lastSwiftlyVersionCheck = Date(timeIntervalSince1970: 1_700_000_000)
        try config.save()

        let path = Swiftly.currentPlatform.swiftlyConfigFile(SwiftlyTests.ctx)
        let contents = try String(contentsOfFile: path.string, encoding: .utf8)
        let lines = contents.split(separator: "\n")
        func keys(indentation: String) -> [String] {
            lines.filter { $0.hasPrefix(indentation + "\"") && $0.contains(":") }
                .map { String($0.split(separator: "\"")[1]) }
        }

        #expect(keys(indentation: "  ") == [
            "inUse", "installedToolchains", "lastSwiftlyVersionCheck",
            "latestSwiftlyVersion", "platform", "version",
        ])
        #expect(keys(indentation: "    ") == ["name", "nameFull", "namePretty"])
        #expect(try await Config.load() == config)
    }
}
