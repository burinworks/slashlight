import Foundation
import Testing
@testable import Slashlight

@Suite("Permission lines")
struct PermissionLinesTests {
    private func everything(_ network: ExtensionPermissions.Network) throws -> ExtensionPermissions {
        var p = ExtensionPermissions()
        p.network = network
        p.defaultSearch = true
        p.subprocesses = true
        p.open = true
        p.write = [try ExtensionPermissions.folder("~/Downloads")]
        p.read = [try ExtensionPermissions.folder("~/Downloads")]
        p.background = true
        return p
    }

    @Test func linesOrderAndRisk() throws {
        let any = try everything(.any)
        #expect(any.lines.map(\.key) == [.networkAny, .defaultSearch, .subprocesses, .open, .write, .read, .background])
        #expect(any.lines.first?.text == "Connect to any website or server")
        #expect(any.lines.first?.risk == .high)
        let read = any.lines.first { $0.key == .read }
        #expect(read?.text == "Read files in Downloads")
        #expect(read?.risk == .medium)
        #expect(any.lines.last?.risk == .low)

        let hosts = try everything(.hosts(["a.example"]))
        #expect(hosts.lines.map(\.key) == [.defaultSearch, .subprocesses, .open, .write, .networkHosts, .read, .background])
        #expect(hosts.lines.first { $0.key == .networkHosts }?.text == "Connect to a.example")
    }

    @Test func hostsJoinedWithAnd() throws {
        var p = ExtensionPermissions()
        p.network = .hosts(["api.vault.example", "*.vault-cdn.example"])
        #expect(p.lines.map(\.text) == ["Connect to api.vault.example and *.vault-cdn.example"])
    }

    @Test func otherFoldersKeepTilde() throws {
        var p = ExtensionPermissions()
        p.read = [try ExtensionPermissions.folder("~/Developer/notes")]
        #expect(p.lines.map(\.text) == ["Read files in ~/Developer/notes"])
    }

    @Test func summaryMatchesLines() throws {
        let p = try everything(.any)
        #expect(p.summary == p.lines.map(\.text))
    }

    @Test func addingBeyond() throws {
        let downloads = try ExtensionPermissions.folder("~/Downloads")
        var old = ExtensionPermissions()
        old.network = .hosts(["a.com"])
        var new = old
        new.network = .hosts(["a.com", "b.com"])
        new.read = [downloads]
        var expected = ExtensionPermissions()
        expected.network = .hosts(["b.com"])
        expected.read = [downloads]
        #expect(new.adding(beyond: old) == expected)
        #expect(old.isSubset(of: new))
        #expect(!new.isSubset(of: old))
        #expect(new.adding(beyond: new) == ExtensionPermissions())
    }

    @Test func anyCoversHosts() {
        var hosts = ExtensionPermissions()
        hosts.network = .hosts(["a.com"])
        var any = ExtensionPermissions()
        any.network = .any
        #expect(hosts.isSubset(of: any))
        #expect(!any.isSubset(of: hosts))
        #expect(hosts.adding(beyond: any) == ExtensionPermissions())
    }

    @Test func codableRoundTrip() throws {
        let p = try everything(.hosts(["a.example", "*.b.example"]))
        let back = try JSONDecoder().decode(ExtensionPermissions.self, from: JSONEncoder().encode(p))
        #expect(back == p)
    }
}
