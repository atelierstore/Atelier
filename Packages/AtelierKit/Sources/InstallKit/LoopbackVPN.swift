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
