import Darwin
import Foundation
import IDevice
import InstallKit

/// A throwaway diagnostic (atelierstore/Atelier#85), run from Settings ›
/// Test Actions. It asks the one open question behind a no-VPN install:
/// can this iPhone make its own "lockdown" pairing record, the older kind
/// that lockdownd accepts from an on-link address with no loopback VPN?
///
/// Today Atelier only has the RPPairing record an iOS 27 iPhone makes with
/// itself, and that record doesn't open the no-VPN route (see
/// docs/iloader-x-siboot-x.md and iLoader X's NOTES.md). iLoader X and
/// SideInstaller tried to mint a lockdown record on the phone and iOS
/// refused it on every connection they had. This reproduces that on Alex's
/// own iPhone and iOS, and tries the one combination nobody has reported:
/// pairing over the no-VPN socket itself.
///
/// Two probes, each logging the exact answer lockdownd gives:
///
/// 1. **Over the tunnel.** Opens the trusted lockdown service through the
///    route A tunnel (LocalDevVPN, as an install does) and asks it to Pair.
///    SideInstaller got `InvalidHostID` or `PasswordProtected` here on
///    iOS 27, with no Trust prompt.
/// 2. **Over the no-VPN socket.** Opens the socket the ldprobe route uses
///    (an IPv6 socket bound to `lo0`, the device's own Wi-Fi address written
///    `::ffff:a.b.c.d`), checks lockdownd answers there at all (QueryType),
///    then asks it to Pair, which first reads the device key. iLoader X
///    measured `GetProhibited` on that key read.
///
/// Nothing is kept: any record either probe makes is freed, not saved. If a
/// Pair unexpectedly succeeds, that's the breakthrough, and the log says so.
enum LockdownPairTest {
	/// A fixed host identity, so each run asks as the same host. The values
	/// don't matter: SideInstaller found lockdownd refuses before it looks
	/// at them.
	private static let hostID = "2B5E8C40-0000-4000-8000-00000000A7E1"
	private static let systemBUID = "2B5E8C40-0000-4000-8000-00000000B01D"
	private static let label = "Atelier"

	/// Runs both probes and returns the log, one line each.
	static func run() async -> String {
		await Task.detached(priority: .userInitiated) { report() }.value
	}

	private static func report() -> String {
		var lines: [String] = []
		lines.append(tunnelProbe())
		lines.append(contentsOf: directProbe())
		return lines.joined(separator: "\n")
	}

	// MARK: Probe 1 — over the route A tunnel

	private static func tunnelProbe() -> String {
		let data: Data
		do {
			data = try PairingFileStore.standard().load()
		} catch {
			return "Tunnel: no pairing file to open the tunnel with — pair in Setup first."
		}

		var pairing: OpaquePointer?
		let fromBytes = data.withUnsafeBytes { buffer in
			rp_pairing_file_from_bytes(buffer.bindMemory(to: UInt8.self).baseAddress, UInt(buffer.count), &pairing)
		}
		if let e = describe(fromBytes) { return "Tunnel: couldn't read the pairing file: \(e)" }
		defer { rp_pairing_file_free(pairing) }

		var address = sockaddr_in()
		address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
		address.sin_family = sa_family_t(AF_INET)
		address.sin_port = RouteANetwork.port.bigEndian
		_ = inet_pton(AF_INET, RouteANetwork.deviceAddress, &address.sin_addr)

		var adapter: OpaquePointer?
		var handshake: OpaquePointer?
		let tunnel = withUnsafePointer(to: &address) {
			$0.withMemoryRebound(to: idevice_sockaddr.self, capacity: 1) {
				tunnel_create_rppairing($0, socklen_t(MemoryLayout<sockaddr_in>.size), label, pairing, nil, nil, &adapter, &handshake)
			}
		}
		if let e = describe(tunnel) {
			return "Tunnel: couldn't open (is LocalDevVPN on and Wi-Fi up?): \(e)"
		}
		defer {
			rsd_handshake_free(handshake)
			adapter_free(adapter)
		}

		var client: OpaquePointer?
		if let e = describe(lockdownd_connect_rsd(adapter, handshake, &client)) {
			return "Tunnel: couldn't reach the trusted lockdown service: \(e)"
		}
		defer { lockdownd_client_free(client) }

		var made: OpaquePointer?
		if let e = describe(lockdownd_pair(client, hostID, systemBUID, label, &made)) {
			return "Tunnel: Pair refused — \(e). (Expected on iOS 27.)"
		}
		idevice_pairing_file_free(made)
		return "Tunnel: Pair SUCCEEDED — the phone made a lockdown record over the tunnel."
	}

