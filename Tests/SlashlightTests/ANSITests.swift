import Testing
@testable import Slashlight

@Suite("ANSI colours")
struct ANSITests {
    @Test func redThenReset() {
        let runs = ANSI.runs("\u{1B}[31mred\u{1B}[0m plain")
        #expect(runs.map(\.text) == ["red", " plain"])
        #expect(runs[0].style.foreground == .palette(1))
        #expect(runs[1].style == ANSI.Style())
    }

    @Test func boldBrightAnd256AndTrueColour() {
        let runs = ANSI.runs("\u{1B}[1;92ma\u{1B}[38;5;208mb\u{1B}[48;2;1;2;3mc\u{1B}[22;39;49md")
        #expect(runs.map(\.text) == ["a", "b", "c", "d"])
        #expect(runs[0].style.bold && runs[0].style.foreground == .palette(10))
        #expect(runs[1].style.foreground == .palette(208))
        #expect(runs[2].style.background == .rgb(1, 2, 3))
        #expect(runs[3].style == ANSI.Style())
    }

    @Test func otherSequencesAreDropped() {
        #expect(ANSI.runs("a\u{1B}[2Kb\u{1B}[?25lc").map(\.text).joined() == "abc")
        #expect(ANSI.strip("\u{1B}[31mred\u{1B}[0m") == "red")
    }

    @Test func plainTextIsOneRun() {
        #expect(ANSI.runs("hello").map(\.text) == ["hello"])
    }
}
