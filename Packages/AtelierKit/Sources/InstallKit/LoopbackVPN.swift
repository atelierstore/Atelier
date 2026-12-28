import Foundation

/// What Atelier calls the loopback VPN in its text (#72): the VPN that hands
/// what Atelier sends to 10.7.0.1 back to this device. LocalDevVPN did only
/// that, and Atelier names it while it's the one in use, as it can connect
/// it. It left the App Store on 10 Dec 2026; other VPNs do the same with a
/// rule for 10.7.0.1, such as Clash Mi with a loopback profile, and are
/// "your loopback VPN" (the mockup of 27 Dec 2026). The app sets
/// `isLocalDevVPN` from what it finds.
public enum LoopbackVPN {
	/// Whether it's LocalDevVPN: installed, with no other VPN connected
	/// instead. Until the app has looked, LocalDevVPN, as Atelier said
	/// before #72.
	public static var isLocalDevVPN: Bool {
		get { current.value }
		set { current.value = newValue }
	}

	/// In a sentence: "LocalDevVPN" or "your loopback VPN".
	public static var name: String { isLocalDevVPN ? "LocalDevVPN" : "your loopback VPN" }

	/// At the start of a sentence: "LocalDevVPN" or "Your loopback VPN".
	public static var capitalizedName: String { isLocalDevVPN ? "LocalDevVPN" : "Your loopback VPN" }

	/// On its own, as a title or a value: "LocalDevVPN" or "Loopback VPN".
	public static var title: String { isLocalDevVPN ? "LocalDevVPN" : "Loopback VPN" }

	private static let current = LockedFlag(true)

	// MARK: Clash Mi

	/// Clash Mi's App Store page. Clash Mi is free and open source (mihomo),
	/// and the setup offers it to whoever doesn't have LocalDevVPN (the
	/// mockup of 27 Dec 2026).
	public static let clashMiAppStore = URL(string: "https://apps.apple.com/app/id6744321968")!

	/// Atelier's profile for Clash Mi, on its website: mihomo's
	/// `tun.loopback-address` for 10.7.0.1 and no proxy, so only what
	/// Atelier sends to 10.7.0.1 comes back, and the rest goes out as it
	/// would without the VPN. BariStore's profile is the same.
	public static let profile = URL(string: "https://atelierstore.app/loopback.yaml")!

	/// Opens Clash Mi's Add Profile screen with `profile` filled in, named
	/// Atelier, as BariStore's website does. The user still taps Add there,
	/// chooses it and connects; Clash Mi doesn't switch back.
	public static var clashMiAddProfile: URL {
		var allowed = CharacterSet.alphanumerics
		allowed.insert(charactersIn: "-._~")
		let encoded = profile.absoluteString.addingPercentEncoding(withAllowedCharacters: allowed) ?? profile.absoluteString
		return URL(string: "clashmi://install-config?url=\(encoded)&name=Atelier")!
	}
}

/// `LoopbackVPN.isLocalDevVPN`: set on the main actor, read wherever text
/// is made.
private final class LockedFlag: @unchecked Sendable {
	private let lock = NSLock()
	private var flag: Bool

	init(_ flag: Bool) {
		self.flag = flag
	}

	var value: Bool {
		get {
			lock.lock()
			defer { lock.unlock() }
			return flag
		}
		set {
			lock.lock()
			flag = newValue
			lock.unlock()
		}
	}
}
