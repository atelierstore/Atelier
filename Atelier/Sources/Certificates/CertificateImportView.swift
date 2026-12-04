import AtelierCore
import CertKit
import InstallKit
import SwiftData
import SwiftUI

/// The import sheet: the .p12 and profile picked so far, the password, and
/// what's wrong if the import fails. Files shared to Atelier land here too.
/// Aimed at a certificate, it replaces that one with its renewed files
/// instead (4 Dec 2026), and has no Name, as the name stays.
struct CertificateImportView: View {
	@Environment(CertificatesModel.self) private var model
	@Environment(\.modelContext) private var context
	/// The certificate replaced, kept while the sheet goes away once it's
	/// done, so it doesn't turn into Import Certificate meanwhile.
	@State private var replaced: StoredCertificate?

	var body: some View {
		let replacing = model.draft == nil ? replaced : model.replacing
		NavigationStack {
			Form {
				if let replacing {
					Section("Replacing") {
						ReplacingRow(certificate: replacing)
					}
					// Up here, where the keyboard can't hide it.
					errorSection
				}

				Section {
					Button("Choose Files", systemImage: "folder") {
						DocumentPicker.present(contentTypes: CertificatesModel.contentTypes, allowsMultipleSelection: true) { urls in
							model.add(urls)
						}
					}
				} footer: {
					if replacing != nil {
						Text("Pick the renewed .p12 and .mobileprovision together, or a ZIP holding both.")
					} else {
						Text("Pick the .p12 and the .mobileprovision together, or a ZIP holding both. You can also share them to Atelier from Files or Mail.")
					}
				}

				Section("Files") {
					FileRow(title: "Certificate", placeholder: ".p12", file: model.draft?.files.p12)
					FileRow(title: "Profile", placeholder: ".mobileprovision", file: model.draft?.files.profile)
				}

				Section {
					SecureField("Certificate password", text: Binding(
						get: { model.draft?.password ?? "" },
						set: { model.draft?.password = $0 }
					))
					.submitLabel(.done)
					.onSubmit { model.finishImport(in: context) }
				} header: {
					Text("Password")
				} footer: {
					if let replacing {
						Text(Self.replaceFooter(replacing, inUse: replacing.id == model.defaultID))
					} else {
						Text("The .p12's password. Atelier keeps it in the Keychain, and the files stay on this \(ThisDevice.name), left out of backups.")
					}
				}

				if replacing == nil {
					Section {
						TextField("Optional", text: Binding(
							get: { model.draft?.name ?? "" },
							set: { model.draft?.name = $0 }
						))
						.textInputAutocapitalization(.words)
					} header: {
						Text("Name")
					} footer: {
						Text("A name you'll recognise, shown everywhere Atelier mentions this certificate. Left empty, it keeps the certificate's own name. You can change it later.")
					}

					errorSection
				}
			}
			.navigationTitle(replacing == nil ? "Import Certificate" : "Replace Certificate")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button("Cancel") { model.draft = nil }
				}
				ToolbarItem(placement: .confirmationAction) {
					Button(replacing == nil ? "Import" : "Replace") { model.finishImport(in: context) }
						.disabled(!(model.draft?.files.isComplete ?? false))
				}
			}
			.modifier(ImportQuestionAlert(model: model, context: context))
		}
		.interactiveDismissDisabled(model.draft?.files.p12 != nil || model.draft?.files.profile != nil)
		.onChange(of: model.replacing?.id, initial: true) {
			if model.draft != nil { replaced = model.replacing }
		}
	}

	@ViewBuilder
	private var errorSection: some View {
		if let error = model.draft?.error {
			Section {
				Label(error, systemImage: "xmark.octagon.fill")
					.foregroundStyle(.red)
			}
		}
	}

	/// "Signulous Development keeps its name and stays in use for installs.
	/// Apps signed with the old certificate keep working until 10 Dec 2026."
	static func replaceFooter(_ certificate: StoredCertificate, inUse: Bool) -> String {
		let name = certificate.displayName
		let keeps = inUse ? "\(name) keeps its name and stays in use for installs." : "\(name) keeps its name."
		let day = certificate.expiresAt.formatted(.dateTime.day().month().year())
		let apps = switch CertificateHealth(certificate) {
		case .revoked: "Apps signed with the old certificate don’t open, as it was revoked."
		case .expired: "Apps signed with the old certificate stopped opening on \(day)."
		case .valid, .expiring: "Apps signed with the old certificate keep working until \(day)."
		}
		return "\(keeps) \(apps)"
	}
}

/// The certificate the sheet replaces: its tile, its name and when it
/// runs out.
private struct ReplacingRow: View {
	let certificate: StoredCertificate

