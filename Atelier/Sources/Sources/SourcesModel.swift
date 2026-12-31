import Foundation
import GitHubKit
import Observation
import AtelierCore
import SourceKit

/// The user's sources (#13): adding one, refreshing them and removing them.
/// The list itself comes from the store through `@Query`. Atelier's own
/// source is one of them from the start (#24).
@MainActor
@Observable
final class SourcesModel {
	/// A source being added, shown in the add sheet.
	struct Draft {
		/// The add sheet's tabs: Dev only while Dev sources are on.
		enum Tab {
			case altStore
			case gitHub
			case dev
		}

		enum Phase {
			case editing
			case checking
			/// Downloaded and shown under the field, waiting for the user to
			/// tap Add Source (#83).
			case confirming(SourceLibrary.Preview)
		}

		var tab = Tab.altStore
		/// The AltStore and Dev tabs' field, which they share, so a source
		/// loaded on the wrong one moves to the other as it is.
		var input = ""
		/// The GitHub tab's field: a search, or the repo being added.
		var search = ""
		var phase = Phase.editing
		var error: String?
		/// With `error`, when none of the user's GitHub accounts can see a
		/// repo of this organization: it may have to approve Atelier (#74).
		var organization: String?
		/// The source's Include Pre-releases (#104): off, unless all it
		/// lists are betas.
		var includesPrereleases = false
		/// For a Dev source, the sources it names that keep Include Dev
		/// Builds on as it's added: at first, each one the user has.
		var includesDevBuilds: Set<URL> = []
		/// For a Dev source, the sources it names that the user doesn't
		/// have, as they load to be added from the sheet.
		var namedSources: [URL: NamedSource] = [:]
		/// What the link that opened the sheet is for, until the user changes
		/// the source (#93): the sheet shows only the source's tab, and for an
		/// app or an install, a note on why it needs the source.
		var link: LinkPurpose?

		var preview: SourceLibrary.Preview? {
			if case .confirming(let preview) = phase { return preview }
			return nil
		}

		/// The source shown on `tab`: a GitHub repo shows on the GitHub tab,
		/// any other source on the AltStore and Dev tabs, each saying when
		/// it's the other's.
		func preview(on tab: Tab) -> SourceLibrary.Preview? {
			guard let preview, (preview.gitHubRepo != nil) == (tab == .gitHub) else { return nil }
			return preview
		}

		var isChecking: Bool {
			if case .checking = phase { return true }
			return false
		}

		/// The app an app or install link is for, as the source shows it to
		/// be listed, with or without its betas (#104): by its bundle ID, or
		/// by the IPA, one of its versions or their builds (#30).
		var linkedApp: SourceApp? {
			guard let preview, let link else { return nil }
			let apps = preview.source.listing(prereleases: includesPrereleases).apps
			switch link {
			case .source:
				return nil
			case .app(let bundleID):
				return apps.first { $0.bundleID == bundleID }
					?? apps.first { $0.bundleID.caseInsensitiveCompare(bundleID) == .orderedSame }
			case .install(let ipa):
				return apps.first { app in app.versions.contains { $0.downloading(ipa) != nil } }
			}
		}
	}

	/// A source a Dev source being added names, which the user doesn't
	/// have: loading, loaded to add from the sheet, or why it couldn't.
	enum NamedSource {
		case loading
		case loaded(SourceLibrary.Preview)
		case failed(String)
	}

	/// The page of an added Dev source (31 Dec 2026): the sources its file
	/// names that were new as the user opened it, those the user doesn't
	/// have as they load, to add from there, and those they added there.
	struct DevPage {
		let url: URL
		var new: Set<URL> = []
		var named: [URL: NamedSource] = [:]
		var addedHere: Set<URL> = []
	}

	/// What a link that opens the add sheet is for (#93).
	enum LinkPurpose: Equatable {
		/// The source alone.
		case source
		/// The app with this bundle ID, shown once the source is added.
		case app(bundleID: String)
		/// The IPA at this address, installed once the source is added.
		case install(URL)
	}

	/// Non-nil while the add sheet is showing.
	var draft: Draft?
	/// The Dev source whose page was opened last.
	private(set) var devPage: DevPage?
	/// What the link that opened the add sheet was for, as of the last
	/// source added from the sheet (#93), when the sheet showed the app the
	/// link is for: nil otherwise, as when no link opened it or the user
	/// changed the source. An install link's app installs then without
	/// asking again, as the sheet said it would.
	private(set) var lastAddedLink: LinkPurpose?
	private(set) var isRefreshing = false
	/// Set when removing a source fails.
	var error: String?
	/// Turning a source's pre-releases off while betas from it are
	/// installed, waiting for the user to confirm (#104).
	var prereleasesOff: PrereleasesOff?
	/// The sources whose last refresh found them in a GitHub repo that only
	/// an account can read, while there's none (#134), kept by `RootView`
	/// from the saved sources.
	var signInNeeded: Set<URL> = []

