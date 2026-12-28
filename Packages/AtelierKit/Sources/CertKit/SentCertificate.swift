import Foundation
#if canImport(CommonCrypto)
import CommonCrypto
#endif
#if canImport(Security)
import Security
#endif

/// What BariStore sends an app it installed, from a module that asks for
/// it (#82): this iPhone's pairing, and the development certificate it
/// signed the app with and its key, as a .p12 locked with a password it
/// shows the user once. It writes them into the app's Documents folder,
/// after asking the user each time, and never sends the Apple ID, its
/// password or Apple's token. Read in BariStore 1.7.3: `modules.transfer`,
/// `sign/p12.py` and `install.p12_password`.
public enum BariStore {
	public static let name = "BariStore"
	/// A Remote Pairing record, as Import Pairing File takes one.
	public static let pairingFileName = "BariStore-Pairing.plist"
	/// The certificate and its key. The certificate isn't locked with the
	/// password, only the key is: PBES2, PBKDF2-HMAC-SHA256 and AES-256-CBC,
	/// with PKCS#8 inside. The password is 10 of
	/// "abcdefghjkmnpqrstuvwxyz23456789", new for each send.
	public static let certificateFileName = "BariStore-Certificate.p12"
}

/// A certificate another tool sent Atelier as a .p12, waiting for its
/// password: BariStore's (#82). Once opened, Atelier keeps it as it keeps
/// the iPhone-only installer's (`InstallerCertificate`), and the sign-in
/// with its Apple ID uses it rather than having Apple make another.
public struct SentCertificate: Equatable, Sendable {
	public var p12: Data
	/// Who sent it, as Atelier names it: "BariStore".
	public var sender: String
	/// The certificate, read before the password when the .p12 doesn't lock
	/// it, as BariStore's doesn't: its team and when it ends.
	public var certificate: SigningCertificate?

	public enum Problem: Error, Equatable {
		/// Not a .p12 with a certificate and an RSA key Atelier can read.
		case unreadable
		/// The password doesn't open the key, or what it opens isn't the
		/// certificate's key.
		case wrongPassword
	}

	public init(p12: Data, sender: String) {
		self.p12 = p12
		self.sender = sender
		certificate = PKCS12Contents(p12).flatMap(\.certificate).flatMap { try? SigningCertificate(der: $0) }
	}

	/// The certificate and its key, as the installer hands them over, with
	/// `password` as typed: around spaces trimmed, and in lowercase too, as
	/// BariStore's passwords are, when typed with capitals.
	public func open(password: String) throws -> InstallerCertificate {
		let typed = password.trimmingCharacters(in: .whitespacesAndNewlines)
		var tries = [typed]
		if typed.lowercased() != typed { tries.append(typed.lowercased()) }
		for password in tries {
			do {
				return try open(exactly: password)
			} catch Problem.wrongPassword {
				continue
			}
		}
		throw Problem.wrongPassword
	}

	private func open(exactly password: String) throws -> InstallerCertificate {
		let (der, key) = try Self.identity(in: p12, password: password)
		guard let certificate = try? SigningCertificate(der: der), let teamID = certificate.teamID, !teamID.isEmpty else {
			throw Problem.unreadable
		}
		guard Self.isKey(key, of: certificate) else { throw Problem.wrongPassword }
		return InstallerCertificate(
			teamID: teamID,
			privateKey: key,
			serialNumber: certificate.serialNumber,
			certificate: certificate,
			sender: sender
		)
	}

	/// The certificate (DER) and its key (PKCS#8 DER). BariStore's key bag
	/// is opened here, which any iOS Atelier runs on can do; any other .p12
	/// goes through the Security framework.
	static func identity(in p12: Data, password: String) throws -> (certificate: Data, key: Data) {
		if let contents = PKCS12Contents(p12), let certificate = contents.certificate, let shrouded = contents.shroudedKey,
		   let scheme = PBES2(shrouded.algorithm) {
			return (certificate, try scheme.decrypt(shrouded.encrypted, password: password))
		}
		return try securityIdentity(in: p12, password: password)
	}

