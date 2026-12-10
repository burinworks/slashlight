import Foundation
import Testing
@testable import Slashlight
import SlashlightCatalog

@Suite("Catalog client")
@MainActor
final class CatalogClientTests {
    let f = CatalogFixture()

    deinit { f.cleanUp() }

    @Test func freshIndexLoads() async throws {
        let zip = f.zip(id: "hello")
        try f.publish([f.entry(id: "hello", zip: zip)])
        let c = f.client()
        await c.refresh(force: true)
        #expect(c.index?.entries.map(\.id) == ["hello"])
        #expect(c.lastError == nil)
        #expect(f.client().index?.entries.map(\.id) == ["hello"])
    }

    @Test func badSignatureKeepsCache() async throws {
        try f.publish([f.entry(id: "hello", zip: f.zip(id: "hello"))])
        let c = f.client()
        await c.refresh(force: true)
        try f.publish([f.entry(id: "evil", zip: f.zip(id: "evil"))], signature: CatalogSigning.sign(Data("x".utf8), privateKey: CatalogSigning.keygen().privateKey))
        await c.refresh(force: true)
        #expect(c.index?.entries.map(\.id) == ["hello"])
        #expect(c.lastError == "Couldn't verify the catalog")
    }

    @Test func htmlErrorPageKeepsCache() async throws {
        try f.publish([f.entry(id: "hello", zip: f.zip(id: "hello"))])
        let c = f.client()
        await c.refresh(force: true)
        StubProtocol.set(f.indexURL, status: 404, Data("<html>not found</html>".utf8))
        await c.refresh(force: true)
        #expect(c.index?.entries.map(\.id) == ["hello"])
        #expect(c.lastError == "Couldn't refresh")
    }

    @Test func captivePortalSaysCouldntRefresh() async throws {
        try f.publish([f.entry(id: "hello", zip: f.zip(id: "hello"))])
        StubProtocol.set(URL(string: "\(f.host)/index.json.sig")!, Data("<html>Log in to Wi-Fi</html>".utf8))
        let c = f.client()
        await c.refresh(force: true)
        #expect(c.lastError == "Couldn't refresh")
    }

    @Test func malformedEntriesAreDropped() async throws {
        let good = f.entry(id: "hello", zip: f.zip(id: "hello"))
        var http = f.entry(id: "plain", zip: f.zip(id: "plain"))
        http.artifact = URL(string: "http://github.com/x.zip")!
        var elsewhere = f.entry(id: "other", zip: f.zip(id: "other"))
        elsewhere.source = URL(string: "https://evil.example/x")!
        var spoof = f.entry(id: "spoof", zip: f.zip(id: "spoof"))
        spoof.title = "Safe\u{202E}"
        var badHash = f.entry(id: "hash", zip: f.zip(id: "hash"))
        badHash.sha256 = "zz"
        var badID = f.entry(id: "bad", zip: f.zip(id: "bad"))
        badID.id = "../bad"
        try f.publish([good, http, elsewhere, spoof, badHash, badID, good])
        let c = f.client(artifactHosts: [URL(string: f.host)!.host!, "github.com"])
        await c.refresh(force: true)
        #expect(c.index?.entries.map(\.id) == ["hello"])
    }

    @Test func offlineWithNoCache() async {
        let c = f.client()
        await c.refresh(force: true)
        #expect(c.index == nil)
        #expect(c.lastError == "Couldn't refresh")
    }

    @Test func olderIndexIsIgnored() async throws {
        try f.publish([f.entry(id: "hello", zip: f.zip(id: "hello"))], generated: Date())
        let c = f.client()
        await c.refresh(force: true)
        try f.publish([], generated: Date(timeIntervalSinceNow: -86400))
        await c.refresh(force: true)
        #expect(c.index?.entries.map(\.id) == ["hello"])
        #expect(c.lastError == "Couldn't verify the catalog")
    }

    @Test func cancelledRefreshRecordsNothing() async throws {
        try f.publish([f.entry(id: "hello", zip: f.zip(id: "hello"))])
        let c = f.client()
        let t = Task { await c.refresh(force: true) }
        t.cancel()
        await t.value
        #expect(c.lastError == nil)
        await c.refresh(force: false)
        #expect(c.index?.entries.map(\.id) == ["hello"])
    }

    @Test func refreshIsThrottled() async throws {
        try f.publish([f.entry(id: "hello", zip: f.zip(id: "hello"))])
        let c = f.client()
        await c.refresh(force: false)
        try f.publish([f.entry(id: "two", zip: f.zip(id: "two"))], generated: Date(timeIntervalSinceNow: 10))
        await c.refresh(force: false)
        #expect(c.index?.entries.map(\.id) == ["hello"])
        await c.refresh(force: true)
        #expect(c.index?.entries.map(\.id) == ["two"])
    }
}
