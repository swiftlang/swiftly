import Foundation
@testable import Swiftly
@testable import SwiftlyCore
import SystemPackage
import Testing

@Suite struct PostInstallScriptTests {
    @Test(.testHome())
    func writesScript() throws {
        let file = URL(fileURLWithPath: SwiftlyTests.ctx.currentDirectory.string).appendingPathComponent("install.sh")
        let script = "echo 'prepare dependencies'\n"
        try Install.writePostInstallScript(script, to: FilePath(file.path), version: .oldStable)
        #expect(try String(contentsOf: file, encoding: .utf8) == script)
    }

    @Test(.testHome())
    func explainsWriteFailureAndPreservesScript() throws {
        let file = URL(fileURLWithPath: SwiftlyTests.ctx.currentDirectory.string)
            .appendingPathComponent("missing directory/install.sh")
        let script = "echo 'prepare dependencies'\n"
        do {
            try Install.writePostInstallScript(script, to: FilePath(file.path), version: .oldStable)
            Issue.record("Expected writing to a missing directory to fail")
        } catch let error as SwiftlyError {
            #expect(error.message.contains("Swift 5.6.0"))
            #expect(error.message.contains("is installed"))
            #expect(error.message.contains(file.path))
            #expect(error.message.contains("could not be written"))
            #expect(error.message.contains(script))
        } catch {
            Issue.record("Expected a contextual Swiftly error, received: \(error)")
        }
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }
}
