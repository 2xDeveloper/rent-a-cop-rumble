import Foundation

// Audio test, checked without AVFoundation (Core + Sim + this folder, run from the repo folder):
//   1. every sound group of App/Audio/AudioNames.swift (enum Snd) has a file in the manifest
//      (App/Resources/Sounds/sfx_<group>.caf or sfx_<group><n>.caf) or is in `notIncluded`, and every file belongs to
//      a group
//   2. every MusicFile has its .m4a or is in `notIncluded` (the ambience beds)
//   3. formats: sfx = PCM16 44.1 kHz mono, no clipping, sensible lengths; music = AAC 44.1 kHz stereo; size budget
//   4. AudioManager.react has a case for every EventKind, so no event goes silent by accident
// The manifest (AudioManifest.swift) is generated from the real files by tools/audio_manifest.py.
// Run: bash tools/headless.sh Tests/HeadlessAudio

/// Names the game knows but this repo has no file for: their sources don't allow sharing the files (CREDITS.md).
/// AudioManager plays Snd.fallback instead or stays silent. Remove a name here when its file is added.
let notIncluded: Set<String> = [
    "punchBody", "koHit", "block", "parry", "bodyfallOut", "scuffle", "grapple", "chokeStruggle", "effort", "screamMale",
    "taserZap", "taserPop", "taserReload", "gunIn", "gunReload", "dryFire", "gunDraw", "holster", "engineStart",
    "ooh", "pickup", "spray", "staticBurst", "stingFired", "stinger", "stingerLow", "stingBreath",
    "monsterSniff", "monsterYelp", "monsterStep", "crowdLaugh", "stepAsphalt",
    "loopCrowd", "loopTaser", "loopEngineIdle", "loopEngineDrive", "loopMonsterBreath",
    "amb_mallDay", "amb_mallNight", "amb_lotDay", "amb_lotNight",
]

var failures = 0
var checks = 0
func check(_ ok: Bool, _ what: @autoclosure () -> String) {
    checks += 1
    if !ok { failures += 1; print("FAIL: \(what())") }
}

let root = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : FileManager.default.currentDirectoryPath
func source(_ rel: String) -> String {
    let p = (root as NSString).appendingPathComponent(rel)
    guard let d = FileManager.default.contents(atPath: p), let s = String(data: d, encoding: .utf8) else {
        print("FAIL: can't read \(p)"); failures += 1; return ""
    }
    return s
}

/// Identifiers on the `case` lines of `enum <name>` (up to its first `var` / closing brace).
func enumCases(_ src: String, _ name: String) -> [String] {
    var out: [String] = []
    var inside = false
    for raw in src.components(separatedBy: "\n") {
        let line = raw.replacingOccurrences(of: "\r", with: "")
        if !inside {
            if line.hasPrefix("enum \(name):") || line.hasPrefix("enum \(name) ") { inside = true }
            continue
        }
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("var ") || t.hasPrefix("static ") || t.hasPrefix("func ") || line.hasPrefix("}") { break }
        guard t.hasPrefix("case ") else { continue }
        var body = String(t.dropFirst(5))
        if let c = body.range(of: "//") { body = String(body[..<c.lowerBound]) }
        for id in body.split(separator: ",") {
            let n = id.trimmingCharacters(in: .whitespaces)
            if !n.isEmpty { out.append(n) }
        }
    }
    return out
}

func groupOf(_ file: String) -> String {
    var b = file
    while let c = b.last, c.isNumber { b.removeLast() }
    return b
}

// ---------------------------------------------------------------- 1 + 3: sound groups and files

let names = source("App/Audio/AudioNames.swift")
let groups = enumCases(names, "Snd")
let musicFiles = enumCases(names, "MusicFile")
check(groups.count > 100, "enum Snd parsed: \(groups.count) groups")
check(musicFiles.count >= 13, "enum MusicFile parsed: \(musicFiles.count) files")
check(Set(groups).count == groups.count, "duplicate Snd names")

