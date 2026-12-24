import Foundation
import Testing
@testable import PacerKit

@Suite("TempoPlan")
struct TempoPlanTests {
    @Test("half-time and double-time tracks reach the target at a natural rate")
    func octaves() throws {
        let half = try #require(TempoPlan.make(targetSpm: 170, sourceBpm: 82, limits: .localAudio))
        #expect(half.multiplier == 2 && half.reachesTarget && abs(half.rate - 85.0 / 82) < 0.001)
        let double = try #require(TempoPlan.make(targetSpm: 80, sourceBpm: 160, limits: .localAudio))
        #expect(double.multiplier == 0.5 && double.rate == 1)
    }

    @Test("never exceeds the limits, and says when it cannot reach the target")
    func boundaries() throws {
        for limits in [TempoLimits.localAudio, .streaming, .fixed] {
            for spm in stride(from: 60.0, through: 220, by: 5) {
                for bpm in stride(from: 60.0, through: 200, by: 7) {
                    let plan = try #require(TempoPlan.make(targetSpm: spm, sourceBpm: bpm, limits: limits))
                    #expect(plan.rate >= limits.minRate && plan.rate <= limits.maxRate)
                    #expect(plan.reachesTarget == (abs(plan.perceivedSpm - spm) <= 2))
                }
            }
        }
        let walk = try #require(TempoPlan.make(targetSpm: 110, sourceBpm: 150, limits: .localAudio))
        #expect(walk.rate == 0.8 && !walk.reachesTarget)
    }

    @Test("unknown BPM has no plan")
    func unknown() {
        #expect(TempoPlan.make(targetSpm: 160, sourceBpm: nil, limits: .localAudio) == nil)
    }

    @Test("far-off tracks fall back to the least stretch, not an arbitrary octave")
    func matcherTie() throws {
        let m = try #require(BpmMatcher.match(cadenceSpm: 110, trackBpm: 150))
        #expect(m.multiplier == 1)
    }
}

private func decision(_ kind: CadenceDecision.Kind, _ spm: Int?, _ t: Double) -> CadenceDecision {
    CadenceDecision(at: at(t), kind: kind, targetSpm: spm, previousTargetSpm: nil, reason: "test")
}

private extension MusicCommand {
    var playedID: String? { if case .play(let t, _, _) = self { return t.id } else { return nil } }
    var tempo: TempoPlan? {
        switch self {
        case .setTempo(let p, _, _): return p
        case .play(_, let p, _): return p
        default: return nil
        }
    }
}

@Suite("MusicDirector")
struct MusicDirectorTests {
    let pool = [120.0, 140, 160, 180].map { testTrack("t\(Int($0))", bpm: $0) }

    private func director(
        _ mode: RunMode = .followMe, pace: Int = 170, limits: TempoLimits = .localAudio,
        pool: [PacerTrack]? = nil
    ) -> MusicDirector {
        var d = MusicDirector(mode: mode, paceTargetSpm: pace, warmupSpm: 160, limits: limits)
        d.setPool(pool ?? self.pool)
        return d
    }

    @Test("music starts with the run, before any cadence is known")
    func startsImmediately() {
        var d = director()
        #expect(d.start(now: at(0)).first?.playedID == "t160")
        #expect(d.isPlaying)
    }

    @Test("Follow Me: the same song glides to the new cadence")
    func followGlides() throws {
        var d = director()
        _ = d.start(now: at(0))
        let commands = d.handle(decision(.initialLock, 172, 8), now: at(8))
        #expect(commands.count == 1)
        guard case .setTempo(let plan, let ramp, _) = commands[0] else { Issue.record("no glide"); return }
        #expect(abs(plan.perceivedSpm - 172) < 0.01)
        #expect(ramp >= 1.5 && ramp <= 5)
        #expect(d.currentTrack?.id == "t160")
    }

    @Test("Pace Me: cadence never moves the music; the runner's target does")
    func paceHolds() {
        var d = director(.paceMe)
        #expect(abs(d.start(now: at(0))[0].tempo!.perceivedSpm - 170) < 0.01)
        #expect(d.handle(decision(.initialLock, 150, 8), now: at(8)).isEmpty)
        #expect(d.handle(decision(.retarget, 185, 30), now: at(30)).isEmpty)
        #expect(abs(d.setPaceTarget(175, now: at(40))[0].tempo!.perceivedSpm - 175) < 0.01)
    }