	private let library: SourceLibrary
	private var checkTask: Task<Void, Never>?
	/// The refresh under way, which one after the GitHub accounts changed
	/// waits for, and its number, so only the last one says it's done.
	private var refreshing: Task<Void, Never>?
	private var refreshCount = 0
	/// Goes up as a source's Include Pre-releases changes, which isn't in
	/// the saved data, so what shows the setting follows it (#104).
	private var prereleaseSettingChanges = 0
	/// The same for Include Dev Builds, and for the Dev sources: added,
	/// removed or read again.
	private var devBuildChanges = 0
	/// Goes up as a Dev source is added or removed, for `RootView` to
	/// build the catalog again, with or without its builds. A refresh reads
	/// them before the sources, whose refresh builds it.
	private(set) var devSourceChanges = 0

	init(library: SourceLibrary) {
		self.library = library
		// Named as its JSON names it, also in a copy of Atelier before the
		// first refresh, which a private repo needs a GitHub sign-in for
		// (#113).
		try? library.addBuiltIn(at: SelfUpdate.sourceURL, name: SelfUpdate.sourceName)
		DevSourceStore.removeOldCache()
	}

	/// Whether the source at `url` lists its betas (#104), for views to show
	/// and follow.
	func listsPrereleases(_ url: URL) -> Bool {
		_ = prereleaseSettingChanges
		return Prereleases.preferences.includes(url)
	}

	/// Whether a Dev source the user added has builds for the source at
	/// `url`, as the user's GitHub account could read it at the last
	/// refresh, so the source offers Include Dev Builds.
	func offersDevBuilds(_ url: URL) -> Bool {
		_ = devBuildChanges
		return !DevBuilds.sources(for: url).isEmpty
	}

	/// Whether the source at `url` lists the Dev builds Dev sources have
	/// for it.
	func listsDevBuilds(_ url: URL) -> Bool {
		offersDevBuilds(url) && DevBuilds.preferences.includes(url)
	}

	/// Where the source at `url`'s Dev builds come from, under its switch.
	func devBuildsOrigin(_ url: URL) -> String {
		_ = devBuildChanges
		let names = DevBuilds.sources(for: url).map { $0.entry.name }
		return names.count == 1 ? "From \(names[0])" : "From \(names.count) Dev sources"
	}

	/// The Dev sources the user added, in that order; none shown while Dev
	/// sources are off.
	var devSources: [DevSourceStore.Entry] {
		_ = devBuildChanges
		return DevBuilds.isOn ? library.devSourceEntries() : []
	}

	/// Settings › Developer › Dev Sources, for views to show and follow.
	var devSourcesOn: Bool {
		_ = devBuildChanges
		return DevBuilds.isOn
	}

	/// Turns Dev sources on or off. Off, their builds go from the catalog;
	/// on, they're read again, as no refresh read them while off.
	func setDevSourcesOn(_ on: Bool) {
		DevBuilds.preferences.setDevSourcesOn(on)
		devBuildChanges += 1
		devSourceChanges += 1
		guard on else { return }
		Task {
			await library.refreshDevSources()
			devBuildChanges += 1
			devSourceChanges += 1
		}
	}

	/// What a Dev source has builds for, under its name: "For OctoSwitch",
	/// "For OctoSwitch and Alex's Apps", "For OctoSwitch and 2 more".
	func devTargetsSummary(_ entry: DevSourceStore.Entry) -> String? {
		_ = devBuildChanges
		guard let targets = DevBuilds.store.source(for: entry.url)?.devTargets, let first = targets.first else { return nil }
		let name = sourceName(at: first)
		switch targets.count {
		case 1: return "For \(name)"
		case 2: return "For \(name) and \(sourceName(at: targets[1]))"
		default: return "For \(name) and \(targets.count - 1) more"
		}
	}

	/// How many sources a Dev source has named since the user last looked
	/// at what it gives them, for its row to say.
	func newDevTargetCount(_ entry: DevSourceStore.Entry) -> Int {
		_ = devBuildChanges
		return library.newDevTargets(of: entry.url).count
	}

	/// The Dev source's file, as its last refresh read it.
	func devSourceFile(at url: URL) -> Source? {
		_ = devBuildChanges
		return DevBuilds.store.source(for: url)
	}

