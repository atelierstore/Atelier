import Foundation

/// Include Dev Builds, the switch each source a Dev source names gets
/// (29 Dec 2026): kept outside the saved data, as Include Pre-releases
/// is, so sources need no schema change. Adding a Dev source turns it on
/// for the sources the user picks then.
public struct DevBuildPreferences: @unchecked Sendable {
	private let defaults: UserDefaults

	public init(defaults: UserDefaults = .standard) {
		self.defaults = defaults
	}

	private func key(_ url: URL) -> String { "devBuilds.\(url.absoluteString)" }

	/// Whether the source at `url` lists the Dev builds Dev sources have
	/// for it.
	public func includes(_ url: URL) -> Bool {
		defaults.bool(forKey: key(url))
	}

	public func set(_ include: Bool, for url: URL) {
		if include {
			defaults.set(true, forKey: key(url))
		} else {
			defaults.removeObject(forKey: key(url))
		}
	}

	private static let switchKey = "devSources.on"

	/// Settings › Developer › Dev Sources (30 Dec 2026). Off, no Dev source
	/// is read and no Dev builds are listed; the Dev sources and each
	/// source's Include Dev Builds are kept for when it's back on. It starts
	/// off, except for someone who had already added a Dev source, whose
	/// builds go on as they were. That first answer is kept, so removing
	/// the last Dev source leaves it on.
	public func devSourcesOn(having store: DevSourceStore) -> Bool {
		if let on = defaults.object(forKey: Self.switchKey) as? Bool { return on }
		let on = !store.entries().isEmpty
		defaults.set(on, forKey: Self.switchKey)
		return on
	}

	public func setDevSourcesOn(_ on: Bool) {
		defaults.set(on, forKey: Self.switchKey)
	}
}

extension AppVersion {
	/// Named with a word rather than a number, as main's newest build of
	/// Atelier is named Dev, which says more than "a new build of the same
	/// version".
	public var isNamedWithWord: Bool {
		!(displayVersion.first?.isNumber ?? true)
	}

	/// What a version's notes are headed with: "Version 1.2", or a name
	/// that's a word alone, as "Dev" is.
	public static func heading(_ name: String) -> String {
		name.first?.isNumber ?? true ? "Version \(name)" : name
	}
}

extension Source {
	/// A Dev source (30 Dec 2026): a source file whose apps name the
	/// sources they're Dev builds for (`atelierDevFor`). The user adds it
	/// as a source, but it never shows as one: it gives each source it
	/// names Include Dev Builds, with its builds of that source's apps.
	public var isDevSource: Bool {
		apps.contains { !$0.devFor.isEmpty }
	}

	/// The sources a Dev source names, in the order its apps name them.
	public var devTargets: [URL] {
		var targets: [URL] = []
		for url in apps.flatMap(\.devFor) where !targets.contains(url) {
			targets.append(url)
		}
		return targets
	}

	/// The apps of a Dev source that are Dev builds for the source at `url`.
	public func devApps(for url: URL) -> [SourceApp] {
		apps.filter { $0.devFor.contains(url) }
	}

	/// The source at `url` with the Dev builds `devSources` have for it.
	/// Each Dev app goes with the app it builds: the one with the same
	/// bundle ID and name, or the only one with its bundle ID. Its versions
	/// go first, as betas, while they're newer than every version listed
	/// so far, so a release of the same build or a later one hides them,
	/// and of two Dev sources' builds of one app, only a newer one joins.
	/// An app the source doesn't list yet is added after the others.
	public func addingDevBuilds(from devSources: [Source], for url: URL) -> Source {
		var source = self
		for devApp in devSources.flatMap({ $0.devApps(for: url) }) {
			let builds = devApp.versions.map { version in
				var build = version
				build.isPrerelease = true
				return build
			}
			guard let index = source.apps.firstIndex(where: { $0.id == devApp.id }) ?? onlyApp(bundleID: devApp.bundleID, in: source.apps) else {
				guard !builds.isEmpty else { continue }
				var app = devApp
				app.versions = builds
				app.devFor = []
				source.apps.append(app)
				continue
			}
			let listed = source.apps[index].versions
			let newer = builds.filter { build in
				listed.allSatisfy { UpdateCheck.compare(build, $0) == .orderedDescending }
			}
			source.apps[index].versions = newer + listed
		}
		return source
	}

	private func onlyApp(bundleID: String, in apps: [SourceApp]) -> Int? {
		let matches = apps.indices.filter { apps[$0].bundleID == bundleID }
		return matches.count == 1 ? matches[0] : nil
	}
}