	/// Whether `key`, PKCS#8 DER, is the RSA key of `certificate`: their
	/// moduli match.
	static func isKey(_ key: Data, of certificate: SigningCertificate) -> Bool {
		guard
			let info = try? ASN1Node.parse(key), info.tag == ASN1Node.sequence,
			let wrapped = info[2], wrapped.tag == ASN1Node.octetString,
			let rsa = try? ASN1Node.parse(wrapped.octets), let privateModulus = rsa[1], privateModulus.tag == ASN1Node.integer,
			let x509 = try? X509Certificate(der: certificate.der), let bits = x509.publicKeyInfo[1]?.bits,
			let publicKey = try? ASN1Node.parse(bits), let publicModulus = publicKey[0], publicModulus.tag == ASN1Node.integer
		else { return false }
		return unsigned(privateModulus.content) == unsigned(publicModulus.content)
	}

	private static func unsigned(_ bytes: [UInt8]) -> ArraySlice<UInt8> {
		var slice = bytes[...]
		while slice.count > 1, slice.first == 0 { slice = slice.dropFirst() }
		return slice
	}

	/// Through `SecPKCS12Import`, for a .p12 that isn't laid out as
	/// BariStore's: its key, which iOS gives as PKCS#1, wrapped as PKCS#8.
	private static func securityIdentity(in p12: Data, password: String) throws -> (certificate: Data, key: Data) {
		#if canImport(Security)
		var options: [String: Any] = [kSecImportExportPassphrase as String: password]
		#if os(macOS)
		if #available(macOS 15, *) { options[kSecImportToMemoryOnly as String] = true }
		#endif
		var items: CFArray?
		switch SecPKCS12Import(p12 as CFData, options as CFDictionary, &items) {
		case errSecSuccess: break
		// errSecPkcs12VerifyFailure: the MAC didn't verify.
		case errSecAuthFailed, -25264: throw Problem.wrongPassword
		default: throw Problem.unreadable
		}
		guard let first = (items as? [[String: Any]])?.first, let value = first[kSecImportItemIdentity as String] else {
			throw Problem.unreadable
		}
		let identity = value as! SecIdentity
		var certificate: SecCertificate?
		var key: SecKey?
		guard SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess, let certificate,
		      SecIdentityCopyPrivateKey(identity, &key) == errSecSuccess, let key,
		      let pkcs1 = SecKeyCopyExternalRepresentation(key, nil) as Data?
		else { throw Problem.unreadable }
		let pkcs8 = DER.sequence(
			DER.integer([0]),
			DER.sequence(DER.objectIdentifier(OID.rsaEncryption), DER.null),
			DER.octetString([UInt8](pkcs1))
		)
		return (SecCertificateCopyData(certificate) as Data, Data(pkcs8))
		#else
		throw Problem.unreadable
		#endif
	}

	enum OID {
		static let data = "1.2.840.113549.1.7.1"
		static let certBag = "1.2.840.113549.1.12.10.1.3"
		static let shroudedKeyBag = "1.2.840.113549.1.12.10.1.2"
		static let x509Certificate = "1.2.840.113549.1.9.22.1"
		static let pbes2 = "1.2.840.113549.1.5.13"
		static let pbkdf2 = "1.2.840.113549.1.5.12"
		static let hmacSHA1 = "1.2.840.113549.2.7"
		static let hmacSHA256 = "1.2.840.113549.2.9"
		static let hmacSHA512 = "1.2.840.113549.2.11"
		static let aes128CBC = "2.16.840.1.101.3.4.1.2"
		static let aes192CBC = "2.16.840.1.101.3.4.1.22"
		static let aes256CBC = "2.16.840.1.101.3.4.1.42"
		static let rsaEncryption = "1.2.840.113549.1.1.1"
	}
}

/// What a .p12 holds outside any encrypted content (RFC 7292): the first
/// X.509 certificate bag, and the first PKCS#8 shrouded key bag. Contents
/// encrypted as a whole, as OpenSSL writes the certificate by default, are
/// skipped.
struct PKCS12Contents {
	var certificate: Data?
	var shroudedKey: (algorithm: ASN1Node, encrypted: [UInt8])?

