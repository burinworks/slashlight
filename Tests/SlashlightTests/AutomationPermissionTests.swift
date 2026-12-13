import Testing
@testable import Slashlight

@Suite("Automation permission")
struct AutomationPermissionTests {
    @Test func oneDenialMeansOff() {
        #expect(Permissions.combine([.granted, .denied, nil]) == .denied)
    }

    @Test func grantedWhenAnyTargetGrantedAndNoneDenied() {
        #expect(Permissions.combine([.granted, .notAsked, nil]) == .granted)
    }

    @Test func notAskedWhenNothingIsKnown() {
        #expect(Permissions.combine([nil, nil]) == .notAsked)
        #expect(Permissions.combine([.notAsked]) == .notAsked)
    }

    @Test func isGrantedFollowsTheRealState() {
        #expect(Permissions.isGranted(.automation) == (Permissions.automation != .denied))
    }
}