let sfx = audioManifest.filter { $0.ext == "caf" }
let mus = audioManifest.filter { $0.ext == "m4a" }
var fileGroups: [String: [AudioFileInfo]] = [:]
for f in sfx {
    check(f.name.hasPrefix("sfx_"), "\(f.name): sound files are sfx_<group><n>.caf")
    fileGroups[groupOf(String(f.name.dropFirst(4))), default: []].append(f)
}
for g in groups {
    let n = fileGroups[g]?.count ?? 0
    if notIncluded.contains(g) { check(n == 0, "sound group '\(g)' has a file now: take it out of notIncluded"); continue }
    check(n > 0, "sound group '\(g)' has no sfx_\(g)*.caf file")
}
let groupSet = Set(groups)
for (g, files) in fileGroups where !groupSet.contains(g) {
    check(false, "file(s) \(files.map { $0.name }) are not played by anything (group '\(g)' not in enum Snd): delete them or map them")
}
for f in sfx {
    check(f.codec == "pcm_s16le" && f.rate == 44100 && f.channels == 1, "\(f.name): \(f.codec) \(f.rate) Hz \(f.channels) ch (want PCM16 44.1 kHz mono)")
    check(f.peak < 0.999, "\(f.name): peak \(f.peak) (clipping)")
    check(f.peak > 0.05, "\(f.name): peak \(f.peak) (nearly silent)")
    let g = groupOf(String(f.name.dropFirst(4)))
    if g.hasPrefix("loop") {
        check(f.seconds >= 0.5 && f.seconds <= 10, "\(f.name): loop of \(f.seconds) s")
    } else {
        check(f.seconds >= 0.04 && f.seconds <= 4.0, "\(f.name): one-shot of \(f.seconds) s")
    }
}
// variety: the groups the game plays a lot have several real variants
for (g, minN) in [("punchLight", 3), ("punchHeavy", 2), ("bodyfall", 3), ("stepTile", 3), ("stepCarpet", 3),
                  ("stepConcrete", 3), ("stepMetal", 2), ("cuff", 2), ("gunOut", 2), ("roar", 2), ("growl", 2)] {
    check((fileGroups[g]?.count ?? 0) >= minN, "group '\(g)' has \(fileGroups[g]?.count ?? 0) variants (want >= \(minN))")
}

// ---------------------------------------------------------------- 2: music + ambience beds

let musNames = Set(mus.map { $0.name })
for m in musicFiles { check(musNames.contains(m) != notIncluded.contains(m), "music file \(m).m4a missing, or listed in notIncluded") }
for f in mus {
    check(f.codec == "aac" && f.rate == 44100 && f.channels == 2, "\(f.name): \(f.codec) \(f.rate) Hz \(f.channels) ch (want AAC 44.1 kHz stereo)")
    check(f.seconds >= 20 && f.seconds <= 120, "\(f.name): \(f.seconds) s")
    check(musicFiles.contains(f.name), "\(f.name).m4a is not in enum MusicFile (unused)")
}

let sfxBytes = sfx.reduce(0) { $0 + $1.bytes }
let musBytes = mus.reduce(0) { $0 + $1.bytes }
let total = Double(sfxBytes + musBytes) / 1e6
check(total <= 40, "audio is \(total) MB (budget 40 MB)")
// RAM: AudioManager holds every played sfx as float32 (pitch variety comes from the 3D voice rate, no copies)
let ramMB = sfx.reduce(0.0) { $0 + $1.seconds * 44100 * 4 } / 1e6
check(ramMB <= 48, "decoded sfx RAM \(ramMB) MB (budget 48 MB)")

// ---------------------------------------------------------------- 4: every event has a case in AudioManager.react

let am = source("App/Audio/AudioManager.swift")
var reactBody = ""
if let a = am.range(of: "private func react("), let b = am.range(of: "private func bark(", range: a.upperBound..<am.endIndex) {
    reactBody = String(am[a.upperBound..<b.lowerBound])
}
check(!reactBody.isEmpty, "AudioManager.react not found")
var tokens = Set<String>()
for raw in reactBody.components(separatedBy: "\n") {
    let t = raw.trimmingCharacters(in: .whitespaces)
    guard t.hasPrefix("case .") else { continue }
    var head = t
    if let c = head.firstIndex(of: ":") { head = String(head[..<c]) }
    for part in head.dropFirst(5).split(separator: ",") {
        let n = part.trimmingCharacters(in: .whitespaces)
        if n.hasPrefix(".") { tokens.insert(String(n.dropFirst())) }
    }
}
var events: [String] = []
for r in 0...255 {
    guard let k = EventKind(rawValue: UInt8(r)) else { continue }
    events.append(String(describing: k))
}
check(events.count >= 100, "EventKind cases found: \(events.count)")
var missingEv: [String] = []
for ev in events where !tokens.contains(ev) { missingEv.append(ev) }
check(missingEv.isEmpty, "AudioManager.react has no case for: \(missingEv.joined(separator: ", "))")

// ---------------------------------------------------------------- summary

print(String(format: "audio: %d sound groups, %d sfx files (%.1f MB, ~%.0f MB RAM), %d music/bed files (%.1f MB), total %.1f MB",
             groups.count, sfx.count, Double(sfxBytes) / 1e6, ramMB, mus.count, Double(musBytes) / 1e6, total))
print("events with a sound case: \(events.count - missingEv.count)/\(events.count)")
if failures == 0 { print("HEADLESS AUDIO OK (\(checks) checks)") } else { print("HEADLESS AUDIO FAILED: \(failures) of \(checks) checks"); exit(1) }
