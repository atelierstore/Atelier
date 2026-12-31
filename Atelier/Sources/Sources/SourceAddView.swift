import GitHubKit
import AtelierCore
import SourceKit
import SwiftUI

/// The add sheet: an AltStore source's address (typed, pasted or scanned), a
/// GitHub repo, or, while Settings › Developer › Dev Sources is on, a Dev
/// source's address (30 Dec 2026). What it names loads under the field,
/// with who runs it, so the user decides with that in front of them before
/// tapping Add Source (#83). Links from the web open the sheet with their
/// source loading, on its own tab only, as what kind of source it is is
/// known (3 Nov), and links to an app or an install say first why the
/// source is needed (#93).
struct SourceAddView: View {
	@Environment(SourcesModel.self) private var model

	var body: some View {
		NavigationStack {
			VStack(spacing: 0) {
				if let link = model.draft?.link {
					if link != .source {
						LinkNote(link: link, app: model.draft?.linkedApp)
							.padding(.horizontal)
							.padding(.top, 8)
					}
				} else {
					// Short enough for three on an iPhone SE; the title says
					// the rest.
					Picker("Kind", selection: Binding(
						get: { model.draft?.tab ?? .altStore },
						set: { model.select($0) }
					)) {
						Text("AltStore").tag(SourcesModel.Draft.Tab.altStore)
						Text("GitHub").tag(SourcesModel.Draft.Tab.gitHub)
						if model.devSourcesOn {
							Text("Dev").tag(SourcesModel.Draft.Tab.dev)
						}
					}
					.pickerStyle(.segmented)
					.padding(.horizontal)
					.padding(.vertical, 8)
				}
				switch model.draft?.tab ?? .altStore {
				case .altStore: SourceURLForm(isDev: false)
				case .gitHub: GitHubRepoPicker()
				case .dev: SourceURLForm(isDev: true)
				}
			}
			.background(Color(.systemGroupedBackground))
			.navigationTitle(model.draft?.tab == .dev ? "Add Dev Source" : "Add Source")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button("Cancel") { model.cancelAdd() }
				}
			}
		}
	}
}

/// Why the add sheet shows a source a link to an app or an install names,
/// which the user doesn't have (#93): first, so adding it isn't a surprise
/// (3 Nov). The app as the source lists it, once it loads.
private struct LinkNote: View {
	let link: SourcesModel.LinkPurpose
	let app: SourceApp?

	var body: some View {
		HStack(spacing: 14) {
			if let app {
				SourceIcon(url: app.iconURL, tint: app.tintColor, size: 52)
			} else {
				Image(systemName: "app.dashed")
					.font(.title)
					.foregroundStyle(.secondary)
					.frame(width: 52, height: 52)
			}
			VStack(alignment: .leading, spacing: 3) {
				Text(app.map { "\($0.name) needs this source" } ?? "The app needs this source")
					.font(.headline)
				Text(message)
					.font(.subheadline)
					.foregroundStyle(.secondary)
			}
			.frame(maxWidth: .infinity, alignment: .leading)
		}
		.padding(14)
		.background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
		.overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.tint, lineWidth: 2))
		.accessibilityElement(children: .combine)
	}

	private var message: String {
		let name = app?.name
		switch link {
		case .install:
			if let name {
				return "The link installs \(name), which comes from a source you haven't added. Add it, and \(name) installs, with its updates from there."
			}
			return "The link installs an app and names this source, which you haven't added. Add it, and Atelier asks before installing the app."
		case .app, .source:
			if let name {
				return "The link opens \(name), which comes from a source you haven't added. Add it, and \(name) opens."
			}
			return "The link opens an app from a source you haven't added. Add it, and the app opens."
		}
	}
}

/// The AltStore Source tab, and the Dev tab, which share its field: the
/// address, with Paste and Scan QR Code in the field, and the source under
/// it once it loads (#83). A file of the other kind says so, and moves over
/// (30 Dec 2026).
private struct SourceURLForm: View {
	/// The Dev tab, for a Dev source.
	let isDev: Bool
	@Environment(SourcesModel.self) private var model
	@State private var isScanning = false
	@FocusState private var isFocused: Bool

