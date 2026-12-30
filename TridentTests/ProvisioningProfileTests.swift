import Foundation
import Testing
@testable import Trident

struct ProvisioningProfileTests {
    // De-identified structure of a real development profile (`security cms -D` output, with the
    // warning line security prints first). UDIDs are fake.
    func fixture() throws -> ProvisioningProfile {
        try #require(ProvisioningProfile.parse(try Fixture.text("provisioning-profile.txt")))
    }

    func device(_ id: String) -> Device {
        Device(id: id, name: "Test Phone", osVersion: "18.5", backend: .devicectl)
    }

    let app = AppBundleInfo(bundleIdentifier: "com.example.demo", displayName: "Demo")
    let beforeExpiry = ISO8601DateFormatter().date(from: "2026-12-11T00:00:00Z")!

    @Test func parsesDevicesAndExpiryDespiteWarningText() throws {
        let profile = try fixture()
        #expect(profile.provisionedDevices?.count == 3)
        #expect(profile.expirationDate == ISO8601DateFormatter().date(from: "2027-08-03T06:47:57Z"))
        #expect(!profile.provisionsAllDevices)
        #expect(ProvisioningProfile.parse("no plist here") == nil)
    }

    @Test func deviceNotInTheProfileIsAPreflightProblem() throws {
        let profile = try fixture()
        #expect(Preflight.problem(device: device("00000006-0000000000000006"), app: app, profile: profile, now: beforeExpiry) == nil)
        // Old 40-character UDIDs compare case-insensitively.
        #expect(Preflight.problem(device: device("0000000000000000000000000000000000000ABC"), app: app, profile: profile, now: beforeExpiry) == nil)
        let problem = Preflight.problem(device: device("00000009-0000000000000009"), app: app, profile: profile, now: beforeExpiry)
        #expect(problem?.contains("not in the app's provisioning profile") == true)
    }

    @Test func expiredProfileIsAProblemForEveryDevice() throws {
        let profile = try fixture()
        let later = ISO8601DateFormatter().date(from: "2027-09-01T00:00:00Z")!
        #expect(Preflight.problem(device: device("00000006-0000000000000006"), app: app, profile: profile, now: later)?.contains("expired") == true)
    }

    /// An App Store profile has no device list either; it is stopped, see StoreProfileTests.
    @Test func anEnterpriseProfileOrNoneNeverBlocks() {
        let enterprise = ProvisioningProfile(provisionsAllDevices: true)
        #expect(Preflight.problem(device: device("ANY"), app: app, profile: enterprise, now: beforeExpiry) == nil)
        #expect(Preflight.problem(device: device("ANY"), app: app, profile: nil, now: beforeExpiry) == nil)
    }

    @Test func plannerSkipsADeviceMissingFromTheProfileButCanBeOverridden() throws {
        let profile = try fixture()
        var outside = device("00000009-0000000000000009")
        outside.kind = .iPhone
        let plan = BatchPlanner.plan(checked: [outside.id], devices: [outside], appURL: URL(fileURLWithPath: "/tmp/D.app"),
                                     app: app, profile: profile, isBusy: false, now: beforeExpiry)
        guard case .skipped(_, true) = plan.jobs.first?.state else { Issue.record("not skipped"); return }
        let forced = BatchPlanner.plan(checked: [outside.id], devices: [outside], appURL: URL(fileURLWithPath: "/tmp/D.app"),
                                       app: app, profile: profile, overrides: [outside.id], isBusy: false, now: beforeExpiry)
        #expect(forced.jobs.first?.state == .queued)
    }
}
