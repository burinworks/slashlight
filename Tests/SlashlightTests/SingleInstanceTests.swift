import Testing
@testable import Slashlight

@Suite("One Slashlight at a time") @MainActor
struct SingleInstanceTests {
    private let me = "/Applications/Slashlight.app"

    @Test func theOnlyCopyRuns() {
        #expect(SingleInstance.decide(myPath: me, others: []) == .run)
    }

    @Test func openingTheRunningCopyAgainHandsOffToIt() {
        let others = [SingleInstance.Instance(pid: 10, path: me)]
        #expect(SingleInstance.decide(myPath: me, others: others) == .handOff)
    }

    @Test func anotherCopyOfTheSameAppIsReplaced() {
        let others = [SingleInstance.Instance(pid: 10, path: "/Users/me/Downloads/Slashlight.app"),
                      SingleInstance.Instance(pid: 11, path: nil)]
        #expect(SingleInstance.decide(myPath: me, others: others) == .replace([10, 11]))
    }

    @Test func theSameCopyWinsOverOthersRunningAtOnce() {
        let others = [SingleInstance.Instance(pid: 10, path: "/tmp/Slashlight.app"), SingleInstance.Instance(pid: 11, path: me)]
        #expect(SingleInstance.decide(myPath: me, others: others) == .handOff)
    }
}
