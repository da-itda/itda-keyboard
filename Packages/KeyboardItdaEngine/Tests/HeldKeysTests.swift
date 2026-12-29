import Testing
@testable import KeyboardItdaEngine

@Suite("Keys held while a word is replaced")
struct HeldKeysTests {
    @Test func heldKeysGoOutInOrderAndAreWaitedFor() {
        var held = HeldKeys<String>()
        held.start(at: 0)
        #expect(held.arrives(isReturned: false, at: 0.01) { "a" }.isHeld)
        #expect(held.arrives(isReturned: false, at: 0.02) { "b" }.isHeld)
        #expect(held.release(at: 0.05) == ["a", "b"])
        // c overtook them: it waits until both are back.
        #expect(held.arrives(isReturned: false, at: 0.051) { "c" }.isHeld)
        let a = held.arrives(isReturned: true, at: 0.052) { "a" }
        #expect(!a.isHeld && a.send.isEmpty)
        let b = held.arrives(isReturned: true, at: 0.053) { "b" }
        #expect(!b.isHeld && b.send == ["c"])
        #expect(!held.arrives(isReturned: true, at: 0.054) { "c" }.isHeld)
        #expect(!held.arrives(isReturned: false, at: 0.055) { "d" }.isHeld)
    }

    /// A key another program posted comes back without the mark (Skydive, 2026-12-29).
    @Test(arguments: [true, false]) func aKeyNotRecognisedOnItsReturnIsNotHeldForever(timerRuns: Bool) {
        var held = HeldKeys<String>()
        held.start(at: 0)
        _ = held.arrives(isReturned: false, at: 0.01) { "x" }
        var inFlight = held.release(at: 0.05), now = 0.05, delivered: [String] = [], lost = 0
        for typed in 0..<20 {
            for _ in 0..<5 where !inFlight.isEmpty {
                let back = inFlight; inFlight = []
                for key in back {
                    now += 0.001
                    let step = held.arrives(isReturned: false, at: now) { key }
                    if !step.isHeld { delivered.append(key) }
                    inFlight += step.send
                }
            }
            now += 0.35
            if timerRuns {
                let step = held.giveUpWaiting(at: now)
                inFlight += step.send
                lost += step.lostTrack ? 1 : 0
                for key in inFlight where !held.arrives(isReturned: false, at: now, copy: { key }).isHeld { delivered.append(key) }
                inFlight = []
            }
            let step = held.arrives(isReturned: false, at: now) { "\(typed)" }
            if !step.isHeld { delivered.append("\(typed)") }
            inFlight += step.send
            lost += step.lostTrack ? 1 : 0
        }
        #expect(delivered == ["x"] + (0..<20).map(String.init))
        #expect(lost == 1)
    }

    @Test func aReplacementThatNeverEndsLetsKeysGo() {
        var held = HeldKeys<String>()
        held.start(at: 0)
        _ = held.arrives(isReturned: false, at: 0.1) { "a" }
        #expect(held.arrives(isReturned: false, at: 0.31) { "b" }.send == ["a", "b"])
    }
}