    @Test("mode switches retarget to the right source and back")
    func modeSwitch() {
        var d = director()
        _ = d.start(now: at(0))
        _ = d.handle(decision(.initialLock, 164, 8), now: at(8))
        #expect(abs(d.setMode(.paceMe, now: at(20))[0].tempo!.perceivedSpm - 170) < 0.01)
        #expect(abs(d.setMode(.followMe, now: at(30))[0].tempo!.perceivedSpm - 164) < 0.01)
        #expect(d.setMode(.followMe, now: at(31)).isEmpty)
    }

    @Test("out-of-range target: stretch to the limit first, switch after the dwell time")
    func dwell() {
        let two = [testTrack("a", bpm: 160), testTrack("b", bpm: 115)]
        var d = director(pool: two)
        _ = d.start(now: at(0))
        let early = d.handle(decision(.initialLock, 112, 10), now: at(10))
        #expect(early.first?.playedID == nil)
        #expect(early.first?.tempo?.rate == 0.8)
        #expect(d.tick(now: at(20)).isEmpty)
        #expect(d.tick(now: at(26)).first?.playedID == "b")
    }

    @Test("no ping-pong when no track can reach the target")
    func noPingPong() {
        var d = director(pool: [testTrack("a", bpm: 150), testTrack("b", bpm: 155)])
        _ = d.start(now: at(0))
        _ = d.handle(decision(.initialLock, 112, 60), now: at(60))
        for s in 61..<200 { #expect(d.tick(now: at(Double(s))).isEmpty) }
    }

    @Test("stopping ducks, resuming restores, a long stop pauses and recovers")
    func stopResume() {
        var d = director()
        _ = d.start(now: at(0))
        #expect(d.handle(decision(.stop, 160, 60), now: at(60)) == [.duck])
        #expect(d.tick(now: at(120)).isEmpty)
        #expect(d.handle(decision(.resume, 160, 130), now: at(130)) == [.unduck])
        _ = d.handle(decision(.stop, 160, 200), now: at(200))
        #expect(d.tick(now: at(381)) == [.pause])
        #expect(d.handle(decision(.resume, 160, 400), now: at(400)) == [.unduck, .resume])
        #expect(d.isPlaying)
    }

    @Test("music the runner paused stays paused when they start moving again")
    func userPauseWins() {
        var d = director()
        _ = d.start(now: at(0))
        #expect(d.pauseByUser() == [.pause])
        _ = d.handle(decision(.stop, 160, 60), now: at(60))
        #expect(!d.handle(decision(.resume, 160, 90), now: at(90)).contains(.resume))
        #expect(d.interruptionEnded(shouldResume: true).isEmpty)
        #expect(d.resumeByUser(now: at(100)) == [.resume])
    }

    @Test("pressing play while still standing is not undone a second later")
    func playWhileStanding() {
        var d = director()
        _ = d.start(now: at(0))
        _ = d.handle(decision(.stop, 160, 200), now: at(200))
        #expect(d.tick(now: at(381)) == [.pause])
        #expect(d.resumeByUser(now: at(390)) == [.resume])
        #expect(d.tick(now: at(391)).isEmpty)
        #expect(d.tick(now: at(571)) == [.pause], "the timeout starts anew")
    }

    @Test("phone call: resumes when the system says so, otherwise waits for the runner")
    func interruptions() {
        var d = director()
        _ = d.start(now: at(0))
        d.interruptionBegan()
        #expect(!d.isPlaying)
        // Cadence changes during the call must not start audio.
        #expect(d.handle(decision(.initialLock, 170, 20), now: at(20)).isEmpty)
        #expect(d.interruptionEnded(shouldResume: true) == [.resume])
        #expect(abs(d.plan!.perceivedSpm - 170) < 0.01) // …but the plan kept up
        d.interruptionBegan()
        #expect(d.interruptionEnded(shouldResume: false).isEmpty)
        #expect(d.resumeByUser(now: at(60)) == [.resume])
    }

    @Test("provider failure: skips the broken track, never retries it, reports exhaustion")
    func failures() {
        var d = director(pool: [testTrack("a", bpm: 160), testTrack("b", bpm: 158)])
        #expect(d.start(now: at(0)).first?.playedID == "a")
        #expect(d.playbackFailed(trackID: "a", now: at(1)).first?.playedID == "b")
        #expect(d.playbackFailed(trackID: "b", now: at(2)) == [.exhausted])
        #expect(!d.isPlaying)
        d.setPool([])
        #expect(d.start(now: at(3)) == [.exhausted])
    }

    @Test("track end always leads to more music, even with one track")
    func trackEnd() {
        var d = director()
        _ = d.start(now: at(0))
        #expect(d.trackFinished(now: at(180)).first?.playedID != "t160")
        var single = director(pool: [testTrack("only", bpm: 160)])
        _ = single.start(now: at(0))
        #expect(single.trackFinished(now: at(180)).first?.playedID == "only")
    }

    @Test("skip never replays the skipped track while alternatives exist")
    func skipping() {
        var d = director()
        _ = d.start(now: at(0))
        var seen = [d.currentTrack!.id]
        for i in 1...3 {
            seen.append(d.skip(now: at(Double(i)))[0].playedID!)
        }
        #expect(Set(seen).count == 4)
    }

    @Test("fixed-tempo source: queue adapts, the current song is not touched")
    func selectionOnly() {
        var d = director(limits: .fixed)
        _ = d.start(now: at(0))
        #expect(d.handle(decision(.initialLock, 164, 8), now: at(8)).isEmpty)
        _ = d.handle(decision(.retarget, 180, 15), now: at(15))
        #expect(d.currentTrack?.id == "t160")
        #expect(d.upNext.first?.track.id == "t180")
        #expect(d.tick(now: at(30)).first?.playedID == "t180") // 20 SPM off, after dwell
    }

    @Test("losing tempo control degrades to track selection")
    func tempoLost() {
        var d = director(limits: .streaming)
        _ = d.start(now: at(0))
        d.tempoControlLost()
        #expect(d.handle(decision(.initialLock, 165, 8), now: at(8)).isEmpty)
        #expect(d.plan?.rate == 1)
    }

    @Test("queue that advanced by itself gets the right tempo")
    func adopt() {
        var d = director(limits: .streaming)
        _ = d.start(now: at(0))
        _ = d.handle(decision(.initialLock, 170, 8), now: at(8))
        let commands = d.adopt(pool[3], now: at(200))
        #expect(abs(commands[0].tempo!.perceivedSpm - 170) < 0.01)
        #expect(d.adopt(pool[3], now: at(201)).isEmpty)
    }

    @Test("correcting the BPM of the current track retunes it immediately")
    func bpmCorrection() {
        var d = director(pool: [testTrack("x", bpm: nil)])
        #expect(d.start(now: at(0))[0].tempo == nil)
        #expect(abs(d.updateBpm(trackID: "x", bpm: 80, now: at(5))[0].tempo!.perceivedSpm - 160) < 0.01)
    }
}

/// Raw pedometer-rate samples in, audible tempo out.
@Suite("Adaptation loop")
struct AdaptationLoopTests {
    @Test("music reaches a new pace within 15 s, including the glide", arguments: [2.56, 3.0])
    func endToEnd(interval: Double) throws {
        let engine = CadenceEngine()
        var director = MusicDirector(mode: .followMe, paceTargetSpm: 170, limits: .localAudio)
        director.setPool([120.0, 140, 160, 180].map { testTrack("t\(Int($0))", bpm: $0) })
        _ = director.start(now: at(0))
        var t = 0.0, settled: Double?
        while t < 120 {
            t += interval
            let spm = t < 60 ? 158.0 : 170
            guard let d = engine.addSample(makeSample(t: t, spm: spm)).decision else { continue }
            for command in director.handle(d, now: at(t)) {
                if case .setTempo(let plan, let ramp, _) = command, t > 60, settled == nil,
                   abs(plan.perceivedSpm - 170) <= 3 {
                    settled = t + ramp - 60
                }
            }
        }
        #expect(try #require(settled) <= 15)
    }
}
