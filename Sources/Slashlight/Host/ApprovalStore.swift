import Foundation

struct Approval: Codable, Equatable {
    var fingerprint: String
    var permissions: ExtensionPermissions
    var approvedAt: Date
}

enum LaunchDecision: Equatable {
    case run(ExtensionPermissions)
    case runUpdated(ExtensionPermissions)
    case ask(new: ExtensionPermissions, keep: ExtensionPermissions?, isUpdate: Bool)
}

@MainActor
final class ApprovalStore {
    static let shared = ApprovalStore(url: Paths.approvals)

    private let url: URL
    private var approvals: [String: Approval]

    init(url: URL) {
        self.url = url
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        approvals = (try? Data(contentsOf: url)).flatMap { try? decoder.decode([String: Approval].self, from: $0) } ?? [:]
    }

    func decide(id: String, fingerprint: String, requested: ExtensionPermissions) -> LaunchDecision {
        guard var approval = approvals[id] else {
            return .ask(new: requested, keep: nil, isUpdate: false)
        }
        guard requested.isSubset(of: approval.permissions) else {
            return .ask(new: requested.adding(beyond: approval.permissions), keep: approval.permissions, isUpdate: true)
        }
        let filesChanged = approval.fingerprint != fingerprint
        let fewer = requested != approval.permissions
        if filesChanged || fewer {
            approval.fingerprint = fingerprint
            approval.permissions = requested
            approvals[id] = approval
            save()
        }
        return filesChanged && !fewer ? .runUpdated(requested) : .run(requested)
    }

    func approve(id: String, fingerprint: String, permissions: ExtensionPermissions) {
        approvals[id] = Approval(fingerprint: fingerprint, permissions: permissions, approvedAt: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)))
        save()
    }

    func revoke(id: String) {
        approvals[id] = nil
        save()
    }

    func approval(for id: String) -> Approval? { approvals[id] }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(approvals) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