	var body: some View {
		let draft = model.draft
		let preview = draft?.preview(on: isDev ? .dev : .altStore)
		let isChecking = draft?.isChecking ?? false
		VStack(spacing: 0) {
			Form {
				Section {
					HStack(spacing: 8) {
						TextField(isDev ? "example.com/dev.json" : "example.com/apps.json", text: Binding(
							get: { model.draft?.input ?? "" },
							set: { model.setInput($0) }
						))
						.keyboardType(.URL)
						.textContentType(.URL)
						.textInputAutocapitalization(.never)
						.autocorrectionDisabled()
						.submitLabel(.go)
						.onSubmit { model.check() }
						.focused($isFocused)
						.disabled(isChecking)
						if isChecking {
							ProgressView()
						} else if (draft?.input ?? "").isEmpty {
							// PasteButton reads the clipboard without iOS asking for permission.
							PasteButton(payloadType: String.self) { strings in
								guard let text = strings.first else { return }
								Task { @MainActor in
									isFocused = false
									model.add(link: text)
								}
							}
							.labelStyle(.iconOnly)
							.buttonBorderShape(.circle)
						} else {
							ClearButton { model.setInput("") }
						}
						Button("Scan QR Code", systemImage: "qrcode.viewfinder") {
							isFocused = false
							isScanning = true
						}
						.labelStyle(.iconOnly)
						.buttonStyle(.borderedProminent)
						.buttonBorderShape(.circle)
						.disabled(isChecking)
					}
				} header: {
					Text(isDev ? "Dev Source URL" : "Source URL")
				} footer: {
					if preview == nil, !isDev {
						Text("AltStore, SideStore and Feather sources work.")
					}
				}

				if let error = draft?.error {
					Section {
						Label(error, systemImage: "xmark.octagon.fill")
							.foregroundStyle(.red)
					}
				}

				if let preview {
					switch (isDev, preview.isDevSource) {
					case (false, false): SourceToAdd(preview: preview)
					case (true, true): DevSourceToAdd(preview: preview)
					case (false, true): OtherKindNote(preview: preview, isDevSource: true)
					case (true, false): OtherKindNote(preview: preview, isDevSource: false)
					}
				} else if isDev, draft?.error == nil, !isChecking {
					DevSourcesExplained()
				}
			}
			.listSectionSpacing(preview == nil ? .default : .compact)
			if let preview, preview.isDevSource == isDev {
				AddSourceButton()
			}
		}
		.onAppear {
			// The keyboard comes up with the tab, unless a source is loading.
			if let draft = model.draft, draft.input.isEmpty, !draft.isChecking {
				isFocused = true
			}
		}
		.sheet(isPresented: $isScanning) {
			QRScannerSheet { code in
				isScanning = false
				model.add(link: code)
			}
		}
	}
}

/// A file of the other kind than the tab's (30 Dec 2026): a Dev source on
/// the AltStore Source tab, or a source on the Dev tab. It isn't added
/// there: the note says what it is, and moves it to its own tab, loaded. A
/// Dev source while Dev sources are off only says where to turn them on,
/// with no shortcut, so a link alone can't get anyone to add one.
private struct OtherKindNote: View {
	let preview: SourceLibrary.Preview
	/// What the file is: a Dev source, or a source.
	let isDevSource: Bool
	@Environment(SourcesModel.self) private var model

	var body: some View {
		Section {
			VStack(alignment: .leading, spacing: 12) {
				// The button stays an element of its own for VoiceOver.
				HStack(spacing: 14) {
					if isDevSource {
						DevSourceIcon(size: 52)
					} else {
						SourceIcon(url: preview.source.effectiveIconURL, tint: preview.source.effectiveTintColor, size: 52)
							.accessibilityHidden(true)
					}
					VStack(alignment: .leading, spacing: 3) {
						Text(isDevSource ? "This is a Dev source" : "This is a source")
							.font(.headline)
						Text(message)
							.font(.subheadline)
							.foregroundStyle(.secondary)
					}
					.frame(maxWidth: .infinity, alignment: .leading)
				}
				.accessibilityElement(children: .combine)
				if !isDevSource || model.devSourcesOn {
					Button {
						model.select(isDevSource ? .dev : .altStore)
					} label: {
						Text(isDevSource ? "Add as Dev Source…" : "Add as Source…")
							.bold()
							.frame(maxWidth: .infinity)
					}
					.buttonStyle(.bordered)
					.controlSize(.large)
				}
			}
			.padding(14)
			.background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
			.overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.tint, lineWidth: 2))
			.listRowInsets(EdgeInsets())
			.listRowBackground(Color.clear)
		}
	}

	private var message: String {
		let name = preview.source.name
		if !isDevSource {
			return "\(name) doesn't name sources for its apps. Add it as a source to see its apps in Browse."
		}
		if model.devSourcesOn {
			return "\(name) gives Dev builds to the sources it names, and doesn't show in Browse."
		}
		return "\(name) gives Dev builds to the sources it names. To add it, turn on Dev Sources in Settings › Developer."
	}
}

