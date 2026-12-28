import Foundation
import XCTest
@testable import CertKit

/// The certificate BariStore sends Atelier as a .p12 (#82), and where it
/// waits for its password. The fixtures come from make-sent-fixtures.sh.
final class SentCertificateTests: XCTestCase {
	var root: URL!

	override func setUpWithError() throws {
		root = FileManager.default.temporaryDirectory.appendingPathComponent("SentCertificateTests-\(UUID().uuidString)")
	}

	override func tearDownWithError() throws {
		try? FileManager.default.removeItem(at: root)
	}

	static let password = "k7m2pq9xtc"
	static let serial = "117F4EB423538503AC7D80ED223D1F87950CAF66"

	private func sent() throws -> SentCertificate {
		try SentCertificate(p12: Fixture.data("baristore.p12"), sender: BariStore.name)
	}

	private func store() throws -> CertificateStore {
		try CertificateStore(directory: root.appendingPathComponent("Certificates", isDirectory: true), secrets: InMemoryCertificateSecrets())
	}

	/// Documents, as BariStore writes into it.
	private func documents(_ name: String, _ data: Data) throws -> URL {
		let folder = root.appendingPathComponent("Documents", isDirectory: true)
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		let url = folder.appendingPathComponent(name)
		try data.write(to: url)
		return url
	}

	// MARK: Before the password

	func testReadsTheCertificateBeforeThePassword() throws {
		let certificate = try XCTUnwrap(sent().certificate)
		XCTAssertEqual(certificate.teamID, "A1B2C3D4E5")
		XCTAssertEqual(certificate.serialNumber, Self.serial)
		XCTAssertEqual(certificate.commonName, "Apple Development: alex.test@icloud.com (B2C3D4E5F6)")
	}

	func testFindsTheLockedKeyAndHowItsLocked() throws {
		let contents = try XCTUnwrap(PKCS12Contents(Fixture.data("baristore.p12")))
		let shrouded = try XCTUnwrap(contents.shroudedKey)
		let scheme = try XCTUnwrap(PBES2(shrouded.algorithm))
		XCTAssertEqual(scheme.prf, SentCertificate.OID.hmacSHA256)
		XCTAssertEqual(scheme.cipher, SentCertificate.OID.aes256CBC)
		XCTAssertEqual(scheme.keyLength, 32)
		XCTAssertEqual(scheme.iterations, 2048)
		XCTAssertEqual(scheme.iv.count, 16)
		XCTAssertFalse(scheme.salt.isEmpty)
	}

	func testALegacyP12HasNoCertificateToReadBeforeThePassword() throws {
		// make-fixtures.sh's, with the certificate encrypted too.
		XCTAssertNil(try SentCertificate(p12: Fixture.data("signing.p12"), sender: BariStore.name).certificate)
	}

	func testSomethingElseIsNoP12() {
		XCTAssertNil(PKCS12Contents(Data("not a p12".utf8)))
		XCTAssertNil(SentCertificate(p12: Data("not a p12".utf8), sender: BariStore.name).certificate)
	}

	func testTellsTheCertificatesKeyFromAnother() throws {
		let key = try Fixture.data("baristore-key.der")
		let certificate = try XCTUnwrap(sent().certificate)
		XCTAssertTrue(SentCertificate.isKey(key, of: certificate))
		let other = try SigningCertificate(der: ProvisioningProfile(data: Fixture.data("development.mobileprovision")).developerCertificates[0])
		XCTAssertFalse(SentCertificate.isKey(key, of: other))
		XCTAssertFalse(SentCertificate.isKey(Data("garbage".utf8), of: certificate))
	}

	// MARK: Kept, waiting

