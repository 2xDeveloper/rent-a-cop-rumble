import Foundation
import AVFoundation
import QuartzCore
import simd

// All sound: AVAudioEngine + 3D positional one-shots (listener = the camera), loops (mall crowd murmur, fountain,
// escalator hum, scooter whine, cart motor, patrol-car engine / siren / tire screech / horn, taser crackle, monster
// breath), streamed ambience beds (mall day / empty mall at night / parking lot day + night), music (by phase, fight
// heat, fear and the monster), the dispatcher radio voice (AVSpeechSynthesizer through a radio filter + squelch),
// NPC barks. A sound whose file is missing is skipped, so the game also runs without it.
// GameSession and the UI call only the methods here. Sound names: App/Audio/AudioNames.swift.
//
// Graph:  one-shot voices (24 mono, HRTF for the first 8; pitch variety = AVAudio3DMixing.rate) ─┐
//         loop voices (fountain, escalators, vehicles, car engine/siren/skid/horn, taser, monster) ─┴─> environment ─> main
//         2D voices + crowd bed + radio (EQ + distortion) ─> uiBus ─> main mixer
//         ambience A/B (stereo stream, crossfade) ─> ambBus ─> main mixer
//         music A/B (stereo stream, crossfade) ─> musicBus ─> main mixer
// Threads: handle/update on the render thread, ui()/music() on main, a 30 Hz timer drives fades, radio, barks.
// Everything that touches nodes is under `lock` (recursive).

enum MusicTrack { case none, menu, shift, action, blackFriday, report, fired, night, lockup, monster, investigate }
enum UISound { case tap, back, ready, start, error, coin }

private final class Voice {
    let node: AVAudioPlayerNode
    var busyUntil: Float = 0
    var prio = 0
    init(_ n: AVAudioPlayerNode) { node = n }
}

private final class LoopVoice {
    let node: AVAudioPlayerNode
    let vari: AVAudioUnitVarispeed?
    var running = false
    var vol: Float = 0
    init(_ n: AVAudioPlayerNode, _ v: AVAudioUnitVarispeed?) { node = n; vari = v }
}

/// Streams a music file from disk in short chunks (a few MB in memory instead of a fully decoded ~26 MB buffer).
/// pump() is called from the 30 Hz tick: it keeps `target` chunks queued on the node and loops by seeking back to 0.
private final class MusicStream {
    static let chunk: AVAudioFrameCount = 132_300          // 3 s
    static let target = 3
    let file: AVAudioFile
    let loop: Bool
    private var ready: [AVAudioPCMBuffer] = []             // pre-decoded on the loader queue (prime)
    private let cl = NSLock()
    private var queued = 0
    private var gen = 0
    private var eof = false
    init?(url: URL, loop: Bool) {
        guard let f = try? AVAudioFile(forReading: url), f.processingFormat.sampleRate == 44100,
              f.processingFormat.channelCount == 2, f.length > 44100 else { return nil }
        file = f; self.loop = loop
    }
    private func readChunk() -> AVAudioPCMBuffer? {
        if eof { return nil }
        guard let b = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: MusicStream.chunk) else { eof = true; return nil }
        do { try file.read(into: b, frameCount: MusicStream.chunk) } catch { eof = true; return nil }
        if file.framePosition >= file.length {
            if loop { file.framePosition = 0 } else { eof = true }
        }
        return b.frameLength > 0 ? b : nil
    }
    /// Decode the first chunks (call on a background queue before handing over).
    func prime() { for _ in 0..<MusicStream.target { if let b = readChunk() { ready.append(b) } } }
    /// The node was stopped: forget what was queued on it (late completion handlers are ignored).
    func reset() { cl.lock(); gen += 1; queued = 0; cl.unlock() }
    func pump(_ node: AVAudioPlayerNode) {
        var tries = 0
        while tries < MusicStream.target {
            cl.lock(); let q = queued, g = gen; cl.unlock()
            if q >= MusicStream.target { return }
            tries += 1
            let b: AVAudioPCMBuffer
            if !ready.isEmpty { b = ready.removeFirst() } else if let n = readChunk() { b = n } else { return }
            cl.lock(); queued += 1; cl.unlock()
            node.scheduleBuffer(b, at: nil, options: [], completionHandler: { [weak self] in
                guard let self = self else { return }
                self.cl.lock(); if self.gen == g { self.queued -= 1 }; self.cl.unlock()
            })
        }
    }
}

private final class MusicSlot {
    let node: AVAudioPlayerNode
    var stream: MusicStream?
    var level: Float = 0
    var target: Float = 0
    var playing = false
    init(_ n: AVAudioPlayerNode) { node = n }
}

/// Two crossfading stereo stream slots (music, or the ambience bed). All calls under AudioManager.lock.
private final class StreamPair {
    var slots: [MusicSlot] = []
    var cur = ""                    // file name playing (or fading in)
    var loading = ""
    var curSlot = 0
    var pending: (name: String, stream: MusicStream)?
    var missing: Set<String> = []   // files that are not in the bundle (looked up only once)
    let fadeTime: Float
    init(fadeTime: Float) { self.fadeTime = fadeTime }

    func start(_ s: MusicSlot, _ st: MusicStream) {
        s.node.stop()
        s.stream = st
        st.reset()
        st.pump(s.node)
        s.node.volume = s.level
        s.node.play()
        s.playing = true
    }
    func applyPending() {
        guard let p = pending else { return }
        pending = nil
        guard p.name == loading, slots.count == 2 else { return }
        loading = ""
        let next = 1 - curSlot
        let old = slots[curSlot], new = slots[next]
        new.level = 0; new.target = 1
        start(new, p.stream)
        old.target = 0
        curSlot = next
        cur = p.name
    }
    func silence() { cur = ""; loading = ""; for s in slots { s.target = 0 } }
    func tick(_ dt: Float) {
        for s in slots {
            if s.level != s.target {
                let step = dt / fadeTime
                s.level = s.target > s.level ? min(s.target, s.level + step) : max(s.target, s.level - step)
                s.node.volume = s.level
            }
            if s.playing && s.target == 0 && s.level <= 0.001 { s.node.stop(); s.playing = false; s.stream = nil }
            else if s.playing, let st = s.stream { st.pump(s.node) }
        }
    }
    func reset() {
        cur = ""; loading = ""; pending = nil
        for s in slots { s.level = 0; s.target = 0; s.playing = false; s.stream = nil }
    }
    func recover() {
        for s in slots { s.playing = false }
        if !cur.isEmpty, curSlot < slots.count, let st = slots[curSlot].stream { start(slots[curSlot], st) }
    }
}

final class AudioManager {
    static let shared = AudioManager()
    var musicVolume: Float = 0.7 { didSet { applyVolumes() } }
    var sfxVolume: Float = 1.0 { didSet { applyVolumes() } }

    private let lock = NSRecursiveLock()
    private var started = false
    private var observers: [NSObjectProtocol] = []
    private let t0 = CACurrentMediaTime()
    private var clock: Float { Float(CACurrentMediaTime() - t0) }