/// What a Dev source does, on the Dev tab before one loads (30 Dec 2026).
private struct DevSourcesExplained: View {
	var body: some View {
		Section("How it works") {
			row("hammer.fill", .orange, "It names the sources and repos its apps are in. Each one you have gets **Include Dev Builds**.")
			row("arrow.up.circle", .blue, "Its builds are updates in the source you installed the app from.")
			row("eye.slash", .gray, "It doesn't show in Browse. Find it under Dev Builds in Sources.")
		}
	}

	private func row(_ symbol: String, _ color: Color, _ text: LocalizedStringKey) -> some View {
		HStack(alignment: .top, spacing: 12) {
			Image(systemName: symbol)
				.font(.system(size: 15, weight: .semibold))
				.foregroundStyle(color)
				.frame(width: 30, height: 30)
				.background(color.opacity(0.15), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
				.accessibilityHidden(true)
			Text(text)
				.font(.subheadline)
		}
	}
}

/// The × at the end of a field, which empties it.
struct ClearButton: View {
	let action: () -> Void

	var body: some View {
		Button("Clear", systemImage: "xmark.circle.fill", action: action)
			.labelStyle(.iconOnly)
			.buttonStyle(.plain)
			.foregroundStyle(.secondary)
	}
}

/// What a source being added shows under the field (#83): its card, some of
/// its apps, its pre-release switch (#104) with a GitHub repo's account, and
/// who the user trusts with what they install from it.
struct SourceToAdd: View {
	let preview: SourceLibrary.Preview
	@Environment(SourcesModel.self) private var model

	var body: some View {
		let includes = model.draft?.includesPrereleases ?? false
		// As it will be listed: its betas only with the switch on.
		let source = preview.source.listing(prereleases: includes)
		Section {
			SourceCard(preview: preview, listing: source, includesPrereleases: includes)
				.listRowInsets(EdgeInsets())
				.listRowBackground(Color.clear)
		}

		if showsApps(of: source) {
			Section("Includes") {
				IncludedApps(source: source)
					.listRowInsets(EdgeInsets())
					.listRowBackground(Color.clear)
			}
		}

		Section {
			// The account that could see a repo, when there's more than one (#74).
			if let repo = preview.gitHubRepo, GitHubAccess.accounts.all.count > 1, let account = GitHubAccess.accounts.account(for: repo) {
				LabeledContent("GitHub account", value: account.handle)
			}
			Toggle("Include Pre-releases", isOn: Binding(
				get: { model.draft?.includesPrereleases ?? false },
				set: { model.setIncludesPrereleases($0) }
			))
		} footer: {
			Text(footer(includes: includes))
		}

		Section {
			Label {
				Text(warning)
			} icon: {
				Image(systemName: "exclamationmark.shield.fill")
					.foregroundStyle(.orange)
			}
			.font(.subheadline)
		}
	}

	/// Whether to show some of its apps: not for a repo with one app, which
	/// the card already shows.
	private func showsApps(of source: Source) -> Bool {
		preview.gitHubRepo == nil ? !source.apps.isEmpty : source.apps.count > 1
	}

	/// What the switch does, in the terms of the source's kind: a repo marks
	/// its pre-releases on GitHub or in their tags, an AltStore source only
	/// its beta apps.
	private func footer(includes: Bool) -> String {
		if includes {
			return "On: pre-releases are listed as betas. You can change this later from the source's menu."
		}
		if preview.gitHubRepo != nil {
			return "Off: only full releases are listed. A release whose tag says alpha, beta or rc counts as a pre-release. You can change this later from the source's menu."
		}
		return "Off: only full releases are listed. An app the source marks as a beta counts as a pre-release. You can change this later from the source's menu."
	}

	/// Whoever decides what the user installs from it: the site's owner, or
	/// for a GitHub repo, whoever can publish its releases.
	private var warning: String {
		if let repo = preview.gitHubRepo {
			let name = preview.gitHubSummary?.fullName ?? repo.description
			return "Whoever can publish releases in \(name) decides what you install from it, including updates. Only add repos from developers you trust."
		}
		return "Whoever runs \(preview.domain) decides what you install from it, including updates. Only add sources from developers you trust."
	}
}

/// A Dev source being added (30 Dec 2026), which shows as no source: whose
/// it is, then for each source it names, the Dev builds it has for that
/// source's apps, with Include Dev Builds for a source the user has, or
/// Add for one they don't, and who decides what they install.
struct DevSourceToAdd: View {
	let preview: SourceLibrary.Preview
	@Environment(SourcesModel.self) private var model

