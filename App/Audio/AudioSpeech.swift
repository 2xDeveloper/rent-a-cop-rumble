import Foundation
import AVFoundation
import simd

// Text-to-speech rendered OFFLINE into PCM buffers (AVSpeechSynthesizer.write), so the dispatcher can go through a
// radio filter and NPC barks can be positioned in 3D. Thread model: write callbacks arrive on any thread and only
// touch `lock`-guarded state; AudioManager drains the finished buffers on its own tick.

final class AudioSpeech {
    struct Bark { var buf: AVAudioPCMBuffer; var pos: V3; var gain: Float }

    private final class Job {
        var chunks: [AVAudioPCMBuffer] = []
        var done = false
        var started: Double = 0
        var onDone: (AVAudioPCMBuffer?) -> Void = { _ in }
    }

    private let lock = NSLock()
    private let radioSynth = AVSpeechSynthesizer()
    private let barkSynths = [AVSpeechSynthesizer(), AVSpeechSynthesizer()]
    private var radioJob: Job?
    private var barkJobs: [Job?] = [nil, nil]
    private var readyRadio: AVAudioPCMBuffer?
    private var radioDone = false
    private var readyBarks: [Bark] = []
    private let voice = AVSpeechSynthesisVoice(language: "en-US")

    var radioBusy: Bool { lock.lock(); defer { lock.unlock() }; return radioJob != nil }
    var barksInFlight: Int { lock.lock(); defer { lock.unlock() }; return barkJobs.compactMap { $0 }.count + readyBarks.count }

    func stopAll() {
        DispatchQueue.main.async { [radioSynth, barkSynths] in
            radioSynth.stopSpeaking(at: .immediate)
            for b in barkSynths { b.stopSpeaking(at: .immediate) }
        }
        lock.lock(); radioJob = nil; barkJobs = [nil, nil]; readyRadio = nil; radioDone = false; readyBarks = []; lock.unlock()
    }

    // MARK: requests

    /// Deadpan dispatcher line. Returns false if one is already rendering.
    @discardableResult
    func renderRadio(_ text: String, now: Double) -> Bool {
        lock.lock()
        if radioJob != nil { lock.unlock(); return false }
        let job = Job(); job.started = now
        radioJob = job
        lock.unlock()
        let u = AVSpeechUtterance(string: text)
        u.voice = voice
        u.rate = 0.47
        u.pitchMultiplier = 0.8
        u.volume = 1
        job.onDone = { [weak self] buf in
            guard let self = self else { return }
            self.lock.lock()
            if self.radioJob === job { self.readyRadio = buf; self.radioDone = true; self.radioJob = nil }
            self.lock.unlock()
        }
        run(radioSynth, u, job)
        return true
    }

    /// NPC bark, pitch/rate by archetype. Returns false when both bark slots are busy.
    @discardableResult
    func renderBark(_ text: String, arch: Archetype, seed: Int, pos: V3, now: Double) -> Bool {
        lock.lock()
        guard let slot = barkJobs.firstIndex(where: { $0 == nil }) else { lock.unlock(); return false }
        let job = Job(); job.started = now
        barkJobs[slot] = job
        lock.unlock()
        let (pitch, rate, gain) = AudioSpeech.voiceFor(arch, seed: seed)
        let u = AVSpeechUtterance(string: text)
        u.voice = voice
        u.pitchMultiplier = pitch
        u.rate = rate
        u.volume = 1
        job.onDone = { [weak self] buf in
            guard let self = self else { return }
            self.lock.lock()
            if self.barkJobs[slot] === job {
                self.barkJobs[slot] = nil
                if let b = buf { self.readyBarks.append(Bark(buf: b, pos: pos, gain: gain)) }
            }
            self.lock.unlock()
        }
        run(barkSynths[slot], u, job)
        return true
    }

    static func voiceFor(_ a: Archetype, seed: Int) -> (Float, Float, Float) {
        let j = Float(abs(seed) % 7) / 7 * 0.25   // 0...0.25 per-person wobble
        switch a {
        case .angryGuest: return (1.65 + j * 0.3, 0.58, 1.0)
        case .brawler: return (0.55 + j * 0.3, 0.45, 1.1)
        case .kid: return (1.95, 0.56, 0.95)
        case .elder: return (0.75 + j * 0.3, 0.37, 0.9)
        case .drunk: return (0.7 + j * 0.3, 0.34, 1.0)
        case .mascot: return (0.5, 0.42, 1.1)
        case .teen, .skater, .influencer: return (1.25 + j * 0.4, 0.56, 1.0)
        case .lotionGuy, .clerk, .foodWorker: return (1.0 + j, 0.55, 0.95)
        case .officer, .cop: return (0.8 + j * 0.4, 0.5, 1.0)
        case .raccoon: return (2.0, 0.6, 0.8)
        default: return (0.85 + j * 1.4, 0.5, 0.95)
        }
    }