    // engine
    private let engine = AVAudioEngine()
    private let env = AVAudioEnvironmentNode()
    private let uiBus = AVAudioMixerNode()
    private let ambBus = AVAudioMixerNode()
    private let musicBus = AVAudioMixerNode()
    private let monoFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44100, channels: 1, interleaved: false)!
    private let stereoFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44100, channels: 2, interleaved: false)!
    private var voices3D: [Voice] = []
    private var voices2D: [Voice] = []
    private var radioNode = AVAudioPlayerNode()
    private let musicPair = StreamPair(fadeTime: 1.6)
    private let ambPair = StreamPair(fadeTime: 2.5)
    private var timer: DispatchSourceTimer?
    private let loadQ = DispatchQueue(label: "audio.load", qos: .utility)

    // buffers: group -> variants (pitch variety comes from the 3D voice's rate, not from resampled copies)
    private var bufs: [Snd: [AVAudioPCMBuffer]] = [:]
    private var lastVariant: [Snd: Int] = [:]
    private var ready = false

    // loops
    private var crowd: LoopVoice?
    private var fountain: LoopVoice?
    private var escLoops: [(voice: LoopVoice, lane: Int, pos: V3)] = []   // 6 fixed voices; the first escCount are used
    private var escCount = 0
    private var mapID: ObjectIdentifier?                      // which Mall these map-position loops were built for
    private var fountainPos: V3?                              // nil = this map has no fountain
    private var vehLoops: [LoopVoice] = []                    // 0 scooter, 1 cart
    private var carIdle: LoopVoice?                           // patrol car engine: idle layer (varispeed = rpm)
    private var carDrive: LoopVoice?                          // patrol car engine: on-load layer (varispeed = rpm)
    private var sirenLoops: [LoopVoice] = []
    private var skidLoop: LoopVoice?
    private var hornLoop: LoopVoice?
    private var taserLoops: [LoopVoice] = []
    private var breathLoop: LoopVoice?
    private var crowdVol: Float = 0
    private var stepAcc: Float = 0

    // state
    private var listener = V3.zero
    private var listenerLevel = 0
    private var listenerOutside = false
    private var lastPlay: [Snd: Float] = [:]
    private var delayed: [(t: Float, snd: Snd, pos: V3?, vol: Float)] = []
    private var heat: Float = 0
    private var actionMode = false
    private var actionSince: Float = 0
    private var nightMode = false
    private var nightSince: Float = 0
    private var monsterMode = false
    private var monsterHunt = true              // false from .monsterSpawn until its first roar (the stalk)
    private var monsterSince: Float = 0
    private var wantTrack: MusicTrack = .none
    private var autoMusic = true
    private var ambGain: Float = 0                            // bed loudness (smoothed toward ambTarget)
    private var ambTarget: Float = 0
    private var lastUpdate: Float = -10                       // update() stopped (menus, report) -> loops fade out
    private var duck: Float = 1
    private var radioEnd: Float = 0
    private var radioQueue: [(text: String, t: Float)] = []
    private let speech = AudioSpeech()
    private var barkLast: [CharID: Float] = [:]
    private var lastBarkAny: Float = -10
    // patrol car
    private var carId: VehID = 0
    private var carRpm: Float = 0
    private var carPrevSpeed: Float = 0
    private var engineOn: Set<VehID> = []
    // footsteps of others + the monster (fixed slots: no per-frame allocation)
    private var stepIds = [CharID](repeating: 0, count: 8)
    private var stepAccs = [Float](repeating: 0, count: 8)
    private var stepSeen = [Bool](repeating: false, count: 8)
    private var monsterAcc: Float = 0
    private var growlNext: Float = 0
    // fear + night
    private var hbNext: Float = 0
    private var hbBeat = -1                     // last NightHeart beat played
    private var creepNext: Float = 0

    // MARK: lifecycle

    func start() {
        lock.lock(); defer { lock.unlock() }
        if started { return }
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .default, options: [])
        try? s.setActive(true)

        engine.attach(env); engine.attach(uiBus); engine.attach(ambBus); engine.attach(musicBus)
        engine.connect(env, to: engine.mainMixerNode, format: env.outputFormat(forBus: 0))
        engine.connect(uiBus, to: engine.mainMixerNode, format: nil)
        engine.connect(ambBus, to: engine.mainMixerNode, format: nil)
        engine.connect(musicBus, to: engine.mainMixerNode, format: nil)
        env.distanceAttenuationParameters.distanceAttenuationModel = .inverse
        env.distanceAttenuationParameters.referenceDistance = 2.5
        env.distanceAttenuationParameters.maximumDistance = 70
        env.distanceAttenuationParameters.rolloffFactor = 1.15
        env.reverbParameters.enable = false

        for i in 0..<24 { voices3D.append(Voice(make3D(hrtf: i < 8))) }
        for _ in 0..<6 {
            let n = AVAudioPlayerNode()
            engine.attach(n)
            engine.connect(n, to: uiBus, format: monoFmt)
            voices2D.append(Voice(n))
        }
        crowd = LoopVoice(make2D(), nil)
        fountain = LoopVoice(make3D(hrtf: false), nil)
        for _ in 0..<6 { escLoops.append((LoopVoice(make3D(hrtf: false), nil), 0, V3.zero)) }
        rebuildMapLoops()
        for _ in 0..<2 { vehLoops.append(makeVariLoop()) }
        carIdle = makeVariLoop()
        carDrive = makeVariLoop()
        for _ in 0..<2 { sirenLoops.append(LoopVoice(make3D(hrtf: false), nil)) }
        skidLoop = LoopVoice(make3D(hrtf: false), nil)
        hornLoop = LoopVoice(make3D(hrtf: false), nil)
        for _ in 0..<2 { taserLoops.append(LoopVoice(make3D(hrtf: false), nil)) }
        breathLoop = LoopVoice(make3D(hrtf: true), nil)

        // radio chain: player -> telephone EQ -> grit -> uiBus
        engine.attach(radioNode)
        let eq = AVAudioUnitEQ(numberOfBands: 2)
        eq.bands[0].filterType = .highPass; eq.bands[0].frequency = 480; eq.bands[0].bypass = false
        eq.bands[1].filterType = .lowPass; eq.bands[1].frequency = 3000; eq.bands[1].bypass = false
        let dist = AVAudioUnitDistortion()
        dist.loadFactoryPreset(.speechRadioTower)
        dist.wetDryMix = 30
        dist.preGain = -4
        engine.attach(eq); engine.attach(dist)
        engine.connect(radioNode, to: eq, format: monoFmt)
        engine.connect(eq, to: dist, format: monoFmt)
        engine.connect(dist, to: uiBus, format: monoFmt)

        for (pair, bus) in [(musicPair, musicBus), (ambPair, ambBus)] {
            for _ in 0..<2 {
                let n = AVAudioPlayerNode()
                engine.attach(n)
                engine.connect(n, to: bus, format: stereoFmt)
                pair.slots.append(MusicSlot(n))
            }
        }

        applyVolumes()
        engine.prepare()
        do { try engine.start() } catch { NSLog("audio: engine start failed: \(error)"); return }
        started = true

        observers.append(NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in self?.recover() })
        observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: nil) { [weak self] n in
            if let v = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt, v == AVAudioSession.InterruptionType.ended.rawValue { self?.recover() }
        })

        loadQ.async { [weak self] in self?.loadAllSFX() }
        let tm = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "audio.tick", qos: .userInteractive))
        tm.schedule(deadline: .now() + 0.1, repeating: .milliseconds(33))
        tm.setEventHandler { [weak self] in self?.tick() }
        tm.resume()
        timer = tm
    }

    func stop() {
        lock.lock(); defer { lock.unlock() }
        guard started else { return }
        started = false
        timer?.cancel(); timer = nil
        speech.stopAll()
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers.removeAll()
        engine.stop()
        radioQueue.removeAll(); delayed.removeAll()
        musicPair.reset(); ambPair.reset()
        for l in allLoops() { l.running = false }
    }

    /// (Re)points the map-dependent 3D loops (escalator hums, fountain) at the current Mall.shared.
    /// Voices are reused; loops silence themselves through setLoop when their slot is unused.
    private func rebuildMapLoops() {
        let m = Mall.shared
        mapID = ObjectIdentifier(m)
        var n = 0
        for l in m.escalators where l.up && n < escLoops.count {
            let mid = V3((l.bottom.x + l.top.x) / 2, (l.y0 + l.y1) / 2 + 1.5, l.bottom.y + 0.8)
            escLoops[n].lane = l.id
            escLoops[n].pos = mid
            n += 1
        }
        escCount = n
        for i in n..<escLoops.count { setLoop(escLoops[i].voice, .loopEsc, vol: 0, pos: nil) }
        fountainPos = m.fountainRadius > 0 ? V3(m.fountainCenter.x, 1.0, m.fountainCenter.y) : nil
    }

    private func make3D(hrtf: Bool) -> AVAudioPlayerNode {
        let n = AVAudioPlayerNode()
        engine.attach(n)
        engine.connect(n, to: env, format: monoFmt)
        n.renderingAlgorithm = hrtf ? .HRTF : .sphericalHead
        n.reverbBlend = 0
        return n
    }
    private func make2D() -> AVAudioPlayerNode {
        let n = AVAudioPlayerNode()
        engine.attach(n)
        engine.connect(n, to: uiBus, format: monoFmt)
        return n
    }
    /// 3D loop with a varispeed in front (engine rpm, scooter whine).
    private func makeVariLoop() -> LoopVoice {
        let n = AVAudioPlayerNode(); let v = AVAudioUnitVarispeed()
        engine.attach(n); engine.attach(v)
        engine.connect(n, to: v, format: monoFmt)
        engine.connect(v, to: env, format: monoFmt)
        return LoopVoice(n, v)
    }
    private func allLoops() -> [LoopVoice] {
        var a: [LoopVoice] = vehLoops + taserLoops + sirenLoops + escLoops.map { $0.voice }
        for l in [crowd, fountain, carIdle, carDrive, skidLoop, hornLoop, breathLoop] { if let l = l { a.append(l) } }
        return a
    }

    private func recover() {
        lock.lock(); defer { lock.unlock() }
        guard started else { return }
        if !engine.isRunning { try? AVAudioSession.sharedInstance().setActive(true); try? engine.start() }
        for l in allLoops() { l.running = false }
        musicPair.recover()
        ambPair.recover()
    }

    private func applyVolumes() {
        env.outputVolume = sfxVolume
        uiBus.outputVolume = sfxVolume
        ambBus.outputVolume = sfxVolume * ambGain
        musicBus.outputVolume = musicVolume * duck
    }

    // MARK: loading

    private func loadAllSFX() {
        guard let res = Bundle.main.resourcePath, let en = FileManager.default.enumerator(atPath: res) else { return }
        var tmp: [Snd: [(String, AVAudioPCMBuffer)]] = [:]
        while let p = en.nextObject() as? String {
            let file = (p as NSString).lastPathComponent
            guard file.hasPrefix("sfx_"), file.hasSuffix(".caf") else { continue }
            let name = String(file.dropFirst(4).dropLast(4))
            var base = name
            while let c = base.last, c.isNumber { base.removeLast() }
            guard let snd = Snd(rawValue: base) else { continue }          // not played by anything: don't hold it in RAM
            guard let f = try? AVAudioFile(forReading: URL(fileURLWithPath: res).appendingPathComponent(p)),
                  f.processingFormat.channelCount == 1, f.processingFormat.sampleRate == 44100,
                  let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)),
                  (try? f.read(into: b)) != nil else { continue }
            tmp[snd, default: []].append((name, b))
        }
        var out: [Snd: [AVAudioPCMBuffer]] = [:]
        for (k, v) in tmp { out[k] = v.sorted { $0.0 < $1.0 }.map { $0.1 } }
        lock.lock()
        bufs = out; ready = true
        lock.unlock()
    }

    private func resolve(_ s: Snd) -> [AVAudioPCMBuffer]? {
        if let l = bufs[s], !l.isEmpty { return l }
        if let f = s.fallback, let l = bufs[f], !l.isEmpty { return l }
        return nil
    }

    // MARK: one-shots

    /// Plays one variant of the group `s`. pos nil = 2D. Returns false if skipped.
    @discardableResult
    private func play(_ s: Snd, at pos: V3? = nil, vol: Float = 1, prio: Int = 1, maxDist: Float = 45, cd: Float? = nil, pitch: Bool = true) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard started, ready, engine.isRunning, let list = resolve(s) else { return false }
        let now = clock
        let c = cd ?? s.cooldown
        if c > 0, let last = lastPlay[s], now - last < c { return false }
        var gain = vol
        var occ: Float = 0
        if let p = pos {
            let d = simd_length(p - listener)
            if d > maxDist { return false }
            if d > 12 && prio == 0 { return false }
            let dl = abs(Mall.levelOf(y: p.y) - listenerLevel)
            occ = -10 * Float(dl)
            if Mall.shared.building.contains(V2(p.x, p.z)) == listenerOutside { occ -= 12 }   // through the outer wall
        }
        var idx = list.count > 1 ? Int.random(in: 0..<list.count) : 0
        if list.count > 1, idx == lastVariant[s] { idx = (idx + 1) % list.count }
        lastVariant[s] = idx
        let b = list[idx]
        let pool = pos == nil ? voices2D : voices3D
        var v: Voice? = pool.first(where: { $0.busyUntil <= now })
        if v == nil {
            let victim = pool.min(by: { ($0.prio, $0.busyUntil) < ($1.prio, $1.busyUntil) })
            if let vi = victim, vi.prio <= prio { v = vi }
        }
        guard let voice = v else { return false }
        lastPlay[s] = now
        gain *= Float.random(in: 0.92...1.06)
        if voice.busyUntil > now { voice.node.stop() }
        var rate: Float = 1
        if let p = pos {
            voice.node.position = AVAudio3DPoint(x: p.x, y: p.y, z: p.z)
            voice.node.occlusion = occ
            voice.node.obstruction = occ * 0.3
            rate = pitch && !s.noPitch ? Float.random(in: 0.93...1.07) : 1
            voice.node.rate = rate
        }
        voice.node.volume = gain
        voice.node.scheduleBuffer(b, at: nil, options: [], completionHandler: nil)
        voice.node.play()
        voice.prio = prio
        voice.busyUntil = now + Float(b.frameLength) / 44100 / rate + 0.04
        return true
    }

    private func later(_ dt: Float, _ s: Snd, _ pos: V3?, _ vol: Float = 1) {
        lock.lock(); defer { lock.unlock() }
        if delayed.count < 32 { delayed.append((clock + dt, s, pos, vol)) }
    }

    // MARK: API called by the game

    func ui(_ s: UISound) {
        switch s {
        case .tap: play(.tap, vol: 0.8, prio: 2, cd: 0.03, pitch: false)
        case .back: play(.back, vol: 0.8, prio: 2, cd: 0.03, pitch: false)
        case .ready: play(.ready, vol: 0.9, prio: 2, cd: 0.1, pitch: false)
        case .start: play(.start, vol: 1, prio: 2, cd: 0.1, pitch: false)
        case .error: play(.error, vol: 0.9, prio: 2, cd: 0.1, pitch: false)
        case .coin: play(.coin, vol: 0.9, prio: 2, cd: 0.05, pitch: false)
        }
    }

    func music(_ t: MusicTrack) {
        lock.lock(); defer { lock.unlock() }
        autoMusic = t != .none
        wantTrack = t
        selectMusic(t)
        switch t {
        case .menu, .report, .fired, .none: lastUpdate = -10       // out of the game: loops + beds fade out
        default: break
        }
    }

    private func selectMusic(_ t: MusicTrack) {
        var f: MusicFile? = nil
        var loop = true
        switch t {
        case .none: f = nil
        case .menu: f = .mus_menu
        case .shift: f = .mus_shift
        case .action: f = .mus_action
        case .blackFriday: f = .mus_blackFriday
        case .report: f = .mus_report
        case .fired: f = .mus_fired; loop = false
        case .night: f = .mus_night
        case .lockup: f = .mus_lockup
        case .monster: f = .mus_monster
        case .investigate: f = .mus_investigate
        }
        stream(musicPair, f, loop: loop)
    }

    /// Starts streaming `f` into the pair (crossfade). Missing file = keep what plays.
    private func stream(_ pair: StreamPair, _ f: MusicFile?, loop: Bool) {
        guard let f = f else { if !pair.cur.isEmpty || !pair.loading.isEmpty { pair.silence() }; return }
        let name = f.rawValue
        if name == pair.cur || name == pair.loading || pair.missing.contains(name) { return }
        pair.loading = name
        loadQ.async { [weak self] in
            guard let self = self else { return }
            guard let url = Bundle.main.url(forResource: name, withExtension: "m4a")
                    ?? Bundle.main.url(forResource: name, withExtension: "m4a", subdirectory: "Music"),
                  let st = MusicStream(url: url, loop: loop) else {
                self.lock.lock()
                pair.missing.insert(name)
                if pair.loading == name { pair.loading = "" }
                self.lock.unlock()
                return
            }
            st.prime()
            self.lock.lock()
            if pair.loading == name { pair.pending = (name, st) }
            self.lock.unlock()
        }
    }

    // MARK: timer (30 Hz): fades, radio, barks, delayed sounds

    private var lastTick: Float = 0
    private func tick() {
        lock.lock(); defer { lock.unlock() }
        guard started else { return }
        let now = clock
        let dt = min(0.1, max(0.001, now - lastTick))
        lastTick = now
        musicPair.applyPending()
        ambPair.applyPending()
        // radio ducking
        let wantDuck: Float = now < radioEnd ? 0.35 : 1
        duck += (wantDuck - duck) * min(1, dt * 6)
        musicPair.tick(dt)
        ambPair.tick(dt)
        musicBus.outputVolume = musicVolume * duck
        // out of the game (menus / report: update() stopped): fade every loop and the bed
        if now - lastUpdate > 0.6 {
            ambTarget = 0
            if !ambPair.cur.isEmpty || !ambPair.loading.isEmpty { ambPair.silence() }
            for l in allLoops() where l.running { setLoop(l, .loopCrowd, vol: 0, pos: nil) }
        }
        ambGain += (ambTarget - ambGain) * min(1, dt * 0.8)
        ambBus.outputVolume = sfxVolume * ambGain
        // delayed one-shots
        if !delayed.isEmpty {
            var keep: [(t: Float, snd: Snd, pos: V3?, vol: Float)] = []
            for d in delayed { if d.t <= now { play(d.snd, at: d.pos, vol: d.vol) } else { keep.append(d) } }
            delayed = keep
        }
        // speech
        speech.watchdog(now: Double(now))
        pumpRadio(now)
        for b in speech.takeBarks() { playBark(b) }
    }

    // MARK: radio

    private func enqueueRadio(_ text: String) {
        lock.lock(); defer { lock.unlock() }
        radioQueue.append((text, clock))
        while radioQueue.count > 3 { radioQueue.removeFirst() }
    }

    private func pumpRadio(_ now: Float) {
        let (done, buf) = speech.takeRadio()
        if done { playRadio(buf, speech: buf != nil) }
        if now < radioEnd || speech.radioBusy { return }
        radioQueue.removeAll(where: { now - $0.t > 12 })
        guard !radioQueue.isEmpty else { return }
        let item = radioQueue.removeFirst()
        if item.text.isEmpty { playRadio(nil, speech: false); return }
        if !speech.renderRadio(item.text, now: Double(now)) { radioQueue.insert(item, at: 0) }
        else { radioEnd = now + 0.3 }       // reserve while rendering so nothing interleaves
    }

    private func playRadio(_ speechBuf: AVAudioPCMBuffer?, speech hasSpeech: Bool) {
        guard started, engine.isRunning, ready else { radioEnd = 0; return }
        let sq = resolve(.squelch)?.first
        let st = resolve(.staticBurst)?.first
        var dur: Float = 0
        radioNode.stop()
        radioNode.volume = 1.0
        if let s = sq { radioNode.scheduleBuffer(s, at: nil, options: [], completionHandler: nil); dur += Float(s.frameLength) / 44100 }
        if let b = speechBuf { radioNode.scheduleBuffer(b, at: nil, options: [], completionHandler: nil); dur += Float(b.frameLength) / 44100 }
        if let s = st { radioNode.scheduleBuffer(s, at: nil, options: [], completionHandler: nil); dur += Float(s.frameLength) / 44100 }
        radioNode.play()
        radioEnd = clock + dur + 0.25
    }

    private func playBark(_ b: AudioSpeech.Bark) {
        guard started, engine.isRunning else { return }
        let now = clock
        let d = simd_length(b.pos - listener)
        if d > 22 { return }
        let pool = voices3D
        guard let v = pool.first(where: { $0.busyUntil <= now }) ?? pool.min(by: { ($0.prio, $0.busyUntil) < ($1.prio, $1.busyUntil) }), v.prio <= 1 else { return }
        v.node.stop()
        v.node.position = AVAudio3DPoint(x: b.pos.x, y: b.pos.y, z: b.pos.z)
        let dl = abs(Mall.levelOf(y: b.pos.y) - listenerLevel)
        v.node.occlusion = -10 * Float(dl)
        v.node.obstruction = -3 * Float(dl)
        v.node.rate = 1
        v.node.volume = 1.4 * b.gain
        v.node.scheduleBuffer(b.buf, at: nil, options: [], completionHandler: nil)
        v.node.play()
        v.prio = 1
        v.busyUntil = now + Float(b.buf.frameLength) / 44100 + 0.05
    }

    private func radioText(_ e: GameEvent, _ snap: WorldSnapshot) -> String {
        let raw = Lines.text(e.text, variant: Int(e.value))
        if raw.isEmpty { return "" }
        let inc = snap.inc(IncID(truncatingIfNeeded: e.value))
        var store = "the mall", level = "this floor", exit = "the nearest exit"
        let m = Mall.shared
        if let i = inc {
            if i.store >= 0, Int(i.store) < m.stores.count { store = m.stores[Int(i.store)].name.lowercased() }
            level = ["level one", "level two", "level three"][max(0, min(2, Int(i.level)))]
            var best: Float = .greatestFiniteMagnitude
            for x in m.exits {
                let d = simd_length_squared(x.inside - V2(i.pos.x, i.pos.z))
                if d < best { best = d; exit = x.name.lowercased() }
            }
        }
        return Lines.fill(raw, store: store, level: level, exit: exit, name: "", n: 0)
    }

    /// A positional night one-shot (a lot lamp dying near you...), same rules as game sounds.
    func nightSfx(_ s: Snd, at p: V3, vol: Float) { play(s, at: p, vol: vol, prio: 1, maxDist: 45) }

    // MARK: events

    func handle(_ events: [GameEvent], snap: WorldSnapshot, local: LocalView) {
        guard started, ready, !events.isEmpty else { return }
        for e in events { react(e, snap, local) }
    }

    private func where_(_ e: GameEvent, _ snap: WorldSnapshot) -> V3? {
        if e.pos != .zero { return e.pos }
        if let c = snap.char(e.a) ?? snap.char(e.b) { return c.pos + V3(0, 1.1, 0) }
        return nil
    }
    private func at(_ id: CharID, _ snap: WorldSnapshot) -> V3? {
        if let c = snap.char(id) { return c.pos + V3(0, 1.2, 0) }
        return nil
    }
    private func feet(_ id: CharID, _ snap: WorldSnapshot) -> V3? {
        if let c = snap.char(id) { return c.pos + V3(0, 0.05, 0) }
        return nil
    }
    private func vehPos(_ value: Int32, _ snap: WorldSnapshot) -> V3? {
        if let v = snap.veh(VehID(truncatingIfNeeded: value)) { return v.pos + V3(0, 0.8, 0) }
        return nil
    }
    private func addHeat(_ p: V3?, _ amt: Float) {
        guard let p = p else { return }
        if simd_length(p - listener) < 25 { heat = min(9, heat + amt) }
    }
    private func near(_ p: V3?, _ r: Float) -> Bool {
        guard let p = p else { return true }
        return simd_length(p - listener) < r
    }
    /// Male-voiced screams / pain for guards, the monster and the "guy" archetypes; the rest by seed.
    private func screamOf(_ id: CharID, _ snap: WorldSnapshot) -> Snd {
        guard let c = snap.char(id) else { return .screamMale }
        switch c.arch {
        case .officer, .brawler, .drunk, .thief, .mascot, .cop, .santa, .lotionGuy, .smasher, .pickpocket, .monster: return .screamMale
        case .angryGuest, .kid, .influencer: return .scream
        default: return c.seed % 2 == 0 ? .screamMale : .scream
        }
    }
    private func hurt(_ id: CharID, _ snap: WorldSnapshot, vol: Float = 0.85, chance: Int = 2) {
        guard Int.random(in: 0..<chance) == 0 else { return }
        if let c = snap.char(id), c.arch == .kid { play(.cry, at: at(id, snap), vol: vol); return }
        play(.pain, at: at(id, snap), vol: vol)
    }
    /// NPCs standing around within r m of p (a crowd that can gasp / laugh).
    private func crowdAround(_ p: V3?, _ snap: WorldSnapshot, r: Float = 14) -> Int {
        guard let p = p else { return 0 }
        var n = 0
        for c in snap.chars where c.slot < 0 && c.pose == .stand && c.arch != .monster && c.arch != .raccoon {
            if dist2(c.pos, p) < r && abs(c.pos.y - p.y) < 3 { n += 1; if n >= 12 { break } }
        }
        return n
    }

    private func react(_ e: GameEvent, _ snap: WorldSnapshot, _ local: LocalView) {
        let p = where_(e, snap)
        let victim = at(e.b, snap) ?? p
        let mine = e.a == local.charId
        switch e.kind {
        // ---- plain punches + NPC fights ----
        case .punch:
            if e.b == 0 { play(.whoosh, at: p, vol: 0.3, prio: 0) }
            else {
                play(e.value == 1 ? .punchHeavy : .punchLight, at: p, vol: 1.0)
                hurt(e.b, snap, vol: 0.8, chance: 3)
                addHeat(p, 0.8)
            }
        case .slap:
            if e.b == 0 { play(.whoosh, at: p, vol: 0.35, prio: 0) }
            else { play(.slap, at: p, vol: 1.25); hurt(e.b, snap, vol: 0.7); addHeat(p, 0.8) }
        case .stagger:
            hurt(e.a, snap, vol: 0.75, chance: 1)
        case .knockdown:
            let mag = simd_length(e.vec)
            let at0 = at(e.a, snap) ?? p
            let out = at0.map { !Mall.shared.building.contains(V2($0.x, $0.z)) } ?? false
            play(out ? .bodyfallOut : .bodyfall, at: at0, vol: max(0.5, min(1.3, 0.45 + mag / 12)), prio: 1)
            if mag > 8 && Int.random(in: 0..<3) == 0 { play(screamOf(e.a, snap), at: at0, vol: 0.8) }
            addHeat(at0, 1)
        case .getUp:
            if Int.random(in: 0..<3) == 0 { play(.effort, at: at(e.a, snap), vol: 0.4, prio: 0) }
        case .grab: play(.grapple, at: p, vol: 0.8)
        case .yeet:
            play(.whoosh, at: at(e.b, snap) ?? p, vol: 1.1)
            play(.effort, at: at(e.a, snap) ?? p, vol: 0.9)
            addHeat(p, 1)
        case .drop: play(.landSoft, at: p, vol: 0.45, prio: 0)
        case .escape: play(.effort, at: p, vol: 0.8); play(.grapple, at: p, vol: 0.5)
        case .suplex:
            play(.effort, at: at(e.a, snap) ?? p, vol: 1)
            later(0.3, .bodyfall, victim, 1.3)
            addHeat(p, 1.2)
        case .tackle: play(.tackle, at: p, vol: 1)
        case .tackleHit:
            play(.bodyfall, at: victim, vol: 1.1); hurt(e.b, snap, vol: 0.9, chance: 1); play(.squeak, at: victim, vol: 0.5, prio: 0)
            addHeat(victim, 1)
        case .taserFire:
            play(.taserPop, at: e.pos == .zero ? p : e.pos, vol: 1.0, prio: 2)
            if e.b != 0 { play(.taserZap, at: victim, vol: 0.8) }
        case .tased:
            play(.taserScream, at: at(e.a, snap) ?? p, vol: 1, prio: 2)
            addHeat(p, 1.5)
        case .cuffStart: play(.cuff, at: p, vol: 0.55)
        case .cuff: play(.cuff, at: victim, vol: 1.0, prio: 2); play(.ooh, at: victim, vol: 0.4, cd: 2)
        case .armbar: play(.armbar, at: victim, vol: 1); hurt(e.b, snap, vol: 0.9, chance: 1); addHeat(victim, 1)
        case .tapOut:
            let v = at(e.a, snap) ?? p
            for i in 0..<3 { later(Float(i) * 0.13, .slap, v, 0.7) }
            later(0.05, .pain, v, 0.8)
        case .land:
            let cm = Float(e.value)
            if cm < 120 { break }
            if cm < 450 { play(.landSoft, at: p, vol: min(1, cm / 400)) }
            else if cm < 900 { play(.bodyfall, at: p, vol: 1.1); play(.pain, at: p, vol: 0.9) }
            else { play(.splat, at: p, vol: 1.3, prio: 2); play(screamOf(e.a, snap), at: p, vol: 0.9) }
        case .splash: play(.splash, at: p, vol: 1.1)
        case .slip: play(.slip, at: p, vol: 1); later(0.28, .bodyfall, p, 0.9)
        case .runOver:
            play(.runover, at: p ?? at(e.a, snap), vol: 1.2, prio: 2)
            hurt(e.a, snap, vol: 0.9, chance: 1)
            addHeat(p, 1.5)
        case .vehEnter, .vehExit:
            let vid = VehID(truncatingIfNeeded: e.value)
            if let v = snap.veh(vid), v.kind == .patrolCar {               // doors come as .carDoor; start the engine once
                if e.kind == .vehEnter && v.driver == e.a && !engineOn.contains(vid) { engineOn.insert(vid); later(0.9, .engineStart, v.pos + V3(0, 0.8, 0), 0.9) }
            } else { play(.pickup, at: p, vol: 0.7) }
        case .horn:
            let v = snap.veh(VehID(truncatingIfNeeded: e.value))
            let pos = v.map { $0.pos + V3(0, 0.8, 0) } ?? p
            switch v?.kind ?? .cart {
            case .patrolCar: if !(v?.flags.contains(.horn) ?? false) { play(.carHorn, at: pos, vol: 1.0, prio: 2, maxDist: 90) }   // held = loop
            case .cart: play(.horn, at: pos, vol: 1.0, maxDist: 60)
            default: play(.hornB, at: pos, vol: 1.0, maxDist: 60)
            }
        case .crash:
            let sp = abs(e.vec.x)
            play(sp > 6 ? .smash : .bodyfall, at: p, vol: min(1.3, 0.5 + sp / 10), prio: 2)
            addHeat(p, 2)
        case .glassBreak: play(.glass, at: p, vol: 1.2, prio: 2, maxDist: 70); addHeat(p, 1.5)
        case .smash: play(.smash, at: p, vol: 1.1, prio: 2); addHeat(p, 1.2)
        case .spray: play(.spray, at: p, vol: 0.8)
        case .alarm: play(.alarm, at: p, vol: 0.9, maxDist: 55)
        case .scream: play(screamOf(e.a, snap), at: at(e.a, snap) ?? p, vol: 1.0, prio: 1, maxDist: 60)
        case .laugh: play(.laugh, at: at(e.a, snap) ?? p, vol: 0.85)
        case .cheer: play(.cheer, at: p, vol: 0.9, maxDist: 55)
        case .cry: play(.cry, at: at(e.a, snap) ?? p, vol: 0.9)
        case .bark: bark(e, snap, local)
        case .radio, .incidentUpdate, .incidentNew:
            enqueueRadio(radioText(e, snap))
        case .incidentResolved: play(.stingGood, vol: 0.8, prio: 2, cd: 0.5)
        case .incidentFailed: play(.buzzer, vol: 0.6, prio: 2, cd: 0.5)
        case .points:
            if e.value > 0 { if mine { play(.coin, vol: 0.9, prio: 2) } }
            else if e.value < 0 && mine { play(.buzzer, vol: 0.5, prio: 2, cd: 0.5) }
        case .complaint: play(.buzzer, vol: 0.7, prio: 2, cd: 0.4)
        case .friendlyFire:
            play(.ohh, at: at(e.b, snap) ?? p, vol: 1.0, prio: 2)
            later(0.4, crowdAround(p, snap) >= 6 ? .crowdLaugh : .laugh, at(e.a, snap) ?? p, 0.8)
        case .taskNew: if mine || e.a == 0 { play(.tap, vol: 0.8, prio: 2, pitch: false) }
        case .taskDone: if mine { play(.coin, vol: 0.8, prio: 2) }
        case .shiftStart: play(.stingStart, vol: 1, prio: 2, cd: 0.5)
        case .closing: play(.bell, vol: 1, prio: 2, cd: 1)
        case .shiftEnd: play(.stingEnd, vol: 1, prio: 2, cd: 1)
        case .fired: play(.stingFired, vol: 1, prio: 2, cd: 1)
        case .popup, .jump: break
        case .fix: play(.escFix, at: p, vol: 0.5, prio: 0)
        case .scrub: play(.scrub, at: p, vol: 0.7)
        case .mop: play(.mop, at: p, vol: 0.7)
        case .pickup: play(.pickup, at: p, vol: 0.7)
        case .kidReturned: play(.stingGood, vol: 0.7, prio: 2, cd: 0.5); play(.cheer, at: p, vol: 0.6, maxDist: 30)
        case .trashPanda: play(.cheer, at: p, vol: 0.8); play(.thud, at: p, vol: 0.7)
        case .despawn: play(.pop, at: p, vol: 0.3, prio: 0)
        case .escStop, .escFix:
            let lane = Int(e.value)
            var pos: V3? = nil
            for l in escLoops where l.lane == lane || l.lane + 1 == lane { pos = l.pos }
            play(e.kind == .escStop ? .escStop : .escFix, at: pos ?? p, vol: 1.0, prio: 2, maxDist: 60)
        case .emote:
            play(.pop, at: at(e.a, snap) ?? p, vol: 0.8)
            if e.value % 2 == 0 { later(0.15, .laugh, at(e.a, snap) ?? p, 0.7) }
        case .wiggle: play(.effort, at: at(e.a, snap) ?? p, vol: 0.6, prio: 0)

        // ---- strikes + grapples ----
        case .strike:
            let mv = MoveKind(rawValue: UInt8(truncatingIfNeeded: e.value & 0xFF)) ?? .jab
            let res = StrikeResult(rawValue: UInt8(truncatingIfNeeded: (e.value >> 8) & 0xFF)) ?? .hit
            if e.b == 0 { play(.whoosh, at: p, vol: 0.4, prio: 0); break }
            switch res {
            case .blocked:
                play(.block, at: p, vol: 0.95)
                if Int.random(in: 0..<4) == 0 { play(.effort, at: victim, vol: 0.45, prio: 0) }
                addHeat(p, 0.4)
            case .parried:
                play(.parry, at: p, vol: 1.0, prio: 2)
                later(0.12, .pain, at(e.a, snap) ?? p, 0.6)
                addHeat(p, 0.6)
            case .hit, .knockout:
                let s: Snd
                switch mv {
                case .jab: s = .punchLight
                case .cross, .hook, .uppercut: s = .punchHeavy
                case .body, .knee, .groundPound: s = .punchBody
                case .slap: s = .slap
                default: s = .punchLight
                }
                play(s, at: p, vol: s == .slap ? 1.2 : 1.0, prio: 2)
                if res == .knockout {
                    play(.koHit, at: p, vol: 1.2, prio: 3)
                    later(0.05, screamOf(e.b, snap), victim, 0.7)
                    if crowdAround(p, snap) >= 4 { later(0.35, .gasp, p, 0.9) }
                    addHeat(p, 1.6)
                } else {
                    hurt(e.b, snap, vol: 0.8, chance: s == .punchLight ? 3 : 2)
                    addHeat(p, 0.8)
                }
            }
        case .clinch:
            play(.grapple, at: p, vol: 0.85)
            if Bool.random() { play(.squeak, at: p, vol: 0.5, prio: 0) }
            addHeat(p, 0.6)
        case .takedown:
            if e.value == 1 {
                play(.effort, at: at(e.a, snap) ?? p, vol: 0.85)
                later(0.35, .bodyfall, victim, 1.1)
                later(0.55, .scuffle, victim, 0.8)
            } else {                                        // stuffed: the shooter eats a sprawl
                play(.scuffle, at: p, vol: 0.9); play(.squeak, at: p, vol: 0.6, prio: 0)
                later(0.3, .bodyfall, at(e.a, snap) ?? p, 0.7)
            }
            addHeat(p, 1)
        case .position:
            play(.grapple, at: p, vol: 0.6, prio: 0)
            later(0.1, .scuffle, p, 0.55)
            if Pose(rawValue: UInt8(truncatingIfNeeded: e.value)) == .backTop { play(.effort, at: at(e.a, snap) ?? p, vol: 0.5, prio: 0) }
        case .groundPound:
            play(Bool.random() ? .punchBody : .punchHeavy, at: p, vol: 1.0, prio: 2)
            hurt(e.b, snap, vol: 0.75, chance: 3)
            addHeat(p, 0.8)
        case .choke:
            play(.chokeStruggle, at: victim, vol: 1.0, prio: 2)
            addHeat(victim, 1)
        case .chokeOut:
            later(0.8, .snore, at(e.a, snap) ?? p, 0.8)
            if crowdAround(p, snap) >= 4 { later(0.2, .ooh, p, 0.6) }
        case .reversal:
            play(.scuffle, at: p, vol: 0.9); play(.effort, at: at(e.a, snap) ?? p, vol: 0.8)
            play(.squeak, at: p, vol: 0.5, prio: 0)
            if e.value == 1 { later(0.25, .bodyfall, victim, 0.7) }
        case .faceplant:
            play(.bodyfall, at: p, vol: 1.1, prio: 2)
            later(0.1, .pain, at(e.a, snap) ?? p, 0.8)
            if crowdAround(p, snap) >= 6 { later(0.6, .crowdLaugh, p, 0.5) } else if Bool.random() { later(0.6, .laugh, p, 0.6) }
        case .fumble:
            play(.landSoft, at: p, vol: 0.8); play(.taserClick, at: p, vol: 0.6)
            if Bool.random() { later(0.5, .laugh, p, 0.6) }

        // ---- taser ----
        case .taserProbe:
            if e.value == 0 { play(.taserPop, at: p, vol: 1.0, prio: 2); addHeat(p, 0.8) }
            if e.vec != .zero {
                let from = p ?? e.vec
                let dt = min(0.25, simd_length(e.vec - from) / 55)
                later(dt, .probeHit, e.vec, e.b != 0 ? 0.8 : 0.35)
            }
        case .taserCycle:
            play(.taserZap, at: victim, vol: 1.0, prio: 2)
            if e.value <= 1 || Bool.random() { play(.taserScream, at: victim, vol: 1.0, prio: 2) }
            addHeat(victim, 1.5)
        case .taserWires:
            if e.value == 0 { play(.taserClick, at: at(e.a, snap), vol: 0.4, prio: 0) }
        case .driveStun:
            play(.taserZap, at: victim, vol: 1.0, prio: 2)
            hurt(e.b, snap, vol: 0.9, chance: 1)
            addHeat(victim, 1)
        case .taserReload: play(.taserReload, at: at(e.a, snap) ?? p, vol: 0.8)
        case .taserEmpty: play(.taserClick, at: at(e.a, snap) ?? p, vol: 0.9)

        // ---- pistol (training rounds) ----
        case .draw:
            let w = WeaponKind(rawValue: UInt8(truncatingIfNeeded: e.value)) ?? .hands
            let pos = at(e.a, snap) ?? p
            switch w {
            case .hands: play(.holster, at: pos, vol: mine ? 0.7 : 0.5, prio: 0)
            case .taser: play(.taserArm, at: pos, vol: mine ? 0.8 : 0.5, prio: 0)
            case .pistol: play(.gunDraw, at: pos, vol: mine ? 0.8 : 0.5, prio: 0)
            }
        case .gunshot:
            let sp = (e.pos != .zero ? e.pos : at(e.a, snap)) ?? listener
            let inside = Mall.shared.building.contains(V2(sp.x, sp.z))
            play(inside ? .gunIn : .gunOut, at: sp, vol: 1.0, prio: 3, maxDist: 200)
            later(0.45 + Float.random(in: 0...0.25), .casing, feet(e.a, snap) ?? sp, 0.6)
            if e.b != 0 { later(0.03, .punchBody, e.vec != .zero ? e.vec : victim, 0.9); hurt(e.b, snap, vol: 0.9, chance: 1) }
            else if e.vec != .zero { later(0.04, .probeHit, e.vec, 0.4) }
            addHeat(sp, 3)
        case .gunReload: play(.gunReload, at: at(e.a, snap) ?? p, vol: 0.9)
        case .dryFire: play(.dryFire, at: at(e.a, snap) ?? p, vol: 0.9)
        case .panic:
            guard near(p, 45) else { break }
            play(.gasp, at: p, vol: 0.9, cd: 1.5)
            if let c = p {
                let r = max(4, min(14, Float(e.value) * 0.3))
                later(0.2, .scream, c + V3(Float.random(in: -r...r), 0, Float.random(in: -r...r)), 0.8)
                later(0.45, .screamMale, c + V3(Float.random(in: -r...r), 0, Float.random(in: -r...r)), 0.7)
            }

        // ---- patrol car ----
        case .siren: play(.sirenChirp, at: vehPos(e.value, snap) ?? p, vol: 1.0, prio: 2, maxDist: 120)
        case .carDoor:
            let cp = vehPos(e.value, snap) ?? p
            if e.vec.y > 0.5 { play(.carDoorOpen, at: cp, vol: 0.9, prio: 1, maxDist: 50) }
            else {
                play(.carDoorClose, at: cp, vol: 1.0, prio: 1, maxDist: 60)
                let vid = VehID(truncatingIfNeeded: e.value)
                if e.vec.x < 0.5 && !engineOn.contains(vid) { engineOn.insert(vid); later(0.6, .engineStart, cp, 0.9) }
            }
        case .skid: play(.skid, at: vehPos(e.value, snap) ?? p, vol: 1.0, prio: 1, maxDist: 70)

        // ---- roles + detective ----
        case .surge:
            play(.radioAlert, vol: 0.9, prio: 2, cd: 2)
            enqueueRadio(radioText(e, snap))
            heat = min(9, heat + 2)
        case .assigned: if e.a == local.charId && e.value != 0 { play(.radioBeep, vol: 0.9, prio: 2, cd: 0.5) }
        case .backupCall: play(.radioAlert, vol: 0.8, prio: 2, cd: 1.5)
        case .investigate: enqueueRadio(radioText(e, snap))
        case .statement: break                                 // the HUD shows it (interview panel)
        case .clue:
            if e.a == 0 { play(.cctvBeep, vol: 0.8, prio: 2, cd: 0.5) }
            else if near(at(e.a, snap), 6) { play(.radioBeep, vol: 0.45, prio: 1, cd: 0.5) }
        case .accuse:
            if e.vec.x > 0.5 { play(.stingGood, vol: 0.9, prio: 2, cd: 0.5); play(.cuff, at: victim, vol: 0.9) }
            else { play(.buzzer, vol: 0.8, prio: 2, cd: 0.5); play(.ooh, at: victim, vol: 0.7) }

        // ---- night + LOCKUP + monster ----
        case .lightsOut:
            play(.lightsOff, at: e.pos == .zero ? nil : e.pos, vol: 1.2, prio: 3, maxDist: 90)
            if (Int(e.value) >> local.level) & 1 == 1 { later(1.2, .stingerLow, nil, 0.7); later(2.6, .creak, p, 0.6) }
        case .lightsOn: play(.lightsOn, at: e.pos == .zero ? nil : e.pos, vol: 1.1, prio: 2, maxDist: 90)
        case .jumpScare:
            guard near(p, 25) else { break }
            play(.stinger, vol: 1.0, prio: 3)
            later(0.12, screamOf(e.a, snap), at(e.a, snap) ?? p, 0.9)
            hbNext = clock + 0.3
        case .mannequinMove: play(.creak, at: p, vol: 0.5, prio: 0, maxDist: 25)
        case .lockupStart:
            play(.lightsOff, vol: 0.8, prio: 3)
            later(0.9, .stingBreath, nil, 0.6)
        case .exitLocked:
            var pos = p
            let i = Int(e.value), m = Mall.shared
            if i >= 0 && i < m.exits.count { pos = V3(m.exits[i].inside.x, 1.6, m.exits[i].inside.y) }
            play(.shutter, at: pos, vol: 1.0, prio: 2, maxDist: 70)
        case .allLocked: play(.stingGood, vol: 0.9, prio: 2, cd: 1)
        case .straggler:
            play(.gasp, at: at(e.a, snap) ?? p, vol: 0.9, prio: 2)
            later(0.15, screamOf(e.a, snap), at(e.a, snap) ?? p, 0.6)
        case .monsterSpawn:
            // it appears crouched behind the cars: a distant metallic thud + a low drone, no roar (the roar
            // comes when the hunt starts; the music stays silent until then)
            play(.doorSlam, at: p, vol: 1.2, prio: 3, maxDist: 220, cd: 0)
            play(.stingerLow, vol: 0.7, prio: 3)
            monsterHunt = false
        case .roar:
            monsterHunt = true
            play(.roar, at: at(e.a, snap).map { $0 + V3(0, 1.2, 0) } ?? p, vol: 1.3, prio: 3, maxDist: 220)
            addHeat(p, 2)
        case .monsterGrab:
            play(.growl, at: at(e.a, snap) ?? p, vol: 1.1, prio: 3, cd: 0)
            play(.screamMale, at: victim, vol: 1.0, prio: 3)
            play(.grapple, at: victim, vol: 0.8)
            if e.b == local.charId { play(.stinger, vol: 0.8, prio: 3) }
        case .monsterThrow:
            play(.whoosh, at: victim, vol: 1.1, prio: 2)
            play(.effort, at: at(e.a, snap) ?? p, vol: 0.6)
            later(0.1, .screamMale, victim, 0.9)
        case .monsterHit:
            play(.monsterYelp, at: at(e.a, snap) ?? p, vol: 1.0, prio: 3)
            if e.value == 0 { play(.taserZap, at: at(e.a, snap) ?? p, vol: 0.9, prio: 2) }
        case .safe:
            if e.a == local.charId {
                if e.value == 1 { play(.carDoorClose, vol: 0.9, prio: 2) } else { play(.doorSlam, vol: 0.8, prio: 2) }
                later(0.4, .stingGood, nil, 0.8)
            }
        case .survived:
            play(.stingEnd, vol: 1.0, prio: 3, cd: 1)
            later(0.3, .cheer, nil, 0.6)
        default: break
        }
    }

    private func bark(_ e: GameEvent, _ snap: WorldSnapshot, _ local: LocalView) {
        let now = clock
        guard let c = snap.char(e.a), now - lastBarkAny > 1.0 else { return }
        let pos = c.pos + V3(0, 1.5, 0)
        if simd_length(pos - listener) > 18 { return }
        if let l = barkLast[e.a], now - l < 4 { return }
        if speech.barksInFlight >= 2 { return }
        var t = Lines.text(e.text, variant: Int(e.a) &+ Int(snap.tick / 600))
        t = Lines.fill(t, store: "the store", level: "here", exit: "the exit", name: "", n: 0)
        guard !t.isEmpty else { return }
        if speech.renderBark(t, arch: c.arch, seed: Int(c.seed), pos: pos, now: Double(now)) {
            barkLast[e.a] = now
            lastBarkAny = now
            if barkLast.count > 64 { barkLast = barkLast.filter { now - $0.value < 4 } }
        }
    }

    // MARK: footsteps

    /// Floor under p: lot asphalt outside, escalator metal, carpet in carpeted stores / airport gates, concrete in the
    /// security office, polished tile everywhere else.
    private func surface(_ p: V3, level: Int) -> Snd {
        let m = Mall.shared
        let q = V2(p.x, p.z)
        if !m.building.contains(q) { return m.site.contains(q) ? .stepAsphalt : .stepConcrete }
        for e in m.escalators where e.rect.contains(q) && p.y > e.y0 - 0.3 && p.y < e.y1 + 0.3 { return .stepMetal }
        if let si = m.storeAt(q, level: level), si >= 0, si < m.stores.count {
            switch m.stores[si].kind {
            case .clothing, .books, .jewelry, .cinema, .furniture, .eyewear, .lounge, .gate: return .stepCarpet
            case .security: return .stepConcrete
            default: return .stepTile
            }
        }
        return .stepTile
    }

    /// Footsteps of running people near the listener (8 tracked at a time).
    private func otherSteps(_ c: CharSnap, _ d: Float) {
        var slot = -1
        for i in 0..<stepIds.count where stepIds[i] == c.id { slot = i; break }
        if slot < 0 {
            for i in 0..<stepIds.count where stepIds[i] == 0 { slot = i; stepIds[i] = c.id; stepAccs[i] = Float.random(in: 0...1); break }
        }
        guard slot >= 0 else { return }
        stepSeen[slot] = true
        stepAccs[slot] += c.speed * d
        let stride: Float = c.speed > 5 ? 1.6 : 1.25
        if stepAccs[slot] >= stride {
            stepAccs[slot] = 0
            let fp = c.pos + V3(0, 0.05, 0)
            let s = surface(fp, level: Int(c.level))
            play(s, at: fp, vol: 0.2 + min(0.25, c.speed * 0.03), prio: 0, maxDist: 14, cd: 0)
        }
    }

    // MARK: per-frame (listener + loops + ambience + music intensity)

    func update(snap: WorldSnapshot, local: LocalView, dt: Float) {
        guard started else { return }
        lock.lock(); defer { lock.unlock() }
        let d = min(max(dt, 0.001), 0.1)
        let now = clock
        lastUpdate = now
        let eye = V3(local.pos.x, local.pos.y + (local.pose == .ride ? 1.8 : Tune.eyeHeight), local.pos.z)
        listener = eye
        listenerLevel = local.level
        let m = Mall.shared
        let q = V2(local.pos.x, local.pos.z)
        let outside = !m.building.contains(q) && m.site.contains(q)
        listenerOutside = outside
        let sy = sin(local.yaw), cy = cos(local.yaw), sp = sin(local.pitch), cp = cos(local.pitch)
        env.listenerPosition = AVAudio3DPoint(x: eye.x, y: eye.y, z: eye.z)
        env.listenerVectorOrientation = AVAudio3DVectorOrientation(forward: AVAudio3DVector(x: -sy * cp, y: sp, z: -cy * cp),
                                                                   up: AVAudio3DVector(x: sy * sp, y: cp, z: cy * sp))
        guard ready, engine.isRunning else { return }
        let phase = snap.team.phase
        let inGame = phase != .fired && phase != .report
        let night = phase == .lockup || snap.team.lights & 0x80 != 0 || snap.team.clock >= Tune.nightAtClock + 45
        let dark = local.level >= 0 && local.level < 3 && (snap.team.lights >> UInt8(local.level)) & 1 == 1

        // one pass over the characters: crowd size, tased people, the monster, running people
        var npc = 0
        var tased: [V3] = []
        tased.reserveCapacity(2)
        var mon: CharSnap? = nil
        var md: Float = 90
        for i in 0..<stepSeen.count { stepSeen[i] = false }
        for c in snap.chars where c.pose != .gone {
            let dx = c.pos.x - local.pos.x, dz = c.pos.z - local.pos.z
            let dd2 = dx * dx + dz * dz
            if c.arch == .monster {
                let dd = sqrtf(dd2)
                if dd < md { md = dd; mon = c }
                continue
            }
            if c.arch != .officer && c.arch != .raccoon && Int(c.level) == local.level && dd2 < 24 * 24 { npc += 1 }
            if c.pose == .tased && tased.count < 2 && dd2 < 30 * 30 { tased.append(c.pos + V3(0, 1.2, 0)) }
            if c.id != local.charId && c.pose == .stand && c.veh == 0 && c.speed > 2.4 && dd2 < 12 * 12
                && Int(c.level) == local.level && c.arch != .raccoon {
                otherSteps(c, d)
            }
        }
        for i in 0..<stepSeen.count where !stepSeen[i] { stepIds[i] = 0 }

        // crowd murmur (2D bed), louder with more people around on this floor; not outside, not after closing
        let ct = min(1, Float(npc) / 14) * 0.5 + (phase == .open ? 0.06 : 0)
        crowdVol += (ct - crowdVol) * min(1, d * 1.5)
        let crowdOK = inGame && phase != .lockup && !outside
        setLoop(crowd, .loopCrowd, vol: crowdOK ? crowdVol : 0, pos: nil)

        // ambience bed: parking lot (day / night wind + crickets), mall day, empty mall at night (HVAC hum)
        var bed: MusicFile? = nil
        var bedGain: Float = 0
        if inGame {
            if outside { bed = night ? .amb_lotNight : .amb_lotDay; bedGain = night ? 0.9 : 0.7 }
            else if night || dark { bed = .amb_mallNight; bedGain = 0.9 }
            else { bed = .amb_mallDay; bedGain = 0.3 }
        }
        stream(ambPair, bed, loop: true)
        ambTarget = bedGain

        // fountain (3D), escalator hums (3D, silent when stopped)
        if mapID != ObjectIdentifier(m) { rebuildMapLoops() }
        if let fp = fountainPos {
            setLoop(fountain, .loopFountain, vol: simd_length(fp - eye) < 48 ? 0.75 : 0, pos: fp)
        } else { setLoop(fountain, .loopFountain, vol: 0, pos: nil) }
        for l in escLoops.prefix(escCount) {
            let stopped = (snap.escStopped >> UInt8(l.lane)) & 1 == 1 && (snap.escStopped >> UInt8(min(7, l.lane + 1))) & 1 == 1
            setLoop(l.voice, .loopEsc, vol: (!stopped && simd_length(l.pos - eye) < 34) ? 0.45 : 0, pos: l.pos)
        }

        // vehicles: nearest occupied/moving scooter and cart
        for k in 0..<2 {
            let kind: VehKind = k == 0 ? .scooter : .cart
            var best: VehSnap? = nil
            var bd: Float = 36
            for v in snap.vehs where v.kind == kind && (v.driver != 0 || abs(v.speed) > 0.3) {
                let dd = simd_length(v.pos - eye)
                if dd < bd { bd = dd; best = v }
            }
            let lv = vehLoops[k]
            let name: Snd = k == 0 ? .loopScooter : .loopCart
            if let v = best {
                let own = v.driver == local.charId && local.charId != 0
                let vsp = own ? local.speed : abs(v.speed)
                let f = min(1, vsp / 8)
                lv.vari?.rate = k == 0 ? 0.8 + f * 0.7 : 0.8 + f * 0.5
                let p = own ? V3(local.pos.x, local.pos.y + 0.4, local.pos.z) : v.pos + V3(0, 0.5, 0)
                setLoop(lv, name, vol: (0.25 + 0.75 * f) * (k == 0 ? 0.5 : 0.55), pos: p)
            } else { setLoop(lv, name, vol: 0, pos: nil) }
        }

        updateCar(snap, local, eye, d)

        // taser crackle while someone is locked up
        for i in 0..<2 {
            if i < tased.count { setLoop(taserLoops[i], .loopTaser, vol: 0.85, pos: tased[i]) }
            else { setLoop(taserLoops[i], .loopTaser, vol: 0, pos: nil) }
        }

        // the monster: heavy steps, breathing when close, growls / sniffs
        if let c = mon {
            let head = c.pos + V3(0, 2.3, 0)
            setLoop(breathLoop, .loopMonsterBreath, vol: md < 30 ? 0.95 * (1 - md / 30) + 0.05 : 0, pos: head)
            if c.speed > 0.6 && (c.pose == .stand || c.pose == .stagger) {
                monsterAcc += c.speed * d
                let stride: Float = c.speed > 3.5 ? 2.9 : 1.9
                if monsterAcc >= stride {
                    monsterAcc = 0
                    play(.monsterStep, at: c.pos + V3(0, 0.1, 0), vol: c.speed > 3.5 ? 1.25 : 0.95, prio: 2, maxDist: 90, cd: 0)
                }
            } else { monsterAcc = 0 }
            if md < 45 && now >= growlNext {
                growlNext = now + Float.random(in: 4.5...9)
                play(c.speed < 0.5 && Bool.random() ? .monsterSniff : .growl, at: head, vol: 1.0, prio: 2, maxDist: 70)
            }
        } else { setLoop(breathLoop, .loopMonsterBreath, vol: 0, pos: nil); monsterAcc = 0 }

        // heartbeat (fear)
        let fear = local.fear
        // one beat per NightHeart beat (the HUD pulse and the camera vignette beat on the same clock)
        let hb = Int(NightHeart.now.rounded(.down))
        if hb != hbBeat {
            hbBeat = hb
            if inGame && fear > 0.3 && now >= hbNext {
                let k = saturate((fear - 0.3) / 0.7)
                play(.heartbeat, vol: 0.3 + 0.6 * k, prio: 2, cd: 0, pitch: false)
            }
        }

        // empty mall at night: something creaks / a tube flickers somewhere near
        if inGame && (night || dark) && !outside && now >= creepNext {
            creepNext = now + Float.random(in: 9...22)
            let ang = Float.random(in: 0..<(2 * Float.pi)), r = Float.random(in: 7...18)
            let y = Mall.floorY[max(0, min(2, local.level))] + 2.6
            play(Bool.random() ? .creak : .flicker, at: V3(eye.x + cos(ang) * r, y, eye.z + sin(ang) * r), vol: 0.45, prio: 1, maxDist: 30)
        }

        // own footsteps (surface under the guard)
        if local.pose == .stand && local.grounded && local.speed > 0.6 && local.seat < 0 && local.veh == 0 {
            stepAcc += local.speed * d
            let stride: Float = local.speed > 5 ? 1.6 : (local.speed > 3 ? 1.3 : 1.05)
            if stepAcc >= stride {
                stepAcc = 0
                let fp = V3(local.pos.x, local.pos.y + 0.1, local.pos.z)
                play(surface(fp, level: local.level), at: fp, vol: 0.22 + min(0.33, local.speed * 0.045), prio: 0, cd: 0)
            }
        } else { stepAcc = 0 }

        // music: auto-pick by phase, fight heat, fear, investigations and the monster
        heat = max(0, heat - 0.35 * d)
        var floorHeat: Float = 0
        var monsterInc = false
        var invNear = false
        for i in snap.incs where i.state == .active {
            let near = abs(Int(i.level) - local.level) <= 1 && simd_length(V2(i.pos.x, i.pos.z) - q) < 28
            switch i.kind {
            case .fight, .mascot, .skaters, .smasher, .angryGuest, .santaBrawl, .kiddieRider:
                if near && !i.flags.contains(.investigate) { floorHeat = 3.6 }
            case .monster: monsterInc = true
            default: break
            }
            if i.flags.contains(.investigate) && near { invNear = true }
        }
        let h = max(heat, floorHeat)
        if !actionMode && h >= 3.5 { actionMode = true; actionSince = now }
        else if actionMode && h < 1.2 && now - actionSince > 14 { actionMode = false }
        if fear >= 0.42 { nightMode = true; nightSince = now }
        else if nightMode && fear < 0.22 && now - nightSince > 8 { nightMode = false }
        let monsterClose = mon != nil && monsterHunt && (md < 50 || fear > 0.55)
        if monsterClose { monsterMode = true; monsterSince = now }
        else if monsterMode && (mon == nil || now - monsterSince > 6) { monsterMode = false }
        if autoMusic {
            let t: MusicTrack
            switch phase {
            case .report: t = .report
            case .fired: t = .fired
            default:
                if monsterMode { t = .monster }
                else if monsterInc && !monsterHunt { t = .none }      // the stalk: nothing but the ambience
                else if phase == .lockup || monsterInc { t = .lockup }
                else if actionMode { t = snap.team.shift == 5 ? .blackFriday : .action }
                else if nightMode { t = .night }
                else if invNear { t = .investigate }
                else { t = snap.team.shift == 5 ? .blackFriday : .shift }
            }
            if t != wantTrack { wantTrack = t; selectMusic(t) }
        }
    }

    /// Patrol car: engine (idle + on-load layers, rpm from speed through 4 gears + gas), siren, tire screech, horn.
    private func updateCar(_ snap: WorldSnapshot, _ local: LocalView, _ eye: V3, _ d: Float) {
        var car: VehSnap? = nil
        var cdist: Float = 90
        for v in snap.vehs where v.kind == .patrolCar && (v.driver != 0 || abs(v.speed) > 0.3) {
            let dd = simd_length(v.pos - eye)
            if dd < cdist { cdist = dd; car = v }
        }
        for v in snap.vehs where v.kind == .patrolCar && v.driver == 0 && abs(v.speed) < 0.2 { engineOn.remove(v.id) }
        if let v = car {
            let own = v.driver == local.charId && local.charId != 0
            let vsp = own ? local.speed : abs(v.speed)
            if v.id != carId { carId = v.id; carPrevSpeed = vsp; carRpm = 0.1 }
            let accel = (vsp - carPrevSpeed) / d
            carPrevSpeed = vsp
            let gas = own ? local.pedals.contains(.gas) : accel > 0.8
            let gearTop = AudioManager.gearTop
            var g = 0
            while g < 3 && vsp > gearTop[g] { g += 1 }
            let lo: Float = g == 0 ? 0 : gearTop[g - 1]
            let frac = saturate((vsp - lo) / (gearTop[g] - lo))
            var target: Float = g == 0 ? frac : 0.42 + 0.58 * frac
            if vsp < 0.4 { target = gas ? 0.55 : 0 }            // revving in place
            else if gas { target = min(1, target + 0.08) }
            carRpm += (target - carRpm) * min(1, d * (target > carRpm ? 4 : 2.5))
            let load: Float = gas ? 1 : 0.45
            let fw = V3(-sin(v.yaw), 0, -cos(v.yaw))
            let ep = v.pos + fw * 1.4 + V3(0, 0.6, 0)
            let idleVol = 0.6 * (1 - smooth01((carRpm - 0.1) / 0.3))
            let driveVol = (0.35 + 0.5 * load) * smooth01((carRpm - 0.05) / 0.3)
            carIdle?.vari?.rate = 0.9 + carRpm * 0.6
            carDrive?.vari?.rate = 0.62 + carRpm * 0.85
            setLoop(carIdle, .loopEngineIdle, vol: idleVol, pos: ep)
            setLoop(carDrive, .loopEngineDrive, vol: driveVol, pos: ep)
        } else {
            setLoop(carIdle, .loopEngineIdle, vol: 0, pos: nil)
            setLoop(carDrive, .loopEngineDrive, vol: 0, pos: nil)
            carId = 0
        }
        var sirens = 0
        var skid: VehSnap? = nil
        var horn: VehSnap? = nil
        for v in snap.vehs where v.kind == .patrolCar {
            let dd = simd_length(v.pos - eye)
            if v.flags.contains(.siren) && sirens < sirenLoops.count && dd < 240 {
                setLoop(sirenLoops[sirens], .loopSiren, vol: 0.9, pos: v.pos + V3(0, 1.7, 0))
                sirens += 1
            }
            if v.flags.contains(.skid) && skid == nil && dd < 70 { skid = v }
            if v.flags.contains(.horn) && horn == nil && dd < 120 { horn = v }
        }
        for i in sirens..<sirenLoops.count { setLoop(sirenLoops[i], .loopSiren, vol: 0, pos: nil) }
        if let v = skid { setLoop(skidLoop, .loopSkid, vol: 0.35 + 0.5 * min(1, abs(v.speed) / 14), pos: v.pos + V3(0, 0.3, 0)) }
        else { setLoop(skidLoop, .loopSkid, vol: 0, pos: nil) }
        if let v = horn { setLoop(hornLoop, .loopHorn, vol: 1.0, pos: v.pos + V3(-sin(v.yaw), 0, -cos(v.yaw)) * 1.8 + V3(0, 0.7, 0)) }
        else { setLoop(hornLoop, .loopHorn, vol: 0, pos: nil) }
    }

    private static let gearTop: [Float] = [6, 11.5, 17, 24]     // patrol car gear change speeds (m/s)

    private func smooth01(_ x: Float) -> Float { let t = saturate(x); return t * t * (3 - 2 * t) }

    private func setLoop(_ lv: LoopVoice?, _ s: Snd, vol: Float, pos: V3?) {
        guard let lv = lv else { return }
        if vol > 0.01 {
            if !lv.running {
                guard let b = resolve(s)?.first else { return }
                lv.node.scheduleBuffer(b, at: nil, options: [.loops], completionHandler: nil)
                lv.node.volume = 0
                lv.node.play()
                lv.running = true
                lv.vol = 0
            }
            lv.vol += (vol - lv.vol) * 0.25
            lv.node.volume = lv.vol
            if let p = pos {
                lv.node.position = AVAudio3DPoint(x: p.x, y: p.y, z: p.z)
                let dl = abs(Mall.levelOf(y: p.y) - listenerLevel)
                var occ = -8 * Float(dl)
                if Mall.shared.building.contains(V2(p.x, p.z)) == listenerOutside { occ -= 10 }
                lv.node.occlusion = occ
            }
        } else if lv.running {
            lv.vol += (0 - lv.vol) * 0.25
            lv.node.volume = lv.vol
            if lv.vol < 0.01 { lv.node.stop(); lv.running = false; lv.vol = 0 }
        }
    }
}
