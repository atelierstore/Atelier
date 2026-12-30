import Foundation
import SourceKit

/// Dev sources (30 Dec 2026): files the user adds like a source, whose apps
/// name the sources they're Dev builds for. They never show as sources:
/// each source they name gets Include Dev Builds, and its apps their Dev
/// builds, as updates from that source. Usually kept in a private GitHub
/// repo, read through the user's GitHub sign-in. All of it only while
/// Settings › Developer › Dev Sources is on.
enum DevBuilds {
	static let preferences = DevBuildPreferences()
	static let store = DevSourceStore()

	/// Settings › Developer › Dev Sources.
	static var isOn: Bool { preferences.devSourcesOn(having: store) }

	/// The only Dev source Atelier takes its own Dev builds from: an update
	/// of Atelier gets the user's certificates and Apple ID session, so any
	/// other file naming Atelier's source is left out for it.
	static let ownDevSourceURL = URL(string: "https://raw.githubusercontent.com/atelierstore/atelier-dev/main/dev.json")!

	/// Whether the Dev source at `devURL` may give builds to the source at
	/// `sourceURL`.
	static func serves(_ devURL: URL, _ sourceURL: URL) -> Bool {
		sourceURL != SelfUpdate.sourceURL || devURL == ownDevSourceURL
	}

	/// The Dev sources, as last read, with builds for the source at `url`;
	/// none while Dev sources are off.
	static func sources(for url: URL) -> [(entry: DevSourceStore.Entry, source: Source)] {
		guard isOn else { return [] }
		return store.sources(for: url).filter { serves($0.entry.url, url) }
	}
}