	// MARK: Probe 2 — over the no-VPN socket

	private static func directProbe() -> [String] {
		guard let ipv4 = onLinkAddress() else {
			return ["Direct: no Wi-Fi (en0) or Personal Hotspot (bridge100) address to connect from."]
		}
		let fd = boundSocket(to: ipv4)
		if fd < 0 {
			return ["Direct: couldn't connect to \(ipv4):62078 with no VPN (errno \(errno), \(String(cString: strerror(errno))))."]
		}

		var lines = ["Direct: connected to \(ipv4):62078 with no VPN."]
		var device: OpaquePointer?
		let fromFd = idevice_from_fd(fd, label, &device)
		close(fd)
		if let e = describe(fromFd) {
			lines.append("Direct: couldn't wrap the socket: \(e).")
			return lines
		}

		// QueryType needs no pairing: does lockdownd speak from this source
		// address at all? (iLoader X measured yes here, unlike the loopback.)
		var type: UnsafeMutablePointer<CChar>?
		if let e = describe(idevice_get_type(device, &type)) {
			lines.append("Direct: QueryType failed — \(e).")
		} else {
			lines.append("Direct: QueryType ok (\(type.map { String(cString: $0) } ?? "")). lockdownd answers here.")
			idevice_string_free(type)
		}

		// lockdownd_new takes ownership of the socket.
		var client: OpaquePointer?
		if let e = describe(lockdownd_new(device, &client)) {
			lines.append("Direct: couldn't start a lockdown client: \(e).")
			return lines
		}
		defer { lockdownd_client_free(client) }

		var made: OpaquePointer?
		if let e = describe(lockdownd_pair(client, hostID, systemBUID, label, &made)) {
			lines.append("Direct: Pair (reads the key, then pairs over this socket) refused — \(e). (GetProhibited means iOS won't let the phone read its own key to start.)")
			return lines
		}
		idevice_pairing_file_free(made)
		lines.append("Direct: Pair SUCCEEDED — the phone made a lockdown record with no VPN.")
		return lines
	}

	/// The device's own Wi-Fi address, or its Personal Hotspot address when
	/// there's no Wi-Fi. lockdownd accepts a connection whose source is one
	/// of these since iOS 26.4, but not the loopback's.
	private static func onLinkAddress() -> String? {
		let interfaces = RouteANetwork.interfaces()
		if let wifi = interfaces.first(where: { $0.name == "en0" }) { return wifi.address }
		// bridge100 is Personal Hotspot's address (172.20.10.1), up even with
		// nothing tethered.
		return interfaces.first(where: { $0.name == "bridge100" })?.address
	}

	/// The ldprobe socket: IPv6, dual-stack, bound to `lo0` so iOS delivers
	/// it locally, aimed at the device's own address written as an
	/// IPv4-mapped IPv6 address. Returns the connected fd, or -1 with errno
	/// set. No ldprobe code is used: it's these few socket options.
	private static func boundSocket(to ipv4: String) -> Int32 {
		let fd = socket(AF_INET6, SOCK_STREAM, 0)
		guard fd >= 0 else { return -1 }

		var off: Int32 = 0
		_ = setsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &off, socklen_t(MemoryLayout<Int32>.size))
		// IPV6_BOUND_IF, from <netinet6/in6.h>; not surfaced in Swift's Darwin
		// module, so its value (125) is written out.
		let IPV6_BOUND_IF: Int32 = 125
		var loopback = Int32(bitPattern: if_nametoindex("lo0"))
		_ = setsockopt(fd, IPPROTO_IPV6, IPV6_BOUND_IF, &loopback, socklen_t(MemoryLayout<Int32>.size))

		var address = sockaddr_in6()
		address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
		address.sin6_family = sa_family_t(AF_INET6)
		address.sin6_port = UInt16(62078).bigEndian
		guard inet_pton(AF_INET6, "::ffff:\(ipv4)", &address.sin6_addr) == 1 else {
			close(fd)
			return -1
		}

		let connected = withUnsafePointer(to: &address) {
			$0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
				connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size))
			}
		}
		if connected != 0 {
			close(fd)
			return -1
		}
		return fd
	}

	/// An idevice FFI error as its name and codes, or nil when the call
	/// succeeded. Frees the error.
	private static func describe(_ error: UnsafeMutablePointer<IdeviceFfiError>?) -> String? {
		guard let error else { return nil }
		let message = error.pointee.message.map { String(cString: $0) } ?? ""
		let text = "\(message) (code \(error.pointee.code), sub \(error.pointee.sub_code))"
		idevice_error_free(error)
		return text
	}
}