	init?(_ p12: Data) {
		typealias OID = SentCertificate.OID
		guard
			let pfx = try? ASN1Node.parse(p12), pfx.tag == ASN1Node.sequence,
			let authSafe = pfx[1], authSafe[0]?.objectIdentifier == OID.data,
			let safes = authSafe[1]?[0].flatMap({ try? ASN1Node.parse($0.octets) }), safes.tag == ASN1Node.sequence
		else { return nil }
		for info in safes.children where info[0]?.objectIdentifier == OID.data {
			guard let bags = info[1]?[0].flatMap({ try? ASN1Node.parse($0.octets) }) else { continue }
			for bag in bags.children {
				guard let value = bag[1]?[0] else { continue }
				switch bag[0]?.objectIdentifier {
				case OID.certBag where certificate == nil:
					if value[0]?.objectIdentifier == OID.x509Certificate, let der = value[1]?[0] {
						certificate = Data(der.octets)
					}
				case OID.shroudedKeyBag where shroudedKey == nil:
					if let algorithm = value[0], let encrypted = value[1], encrypted.tag == ASN1Node.octetString {
						shroudedKey = (algorithm, encrypted.octets)
					}
				default:
					break
				}
			}
		}
	}
}

/// PBES2 (RFC 8018) with PBKDF2 and AES-CBC, as BariStore and OpenSSL 3
/// lock a .p12's key. Only on Apple platforms, through CommonCrypto.
struct PBES2 {
	var salt: [UInt8]
	var iterations: Int
	var prf: String
	var cipher: String
	var iv: [UInt8]

	init?(_ algorithm: ASN1Node) {
		typealias OID = SentCertificate.OID
		guard
			algorithm[0]?.objectIdentifier == OID.pbes2,
			let kdf = algorithm[1]?[0], kdf[0]?.objectIdentifier == OID.pbkdf2, let parameters = kdf[1],
			let salt = parameters[0], salt.tag == ASN1Node.octetString,
			let count = parameters[1], count.tag == ASN1Node.integer, count.content.count <= 4,
			let scheme = algorithm[1]?[1], let cipher = scheme[0]?.objectIdentifier,
			let iv = scheme[1], iv.tag == ASN1Node.octetString, iv.content.count == 16,
			[OID.aes128CBC, OID.aes192CBC, OID.aes256CBC].contains(cipher)
		else { return nil }
		// The PRF follows the salt, the count and an optional key length;
		// HMAC-SHA1 when it's left out.
		let prf = parameters.children.dropFirst(2).first { $0.tag == ASN1Node.sequence }?[0]?.objectIdentifier ?? OID.hmacSHA1
		guard [OID.hmacSHA1, OID.hmacSHA256, OID.hmacSHA512].contains(prf) else { return nil }
		self.salt = salt.content
		iterations = count.content.reduce(0) { $0 << 8 | Int($1) }
		self.prf = prf
		self.cipher = cipher
		self.iv = iv.content
		guard iterations > 0 else { return nil }
	}

	var keyLength: Int {
		switch cipher {
		case SentCertificate.OID.aes128CBC: 16
		case SentCertificate.OID.aes192CBC: 24
		default: 32
		}
	}

	/// The PKCS#8 key inside. A wrong password most often leaves bad
	/// padding; the rare one that doesn't leaves something that isn't the
	/// certificate's key, which `SentCertificate.isKey` catches.
	func decrypt(_ encrypted: [UInt8], password: String) throws -> Data {
		#if canImport(CommonCrypto)
		var key = [UInt8](repeating: 0, count: keyLength)
		let algorithm: CCPseudoRandomAlgorithm = switch prf {
		case SentCertificate.OID.hmacSHA256: CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256)
		case SentCertificate.OID.hmacSHA512: CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA512)
		default: CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1)
		}
		// PBES2 takes the password as its UTF-8 bytes, as withCString gives
		// them.
		let derived = password.withCString { passwordPointer in
			CCKeyDerivationPBKDF(
				CCPBKDFAlgorithm(kCCPBKDF2), passwordPointer, password.utf8.count,
				salt, salt.count, algorithm, UInt32(iterations), &key, key.count
			)
		}
		guard derived == kCCSuccess else { throw SentCertificate.Problem.unreadable }
		var plain = [UInt8](repeating: 0, count: encrypted.count + kCCBlockSizeAES128)
		var moved = 0
		let status = CCCrypt(
			CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
			key, key.count, iv, encrypted, encrypted.count, &plain, plain.count, &moved
		)
		guard status == kCCSuccess else { throw SentCertificate.Problem.wrongPassword }
		return Data(plain.prefix(moved))
		#else
		throw SentCertificate.Problem.unreadable
		#endif
	}
}