	var body: some View {
		let health = CertificateHealth(certificate)
		let day = certificate.expiresAt.formatted(.dateTime.day().month().year())
		HStack(spacing: 12) {
			CertificateTile(certificate: certificate, size: 36)
			VStack(alignment: .leading, spacing: 2) {
				Text(certificate.displayName)
					.lineLimit(1)
				Group {
					switch health {
					case .revoked: Text("Revoked by Apple")
					case .expired: Text("Expired on \(day)")
					case .expiring(let days): Text(days == 1 ? "Expires within a day, on \(day)" : "Expires in \(days) days, on \(day)")
					case .valid: Text("Expires on \(day)")
					}
				}
				.font(.footnote)
				// The Library's status shades, which small text reads on white.
				.foregroundStyle(Self.color(health))
			}
		}
		.padding(.vertical, 2)
		.accessibilityElement(children: .combine)
	}

	private static func color(_ health: CertificateHealth) -> Color {
		switch health {
		case .valid: .secondary
		case .expiring: .statusOrange
		case .expired, .revoked: .statusRed
		}
	}
}

/// What the sheet asks before it goes on (4 Dec 2026): whether renewed
/// files picked with Import Certificate replace the certificate they
/// renew, whether files for another App ID replace one anyway, and whether
/// another certificate's files merge it in.
private struct ImportQuestionAlert: ViewModifier {
	let model: CertificatesModel
	let context: ModelContext

	func body(content: Content) -> some View {
		let question = model.draft?.question
		content.alert(
			question.map(Self.title) ?? "",
			// Closing it, also with Cancel, only drops the question it
			// showed: an answer may have asked the next one.
			isPresented: Binding(
				get: { model.draft?.question != nil },
				set: { if !$0, let question { model.dismiss(question) } }
			),
			presenting: question
		) { question in
			switch question {
			case .renewal:
				Button("Replace") { model.answer(.replace, in: context) }
					.keyboardShortcut(.defaultAction)
				Button("Add as Another Certificate") { model.answer(.addAsAnother, in: context) }
				Button("Cancel", role: .cancel) {}
			case .otherAppID:
				Button("Replace Anyway") { model.answer(.replaceAnyway, in: context) }
				Button("Add as Another Certificate") { model.answer(.addAsAnother, in: context) }
				Button("Cancel", role: .cancel) {}
					.keyboardShortcut(.defaultAction)
			case .merge:
				Button("Merge") { model.answer(.merge, in: context) }
				Button("Cancel", role: .cancel) {}
			}
		} message: { question in
			Text(text(for: question))
		}
	}

	static func title(_ question: CertificatesModel.ImportQuestion) -> String {
		switch question {
		case .renewal(_, let name, _, _): "Replace “\(name)”?"
		case .otherAppID: "Another App ID"
		case .merge(let name, let into): "Merge “\(name)” into “\(into)”?"
		}
	}

	private func text(for question: CertificatesModel.ImportQuestion) -> String {
		let dates = Date.FormatStyle.dateTime.day().month().year()
		switch question {
		case .renewal(let id, _, let expires, let renewedExpires):
			let keeps = id == model.defaultID ? "its name, its place in use and its apps" : "its name and its apps"
			return "These look like its renewed files: the same team, App ID and type, expiring on \(renewedExpires.formatted(dates)) rather than \(expires.formatted(dates)). Replacing keeps \(keeps)."
		case .otherAppID(let renewed, let old):
			// Only when Atelier is signed with the certificate replaced.
			let own = InstalledApps.record(SelfUpdate.shared.bundleID, in: context)?.certificateID
			let atelier = own != nil && own == model.replacing?.id
				? " \(SelfUpdate.shared.name) can’t delete itself, so it stays on the old certificate."
				: ""
			return "The renewed profile is for \(renewed), not \(old). Re-signing then deletes each app and installs it again, keeping its data through Direct installs.\(atelier)"
		case .merge(let name, let into):
			return "“\(name)” already has these files. Merging gives them to “\(into)”, with the apps signed with them, and “\(name)” leaves the list."
		}
	}
}

private struct FileRow: View {
	let title: String
	let placeholder: String
	let file: CertificateFiles.File?

	var body: some View {
		LabeledContent(title) {
			if let file {
				Label(file.name, systemImage: "checkmark.circle.fill")
					.labelStyle(.titleAndIcon)
					.foregroundStyle(.primary)
					.lineLimit(1)
					.truncationMode(.middle)
			} else {
				Text("Missing \(placeholder)")
					.foregroundStyle(.secondary)
			}
		}
	}
}
