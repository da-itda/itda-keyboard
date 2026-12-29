import Foundation

/// The keys typed while a word is being replaced: held, sent on afterwards in the order they
/// were typed, and waited for, since they come back through the tap behind keys typed
/// meanwhile that were already waiting there (gksrmf came out 한ㄱ르).
///
/// Whatever happens, no key is held for longer than `limit` twice. Keys sent on that came
/// back unrecognised were taken for new ones, held and sent on again without end, and every
/// key typed after them waited its 0.3 s: that is how one key posted by Skydive slowed the
/// keyboard until keyboard-itda was restarted (2026-12-29).
public struct HeldKeys<Key> {
    /// Held keys are let go after this long whatever happens (spec 6.2: 200 ms limit).
    public static var limit: TimeInterval { 0.3 }

    public struct Step {
        /// The key that arrived stays here for now.
        public var isHeld = false
        /// To be sent on now, in this order.
        public var send: [Key] = []
        /// Keys sent on earlier did not come back, or came back unrecognised.
        public var lostTrack = false
    }

    private var keys: [Key] = []
    private var holdingSince: TimeInterval?
    /// Sent on but not back yet.
    private var outstanding = 0
    private var sentAt: TimeInterval = 0

    public init() {}

    /// A replacement starts: the keys from now on wait.
    public mutating func start(at now: TimeInterval) { holdingSince = now }

    /// The key that ended the word: ahead of the keys already held, which overtook a sent one.
    public mutating func putFirst(_ key: Key) { keys.insert(key, at: 0) }

    /// The replacement is done: what to send on.
    public mutating func release(at now: TimeInterval) -> [Key] {
        holdingSince = nil
        guard !keys.isEmpty else { return [] }
        defer { keys = [] }
        outstanding += keys.count
        sentAt = now
        return keys
    }

    /// A key reached the tap. `isReturned`: it is one sent on from here.
    public mutating func arrives(isReturned: Bool, at now: TimeInterval, copy: () -> Key?) -> Step {
        var step = Step()
        if isReturned {
            outstanding = max(0, outstanding - 1)
            // Back in its turn: on it goes, and the keys that overtook it follow once the
            // last is back. A replacement started meanwhile holds it again.
            if holdingSince == nil {
                if outstanding == 0 { step.send = release(at: now) }
                return step
            }
        } else if isOverdue(at: now) {
            step.lostTrack = true
            outstanding = 0
        }
        guard holdingSince != nil || outstanding > 0 || !keys.isEmpty else { return step }
        step.isHeld = true
        if let key = copy() { keys.append(key) }
        if let since = holdingSince, now - since > Self.limit {
            // This key goes out behind the ones held before it, never ahead of them.
            step.send = release(at: now)
        } else if holdingSince == nil, outstanding == 0 {
            step.send = release(at: now)
            if step.lostTrack { outstanding = 0 }  // not waited for a second time
        }
        return step
    }

    /// Asked `limit` after keys were sent on: those that wait for ones that never came go out
    /// now, not at the next key.
    public mutating func giveUpWaiting(at now: TimeInterval) -> Step {
        guard isOverdue(at: now) else { return Step() }
        outstanding = 0
        let send = release(at: now)
        outstanding = 0
        return Step(send: send, lostTrack: true)
    }

    private func isOverdue(at now: TimeInterval) -> Bool {
        holdingSince == nil && outstanding > 0 && now - sentAt > Self.limit
    }
}
