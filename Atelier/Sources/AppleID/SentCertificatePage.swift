import CertKit
import InstallKit
import SwiftUI

/// From BariStore (#82), the Sign In sheet's first page while the
/// certificate BariStore sent waits for its password, as Alex approved its
/// mockup on 28 Dec 2026: what BariStore sent and how it went, and the
/// password BariStore showed. Continue opens the certificate with it, then
/// the sign-in follows; the ✕ keeps it for Later, when any Sign In with
/// Apple ID starts here again.
struct SentCertificatePage: View {
	@Bindable var signIn: AppleIDSignIn
	let sent: SentCertificate
	/// Continue, once the password opened the certificate.
	let next: () -> Void
	@Environment(CertificatesModel.self) private var certificates
	@State private var setup = RouteASetup.shared
	@FocusState private var typing: Bool

	var body: some View {
		let sender = sent.sender
		Form {
			Section {
				SheetHeading(
					title: "From \(sender)",
					text: "Enter the password \(sender) showed, so Atelier can use the certificate it was signed with.",
					tile: AnyView(SentTile(size: 60))
				)
			}

			Section("Sent by \(sender)") {
				pairingRow
				certificateRow
			}

			if !signIn.sentOpened {
				Section {
					// Shown as typed, in a fixed-width font: it's copied by
					// hand from BariStore, and its letters never include
					// ones that look alike.
					TextField("10 letters and digits", text: $signIn.sentPassword)
						.font(.body.monospaced())
						.textInputAutocapitalization(.never)
						.autocorrectionDisabled()
						.keyboardType(.asciiCapable)
						.submitLabel(.continue)
						.focused($typing)
						.onSubmit(proceed)
						.accessibilityLabel("Certificate password")
					if let error = signIn.sentError {
						Text(error)
							.foregroundStyle(.red)
					}
				} header: {
					Text("Certificate password")
				} footer: {
					Text("\(sender) showed it as it sent the certificate. Lost it? In \(sender), send the certificate again from the Atelier module’s App access: it shows a new password.")
				}
			}
		}
		.navigationTitle("From \(sender)")
		.toolbar {
			ToolbarItem(placement: .cancellationAction) {
				// It closes the sheet, keeping the certificate for later.
				Button("Later", systemImage: "xmark") { certificates.endSignIn() }
			}
			ToolbarItem(placement: .confirmationAction) {
				Button("Continue", action: proceed)
					.disabled(!signIn.canOpenSent)
			}
		}
		.onAppear {
			if !signIn.sentOpened { typing = true }
		}
		// VoiceOver says why Continue didn't go on, as the message appears
		// without a word.
		.onChange(of: signIn.sentError) { _, error in
			if let error { AccessibilityNotification.Announcement(error).post() }
		}
	}

	private func proceed() {
		if signIn.openSent() { next() }
	}

	/// How the pairing BariStore sent went. When it sent none, only said
	/// while this iPhone isn't paired.
	@ViewBuilder
	private var pairingRow: some View {
		switch certificates.sentPairing {
		case .imported?:
			Made(title: "Pairing", value: "Imported", detail: "So Atelier doesn’t pair this \(ThisDevice.name) again")
		case .failed(let why)?:
			Made(title: "Pairing", value: "Not imported", detail: why, symbol: "xmark.circle.fill", tint: .red)
		case nil:
			if !setup.isPaired {
				Made(title: "Pairing", value: "Not sent", detail: "The setup pairs this \(ThisDevice.name), or send the pairing from \(sent.sender) too", symbol: "minus.circle.fill", tint: Color(.systemGray3))
			}
		}
	}

	private var certificateRow: some View {
		let detail = sent.certificate.map { certificate in
			let until = certificate.notAfter.formatted(.dateTime.day().month().year())
			return certificate.teamID.map { "Team \($0), valid until \(until)" } ?? "Valid until \(until)"
		} ?? "The one \(sent.sender) signed \(SelfUpdate.shared.name) with"
		return signIn.sentOpened
			? Made(title: "Certificate", value: "Ready", detail: detail)
			: Made(title: "Certificate", value: "Needs its password", detail: detail, symbol: "lock.circle.fill", tint: .orange)
	}
}

/// The page's tile: something sent in, as AppleIDTile is drawn.
private struct SentTile: View {
	var size: CGFloat = 60

	var body: some View {
		RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
			.fill(LinearGradient(colors: [Color.blue.opacity(0.7), .blue], startPoint: .topLeading, endPoint: .bottomTrailing))
			.frame(width: size, height: size)
			.overlay {
				Image(systemName: "tray.and.arrow.down.fill")
					.font(.system(size: size * 0.4, weight: .semibold))
					.foregroundStyle(.white)
			}
			.shadow(color: Color.blue.opacity(0.3), radius: size * 0.08, y: size * 0.04)
			.accessibilityHidden(true)
	}
}
