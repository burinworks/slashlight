import Foundation
import SlashlightKit
import Testing
@testable import Slashlight

@Suite("Slash opens extensions by command name") @MainActor
struct SlashCommandTests {
    private final class Fake: Extension {
        let id: String
        let name: String?
        let hasView: Bool
        init(_ id: String, _ name: String?, view: Bool = true) { self.id = id; self.name = name; self.hasView = view; super.init() }
        override var manifest: Manifest { Manifest(id: id, title: id.capitalized, icon: .symbol("circle")) }
        override var triggers: [Trigger] { name.map { [.command($0)] } ?? [.commands] }
        override func rootView() -> ListView? { hasView ? ListView(title: id) { _ in [] } : nil }
    }

    private let all: [Extension] = [Fake("store", "store"), Fake("snippets", "snippets"), Fake("system", "system"),
                                    Fake("windows", "windows"), Fake("commands", nil), Fake("hidden", "stats", view: false)]

    private func ids(_ text: String) -> [String] { PaletteModel.slashMatches(text, in: all).map(\.manifest.id) }

    @Test func theFullNameOpensThatExtension() {
        #expect(ids("store") == ["store"])
        #expect(ids("Store ") == ["store"])
    }

    @Test func aPrefixListsEveryMatchShortestFirst() {
        #expect(ids("s") == ["store", "system", "snippets"])
        #expect(ids("sto") == ["store"])
    }

    @Test func lettersInsideANameDoNotMatch() {
        #expect(ids("tore").isEmpty)
        #expect(ids("restore").isEmpty)
    }

    @Test func extensionsWithoutAScreenOrCommandNameAreLeftOut() {
        #expect(ids("stats").isEmpty)
        #expect(ids("commands").isEmpty)
    }

    @Test func argumentsAfterTheNameAreCommandsNotExtensions() {
        #expect(ids("store sparkle").isEmpty)
        #expect(ids("").isEmpty)
    }
}