	var body: some View {
		Section {
			HStack(spacing: 12) {
				DevSourceIcon(size: 44)
				VStack(alignment: .leading, spacing: 2) {
					Text(preview.source.name)
						.font(.headline)
					Text("Dev builds · \(preview.domain)")
						.font(.subheadline)
						.foregroundStyle(.secondary)
				}
			}
			.accessibilityElement(children: .combine)
		}

		ForEach(preview.source.devTargets, id: \.self) { target in
			NamedSourceSection(
				devURL: preview.url,
				apps: preview.source.devApps(for: target),
				target: target,
				named: model.draft?.namedSources[target],
				includes: Binding(
					get: { model.draft?.includesDevBuilds.contains(target) ?? false },
					set: { model.setIncludesDevBuilds($0, forNamed: target) }
				),
				add: { model.addNamedSource(target) }
			)
		}

		Section {
			Label {
				Text("Whoever can change this file decides what you install for these apps, including updates. Only add Dev builds from developers you trust.")
			} icon: {
				Image(systemName: "exclamationmark.shield.fill")
					.foregroundStyle(.orange)
			}
			.font(.subheadline)
		}
	}
}

/// A source a Dev source names, and the Dev builds it has for its apps:
/// with Include Dev Builds when the user has the source, Add when they
/// don't. In the add sheet, and on an added Dev source's page (31 Dec
/// 2026), where one it named since the user last looked there is marked
/// New. Atelier takes its own Dev builds from atelier-dev alone.
struct NamedSourceSection: View {
	let devURL: URL
	let apps: [SourceApp]
	let target: URL
	/// While the user doesn't have it: loading, loaded, or why it couldn't.
	let named: SourcesModel.NamedSource?
	@Binding var includes: Bool
	let add: () -> Void
	/// On a Dev source's page rather than in the add sheet; new there, or
	/// added from there just now.
	var onPage = false
	var isNew = false
	var addedHere = false
	@Environment(SourcesModel.self) private var model

	var body: some View {
		let added = model.addedSource(at: target)
		let serves = DevBuilds.serves(devURL, target)
		let name = model.sourceName(at: target)
		// A GitHub repo by its owner and name, as the file names it.
		let repo = GitHubRepo(sourceURL: target)
		Section {
			ForEach(apps) { app in
				DevAppRow(app: app)
			}
			if !serves {
				EmptyView()
			} else if added != nil {
				Toggle("Include Dev Builds", isOn: $includes)
			} else if case .loaded? = named {
				Button("Add \(repo?.name ?? name)", action: add)
			} else if case .loading? = named {
				// Where Add comes, so nothing moves once it loads.
				HStack {
					Text("Add \(repo?.name ?? name)")
					Spacer()
					ProgressView()
				}
				.foregroundStyle(.secondary)
			}
		} header: {
			HStack(spacing: 6) {
				if let added {
					SourceIcon(url: added.iconURL, tint: added.tintColor, size: 18)
				} else if repo != nil {
					GitHubMark(size: 16)
				} else if case .loaded(let source)? = named {
					SourceIcon(url: source.source.effectiveIconURL, tint: source.source.effectiveTintColor, size: 18)
				}
				Text("For \(repo?.description ?? name)")
				if isNew {
					NewBadge(text: "New", label: "named since you last looked")
				}
			}
			// Names as they're spelled, not in capitals.
			.textCase(nil)
			.accessibilityElement(children: .combine)
		} footer: {
			if let note = note(added: added != nil, name: name, serves: serves, isRepo: repo != nil) {
				Text(note)
			}
		}
	}

	/// Under the section: why there's no switch, if there's none, and on a
	/// Dev source's page, what's new.
	private func note(added: Bool, name: String, serves: Bool, isRepo: Bool) -> String? {
		if !serves { return "Atelier only takes its own Dev builds from atelierstore/atelier-dev." }
		if addedHere { return "Added just now, with its switch on." }
		let new = isNew ? "Named since you last looked. " : ""
		if added {
			return isNew && !includes ? new + "Its Dev builds show once you turn on Include Dev Builds." : nil
		}
		let kind = isRepo ? "repo" : "source"
		switch named {
		case .loaded? where isRepo:
			return new + "You haven't added this repo. Whoever can publish its releases decides what you install from it."
		case .loaded(let source)?:
			// On a Dev source's page, a source kept in a GitHub repo by the
			// repo owner's account, as the page names the Dev source's.
			let domain = onPage ? SourceLibrary.domain(of: target) : source.domain
			return new + "You haven't added \(name). Whoever runs \(domain) decides what you install from it."
		case .failed(let message)?:
			return new + "You haven't added this \(kind), and it couldn't be loaded: \(message)"
		case .loading?, nil:
			return new + "You haven't added this \(kind). Its Dev builds show there once you do."
		}
	}
}

/// A blue tag for what's new: "New" on a section, "1 New" on a Dev
/// source's row, with `label` for VoiceOver, which "New" alone says
/// little to.
struct NewBadge: View {
	let text: String
	let label: String
	/// A darker blue than the system's, which white text this small is
	/// hard to read on (4:1, where 4.5:1 is the least): 5.8:1.
	private static let blue = Color(red: 0, green: 0x62 / 255, blue: 0xCC / 255)

