import Foundation

/// The anisette servers one sign-in goes through, one at a time and
/// silently, and when it stops (#49, the decisions of 23 Oct 2026):
///
/// - The list's servers in order, the one the last sign-in worked through
///   first, as Apple may trust its machine by then and not ask for a code;
///   `tries` of them at most. Or only the user's own server, which replaces
///   the list.
/// - The next server when one fails, or Apple's sign-in fails through it.
/// - Apple's "Try again" (-22421): the same server once more first. It came
///   once from the sign-in that follows the code, after Apple had taken it,
///   and the next server would have asked for a new code.
/// - Apple's "This action cannot be completed at this time" (-80045):
///   usually Apple refusing the Apple ID rather than the server, so two more
///   servers at most, of another kind than those it came from (a Mac's,
///   Windows' ADI or another).
/// - Apple refusing the server's machine before it looks at the Apple ID:
///   "possible environment mismatch" (-29004), which Apple has answered most
///   new machines with since 22 Dec 2026, or -22410, a machine made as
///   another client. Apple never takes a machine it refused, and each new
///   one has a new chance, so the same server again with a new machine,
///   `newMachines` times at most, then the next server.
/// - A wrong password, a locked Apple ID, a cancelled code or a refusal of
///   Apple's developer services: no other server changes that, so it stops.
/// - Apple's own servers failing (#42): no answer in time, a server error,
///   too many requests or an answer that can't be read stops it too, as
///   each server would be one more sign-in on the Apple ID for nothing. A
///   401 or another 4xx from Apple goes to the next server, as it can be
///   one server's machine Apple refuses, but the sign-in then ends saying
///   it's Apple, not the connection.
public struct AnisetteRoute: Sendable {
	public enum Failure: Equatable, Sendable {
		/// The server didn't answer, or Apple's sign-in failed through it.
		case server
		/// Apple's "Try again" (-22421).
		case tryAgain
		/// Apple's "This action cannot be completed at this time" (-80045).
		case refused
		/// Apple refused the server's machine (-29004 or -22410): the
		/// sign-in deletes it, for the next try to make a new one.
		case machineRefused
		/// Nothing another server would change.
		case final
	}

	/// How many more servers a sign-in tries after Apple's first -80045.
	public static let moreAfterRefusal = 2
	/// How many new machines a sign-in makes through one server after Apple
	/// refused its machine, before it goes on to the next server.
	public static let newMachines = 3

	/// The servers in the order they're tried.
	public let servers: [AnisetteList.Server]
	/// The most servers one sign-in tries.
	public let tries: Int
	/// Whether it's the user's own server rather than Atelier's list.
	public let isCustom: Bool
	/// The servers tried so far, each once, in order.
	public private(set) var tried: [AnisetteList.Server] = []
	/// How many times Apple answered -80045.
	public private(set) var refusals = 0
	/// The last failure, nil until one.
	public private(set) var lastFailure: Failure?

	private var position: Int?
	private var triedAgain = false
	private var newMachinesHere = 0
	private var refusedKinds: Set<String> = []

	/// Through Atelier's list, starting with the server the last sign-in
	/// worked through, if the list still has it. Or starting with `first`,
	/// the one the iPhone-only installer signed in through (#152), whose
	/// machine Apple already trusts: the list's own when it has it, else
	/// one more server than the list says.
	public init(list: AnisetteList, lastWorked: URL?, first: URL? = nil) {
		var order = list.servers
		var tries = list.tries
		for (preferred, added) in [(lastWorked, false), (first, true)] {
			guard let preferred, let host = preferred.host?.lowercased() else { continue }
			if let index = order.firstIndex(where: { $0.host.lowercased() == host }) {
				order.insert(order.remove(at: index), at: 0)
			} else if added {
				order.insert(AnisetteList.Server(url: preferred, name: host), at: 0)
				tries += 1
			}
		}
		servers = order
		self.tries = max(1, min(tries, order.count))
		isCustom = false
	}

	/// Only through the user's own server.
	public init(custom: URL) {
		servers = [AnisetteList.Server(url: custom, name: custom.host ?? custom.absoluteString)]
		tries = 1
		isCustom = true
	}