    // MARK: results (drained by AudioManager)

    func takeRadio() -> (Bool, AVAudioPCMBuffer?) {
        lock.lock(); defer { lock.unlock() }
        if !radioDone { return (false, nil) }
        let r = readyRadio; readyRadio = nil; radioDone = false; return (true, r)
    }
    func takeBarks() -> [Bark] {
        lock.lock(); defer { lock.unlock() }
        if readyBarks.isEmpty { return [] }
        let r = readyBarks; readyBarks = []; return r
    }

    /// Finish jobs whose synthesizer never signalled the end (uses whatever audio arrived), drop empty ones.
    func watchdog(now: Double) {
        lock.lock()
        var stuck: [Job] = []
        if let j = radioJob, now - j.started > 6 { stuck.append(j) }
        for j in barkJobs { if let j = j, now - j.started > 5 { stuck.append(j) } }
        lock.unlock()
        for j in stuck { finish(j) }
    }

    // MARK: rendering

    private func run(_ synth: AVSpeechSynthesizer, _ u: AVSpeechUtterance, _ job: Job) {
        DispatchQueue.main.async { [weak self] in
            synth.write(u) { [weak self] b in
                guard let self = self else { return }
                guard let pcm = b as? AVAudioPCMBuffer, pcm.frameLength > 0 else { self.finish(job); return }
                self.lock.lock()
                if !job.done { job.chunks.append(pcm) }
                self.lock.unlock()
            }
            _ = self
        }
    }

    private func finish(_ job: Job) {
        lock.lock()
        if job.done { lock.unlock(); return }
        job.done = true
        let chunks = job.chunks
        job.chunks = []
        lock.unlock()
        job.onDone(AudioSpeech.toMono44(chunks))
    }

    /// Concatenate TTS chunks (whatever format the system gives) and convert to mono Float32 44.1 kHz, peak-normalized.
    static func toMono44(_ chunks: [AVAudioPCMBuffer]) -> AVAudioPCMBuffer? {
        guard let first = chunks.first else { return nil }
        let fmt = first.format
        var total = 0
        for c in chunks where c.format == fmt { total += Int(c.frameLength) }
        guard total > 0, let big = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(total)) else { return nil }
        let ch = Int(fmt.channelCount)
        var off = 0
        for c in chunks where c.format == fmt {
            let n = Int(c.frameLength)
            if let s = c.floatChannelData, let d = big.floatChannelData {
                for k in 0..<ch { (d[k] + off).update(from: s[k], count: n) }
            } else if let s = c.int16ChannelData, let d = big.int16ChannelData {
                for k in 0..<ch { (d[k] + off).update(from: s[k], count: n) }
            } else if let s = c.int32ChannelData, let d = big.int32ChannelData {
                for k in 0..<ch { (d[k] + off).update(from: s[k], count: n) }
            } else { return nil }
            off += n
        }
        big.frameLength = AVAudioFrameCount(total)
        guard let outFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44100, channels: 1, interleaved: false),
              let conv = AVAudioConverter(from: fmt, to: outFmt) else { return nil }
        let cap = AVAudioFrameCount(Double(total) * 44100 / max(fmt.sampleRate, 8000)) + 2048
        guard let out = AVAudioPCMBuffer(pcmFormat: outFmt, frameCapacity: cap) else { return nil }
        var fed = false
        var err: NSError?
        conv.convert(to: out, error: &err) { _, status in
            if fed { status.pointee = .endOfStream; return nil }
            fed = true
            status.pointee = .haveData
            return big
        }
        let n = Int(out.frameLength)
        if err != nil || n == 0 { return nil }
        if let d = out.floatChannelData?[0] {
            var peak: Float = 0.0001
            for i in 0..<n { peak = max(peak, abs(d[i])) }
            let g = 0.9 / peak
            for i in 0..<n { d[i] *= g }
        }
        return out
    }
}