/// The Dev sources the user added, kept outside the saved data, as Include
/// Dev Builds is, so sources need no schema change: where each one is and
/// what its last refresh said, in `index.json`, and its file as that
/// refresh read it. A Dev source's file is there only while the user's
/// GitHub account could read it, so its builds, and the switch, are only
/// for the people who can read its repo.
public struct DevSourceStore: Sendable {
	/// An added Dev source.
	public struct Entry: Codable, Equatable, Sendable, Identifiable {
		public var url: URL
		/// As its file names it.
		public var name: String
		public var addedAt: Date
		public var lastRefreshedAt: Date?
		/// Why the last refresh couldn't read it.
		public var refreshError: String?
		/// Whether that's for want of a GitHub account that can read it.
		public var needsGitHubSignIn: Bool
		/// The sources its file named when the user last looked at what it
		/// gives them: in the add sheet, then on its page (31 Dec 2026).
		/// Any other it names is new. Nil for one added before that.
		public var seenTargets: [URL]?
		/// The names of the sources it names that the user doesn't have,
		/// by their address, as Atelier last read them, so they show by
		/// their own name rather than their repo's or site's.
		public var targetNames: [String: String]?

		public var id: URL { url }

		public init(url: URL, name: String, addedAt: Date, lastRefreshedAt: Date? = nil, refreshError: String? = nil, needsGitHubSignIn: Bool = false, seenTargets: [URL]? = nil, targetNames: [String: String]? = nil) {
			self.url = url
			self.name = name
			self.addedAt = addedAt
			self.lastRefreshedAt = lastRefreshedAt
			self.refreshError = refreshError
			self.needsGitHubSignIn = needsGitHubSignIn
			self.seenTargets = seenTargets
			self.targetNames = targetNames
		}

		/// The name Atelier last read for the source at `url` it names.
		public func name(of url: URL) -> String? {
			targetNames?[url.absoluteString]
		}
	}

	public let directory: URL

	public init(directory: URL = DevSourceStore.defaultDirectory) {
		self.directory = directory
	}

	public static var defaultDirectory: URL {
		support.appending(path: "DevBuildSources", directoryHint: .isDirectory)
	}

	private static var support: URL {
		FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
	}

	/// Forgets the Dev builds files the 29 Dec builds kept for the sources
	/// that named them with `atelierDevSource`, which no longer counts.
	public static func removeOldCache() {
		try? FileManager.default.removeItem(at: support.appending(path: "DevSources", directoryHint: .isDirectory))
	}

	private var index: URL { directory.appending(path: "index.json") }

	/// By a hash of the Dev source's address, which can be longer than a
	/// file name may be.
	private func file(for url: URL) -> URL {
		var hash: UInt64 = 0xcbf2_9ce4_8422_2325
		for byte in url.absoluteString.utf8 {
			hash ^= UInt64(byte)
			hash = hash &* 0x100_0000_01b3
		}
		return directory.appending(path: String(format: "%016llx.json", hash))
	}

	/// In the order they were added.
	public func entries() -> [Entry] {
		guard let data = try? Data(contentsOf: index), let entries = try? JSONDecoder().decode([Entry].self, from: data) else { return [] }
		return entries.sorted { $0.addedAt < $1.addedAt }
	}

	public func entry(for url: URL) -> Entry? {
		entries().first { $0.url == url }
	}

	/// Adds the entry, or replaces the one at its address.
	public func save(_ entry: Entry) throws {
		var entries = entries().filter { $0.url != entry.url }
		entries.append(entry)
		try write(entries)
	}

	/// Forgets the Dev source and its file.
	public func remove(_ url: URL) {
		try? write(entries().filter { $0.url != url })
		removeBuilds(url)
	}

	private func write(_ entries: [Entry]) throws {
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		try JSONEncoder().encode(entries).write(to: index, options: .atomic)
	}

	/// The Dev source's file, as its last refresh read it.
	public func source(for url: URL) -> Source? {
		guard let data = try? Data(contentsOf: file(for: url)) else { return nil }
		return try? SourceParser.parse(data).source
	}

	public func store(_ data: Data, for url: URL) throws {
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		try data.write(to: file(for: url), options: .atomic)
	}

	/// Forgets the Dev source's file, but not the Dev source: it's read
	/// again at the next refresh, as after the user signs in.
	public func removeBuilds(_ url: URL) {
		try? FileManager.default.removeItem(at: file(for: url))
	}

	/// The Dev sources whose file, as last read, has Dev builds for the
	/// source at `sourceURL`, in the order they were added.
	public func sources(for sourceURL: URL) -> [(entry: Entry, source: Source)] {
		entries().compactMap { entry in
			guard let source = source(for: entry.url), !source.devApps(for: sourceURL).isEmpty else { return nil }
			return (entry, source)
		}
	}
}
