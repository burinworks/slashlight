import Testing
@testable import Slashlight

@Suite("Palette text")
@MainActor
struct PaletteTextTests {
    @Test func eachTextChangeSearchesOnce() {
        let model = PaletteModel(host: Host.shared)
        let start = model.generation
        model.setText("a")
        #expect(model.generation == start + 1)
        model.setText("a")
        #expect(model.generation == start + 1)
        model.setText("ab")
        #expect(model.generation == start + 2)
    }

    @Test func goingHomeSearchesOnce() {
        let model = PaletteModel(host: Host.shared)
        model.setText("abc")
        let start = model.generation
        model.goHome()
        #expect(model.generation == start + 1)
        #expect(model.text.isEmpty)
    }
}