	var body: some View {
		Text(text)
			.font(.caption2.bold())
			.monospacedDigit()
			.foregroundStyle(.white)
			.padding(.horizontal, 6)
			.padding(.vertical, 2)
			.background(Self.blue, in: Capsule())
			.accessibilityLabel(label)
	}
}

/// An app's Dev build in a Dev source being added: its name, and the
/// build, such as "Dev · 0.0.1 (133)".
private struct DevAppRow: View {
	let app: SourceApp

	var body: some View {
		HStack(spacing: 12) {
			SourceIcon(url: app.iconURL, tint: app.tintColor, size: 40)
			VStack(alignment: .leading, spacing: 1) {
				Text(app.name)
				if let build = app.versions.first {
					Text(Self.describe(build))
						.font(.subheadline)
						.foregroundStyle(.secondary)
				}
			}
		}
		.accessibilityElement(children: .combine)
	}

	private static func describe(_ build: AppVersion) -> String {
		let number = build.buildVersion.map { "\(build.version) (\($0))" } ?? build.version
		return build.displayVersion == build.version ? number : "\(build.displayVersion) · \(number)"
	}
}

/// A few of a source's apps, featured ones first, then how many more there
/// are (#83).
private struct IncludedApps: View {
	let source: Source
	private let places = 5

	/// Featured apps first, then the rest in the source's order.
	private var apps: [SourceApp] {
		var seen = Set<String>()
		return (source.listedFeaturedApps + source.apps).filter { seen.insert($0.id).inserted }
	}

	var body: some View {
		let apps = self.apps
		// The last place says how many more there are, unless one app fits there.
		let shown = apps.count <= places ? apps : Array(apps.prefix(places - 1))
		let more = apps.count - shown.count
		HStack(alignment: .top, spacing: 4) {
			ForEach(shown) { app in
				VStack(spacing: 6) {
					SourceIcon(url: app.iconURL, tint: app.tintColor, size: 56)
					Text(app.name)
						.font(.caption)
						.lineLimit(1)
				}
				.frame(maxWidth: .infinity)
			}
			if more > 0 {
				VStack(spacing: 6) {
					Text("+\(more)")
						.font(.headline)
						.foregroundStyle(.secondary)
						.frame(width: 56, height: 56)
						.background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 56 * 0.22, style: .continuous))
					Text("more")
						.font(.caption)
						.foregroundStyle(.secondary)
				}
				.frame(maxWidth: .infinity)
				.accessibilityElement(children: .combine)
			}
			// Empty places keep the apps at their width, from the left.
			ForEach(0..<(places - shown.count - (more > 0 ? 1 : 0)), id: \.self) { _ in
				Color.clear
					.frame(maxWidth: .infinity, maxHeight: 0)
			}
		}
	}
}

/// Add Source, at the bottom of the sheet under a source being added (#83),
/// saying what follows for a link to an app or an install (#93).
struct AddSourceButton: View {
	@Environment(SourcesModel.self) private var model

	var body: some View {
		Button {
			model.confirmAdd()
		} label: {
			Text(title)
				.bold()
				.lineLimit(1)
				.minimumScaleFactor(0.8)
				.frame(maxWidth: .infinity)
		}
		.buttonStyle(.borderedProminent)
		.buttonBorderShape(.capsule)
		.controlSize(.large)
		.padding(.horizontal)
		.padding(.vertical, 8)
	}

	private var title: String {
		if model.draft?.preview?.isDevSource == true { return "Add Dev Source" }
		guard let app = model.draft?.linkedApp else { return "Add Source" }
		switch model.draft?.link {
		case .install?: return "Add Source and Install \(app.name)"
		default: return "Add Source and Open \(app.name)"
		}
	}
}