	/// The added source at `url`, if the user has it.
	func addedSource(at url: URL) -> SourceRecord? {
		try? library.source(at: url)
	}

	/// The name of the source at `url`: its own once added or read,
	/// otherwise its repo's or its site's.
	func sourceName(at url: URL) -> String {
		if let source = addedSource(at: url) { return source.name }
		if case .loaded(let preview)? = draft?.namedSources[url] ?? devPage?.named[url] { return preview.source.name }
		if let name = library.devTargetName(of: url) { return name }
		if let repo = GitHubRepo(sourceURL: url) { return repo.name }
		if url.host == "raw.githubusercontent.com" {
			let parts = url.path.split(separator: "/")
			if parts.count > 1 { return String(parts[1]) }
		}
		return url.host ?? url.absoluteString
	}

	/// Removes a Dev source, and the builds it gave.
	func removeDevSource(_ entry: DevSourceStore.Entry) {
		library.removeDevSource(at: entry.url)
		devBuildChanges += 1
		devSourceChanges += 1
	}

	/// Opens the page of the Dev source at `url`, as it is now.
	func openDevSource(_ url: URL) {
		devPage = DevPage(url: url)
		showDevSource(url)
	}

	/// The page of the Dev source at `url` closed: what it marked New
	/// isn't new any more when it opens again.
	func closeDevSource(_ url: URL) {
		if devPage?.url == url { devPage = nil }
	}

	/// What the page of the Dev source at `url` shows, as its file is now:
	/// the sources it names that the user hasn't seen there yet are marked
	/// New while the page is open, and no longer new for its row; those
	/// the user doesn't have load, to show their names and add them.
	func showDevSource(_ url: URL) {
		guard devPage?.url == url else { return }
		let new = library.newDevTargets(of: url)
		if !new.isEmpty {
			devPage?.new.formUnion(new)
			library.markDevTargetsSeen(of: url)
			devBuildChanges += 1
		}
		for target in DevBuilds.store.source(for: url)?.devTargets ?? [] where DevBuilds.serves(url, target) {
			guard addedSource(at: target) == nil, devPage?.named[target] == nil else { continue }
			devPage?.named[target] = .loading
			Task {
				let state: NamedSource
				do {
					let preview = try await library.preview(target.absoluteString)
					library.rememberName(preview.source.name, of: target, namedBy: url)
					devBuildChanges += 1
					state = .loaded(preview)
				} catch {
					state = .failed(SourceLibrary.message(for: error))
				}
				// Only for the page still open.
				guard devPage?.url == url else { return }
				devPage?.named[target] = state
			}
		}
	}

	/// Adds a source the open Dev source's page names, with Include Dev
	/// Builds on, as the add sheet does.
	func addSourceFromDevPage(_ url: URL) {
		guard case .loaded(let preview)? = devPage?.named[url] else { return }
		do {
			try library.add(preview, includingPrereleases: preview.source.listsOnlyPrereleases)
			prereleaseSettingChanges += 1
			DevBuilds.preferences.set(true, for: url)
			devPage?.named[url] = nil
			devPage?.addedHere.insert(url)
			devBuildChanges += 1
			devSourceChanges += 1
		} catch {
			devPage?.named[url] = .failed(SourceLibrary.message(for: error))
		}
	}

	/// Lists a source's Dev builds or not. The catalog is built again by
	/// whoever changed it.
	func setIncludesDevBuilds(_ include: Bool, for source: SourceRecord) {
		DevBuilds.preferences.set(include, for: source.url)
		devBuildChanges += 1
	}

	/// Whether what Atelier shows from the source at `url` may be out of
	/// date until the user signs in to GitHub (#134): an app it lists, its
	/// news, or an app installed from it says so.
	func needsGitHubSignIn(_ url: URL?) -> Bool {
		url.map { signInNeeded.contains($0) } ?? false
	}

	/// Opens the add sheet; from a section of Manage Sources, on its tab.
	func beginAdd(_ tab: Draft.Tab = .altStore) {
		if draft == nil { draft = Draft(tab: tab == .dev && !DevBuilds.isOn ? .altStore : tab) }
	}

