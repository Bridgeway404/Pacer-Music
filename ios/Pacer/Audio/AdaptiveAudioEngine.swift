import AVFoundation
import Foundation
import QuartzCore

/// AdaptiveAudioEngine — plays local audio with a pitch-preserving, smoothly
/// changing tempo, and crossfades between tracks.
///
///     deck A: player → timePitch → mixer ┐
///     deck B: player → timePitch → mixer ┴→ main mixer (ducking) → output
///
/// Legal scope: ONLY for audio Pacer may manipulate — its own bundled loops
/// and DRM-free files the user supplies. Never for Apple Music or Spotify
/// streams.
@MainActor
final class AdaptiveAudioEngine {
    enum Event {
        /// Time to choose the next track (raised early enough to crossfade).
        case trackEnding
        /// Another app, a call or Siri took the audio session.
        case interrupted
        case interruptionEnded(shouldResume: Bool)
        /// Headphones disconnected: iOS convention is to pause, not to blast
        /// the music through the speaker.
        case outputLost
        case failed(String)
    }

    enum EngineError: LocalizedError {
        case unsupported(String)
        var errorDescription: String? {
            switch self { case .unsupported(let why): why }
        }
    }

    struct Source {
        var url: URL
        /// Seamless loop (bundled demo beats) instead of play-once.
        var loops = false
    }

    private final class Deck {
        let player = AVAudioPlayerNode()
        let pitch = AVAudioUnitTimePitch()
        let mixer = AVAudioMixerNode()
        var source: Source?
        var file: AVAudioFile?
        var loopBuffer: AVAudioPCMBuffer?
        var sampleRate = 44_100.0
        /// Media frame at which the current scheduling started.
        var startFrame: AVAudioFramePosition = 0
        /// Last position seen while rendering; survives an engine reset.
        var lastFrame: AVAudioFramePosition = 0
        var lengthFrames: AVAudioFramePosition = 0

        func updatePosition() {
            guard let node = player.lastRenderTime, node.isSampleTimeValid,
                  let time = player.playerTime(forNodeTime: node) else { return }
            lastFrame = max(lastFrame, startFrame + time.sampleTime)
        }

        var remaining: TimeInterval { Double(lengthFrames - lastFrame) / sampleRate }
    }

    /// Demo loops are 8 bars; move on after this much media time.
    static let loopPlayTime: TimeInterval = 150
    static let crossfade: TimeInterval = 3
    private static let duckedVolume: Float = 0.25

    var onEvent: ((Event) -> Void)?
    /// Rate sounding right now, mid-ramp values included.
    private(set) var currentRate: Double = 1
    private(set) var isPlaying = false
    /// Media seconds played of the current track.
    var position: TimeInterval {
        if isPlaying { active.updatePosition() } // the timer's value may be half a second old
        return Double(active.lastFrame) / active.sampleRate
    }
    var duration: TimeInterval { Double(active.lengthFrames) / active.sampleRate }

    let engine = AVAudioEngine()
    private let decks = [Deck(), Deck()]
    private var activeIndex = 0
    private var active: Deck { decks[activeIndex] }
    private var idle: Deck { decks[1 - activeIndex] }

    private let managesSession: Bool
    private var needsRebuild = false
    private var endNotified = false
    private var animationTimer: Timer?
    private var positionTimer: Timer?
    private var observers: [NSObjectProtocol] = []

    private struct Glide {
        var from: Double, to: Double, start: CFTimeInterval, length: TimeInterval
        func value(at now: CFTimeInterval) -> Double {
            guard length > 0 else { return to }
            let t = min(1, max(0, (now - start) / length))
            let eased = t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2
            return from + (to - from) * eased
        }
        func isDone(at now: CFTimeInterval) -> Bool { now - start >= length }
    }
    private var rateGlide: Glide?
    private var fadeGlide: Glide?
    private var duckGlide: Glide?