	func testMovesTheSentP12OutOfDocuments() throws {
		let store = try store()
		XCTAssertNil(store.sentCertificate)
		let url = try documents(BariStore.certificateFileName, Fixture.data("baristore.p12"))
		let kept = try XCTUnwrap(store.keepSentCertificate(from: url, sender: BariStore.name))
		XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "Documents goes into backups")
		XCTAssertEqual(kept.certificate?.serialNumber, Self.serial)
		XCTAssertEqual(store.sentCertificate, kept)
		XCTAssertEqual(store.sentCertificate?.sender, "BariStore")
		// Across launches.
		XCTAssertEqual(try self.store().sentCertificate, kept)
	}

	func testNothingSentIsNothingKept() throws {
		XCTAssertNil(try store().keepSentCertificate(from: root.appendingPathComponent("Documents/none.p12"), sender: BariStore.name))
	}

	func testANewSendReplacesTheOneWaiting() throws {
		let store = try store()
		try store.keepSentCertificate(from: documents(BariStore.certificateFileName, Fixture.data("signing.p12")), sender: BariStore.name)
		try store.keepSentCertificate(from: documents(BariStore.certificateFileName, Fixture.data("baristore.p12")), sender: BariStore.name)
		XCTAssertEqual(store.sentCertificate?.certificate?.serialNumber, Self.serial)
	}

	func testForgetsTheOneWaiting() throws {
		let store = try store()
		try store.keepSentCertificate(from: documents(BariStore.certificateFileName, Fixture.data("baristore.p12")), sender: BariStore.name)
		store.forgetSentCertificate()
		XCTAssertNil(store.sentCertificate)
	}

	func testKeepsAnOpenedOneAsTheInstallersWithItsSender() throws {
		let store = try store()
		let certificate = try XCTUnwrap(sent().certificate)
		let key = try Fixture.data("baristore-key.der")
		try store.keepInstallerCertificate(InstallerCertificate(teamID: "A1B2C3D4E5", privateKey: key, serialNumber: certificate.serialNumber, certificate: certificate, sender: BariStore.name))
		let kept = try XCTUnwrap(self.store().installerCertificate)
		XCTAssertEqual(kept.teamID, "A1B2C3D4E5")
		XCTAssertEqual(kept.privateKey, key)
		XCTAssertEqual(kept.certificate, certificate)
		XCTAssertEqual(kept.serialNumber, Self.serial)
		XCTAssertEqual(kept.sender, "BariStore")
		XCTAssertNil(kept.signIn, "BariStore sends no sign-in")
	}

	// MARK: The password

	#if canImport(CommonCrypto)
	func testOpensWithThePassword() throws {
		let opened = try sent().open(password: Self.password)
		XCTAssertEqual(opened.teamID, "A1B2C3D4E5")
		XCTAssertEqual(opened.privateKey, try Fixture.data("baristore-key.der"))
		XCTAssertEqual(opened.certificate?.serialNumber, Self.serial)
		XCTAssertEqual(opened.serialNumber, Self.serial)
		XCTAssertEqual(opened.sender, "BariStore")
		XCTAssertNil(opened.signIn)
	}

	func testTakesThePasswordWithSpacesAndCapitals() throws {
		XCTAssertEqual(try sent().open(password: "  K7M2PQ9XTC\n").teamID, "A1B2C3D4E5")
	}

	func testAWrongPasswordSaysSo() throws {
		for password in ["k7m2pq9xte", "", "   "] {
			XCTAssertThrowsError(try sent().open(password: password), password) { error in
				XCTAssertEqual(error as? SentCertificate.Problem, .wrongPassword)
			}
		}
	}

	func testTheStoreKeepsItWaitingUntilThePasswordOpensIt() throws {
		let store = try store()
		try store.keepSentCertificate(from: documents(BariStore.certificateFileName, Fixture.data("baristore.p12")), sender: BariStore.name)
		XCTAssertThrowsError(try store.openSentCertificate(password: "k7m2pq9xte"))
		XCTAssertNotNil(store.sentCertificate)
		XCTAssertNil(store.installerCertificate)

		let opened = try store.openSentCertificate(password: Self.password)
		XCTAssertNil(store.sentCertificate)
		XCTAssertEqual(store.installerCertificate?.privateKey, opened.privateKey)
		XCTAssertEqual(store.installerCertificate?.sender, "BariStore")
	}
	#endif

	#if canImport(Security)
	func testAnotherP12GoesThroughTheSecurityFramework() throws {
		// make-fixtures.sh's, which `SecPKCS12Import` opens.
		let sent = try SentCertificate(p12: Fixture.data("signing.p12"), sender: BariStore.name)
		let opened = try sent.open(password: Fixture.password)
		XCTAssertEqual(opened.teamID, "TESTTEAM01")
		XCTAssertEqual(opened.certificate?.serialNumber, Fixture.signingSerial)
		XCTAssertTrue(SentCertificate.isKey(opened.privateKey, of: try XCTUnwrap(opened.certificate)), "PKCS#1 from iOS, wrapped as PKCS#8")
		XCTAssertThrowsError(try sent.open(password: "wrong")) { error in
			XCTAssertEqual(error as? SentCertificate.Problem, .wrongPassword)
		}
	}
	#endif
}