	/// The server being tried.
	public var current: AnisetteList.Server? {
		position.map { servers[$0] }
	}

	/// The first server to try.
	public mutating func start() -> AnisetteList.Server? {
		guard position == nil else { return current }
		return advance(from: -1)
	}

	/// The server to try after `failure` through the current one: the same
	/// one again, the next one, or nil to stop.
	public mutating func next(after failure: Failure) -> AnisetteList.Server? {
		guard let position else { return nil }
		lastFailure = failure
		switch failure {
		case .final:
			return nil
		case .tryAgain where !triedAgain:
			triedAgain = true
			return servers[position]
		case .tryAgain, .server:
			return advance(from: position)
		case .machineRefused where newMachinesHere < Self.newMachines:
			newMachinesHere += 1
			return servers[position]
		case .machineRefused:
			return advance(from: position)
		case .refused:
			refusals += 1
			guard refusals <= Self.moreAfterRefusal else { return nil }
			if let kind = servers[position].kind { refusedKinds.insert(kind) }
			return advance(from: position)
		}
	}

	/// The first server after `index` to try, skipping those of a kind
	/// Apple refused through, while fewer than `tries` were tried.
	private mutating func advance(from index: Int) -> AnisetteList.Server? {
		guard tried.count < tries else { return nil }
		var candidate = index + 1
		while candidate < servers.count {
			let server = servers[candidate]
			if let kind = server.kind, refusedKinds.contains(kind) {
				candidate += 1
				continue
			}
			position = candidate
			triedAgain = false
			newMachinesHere = 0
			tried.append(server)
			return server
		}
		return nil
	}

	/// Which failure a sign-in that goes on after `last` with `new` should
	/// end on, should it end there (#42): once Apple's servers failed
	/// through one anisette server, the connection works, so a later server
	/// that failed by itself doesn't make it the connection's fault.
	public static func telling(_ new: AppleIDError, over last: AppleIDError?) -> AppleIDError {
		if new.kind == .other, let last, last.kind == .appleUnavailable { return last }
		return new
	}

	/// What to tell the user when the sign-in stopped on `error`: nil when
	/// they cancelled it. Plain words, without Apple's code, as approved on
	/// 13 Nov 2026 (#182): Apple ID Log keeps the code. `appleIDIsSet` when
	/// the user only typed the password, as in Sign In Again.
	public func explanation(of error: AppleIDError, appleIDIsSet: Bool = false) -> String? {
		if error.kind == .cancelled { return nil }
		if error.isWrongPassword {
			return appleIDIsSet
				? "That isn’t the password for this Apple ID. Type it again."
				: "The Apple ID or password isn’t right. Check both, then sign in again."
		}
		if error.isLocked { return "Apple says this Apple ID is locked. Unlock it at iforgot.apple.com, then sign in again." }
		if error.kind == .noTeam {
			return "This Apple ID isn't in a developer team yet. Sign in to developer.apple.com with it once, then try again."
		}
		let says = error.applesWords.map { " Apple says: “\($0)”" } ?? ""
		if error.kind == .developer { return "Apple’s developer services didn’t accept this Apple ID.\(says)" }
		// Anisette servers only mean something to people who run their own
		// (5 Nov 2026); the others hear of "servers it signs in through".
		if error.isTryLater {
			return "Apple isn’t letting apps like Atelier sign in right now. Try again later."
		}
		// Through the user's own server too: it's Apple (#42).
		if error.kind == .noAnswer { return AppleIDError.noAnswerInTime }
		if error.kind == .appleUnavailable { return AppleIDError.signInDown }
		if isCustom, let server = servers.first {
			let what = error.kind == .signIn ? "Apple refused the sign-in through your own sign-in server, \(server.host).\(says)" : "Your own sign-in server, \(server.host), didn't answer."
			return "\(what) Check that it's running, or turn it off in Settings › Installs › Advanced."
		}
		if error.kind == .signIn {
			return "Apple didn’t let Atelier sign in.\(says)"
		}
		return tried.count > 1
			? "Atelier couldn't reach the servers it signs in through. Check your connection, then try again."
			: "Atelier couldn't reach the server it signs in through. Check your connection, then try again."
	}
}
