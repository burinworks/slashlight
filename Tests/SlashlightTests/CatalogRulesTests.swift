import Testing
@testable import Slashlight
import SlashlightCatalog

@Suite("Catalog rules")
@MainActor
struct CatalogRulesTests {
    @Test func reservedIDsCoverEveryBuiltIn() {
        let ids = Set(BuiltIns.all().map(\.manifest.id))
        #expect(ids.isSubset(of: CatalogRules.builtInIDs), "missing: \(ids.subtracting(CatalogRules.builtInIDs))")
    }
}