	/// Opens the add sheet, if it isn't open, for a source's address, an
	/// `atelier://` or `altstore://` link, a scanned code or a GitHub repo,
	/// and downloads the source straight away: a GitHub repo on the GitHub
	/// tab, any other source on the AltStore Source tab, or the Dev tab when
	/// it's pasted or scanned there (#83). Nothing is added until the user
	/// taps Add Source. `purpose` is what a link that opened it is for
	/// (#93); a link to a Dev source opens on the Dev tab once it loads,
	/// while Dev sources are on.
	func add(link: String, for purpose: LinkPurpose? = nil) {
		let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !text.isEmpty else { return }
		var draft = self.draft ?? Draft()
		if let repo = Self.gitHubRepo(in: text) {
			draft.tab = .gitHub
			draft.search = repo.description
		} else {
			if draft.tab != .dev || purpose != nil { draft.tab = .altStore }
			draft.input = text
		}
		draft.link = purpose
		self.draft = draft
		load()
	}

	/// The added source that a link or address names, if any: a link to one
	/// opens its page in Browse instead (#93).
	func addedSource(_ link: String) -> SourceRecord? {
		guard let url = try? SourceLink.sourceURL(from: link) else { return nil }
		return try? library.source(at: url)
	}

	/// Loads what's typed in the current tab's field, for Go. A GitHub repo
	/// typed on the AltStore Source tab, or a link to another source on the
	/// GitHub tab, moves over to its own tab (#83).
	func check() {
		guard var draft else { return }
		let text: String
		switch draft.tab {
		case .altStore, .dev:
			text = draft.input
			if Self.gitHubRepo(in: text) != nil { draft.input = "" }
		case .gitHub:
			text = draft.search
			if Self.gitHubRepo(in: text) == nil { draft.search = "" }
		}
		self.draft = draft
		add(link: text)
	}

	/// Shows another tab of the add sheet. A download under way stops and an
	/// error goes, as both are about the other tab's field (#83).
	func select(_ tab: Draft.Tab) {
		guard let current = draft, current.tab != tab else { return }
		if current.isChecking {
			checkTask?.cancel()
			draft?.phase = .editing
		}
		draft?.error = nil
		draft?.tab = tab
	}

	/// The AltStore and Dev tabs' field changed: the source loaded from it
	/// goes until the new address loads (#83).
	func setInput(_ text: String) {
		guard draft?.input != text else { return }
		draft?.input = text
		edited(.altStore)
	}

	/// The GitHub tab's field changed: back to searching (#83).
	func setSearch(_ text: String) {
		guard draft?.search != text else { return }
		draft?.search = text
		edited(.gitHub)
	}

	private func edited(_ tab: Draft.Tab) {
		draft?.error = nil
		// Another source than the link's.
		draft?.link = nil
		guard draft?.preview(on: tab) != nil else { return }
		draft?.phase = .editing
	}

	/// The GitHub repo `text` names, as `owner/repo`, its address or a
	/// source link to it.
	static func gitHubRepo(in text: String) -> GitHubRepo? {
		(try? SourceLink.sourceURL(from: text)).flatMap(GitHubRepo.init(sourceURL:))
	}

	/// Downloads and parses the source in the current tab's field.
	private func load() {
		guard let input = draft.map({ $0.tab == .gitHub ? $0.search : $0.input }) else { return }
		checkTask?.cancel()
		draft?.phase = .checking
		draft?.error = nil
		draft?.organization = nil
		checkTask = Task {
			do {
				let preview = try await library.preview(input)
				guard !Task.isCancelled, draft != nil else { return }
				// A source that only lists betas is added with them listed,
				// its switch on.
				draft?.includesPrereleases = preview.source.listsOnlyPrereleases
				draft?.includesDevBuilds = []
				draft?.namedSources = [:]
				draft?.phase = .confirming(preview)
				if preview.isDevSource { loadNamedSources(of: preview) }
				// A link names a Dev source as it does a source; the Dev tab
				// is where it's added.
				if preview.isDevSource, draft?.link != nil, DevBuilds.isOn { draft?.tab = .dev }
			} catch {
				guard !Task.isCancelled, draft != nil else { return }
				draft?.phase = .editing
				draft?.error = SourceLibrary.message(for: error)
				if case .notFound(_, let accounts, let organization?)? = error as? GitHubAPI.Problem, accounts > 0 {
					draft?.organization = organization
				}
			}
		}
	}

	/// Lists the betas of the source being added or not, in the add sheet
	/// (#104). Its JSON has them either way, so nothing is read again.
	func setIncludesPrereleases(_ include: Bool) {
		draft?.includesPrereleases = include
	}

