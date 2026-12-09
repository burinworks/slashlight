import Foundation

@MainActor
struct ScriptConsent {
    var store: ApprovalStore = .shared

    func requested(id: String, headers: ExtensionPermissions) -> ExtensionPermissions {
        var p = headers
        if store.isNetworkAllowed(id: id) { p.network = .any }
        return p
    }

    func check(id: String, title: String, url: URL, headers: ExtensionPermissions, declared: Bool)
        -> (granted: ExtensionPermissions?, request: ConsentRequest?) {
        let fingerprint = (try? ExtensionFingerprint.of(file: url)) ?? ""
        switch store.decide(id: id, fingerprint: fingerprint, requested: requested(id: id, headers: headers)) {
        case .run(let p), .runUpdated(let p):
            return (p, nil)
        case .ask(let new, _, let isUpdate):
            return (nil, ConsentRequest(id: id, title: title, source: ConsentRequest.source(url), lines: new.lines, why: [:],
                                        isUpdate: isUpdate, isUndeclaredScript: !declared && !isUpdate))
        }
    }

    func approve(id: String, url: URL, permissions: ExtensionPermissions) {
        store.approve(id: id, fingerprint: (try? ExtensionFingerprint.of(file: url)) ?? "", permissions: permissions)
    }

    func networkRequest(id: String, title: String, url: URL, headers: ExtensionPermissions) -> ConsentRequest? {
        guard requested(id: id, headers: headers).network != .any else { return nil }
        var any = ExtensionPermissions()
        any.network = .any
        return ConsentRequest(id: id, title: title, source: ConsentRequest.source(url), lines: any.lines, why: [:],
                              isUpdate: true, isUndeclaredScript: false)
    }

    func allowNetwork(id: String, url: URL, headers: ExtensionPermissions) {
        store.allowNetwork(id: id)
        approve(id: id, url: url, permissions: requested(id: id, headers: headers))
    }
}
