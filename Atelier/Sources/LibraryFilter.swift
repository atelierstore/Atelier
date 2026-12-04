import AtelierCore
import CertKit
import InstallKit
import SwiftUI

/// A certificate or Apple ID that signed apps in the Library, for the
/// Library's filter (#49), which shows one's apps at a time, so it's plain
/// which apps hold a free Apple ID's 3 places on this iPhone (4 Nov
/// 2026).
struct LibrarySigner: Identifiable, Equatable {
	/// The certificate's or Apple ID's, as the apps' records note it.
	let id: UUID
	let name: String
	/// "Free Apple ID · 2 of 3 on this iPhone, 1 offloaded", or
	/// "Development · 2 apps".
	let detail: String
	let symbol: String
	/// How many of the Library's apps it signed.
	let appCount: Int
	/// The old files a certificate's renewed ones took the place of (4 Dec
	/// 2026), which its apps not yet signed again are noted with.
	var oldIDs: Set<UUID> = []

	/// Whether it signed `install`, also with its old files.
	func signs(_ install: InstallRecord) -> Bool {
		guard let id = install.certificateID else { return false }
		return id == self.id || oldIDs.contains(id)
	}

	/// The ones the Library's apps are signed with, as Certificates lists
	/// them: Apple IDs, then imported certificates, then deleted ones, by
	/// name. Apps signed with none Atelier knows show only under All Apps.
	@MainActor
	static func all(in installs: [InstallRecord], certificates: CertificatesModel, installer: InstallModel) -> [LibrarySigner] {
		var bySigner: [UUID: [InstallRecord]] = [:]
		for install in installs {
			if let id = install.certificateID { bySigner[id, default: []].append(install) }
		}
		var signers: [LibrarySigner] = []
		for account in certificates.appleIDs {
			guard let apps = bySigner.removeValue(forKey: account.id) else { continue }
			signers.append(LibrarySigner(id: account.id, name: account.displayName, detail: detail(of: account, apps: apps, installer: installer), symbol: "person.badge.key", appCount: apps.count))
		}
		for certificate in certificates.certificates {
			// With the apps still on its old files (4 Dec 2026).
			let oldIDs = certificates.replacedIDs(of: certificate.id)
			let apps = ([certificate.id] + Array(oldIDs)).flatMap { bySigner.removeValue(forKey: $0) ?? [] }
			guard !apps.isEmpty else { continue }
			signers.append(LibrarySigner(id: certificate.id, name: certificate.displayName, detail: "\(certificate.profile.kind.title) · \(count(apps.count))", symbol: certificate.profile.kind.symbol, appCount: apps.count, oldIDs: oldIDs))
		}
		let deleted = bySigner.compactMap { id, apps in
			certificates.retired[id].map { LibrarySigner(id: id, name: $0.name, detail: "Deleted from Atelier · \(count(apps.count))", symbol: "seal", appCount: apps.count) }
		}
		return signers + deleted.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
	}

	/// A free Apple ID's: how many of the 3 places on this iPhone its apps
	/// hold, and how many are offloaded. Else the team's kind and its apps.
	@MainActor
	private static func detail(of account: StoredAppleID, apps: [InstallRecord], installer: InstallModel) -> String {
		guard account.isFree else {
			let kind = account.team.isFree == false ? "Apple Developer Program" : "Apple ID"
			return "\(kind) · \(count(apps.count))"
		}
		let offloaded = apps.filter { installer.isOffloaded($0) }.count
		let here = apps.filter { InstallModel.presence(of: $0) != .deleted && !installer.isOffloaded($0) }.count
		let places = "Free Apple ID · \(here) of \(FreeAppleID.appsPerDevice) on this \(ThisDevice.name)"
		return offloaded == 0 ? places : "\(places), \(offloaded) offloaded"
	}

	/// "1 app", "5 apps".
	static func count(_ apps: Int) -> String {
		apps == 1 ? "1 app" : "\(apps) apps"
	}
}

/// The Library's filter (#49): All Apps, or one certificate's or Apple
/// ID's apps, each with how many it has under its name. Filled while it
/// shows one's.
struct LibraryFilterMenu: View {
	let signers: [LibrarySigner]
	/// Every app in the Library.
	let total: Int
	@Binding var selection: UUID?

	var body: some View {
		Menu {
			Section {
				option(nil, name: "All Apps", detail: LibrarySigner.count(total), symbol: "square.stack")
			}
			Section {
				ForEach(signers) { signer in
					option(signer.id, name: signer.name, detail: signer.detail, symbol: signer.symbol)
				}
			}
		} label: {
			Label("Filter", systemImage: selection == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
		}
		// VoiceOver says which apps show, not only "Filter" (21 Nov 2026).
		.accessibilityValue(signers.first { $0.id == selection }?.name ?? "All Apps")
	}

	/// A button, not a picker's option, which shows only its name (4
	/// Nov 2026), with what it holds on the line under it, as Install Older
	/// Version's versions have their dates. The one shown has a checkmark
	/// for its icon.
	private func option(_ id: UUID?, name: String, detail: String, symbol: String) -> some View {
		let shown = selection == id
		return Button {
			selection = id
		} label: {
			Text(name)
			Text(detail)
			Image(systemName: shown ? "checkmark" : symbol)
		}
		.accessibilityAddTraits(shown ? .isSelected : [])
	}

	/// Only when it would leave some apps out: two or more signers, or one
	/// that didn't sign every app.
	static func narrows(_ signers: [LibrarySigner], total: Int) -> Bool {
		signers.count > 1 || signers.first.map { $0.appCount < total } == true
	}
}

/// While the filter shows one certificate's or Apple ID's apps, the line
/// under the Library's title that names it, so the other apps don't look
/// gone; it goes once All Apps is picked again (21 Nov 2026). iOS 17 and
/// 18 have no line under a large title, so there `LibraryFilterRow` says it
/// at the top of the list instead.
struct LibraryFilterSubtitle: ViewModifier {
	let signer: LibrarySigner?

	func body(content: Content) -> some View {
		if #available(iOS 26.0, *) {
			if let signer {
				content.navigationSubtitle(Text("Signed with \(signer.name)"))
			} else {
				content
			}
		} else {
			content
		}
	}
}

/// The filter's line on iOS 17 and 18 (`LibraryFilterSubtitle`): a row at
/// the top of the list that names the certificate or Apple ID, with Show
/// All to see every app again in one tap (21 Nov 2026).
struct LibraryFilterRow: View {
	let signer: LibrarySigner
	let showAll: () -> Void

	/// Before iOS 26, which has the line under the title.
	static var isNeeded: Bool {
		if #available(iOS 26.0, *) { return false }
		return true
	}

	var body: some View {
		HStack(spacing: 10) {
			Image(systemName: signer.symbol)
				.foregroundStyle(.tint)
				.accessibilityHidden(true)
			Text("Signed with \(signer.name)")
			Spacer(minLength: 8)
			Button(action: showAll) {
				Text("Show All")
					.fontWeight(.semibold)
					// On one line: a long name wraps instead.
					.fixedSize()
					// Taps over the 44 points a finger needs, not only on
					// the words.
					.tapArea(EdgeInsets(top: 12, leading: 8, bottom: 12, trailing: 8))
			}
			// Only Show All, not the whole row.
			.buttonStyle(.borderless)
		}
		.font(.subheadline)
	}
}
