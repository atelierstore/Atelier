import Foundation
import SourceKit

/// Dev sources (30 Dec 2026): files the user adds like a source, whose apps
/// name the sources they're Dev builds for. They never show as sources:
/// each source they name gets Include Dev Builds, and its apps their Dev
/// builds, as updates from that source. Usually kept in a private GitHub
/// repo, read through the user's GitHub sign-in.
enum DevBuilds {
	static let preferences = DevBuildPreferences()
	static let store = DevSourceStore()

	/// The only Dev source Atelier takes its own Dev builds from: an update
	/// of Atelier gets the user's certificates and Apple ID session, so any
	/// other file naming Atelier's source is left out for it.
	static let ownDevSourceURL = URL(string: "https://raw.githubusercontent.com/atelierstore/atelier-dev/main/dev.json")!

	/// Whether the Dev source at `devURL` may give builds to the source at
	/// `sourceURL`.
	static func serves(_ devURL: URL, _ sourceURL: URL) -> Bool {
		sourceURL != SelfUpdate.sourceURL || devURL == ownDevSourceURL
	}

	/// The Dev sources, as last read, with builds for the source at `url`.
	static func sources(for url: URL) -> [(entry: DevSourceStore.Entry, source: Source)] {
		store.sources(for: url).filter { serves($0.entry.url, url) }
	}
}
