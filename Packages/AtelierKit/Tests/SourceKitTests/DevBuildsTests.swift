import XCTest
@testable import SourceKit

/// Dev sources: files whose apps name the sources they're Dev builds for,
/// and Include Dev Builds on those sources.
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

	private let atelierURL = URL(string: "https://raw.githubusercontent.com/atelierstore/Atelier/source/source.json")!
	private let otherURL = URL(string: "https://example.com/apps.json")!

	private func dev(_ apps: SourceApp..., name: String = "Dev") -> Source {
		Source(name: name, apps: apps)
	}

	private func devApp(_ versions: AppVersion..., name: String = "Atelier", bundleID: String = "com.atelier.app", for urls: [URL]) -> SourceApp {
		SourceApp(name: name, bundleID: bundleID, versions: versions, devFor: urls)
	}

	func testEachAppNamesTheSourcesItsBuildsAreFor() throws {
		let json = #"""
			{"name": "Alex's Apps Dev", "apps": [
				{"name": "OctoSwitch", "bundleIdentifier": "fr.octoswitch.app", "atelierDevFor": "https://raw.githubusercontent.com/a-papadopoulos/OctoSwitch/source/source.json",
				 "versions": [{"version": "0.0.1", "buildVersion": "133", "marketingVersion": "Dev", "downloadURL": "https://example.com/o.ipa"}]},
				{"name": "Cantine", "bundleIdentifier": "gr.alxp.cantine", "atelierDevFor": ["EXAMPLE.com/apps.json", "http://example.com/insecure.json", "https://example.com/apps.json"],
				 "versions": [{"version": "1.3", "buildVersion": "58", "downloadURL": "https://example.com/c.ipa"}]}
			]}
			"""#
		let parsed = try SourceParser.parse(Data(json.utf8))
		XCTAssertTrue(parsed.source.isDevSource)
		XCTAssertEqual(parsed.source.apps.map(\.devFor), [
			[URL(string: "https://raw.githubusercontent.com/a-papadopoulos/OctoSwitch/source/source.json")!],
			[otherURL],
		], "normalized as an added source's address, once each")
		XCTAssertEqual(parsed.source.devTargets.count, 2)
		XCTAssertEqual(parsed.source.devApps(for: otherURL).map(\.name), ["Cantine"])
		XCTAssertEqual(parsed.warnings.map(\.path), ["apps[1] (gr.alxp.cantine).atelierDevFor[1]"])
		// A source as any other, and one that names its Dev file the 29 Dec
		// way, which no longer counts.
		XCTAssertFalse(try SourceParser.parse(Data(#"{"name": "A", "atelierDevSource": "https://example.com/dev.json", "apps": []}"#.utf8)).source.isDevSource)
	}

	func testAGitHubRepoCanBeNamedAndGetsItsAppsDevBuilds() throws {
		let json = #"""
			{"name": "Alex's Apps Dev", "apps": [
				{"name": "Unwall", "bundleIdentifier": "gr.alxp.unwall", "atelierDevFor": ["a-papadopoulos/unwall-safari", "https://github.com/a-papadopoulos/unwall-safari/releases"],
				 "versions": [{"version": "1.1", "buildVersion": "24", "marketingVersion": "Dev", "downloadURL": "https://example.com/u.ipa"}]}
			]}
			"""#
		let devSource = try SourceParser.parse(Data(json.utf8)).source
		let repo = try XCTUnwrap(GitHubRepo(shorthand: "a-papadopoulos/unwall-safari"))
		XCTAssertEqual(devSource.devTargets, [repo.sourceURL], "owner/repo and its address name the same repo")

		// As a GitHub repo lists it: the bundle ID read from its IPA, and its
		// releases' tags as versions.
		let releases = Source(name: "unwall-safari", apps: [
			app(version("1.0", build: "20"), name: "Unwall", bundleID: "gr.alxp.unwall"),
		])
		let unwall = releases.addingDevBuilds(from: [devSource], for: repo.sourceURL).app(bundleID: "gr.alxp.unwall")
		XCTAssertEqual(names(unwall), ["Dev", "1.0 (20)"])
		XCTAssertEqual(unwall?.versions.first?.isBeta, true)
	}

	func testDevGoesFirstAsABetaWhileItsNewerThanEveryRelease() {
		let devSource = dev(devApp(version("0.8.1", build: "1226", named: "Dev"), for: [atelierURL]))
		let listed = released.addingDevBuilds(from: [devSource], for: atelierURL)
		let atelier = listed.app(bundleID: "com.atelier.app")
		XCTAssertEqual(names(atelier), ["Dev", "0.8.1-alpha", "0.8.0-alpha"])
		XCTAssertEqual(atelier?.versions.map(\.isBeta), [true, false, false])
		XCTAssertEqual(atelier?.latestVersion?.buildVersion, "1226")
		XCTAssertEqual(names(listed.app(bundleID: "com.nuvio.app")), ["0.9.12"], "other apps stay as they were")
		XCTAssertEqual(listed.apps.count, 2)
	}

	func testOnlyTheBuildsForThisSourceJoinIt() {
		let devSource = dev(
			devApp(version("0.8.1", build: "1226", named: "Dev"), for: [otherURL]),
			devApp(version("0.10", named: "0.10 Dev 3"), name: "Nuvio", bundleID: "com.nuvio.app", for: [atelierURL, otherURL])
		)
		let listed = released.addingDevBuilds(from: [devSource], for: atelierURL)
		XCTAssertEqual(names(listed.app(bundleID: "com.atelier.app")), ["0.8.1-alpha", "0.8.0-alpha"])
		XCTAssertEqual(names(listed.app(bundleID: "com.nuvio.app")), ["0.10 Dev 3", "0.9.12"])
	}

	func testAReleaseAsNewHidesDev() {
		for (number, build) in [("0.8.1", "1195"), ("0.8.1", "1100"), ("0.8.0", "1300")] {
			let devSource = dev(devApp(version(number, build: build, named: "Dev"), for: [atelierURL]))
			XCTAssertEqual(names(released.addingDevBuilds(from: [devSource], for: atelierURL).app(bundleID: "com.atelier.app")), ["0.8.1-alpha", "0.8.0-alpha"], "\(number) (\(build))")
		}
	}

	func testOfTwoDevSourcesOnlyANewerBuildJoins() {
		let first = dev(devApp(version("0.8.1", build: "1230", named: "Dev"), for: [atelierURL]))
		let older = dev(devApp(version("0.8.1", build: "1226", named: "Dev"), for: [atelierURL]))
		let newer = dev(devApp(version("0.8.1", build: "1240", named: "Dev"), for: [atelierURL]))
		XCTAssertEqual(released.addingDevBuilds(from: [first, older], for: atelierURL).app(bundleID: "com.atelier.app")?.versions.map(\.buildVersion), ["1230", "1195", "1150"])
		XCTAssertEqual(released.addingDevBuilds(from: [first, newer], for: atelierURL).app(bundleID: "com.atelier.app")?.versions.map(\.buildVersion), ["1240", "1230", "1195", "1150"])
	}

	func testDevGoesWithTheOnlyAppWithItsBundleID() {
		let devSource = dev(devApp(version("0.10", named: "0.10 Dev 3"), name: "Nuvio Dev", bundleID: "com.nuvio.app", for: [atelierURL]))
		let listed = released.addingDevBuilds(from: [devSource], for: atelierURL)
		XCTAssertEqual(names(listed.app(bundleID: "com.nuvio.app")), ["0.10 Dev 3", "0.9.12"])
		XCTAssertEqual(listed.apps.count, 2)
	}

	func testAnAppTheSourceDoesntListYetComesAfterTheOthers() {
		let devSource = dev(
			devApp(version("0.1", named: "Dev"), name: "Sketch", bundleID: "com.atelier.sketch", for: [atelierURL]),
			devApp(name: "Empty", bundleID: "com.atelier.empty", for: [atelierURL])
		)
		let listed = released.addingDevBuilds(from: [devSource], for: atelierURL)
		XCTAssertEqual(listed.apps.map(\.name), ["Atelier", "Nuvio", "Sketch"])
		XCTAssertEqual(listed.apps.last?.versions.map(\.isBeta), [true])
		XCTAssertEqual(listed.apps.last?.devFor, [])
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

	func testTheStoreKeepsDevSourcesAndTheirFiles() throws {
		let directory = FileManager.default.temporaryDirectory.appending(path: "DevSourceStoreTests-\(UUID().uuidString)")
		defer { try? FileManager.default.removeItem(at: directory) }
		let store = DevSourceStore(directory: directory)
		let first = URL(string: "https://raw.githubusercontent.com/team/dev/main/dev.json")!
		let second = URL(string: "https://example.com/dev.json")!
		XCTAssertTrue(store.entries().isEmpty)

		try store.save(DevSourceStore.Entry(url: second, name: "Second", addedAt: Date(timeIntervalSince1970: 20)))
		try store.save(DevSourceStore.Entry(url: first, name: "First", addedAt: Date(timeIntervalSince1970: 10)))
		XCTAssertEqual(store.entries().map(\.name), ["First", "Second"], "in the order they were added")
		try store.store(Data(#"{"name": "Dev", "apps": [{"name": "A", "bundleIdentifier": "com.a", "atelierDevFor": "https://example.com/apps.json", "versions": [{"version": "1.0", "downloadURL": "https://example.com/a.ipa"}]}]}"#.utf8), for: first)
		XCTAssertEqual(store.source(for: first)?.apps.map(\.bundleID), ["com.a"])
		XCTAssertEqual(store.sources(for: otherURL).map { $0.entry.name }, ["First"])
		XCTAssertTrue(store.sources(for: atelierURL).isEmpty)

		var renamed = try XCTUnwrap(store.entry(for: first))
		renamed.name = "Renamed"
		try store.save(renamed)
		XCTAssertEqual(store.entries().map(\.name), ["Renamed", "Second"])

		// No longer readable: its builds go, but it stays, to read again.
		store.removeBuilds(first)
		XCTAssertNil(store.source(for: first))
		XCTAssertNotNil(store.entry(for: first))

		store.remove(first)
		XCTAssertNil(store.entry(for: first))
		XCTAssertEqual(store.entries().map(\.url), [second])
	}
}
