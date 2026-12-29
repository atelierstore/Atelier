import Foundation

/// Include Dev Builds, the switch a source's team gets (29 Dec 2026): off
/// unless the user turns it on, and kept outside the saved data, as
/// Include Pre-releases is, so sources need no schema change.
public struct DevBuildPreferences: @unchecked Sendable {
	private let defaults: UserDefaults

	public init(defaults: UserDefaults = .standard) {
		self.defaults = defaults
	}

	private func key(_ url: URL) -> String { "devBuilds.\(url.absoluteString)" }

	/// Whether the source at `url` lists its team's Dev builds.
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
	/// The source with its team's Dev builds, from the file its
	/// `devSourceURL` names, which is a source itself. Each of `dev`'s apps
	/// goes with the app it builds: the one with the same bundle ID and
	/// name, or the only one with its bundle ID. Its versions go first, as
	/// betas, while they're newer than every version the source lists, so
	/// a release of the same build or a later one hides them. An app the
	/// source doesn't list yet is added after the others.
	public func addingDevBuilds(from dev: Source) -> Source {
		var source = self
		for devApp in dev.apps {
			let builds = devApp.versions.map { version in
				var build = version
				build.isPrerelease = true
				return build
			}
			guard let index = source.apps.firstIndex(where: { $0.id == devApp.id }) ?? onlyApp(bundleID: devApp.bundleID, in: source.apps) else {
				guard !builds.isEmpty else { continue }
				var app = devApp
				app.versions = builds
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

/// The Dev builds file each source names, as its last refresh read it,
/// kept outside the saved data as Include Dev Builds is. A source has one
/// here only while the user's GitHub account could read the file, so the
/// switch is only shown to the source's team. Where the file is, as the
/// source last said, is kept apart, so a source that hasn't changed since
/// is read again after the user signs in.
public struct DevSourceCache: Sendable {
	public let directory: URL

	public init(directory: URL = DevSourceCache.defaultDirectory) {
		self.directory = directory
	}

	public static var defaultDirectory: URL {
		let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
		return support.appending(path: "DevSources", directoryHint: .isDirectory)
	}

	/// By a hash of the source's address, which can be longer than a file
	/// name may be.
	private func file(for sourceURL: URL, _ suffix: String) -> URL {
		var hash: UInt64 = 0xcbf2_9ce4_8422_2325
		for byte in sourceURL.absoluteString.utf8 {
			hash ^= UInt64(byte)
			hash = hash &* 0x100_0000_01b3
		}
		return directory.appending(path: String(format: "%016llx.", hash) + suffix)
	}

	/// Whether the last refresh of the source at `sourceURL` read its Dev
	/// builds.
	public func has(_ sourceURL: URL) -> Bool {
		FileManager.default.fileExists(atPath: file(for: sourceURL, "json").path)
	}

	/// The Dev builds the last refresh read for the source at `sourceURL`.
	public func source(for sourceURL: URL) -> Source? {
		guard let data = try? Data(contentsOf: file(for: sourceURL, "json")) else { return nil }
		return try? SourceParser.parse(data).source
	}

	public func store(_ data: Data, for sourceURL: URL) throws {
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		try data.write(to: file(for: sourceURL, "json"), options: .atomic)
	}

	/// Forgets the source's Dev builds, but not where they are.
	public func removeBuilds(_ sourceURL: URL) {
		try? FileManager.default.removeItem(at: file(for: sourceURL, "json"))
	}

	/// Whether Atelier has read the source at `sourceURL` since it began
	/// looking for Dev builds, so `address(of:)` is what it says.
	public func knowsAddress(of sourceURL: URL) -> Bool {
		FileManager.default.fileExists(atPath: file(for: sourceURL, "address").path)
	}

	/// Where the source at `sourceURL` said its Dev builds are when it was
	/// last downloaded: nil when it names none, or it hasn't been read yet.
	public func address(of sourceURL: URL) -> URL? {
		guard let text = try? String(contentsOf: file(for: sourceURL, "address"), encoding: .utf8) else { return nil }
		return URL(string: text)
	}

	/// Keeps where the source at `sourceURL` says its Dev builds are, nil
	/// when it names none, which forgets any it had.
	public func setAddress(_ address: URL?, of sourceURL: URL) throws {
		guard !knowsAddress(of: sourceURL) || self.address(of: sourceURL) != address else { return }
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		try Data((address?.absoluteString ?? "").utf8).write(to: file(for: sourceURL, "address"), options: .atomic)
		if address == nil { removeBuilds(sourceURL) }
	}

	/// Forgets everything about the source at `sourceURL`, as it's removed.
	public func remove(_ sourceURL: URL) {
		removeBuilds(sourceURL)
		try? FileManager.default.removeItem(at: file(for: sourceURL, "address"))
	}
}
