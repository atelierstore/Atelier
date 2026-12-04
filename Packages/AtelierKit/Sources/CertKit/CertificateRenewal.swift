import Foundation

/// How a pair being imported relates to the ones Atelier has, for replacing
/// a certificate with its renewed files (4 Dec 2026). A provider renews a
/// certificate with a new certificate and a new profile, as Apple gives a
/// profile made again a new UUID, for the same team and App ID. iOS only
/// installs an app over one signed for the same App ID (TN2319), so only
/// then do the apps signed with the old files update in place.
public enum CertificateRenewal {
	/// The imported pair with the same files: the same certificate and the
	/// same profile, as `CertificateStore.add` refuses.
	public static func holder(of validated: ValidatedCertificate, among certificates: [StoredCertificate]) -> StoredCertificate? {
		certificates.first {
			$0.certificate.der == validated.certificate.der && $0.profile.uuid == validated.profile.uuid
		}
	}

	/// Whether apps signed with `stored` can be signed with `validated` and
	/// installed over: the same team and App ID.
	public static func signsSameApps(_ validated: ValidatedCertificate, as stored: StoredCertificate) -> Bool {
		validated.profile.teamID == stored.profile.teamID
			&& validated.profile.applicationIdentifier == stored.profile.applicationIdentifier
	}

	/// The imported pairs `validated` looks like the renewed files of: the
	/// same team, App ID and kind of profile, not the same files, and
	/// running out later. The ones with the certificate's own name first,
	/// then the one in use, then as Certificates lists them.
	public static func renewed(by validated: ValidatedCertificate, among certificates: [StoredCertificate], inUse: UUID? = nil) -> [StoredCertificate] {
		let expiresAt = expiry(of: validated)
		let matching = certificates.filter {
			signsSameApps(validated, as: $0)
				&& $0.profile.kind == validated.profile.kind
				&& holder(of: validated, among: [$0]) == nil
				&& expiresAt > $0.expiresAt
		}
		let name = StoredCertificate.originalName(of: validated.certificate.commonName)
		func rank(_ stored: StoredCertificate) -> Int {
			(stored.originalName == name ? 0 : 2) + (stored.id == inUse ? 0 : 1)
		}
		return matching.enumerated()
			.sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
			.map(\.element)
	}

	/// When the pair stops signing apps that open, as `StoredCertificate.expiresAt`.
	public static func expiry(of validated: ValidatedCertificate) -> Date {
		min(validated.certificate.notAfter, validated.profile.expirationDate)
	}
}