	/// For a Dev source being added: Include Dev Builds on for each source
	/// it names that the user has, and those they don't loading, to show
	/// their names and add them from the sheet.
	private func loadNamedSources(of preview: SourceLibrary.Preview) {
		for target in preview.source.devTargets where DevBuilds.serves(preview.url, target) {
			if addedSource(at: target) != nil {
				draft?.includesDevBuilds.insert(target)
				continue
			}
			draft?.namedSources[target] = .loading
			Task {
				let state: NamedSource
				do {
					state = .loaded(try await library.preview(target.absoluteString))
				} catch {
					state = .failed(SourceLibrary.message(for: error))
				}
				// Only for the Dev source still being added.
				guard draft?.preview?.url == preview.url else { return }
				draft?.namedSources[target] = state
			}
		}
	}

	/// Include Dev Builds for a source the Dev source being added names.
	func setIncludesDevBuilds(_ include: Bool, forNamed url: URL) {
		if include {
			draft?.includesDevBuilds.insert(url)
		} else {
			draft?.includesDevBuilds.remove(url)
		}
	}

	/// Adds a source the Dev source being added names, from the sheet, with
	/// Include Dev Builds on, as for the sources the user had.
	func addNamedSource(_ url: URL) {
		guard case .loaded(let preview)? = draft?.namedSources[url] else { return }
		do {
			try library.add(preview, includingPrereleases: preview.source.listsOnlyPrereleases)
			prereleaseSettingChanges += 1
			draft?.namedSources[url] = nil
			draft?.includesDevBuilds.insert(url)
		} catch {
			draft?.namedSources[url] = .failed(SourceLibrary.message(for: error))
		}
	}

	/// Lists an added source's betas or not (#104), from the JSON it has.
	/// The catalog is built again by whoever changed it.
	func setIncludesPrereleases(_ include: Bool, for source: SourceRecord) {
		library.setIncludesPrereleases(include, for: source)
		prereleaseSettingChanges += 1
	}

	func confirmAdd() {
		guard let preview = draft?.preview else { return }
		do {
			if preview.isDevSource {
				// Only the sources the user has: one added later gets its
				// switch from its menu.
				let added = (draft?.includesDevBuilds ?? []).filter { addedSource(at: $0) != nil }
				var names: [URL: String] = [:]
				for (url, state) in draft?.namedSources ?? [:] {
					if case .loaded(let named) = state { names[url] = named.source.name }
				}
				try library.addDevSource(preview, including: added, names: names)
				devBuildChanges += 1
				devSourceChanges += 1
				lastAddedLink = nil
				draft = nil
				return
			}
			try library.add(preview, includingPrereleases: draft?.includesPrereleases ?? false)
			prereleaseSettingChanges += 1
			lastAddedLink = draft?.linkedApp == nil ? nil : draft?.link
			draft = nil
		} catch {
			draft?.phase = .editing
			draft?.error = SourceLibrary.message(for: error)
		}
	}

	func cancelAdd() {
		checkTask?.cancel()
		draft = nil
	}

	/// Refreshes every source, as on launch, pull to refresh and Refresh
	/// Sources.
	func refreshAll() async {
		guard !isRefreshing else { return }
		await refresh()
	}

	/// Refreshes every source after signing in or out of GitHub, once any
	/// refresh under way is done, as that one asked GitHub as the accounts
	/// were before, such as one that started as the sign-in sheet closed
	/// (#134).
	func refreshForAccounts() async {
		if let refreshing { await refreshing.value }
		await refresh()
	}

	private func refresh() async {
		refreshCount += 1
		let number = refreshCount
		let task = Task { await library.refreshAll() }
		refreshing = task
		isRefreshing = true
		await task.value
		// Each source's Dev builds may have come or gone.
		devBuildChanges += 1
		guard number == refreshCount else { return }
		refreshing = nil
		isRefreshing = false
	}

	/// Refreshes every source once none was refreshed for `age`, as when
	/// Atelier comes back to the screen, so it finds its own update then
	/// too (#24).
	func refreshIfStale(olderThan age: TimeInterval = 30 * 60) async {
		let latest = (try? library.sources())?.compactMap(\.lastRefreshedAt).max()
		if let latest, Date.now.timeIntervalSince(latest) < age { return }
		await refreshAll()
	}

	func remove(_ source: SourceRecord) {
		// Atelier updates itself from its own (#24).
		guard !source.isBuiltIn else { return }
		let repo = GitHubRepo(sourceURL: source.url)
		do {
			try library.remove(source)
			prereleaseSettingChanges += 1
			if let repo { GitHubAccess.accounts.forget(repo) }
		} catch {
			self.error = "Couldn't remove \(source.name): \(error.localizedDescription)"
		}
	}
}

extension SourceRecord {
	/// Atelier's own source, there from the start: Atelier updates itself
	/// from it, so it can't be removed (#24).
	var isBuiltIn: Bool { url == SelfUpdate.sourceURL }
}
