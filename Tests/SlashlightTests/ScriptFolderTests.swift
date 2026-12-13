import Foundation
import Testing
@testable import Slashlight

@Suite("Script commands folder")
@MainActor
struct ScriptFolderTests {
    @Test func usesTheFolderItIsGiven() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("scripts-\(UUID().uuidString)")
        #expect(ScriptCommandsExtension(folder: url).folder == url)
    }

    @Test func defaultsToScriptCommandsUnderSupport() {
        #expect(ScriptCommandsExtension().folder == Paths.support.appendingPathComponent("script-commands", isDirectory: true))
    }
}
