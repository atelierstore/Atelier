import AtelierCore
import SourceKit
import SwiftUI
import UIKit

/// Opens an added Dev source's page from its row in Sources.
struct DevSourceLink: Hashable {
	let url: URL
}

/// An added Dev source's page (31 Dec 2026), from its row in Sources: for
/// each source its file names, as last read, the Dev builds it has for that
/// source's apps, with Include Dev Builds, or Add for a source the user
/// doesn't have. So a source the file names later is added from here, not
/// by adding the Dev source again. One it named since the user last looked
/// is marked New while the page is open. Copy URL and Remove are here too,
/// as in its row's menu.
struct DevSourcePage: View {
	let url: URL
	@Environment(SourcesModel.self) private var model
	@Environment(CatalogModel.self) private var catalog
	@Environment(\.dismiss) private var dismiss
	@State private var confirmsRemove = false

	var body: some View {
		// None while Dev sources are off, or once it's removed.
		let entry = model.devSources.first { $0.url == url }
		let file = model.devSourceFile(at: url)
		let page = model.devPage?.url == url ? model.devPage : nil
		List {
			if let entry {
				Section {
					HStack(spacing: 12) {
						DevSourceIcon(size: 44)
						VStack(alignment: .leading, spacing: 2) {
							Text(entry.name)
								.font(.headline)
							Text("Dev builds · \(SourceLibrary.domain(of: url))")
								.font(.subheadline)
								.foregroundStyle(.secondary)
							DevSourceStatus(entry: entry)
						}
					}
				}

				ForEach(file?.devTargets ?? [], id: \.self) { target in
					NamedSourceSection(
						devURL: url,
						apps: file?.devApps(for: target) ?? [],
						target: target,
						named: page?.named[target],
						includes: includes(target),
						add: { model.addSourceFromDevPage(target) },
						onPage: true,
						isNew: page?.new.contains(target) ?? false,
						addedHere: page?.addedHere.contains(target) ?? false
					)
				}

				Section {
					Button("Copy URL") {
						UIPasteboard.general.url = url
					}
					Button("Remove Dev Source", role: .destructive) {
						confirmsRemove = true
					}
				}
			}
		}
		.navigationTitle(entry?.name ?? "")
		.navigationBarTitleDisplayMode(.inline)
		.refreshable { await model.refreshAll() }
		.onAppear { model.openDevSource(url) }
		.onDisappear { model.closeDevSource(url) }
		// Read again with a refresh: a source it names now shows, as new.
		.onChange(of: file?.devTargets) { model.showDevSource(url) }
		.onChange(of: entry == nil) { _, gone in
			if gone { dismiss() }
		}
		.confirmationDialog("Remove \(entry?.name ?? "this Dev source")?", isPresented: $confirmsRemove, titleVisibility: .visible) {
			Button("Remove Dev Source", role: .destructive) {
				if let entry { model.removeDevSource(entry) }
			}
		} message: {
			Text(removalMessage(file))
		}
	}

	/// Include Dev Builds for a source the user has, as its menu sets it.
	private func includes(_ target: URL) -> Binding<Bool> {
		Binding(
			get: { model.listsDevBuilds(target) },
			set: { include in
				guard let source = model.addedSource(at: target) else { return }
				model.setIncludesDevBuilds(include, for: source)
				catalog.devBuildsChanged()
			}
		)
	}

	/// What removing it takes away: its builds from the sources it names.
	private func removalMessage(_ file: Source?) -> String {
		let names = (file?.devTargets ?? []).map { model.sourceName(at: $0) }
		guard !names.isEmpty else { return "Its Dev builds go from your sources." }
		return "Its Dev builds go from \(names.formatted(.list(type: .and)))."
	}
}
