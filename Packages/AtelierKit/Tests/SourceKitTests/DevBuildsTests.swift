import XCTest
@testable import SourceKit

/// Include Dev Builds: a source's team's builds, from the file its
/// `atelierDevSource` names.
final class DevBuildsTests: XCTestCase {
	private func version(_ version: String, build: String? = nil, named name: String? = nil) -> AppVersion {
		AppVersion(
			version: version,
			buildVersion: build,
			marketingVersion: name,
			downloadURL: URL(string: "https://example.com/\(version)-\(build ?? "").ipa")!
		)
	}

	private func app(_ versions: AppVersion..., name: String = "Atelier", bundleID: String = "com.atelier.app") -> SourceApp {
		SourceApp(name: name, bundleID: bundleID, versions: versions)
	}

	private var released: Source {
		Source(name: "Atelier", apps: [
			app(version("0.8.1", build: "1195", named: "0.8.1-alpha"), version("0.8.0", build: "1150", named: "0.8.0-alpha")),
			app(version("0.9.12"), name: "Nuvio", bundleID: "com.nuvio.app"),
		])
	}

	private func names(_ app: SourceApp?) -> [String] {
		app?.versions.map(\.displayVersion) ?? []
	}

	func testTheSourceNamesItsDevBuildsFile() throws {
		let json = #"{"name": "Atelier", "atelierDevSource": "https://raw.githubusercontent.com/atelierstore/atelier-dev/main/dev.json", "apps": []}"#
		let parsed = try SourceParser.parse(Data(json.utf8))
		XCTAssertEqual(parsed.source.devSourceURL, URL(string: "https://raw.githubusercontent.com/atelierstore/atelier-dev/main/dev.json"))
		XCTAssertTrue(parsed.warnings.isEmpty)
		XCTAssertNil(try SourceParser.parse(Data(#"{"name": "A", "apps": []}"#.utf8)).source.devSourceURL)
		// Read with the user's GitHub account: never over plain HTTP.
		let insecure = try SourceParser.parse(Data(#"{"name": "A", "atelierDevSource": "http://example.com/dev.json", "apps": []}"#.utf8))
		XCTAssertNil(insecure.source.devSourceURL)
		XCTAssertEqual(insecure.warnings.map(\.path), ["atelierDevSource"])
	}

	func testDevGoesFirstAsABetaWhileItsNewerThanEveryRelease() {
		let dev = Source(name: "Atelier Dev", apps: [app(version("0.8.1", build: "1226", named: "Dev"))])
		let listed = released.addingDevBuilds(from: dev)
		let atelier = listed.app(bundleID: "com.atelier.app")
		XCTAssertEqual(names(atelier), ["Dev", "0.8.1-alpha", "0.8.0-alpha"])
		XCTAssertEqual(atelier?.versions.map(\.isBeta), [true, false, false])
		XCTAssertEqual(atelier?.latestVersion?.buildVersion, "1226")
		XCTAssertEqual(names(listed.app(bundleID: "com.nuvio.app")), ["0.9.12"], "other apps stay as they were")
		XCTAssertEqual(listed.apps.count, 2)
	}

	func testAReleaseAsNewHidesDev() {
		for (number, build) in [("0.8.1", "1195"), ("0.8.1", "1100"), ("0.8.0", "1300")] {
			let dev = Source(name: "Dev", apps: [app(version(number, build: build, named: "Dev"))])
			XCTAssertEqual(names(released.addingDevBuilds(from: dev).app(bundleID: "com.atelier.app")), ["0.8.1-alpha", "0.8.0-alpha"], "\(number) (\(build))")
		}
	}

	func testDevGoesWithTheOnlyAppWithItsBundleID() {
		let dev = Source(name: "Nuvio Dev", apps: [app(version("0.10", named: "0.10 Dev 3"), name: "Nuvio Dev", bundleID: "com.nuvio.app")])
		let listed = released.addingDevBuilds(from: dev)
		XCTAssertEqual(names(listed.app(bundleID: "com.nuvio.app")), ["0.10 Dev 3", "0.9.12"])
		XCTAssertEqual(listed.apps.count, 2)
	}

	func testAnAppTheSourceDoesntListYetComesAfterTheOthers() {
		let dev = Source(name: "Dev", apps: [
			app(version("0.1", named: "Dev"), name: "Sketch", bundleID: "com.atelier.sketch"),
			app(name: "Empty", bundleID: "com.atelier.empty"),
		])
		let listed = released.addingDevBuilds(from: dev)
		XCTAssertEqual(listed.apps.map(\.name), ["Atelier", "Nuvio", "Sketch"])
		XCTAssertEqual(listed.apps.last?.versions.map(\.isBeta), [true])
	}

	func testANameThatsAWordIsShownAlone() {
		XCTAssertEqual(AppVersion.heading("Dev"), "Dev")
		XCTAssertEqual(AppVersion.heading("0.8.1-alpha"), "Version 0.8.1-alpha")
		XCTAssertEqual(AppVersion.heading("0.10 Dev 3"), "Version 0.10 Dev 3")
		XCTAssertTrue(version("0.8.1", build: "1226", named: "Dev").isNamedWithWord)
		XCTAssertFalse(version("0.8.1", build: "1226").isNamedWithWord)
		XCTAssertFalse(version("0.10", named: "0.10 Dev 3").isNamedWithWord)
	}

	/// Each source's switch, off until it's turned on.
	func testDevBuildPreferences() throws {
		let preferences = DevBuildPreferences(defaults: try XCTUnwrap(UserDefaults(suiteName: "DevBuildPreferencesTests.\(UUID().uuidString)")))
		let url = URL(string: "https://example.com/apps.json")!
		XCTAssertFalse(preferences.includes(url))
		preferences.set(true, for: url)
		XCTAssertTrue(preferences.includes(url))
		XCTAssertFalse(preferences.includes(URL(string: "https://example.com/other.json")!))
		preferences.set(false, for: url)
		XCTAssertFalse(preferences.includes(url))
	}

	func testTheCacheKeepsWhereTheBuildsAreApartFromThem() throws {
		let directory = FileManager.default.temporaryDirectory.appending(path: "DevSourceCacheTests-\(UUID().uuidString)")
		defer { try? FileManager.default.removeItem(at: directory) }
		let cache = DevSourceCache(directory: directory)
		let source = URL(string: "https://example.com/apps.json")!
		let other = URL(string: "https://example.com/other.json")!
		let address = URL(string: "https://raw.githubusercontent.com/team/dev/main/dev.json")!
		XCTAssertFalse(cache.knowsAddress(of: source))
		XCTAssertFalse(cache.has(source))

		try cache.setAddress(address, of: source)
		try cache.store(Data(#"{"name": "Dev", "apps": [{"name": "A", "bundleIdentifier": "com.a", "versions": [{"version": "1.0", "downloadURL": "https://example.com/a.ipa"}]}]}"#.utf8), for: source)
		XCTAssertEqual(cache.address(of: source), address)
		XCTAssertTrue(cache.has(source))
		XCTAssertEqual(cache.source(for: source)?.apps.map(\.bundleID), ["com.a"])
		XCTAssertFalse(cache.has(other))

		// No longer readable: the switch goes, but the address stays for
		// after the user signs in.
		cache.removeBuilds(source)
		XCTAssertFalse(cache.has(source))
		XCTAssertEqual(cache.address(of: source), address)

		// The source no longer names one.
		try cache.store(Data("{}".utf8), for: source)
		try cache.setAddress(nil, of: source)
		XCTAssertTrue(cache.knowsAddress(of: source))
		XCTAssertNil(cache.address(of: source))
		XCTAssertFalse(cache.has(source))

		cache.remove(source)
		XCTAssertFalse(cache.knowsAddress(of: source))
	}
}