    /// `managesSession: false` is for offline rendering in tests.
    init(managesSession: Bool = true) {
        self.managesSession = managesSession
        for (bus, deck) in decks.enumerated() {
            engine.attach(deck.player)
            engine.attach(deck.pitch)
            engine.attach(deck.mixer)
            engine.connect(deck.mixer, to: engine.mainMixerNode, fromBus: 0, toBus: bus, format: nil)
        }
        if managesSession { observeSystem() }
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    // MARK: Transport

    /// Start `source`, crossfading from whatever is audible.
    func play(_ source: Source, rate: Double, fade: TimeInterval = AdaptiveAudioEngine.crossfade) throws {
        let next = idle
        try prepare(next, source: source)
        next.pitch.rate = Float(rate)

        try startEngine()
        let fading = isPlaying && fade > 0
        next.mixer.outputVolume = fading ? 0 : 1
        next.player.play()

        let previous = active
        activeIndex = 1 - activeIndex
        rateGlide = nil
        currentRate = rate
        endNotified = false
        needsRebuild = false
        isPlaying = true
        if fading {
            fadeGlide = Glide(from: 0, to: 1, start: CACurrentMediaTime(), length: fade)
            animate()
        } else {
            fadeGlide = nil
            silence(previous)
        }
        startPositionTimer()
    }

    /// Glide to a new tempo; pitch is unaffected.
    func setRate(_ rate: Double, ramp: TimeInterval) {
        guard ramp > 0, isPlaying else {
            rateGlide = nil
            apply(rate: rate)
            return
        }
        rateGlide = Glide(from: currentRate, to: rate, start: CACurrentMediaTime(), length: ramp)
        animate()
    }

    func setDucked(_ ducked: Bool) {
        duckGlide = Glide(
            from: Double(engine.mainMixerNode.outputVolume),
            to: Double(ducked ? Self.duckedVolume : 1),
            start: CACurrentMediaTime(), length: ducked ? 1.5 : 0.6
        )
        animate()
    }

    func pause() {
        guard isPlaying else { return }
        active.updatePosition()
        isPlaying = false
        finishFade()
        active.player.pause()
        engine.pause()
        stopTimers()
    }

    func resume() throws {
        guard !isPlaying, active.source != nil else { return }
        if needsRebuild {
            try rebuild()
        } else {
            try startEngine()
            active.player.play()
        }
        isPlaying = true
        startPositionTimer()
    }

    func stop() {
        stopTimers()
        isPlaying = false
        rateGlide = nil
        fadeGlide = nil
        duckGlide = nil
        decks.forEach(silence)
        engine.stop()
        engine.mainMixerNode.outputVolume = 1
        currentRate = 1
        if managesSession {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    // MARK: Decks

    private func prepare(_ deck: Deck, source: Source) throws {
        silence(deck)
        let file = try AVAudioFile(forReading: source.url)
        let format = file.processingFormat
        guard file.length > 0 else { throw EngineError.unsupported("The file contains no audio.") }
        // AVAudioEngine raises an uncatchable exception on formats the time
        // pitch unit cannot take, so refuse them here.
        guard (1...2).contains(format.channelCount) else {
            throw EngineError.unsupported("Only mono and stereo files are supported.")
        }
        // Each deck is wired with the file's own format. A player connected
        // with a different channel count than its buffers crashes the app.
        engine.disconnectNodeOutput(deck.player)
        engine.disconnectNodeOutput(deck.pitch)
        engine.connect(deck.player, to: deck.pitch, format: format)
        engine.connect(deck.pitch, to: deck.mixer, format: format)

        deck.source = source
        deck.file = file
        deck.sampleRate = format.sampleRate
        deck.lastFrame = 0
        if source.loops {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)) else {
                throw EngineError.unsupported("Not enough memory for this loop.")
            }
            try file.read(into: buffer)
            deck.loopBuffer = buffer
            deck.lengthFrames = AVAudioFramePosition(Self.loopPlayTime * format.sampleRate)
        } else {
            deck.loopBuffer = nil
            deck.lengthFrames = file.length
        }
        schedule(deck, from: 0)
    }

    private func schedule(_ deck: Deck, from frame: AVAudioFramePosition) {
        deck.startFrame = frame
        deck.lastFrame = frame
        if let buffer = deck.loopBuffer {
            deck.player.scheduleBuffer(buffer, at: nil, options: .loops)
        } else if let file = deck.file {
            let left = file.length - frame
            guard left > 0 else { return }
            // Streams from disk: a decoded song would be ~100 MB in memory.
            deck.player.scheduleSegment(
                file, startingFrame: frame, frameCount: AVAudioFrameCount(left), at: nil
            )
        }
    }

    private func silence(_ deck: Deck) {
        deck.player.stop()
        deck.source = nil
        deck.file = nil
        deck.loopBuffer = nil
        deck.lengthFrames = 0
        deck.lastFrame = 0
    }

    /// After an interruption or output change iOS has stopped the engine and
    /// may have dropped scheduled audio: reschedule from the last position.
    private func rebuild() throws {
        let deck = active
        let frame = deck.lastFrame
        deck.player.stop()
        schedule(deck, from: frame)
        try startEngine()
        deck.mixer.outputVolume = 1
        deck.player.play()
        needsRebuild = false
    }

    private func startEngine() throws {
        if managesSession {
            let session = AVAudioSession.sharedInstance()
            // .playback keeps audio running with the screen locked and routes
            // to Bluetooth (A2DP) headphones without further options.
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
        }
        if !engine.isRunning {
            engine.prepare()
            try engine.start()
        }
    }

    // MARK: Animation

    private func apply(rate: Double) {
        currentRate = rate
        active.pitch.rate = Float(rate)
    }

    private func finishFade() {
        guard fadeGlide != nil else { return }
        fadeGlide = nil
        active.mixer.outputVolume = 1
        silence(idle)
    }

    private func animate() {
        guard animationTimer == nil else { return }
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.animationStep(now: CACurrentMediaTime()) }
        }
        RunLoop.main.add(timer, forMode: .common)
        animationTimer = timer
    }

    private func animationStep(now: CFTimeInterval) {
        if let glide = rateGlide {
            apply(rate: glide.value(at: now))
            if glide.isDone(at: now) { rateGlide = nil }
        }
        if let glide = fadeGlide {
            let t = glide.value(at: now)
            active.mixer.outputVolume = Float(sin(t * .pi / 2)) // equal power
            idle.mixer.outputVolume = Float(cos(t * .pi / 2))
            if glide.isDone(at: now) { finishFade() }
        }
        if let glide = duckGlide {
            engine.mainMixerNode.outputVolume = Float(glide.value(at: now))
            if glide.isDone(at: now) { duckGlide = nil }
        }
        if rateGlide == nil, fadeGlide == nil, duckGlide == nil {
            animationTimer?.invalidate()
            animationTimer = nil
        }
    }

    private func startPositionTimer() {
        guard positionTimer == nil else { return }
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkPosition() }
        }
        RunLoop.main.add(timer, forMode: .common)
        positionTimer = timer
    }

    private func checkPosition() {
        guard isPlaying else { return }
        active.updatePosition()
        let remaining = active.remaining / max(0.1, currentRate)
        if !endNotified, remaining <= Self.crossfade + 0.5 {
            endNotified = true
            onEvent?(.trackEnding)
        }
    }

    private func stopTimers() {
        animationTimer?.invalidate()
        animationTimer = nil
        positionTimer?.invalidate()
        positionTimer = nil
        if let glide = duckGlide { engine.mainMixerNode.outputVolume = Float(glide.to) }
        duckGlide = nil
        if let glide = rateGlide { apply(rate: glide.to) }
        rateGlide = nil
    }

    // MARK: System events

    private func observeSystem() {
        let center = NotificationCenter.default
        func on(_ name: Notification.Name, _ object: Any?, _ handler: @escaping @MainActor (Notification) -> Void) {
            observers.append(center.addObserver(forName: name, object: object, queue: .main) { note in
                MainActor.assumeIsolated { handler(note) }
            })
        }
        on(AVAudioSession.interruptionNotification, nil) { [weak self] in self?.handleInterruption($0) }
        on(AVAudioSession.routeChangeNotification, nil) { [weak self] in self?.handleRouteChange($0) }
        on(.AVAudioEngineConfigurationChange, engine) { [weak self] _ in self?.handleConfigurationChange() }
        on(AVAudioSession.mediaServicesWereResetNotification, nil) { [weak self] _ in
            self?.needsRebuild = true
            self?.handleConfigurationChange()
        }
    }

    private func halt() {
        isPlaying = false
        finishFade()
        stopTimers()
        needsRebuild = true
    }

    func handleInterruption(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            guard isPlaying else { return }
            halt()
            onEvent?(.interrupted)
        case .ended:
            let options = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt)
                .map(AVAudioSession.InterruptionOptions.init(rawValue:)) ?? []
            onEvent?(.interruptionEnded(shouldResume: options.contains(.shouldResume)))
        @unknown default:
            break
        }
    }

    func handleRouteChange(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable, isPlaying else { return }
        active.player.pause()
        engine.pause()
        halt()
        onEvent?(.outputLost)
    }

    /// Output format changed (e.g. AirPods connected mid-run): the engine has
    /// stopped itself. Continue on the new output without the runner noticing.
    func handleConfigurationChange() {
        guard isPlaying else {
            // Changed while paused: reschedule when the runner presses play.
            if active.source != nil { needsRebuild = true }
            return
        }
        guard !engine.isRunning || needsRebuild else { return }
        finishFade()
        do {
            try rebuild()
        } catch {
            halt()
            onEvent?(.failed(error.localizedDescription))
        }
    }
}
