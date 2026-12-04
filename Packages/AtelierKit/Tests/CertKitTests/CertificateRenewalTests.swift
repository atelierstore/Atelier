import Foundation
import XCTest
@testable import CertKit

/// Telling renewed files from the ones Atelier has (4 Dec 2026).
final class CertificateRenewalTests: XCTestCase {
	/// `p12`'s certificate with `profile`, as imported, with the profile
	/// running out on 10 Dec 2026: before the fixtures' renewed files.
	func stored(_ profile: String, p12: String = "signing.p12", name: String? = nil) throws -> StoredCertificate {
		let validated = try validated(profile, p12: p12)
		var stored = StoredCertificate(id: UUID(), addedAt: Fixture.utc(2026, 10, 20), certificate: validated.certificate, profile: validated.profile)
		stored.profile.expirationDate = Fixture.utc(2026, 12, 10)
		stored.customName = name
		return stored
	}

	func validated(_ profile: String, p12: String = "signing.p12") throws -> ValidatedCertificate {
		let files = CertificateFiles(p12: try Fixture.file(p12), profile: try Fixture.file(profile))
		return try CertificateImporter.validate(files, password: Fixture.password, openP12: Fixture.opener(certificateFrom: profile))
	}

	func testTheSameFiles() throws {
		let adHoc = try stored("adhoc.mobileprovision")
		let development = try stored("development.mobileprovision")
		XCTAssertEqual(CertificateRenewal.holder(of: try validated("development.mobileprovision"), among: [adHoc, development])?.id, development.id)
		XCTAssertNil(CertificateRenewal.holder(of: try validated("mismatched.mobileprovision", p12: "other.p12"), among: [adHoc, development]))
	}

	func testRenewedFilesAreForTheSameTeamAppIDAndKind() throws {
		// mismatched.mobileprovision: a development profile for TESTTEAM01.*
		// listing the other certificate, as development.mobileprovision does
		// signing.p12's.
		let renewed = try validated("mismatched.mobileprovision", p12: "other.p12")
		let adHoc = try stored("adhoc.mobileprovision")
		let development = try stored("development.mobileprovision")
		let enterprise = try stored("enterprise.mobileprovision")
		XCTAssertTrue(CertificateRenewal.signsSameApps(renewed, as: development))
		XCTAssertTrue(CertificateRenewal.signsSameApps(renewed, as: enterprise), "TESTTEAM01.* too, of another kind")
		XCTAssertFalse(CertificateRenewal.signsSameApps(renewed, as: adHoc), "TESTTEAM01.com.example.app")
		XCTAssertEqual(CertificateRenewal.renewed(by: renewed, among: [adHoc, development, enterprise]).map(\.id), [development.id], "only a development profile")

		var otherTeam = development
		otherTeam.profile.teamID = "OTHERTEAM2"
		XCTAssertFalse(CertificateRenewal.signsSameApps(renewed, as: otherTeam))
		XCTAssertTrue(CertificateRenewal.renewed(by: try validated("development.mobileprovision"), among: [development]).isEmpty, "not its own files")

		var later = development
		later.profile.expirationDate = Fixture.utc(2027, 1, 1)
		XCTAssertEqual(CertificateRenewal.expiry(of: renewed), Fixture.utc(2027, 1, 1))
		XCTAssertTrue(CertificateRenewal.renewed(by: renewed, among: [later]).isEmpty, "not running out later")
	}

	func testRenewalsByNameThenInUse() throws {
		let renewed = try validated("mismatched.mobileprovision", p12: "other.p12")
		let first = try stored("development.mobileprovision")
		let second = try stored("development.mobileprovision")
		var named = try stored("development.mobileprovision")
		named.certificate.commonName = renewed.certificate.commonName
		XCTAssertEqual(CertificateRenewal.renewed(by: renewed, among: [first, second]).map(\.id), [first.id, second.id], "as Certificates lists them")
		XCTAssertEqual(CertificateRenewal.renewed(by: renewed, among: [first, second], inUse: second.id).map(\.id), [second.id, first.id], "the one in use first")
		XCTAssertEqual(CertificateRenewal.renewed(by: renewed, among: [first, second, named], inUse: second.id).map(\.id), [named.id, second.id, first.id], "the one with the certificate's own name first")
	}

	func testARetiredCertificateTellsTheProfileThatListsIt() throws {
		let development = try stored("development.mobileprovision")
		var retired = RetiredCertificate(development, replacedBy: UUID())
		XCTAssertNotNil(retired.replacedBy)
		XCTAssertTrue(retired.signs(with: development.profile), "its own profile")
		XCTAssertTrue(retired.signs(with: try ProvisioningProfile(data: Fixture.data("adhoc.mobileprovision"))), "another profile that lists its certificate")
		XCTAssertFalse(retired.signs(with: try ProvisioningProfile(data: Fixture.data("mismatched.mobileprovision"))), "a profile for the other certificate")
		retired.certificateFingerprint = nil
		retired.profileUUID = nil
		XCTAssertFalse(retired.signs(with: development.profile), "not noted before #126")
		XCTAssertNil(RetiredCertificate(development).replacedBy, "deleted")
	}
}
