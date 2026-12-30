import Foundation
import simd

// Binary encoding of NetMsg (see Bytes.swift). Layout: [version u8][tag u8][payload].
// Phones with a different version can't decode each other: the join list says UPDATE THE APP.
// Every build also carries a SCHEMA hash (Codec.schema: Lines keys + wire enum case counts + version + formatRev) in the
// MPC discoveryInfo "v" ("<version>:<schema hex>:<build>") and at the end of hello / lobby / start, so two different
// builds of the same version refuse each other cleanly instead of freezing on snapshots they can't read.
// Snapshots are quantized (positions 2 cm, velocities 1 cm/s, angles 1e-4 rad (NPC yaw 1.4 deg), times 10 ms) and
// packed with presence masks for the fields that are usually zero (~19 bytes per walking NPC, ~15 per idle one;
// GuardStats as varints). The host leaves most NPC look seeds out (Core/NetSeeds.swift: SeedPlan + SeedCache).
// Client-visible rounding: poseT saturates at `poseTLong` s, actT reads 0 while act == .none, speed = |vel.xz| unless
// it differs. Budget: a Black Friday snapshot (~120 characters) stays under 3 KB (HeadlessNet checks it).
// decode() never crashes on garbage: it returns nil when the bytes don't parse.

enum Codec {
    static let version: UInt8 = 2
    /// Bump whenever the byte layout changes without a version change (part of the schema hash).
    static let formatRev: UInt32 = 4
    private enum Tag: UInt8 { case hello = 1, lobby, start, input, action, snapshot, events, control, ping, pong, bye }
    static let byeTag: UInt8 = 11

    // MARK: - schema (two builds can play together only when this matches)

    /// FNV-1a over everything that decides how bytes and ids are read: the version, the layout revision, the number of
    /// cases of every wire enum and the sorted Lines keys (event/task text ids are indices into them).
    static let schema: UInt32 = {
        var h: UInt32 = 2_166_136_261
        func add(_ b: UInt8) { h = (h ^ UInt32(b)) &* 16_777_619 }
        func add32(_ v: UInt32) { for s in stride(from: 0, to: 32, by: 8) { add(UInt8(truncatingIfNeeded: v >> UInt32(s))) } }
        add(version); add32(formatRev)
        for n in wireEnumCounts { add32(UInt32(n)) }
        add32(UInt32(Lines.keys.count))
        for k in Lines.keys { for b in k.utf8 { add(b) }; add(0) }
        if DevArgs.has("-fakeschema") && DevArgs.has("-autojoin") { add32(0x5EED_F00D) }  // dev: act like another build
        return h
    }()
    static var schemaHex: String { String(format: "%08x", schema) }
    /// MPC discoveryInfo "v" for a host of this build ("2:<schema>:<build>").
    static func advertised(build: Int) -> String { "\(version):\(schemaHex):\(build)" }
    /// Number of cases of every enum whose raw values go over the wire (probed: works without CaseIterable).
    static var wireEnumCounts: [Int] {
        [cases(Archetype.self), cases(Pose.self), cases(Act.self), cases(VehKind.self), cases(IncKind.self),
         cases(IncState.self), cases(DecalKind.self), cases(PropKind.self), cases(TaskKind.self), cases(ShiftPhase.self),
         cases(ActionKind.self), cases(ContextKind.self), cases(MapKind.self), cases(MoveKind.self), cases(WeaponKind.self),
         cases(GuardRole.self), cases(GuardCharacter.self), cases(EventKind.self), cases(StrikeResult.self),
         cases(ControlMsg.self), maxPlayers]
    }
    private static func cases<E: RawRepresentable>(_ t: E.Type) -> Int where E.RawValue == UInt8 {
        var n = 0
        for v in 0...255 where E(rawValue: UInt8(v)) != nil { n += 1 }
        return n
    }

    /// What the join list should think of a host that advertises `v` (its discoveryInfo "v"): Int(Codec.version) =
    /// joinable; another number = UPDATE THE APP (> version or < 0: this phone must update; < version: theirs).
    /// Same version but another schema: the higher build number is the newer app (equal builds: -1).
    static func hostCompat(_ v: String?, myBuild: Int) -> Int {
        guard let v = v else { return -1 }
        let p = v.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard let first = p.first, let ver = Int(first) else { return -1 }
        if ver != Int(version) { return ver }
        if p.count >= 2 && p[1] == schemaHex { return ver }
        let theirs = p.count >= 3 ? (Int(p[2]) ?? 0) : 0
        if theirs > myBuild { return ver + 1 }
        if theirs < myBuild { return ver - 1 }
        return -1
    }

    /// A handshake message this build can't accept: another version, or this version with another schema.
    enum Mismatch: Equatable {
        case hello(version: UInt8)      // a client of another build said hello (host: reply `byeFor(version:)`)
        case host(version: UInt8)       // a lobby / start from a host of another build (client: leave, UPDATE THE APP)
    }
    /// nil when `d` decodes fine or is plain garbage.
    static func mismatch(_ d: Data) -> Mismatch? {
        guard d.count >= 2 else { return nil }
        let v = d[d.startIndex], tag = d[d.startIndex + 1]
        if v != version {
            guard v > 0 else { return nil }
            if tag == Tag.hello.rawValue { return .hello(version: v) }
            if tag == Tag.lobby.rawValue || tag == Tag.start.rawValue { return .host(version: v) }
            return nil
        }
        guard case .schemaMismatch = decodeChecked(d, seeds: nil) else { return nil }
        return tag == Tag.hello.rawValue ? .hello(version: v) : .host(version: v)
    }
    /// The bye to send a phone of another build. Another version gets the plain two-byte bye it understands
    /// ([its version, 11]); this version gets [version, 11, 1] = bye, reason "update the app".
    static func byeFor(version v: UInt8) -> Data {
        if v == version { return Data([v, byeTag, ByeReason.update.rawValue]) }
        return Data([v, byeTag])
    }
    enum ByeReason: UInt8 { case none = 0, update }
    /// Reason byte of a bye (builds that don't know it ignore it: trailing bytes are allowed).
    static func byeReason(_ d: Data) -> ByeReason {
        guard d.count >= 3, d[d.startIndex] == version, d[d.startIndex + 1] == byeTag else { return .none }
        return ByeReason(rawValue: d[d.startIndex + 2]) ?? .none
    }

    // MARK: - quantization (public so tests can state tolerances)
    static let posScale: Float = 50          // 2 cm
    static let velScale: Float = 100         // 1 cm/s
    static let angScale: Float = 32767 / .pi // ~1e-4 rad
    static let posTol: Float = 0.011
    static let velTol: Float = 0.0051
    static let angTol: Float = 0.00011
    static let yaw8Scale: Float = 128 / .pi  // NPC yaw: 1 byte, 1.4 deg steps
    static let npcAngTol: Float = 0.0123
    /// Clients see a character's poseT saturate here (every pose clip that runs on poseT is shorter).
    static let poseTLong: Float = 15

    @inline(__always) static func qi(_ v: Float, _ scale: Float) -> Int16 {
        guard v.isFinite else { return 0 }
        let x = (v * scale).rounded()
        if x >= 32767 { return 32767 }
        if x <= -32768 { return -32768 }
        return Int16(x)
    }
    @inline(__always) static func qu(_ v: Float, _ scale: Float) -> UInt16 {
        guard v.isFinite else { return 0 }
        let x = (v * scale).rounded()
        if x >= 65535 { return 65535 }
        if x <= 0 { return 0 }
        return UInt16(x)
    }
    @inline(__always) static func qs8(_ v: Float) -> Int8 {      // -1...1
        guard v.isFinite else { return 0 }
        let x = (v * 127).rounded()
        return Int8(max(-127, min(127, x)))
    }
    @inline(__always) static func qu8(_ v: Float) -> UInt8 {     // 0...1
        guard v.isFinite else { return 0 }
        return UInt8(max(0, min(255, (v * 255).rounded())))
    }

    // MARK: - encode

    /// Host: a snapshot that carries only the seeds `seedMask` asks for (SeedPlan.mask; index = chars index).
    static func encodeSnapshot(_ s: WorldSnapshot, seedMask: [Bool]) -> Data {
        var w = ByteWriter(capacity: 2048)
        w.u8(version); w.u8(Tag.snapshot.rawValue); putSnapshot(&w, s, seedMask: seedMask)
        return w.data
    }

    static func encode(_ m: NetMsg) -> Data {
        var w = ByteWriter(capacity: 128)
        w.u8(version)
        switch m {
        case .hello(let p): w.u8(Tag.hello.rawValue); putInfo(&w, p); w.u32(schema)
        case .lobby(let ps):
            w.u8(Tag.lobby.rawValue); w.u8(UInt8(min(ps.count, 8)))
            for p in ps.prefix(8) { putInfo(&w, p) }
            w.u32(schema)
        case .start(let s):
            w.u8(Tag.start.rawValue); w.u64(s.seed); w.u16(UInt16(clamping: s.shift)); w.u8(UInt8(min(s.players.count, 8)))
            for p in s.players.prefix(8) { putInfo(&w, p) }
            w.u8(s.map.rawValue)
            w.u32(schema)
        case .input(let i): w.u8(Tag.input.rawValue); putInput(&w, i)
        case .action(let a): w.u8(Tag.action.rawValue); putAction(&w, a)
        case .snapshot(let s):
            w = ByteWriter(capacity: 2048)
            w.u8(version); w.u8(Tag.snapshot.rawValue); putSnapshot(&w, s)
        case .events(let es):
            w = ByteWriter(capacity: 64 + es.count * 12)
            w.u8(version); w.u8(Tag.events.rawValue)
            let n = min(es.count, 65535)
            w.u16(UInt16(n))
            for e in es.prefix(n) { putEvent(&w, e) }
        case .control(let c): w.u8(Tag.control.rawValue); w.u8(c.rawValue)
        case .ping(let n, let t): w.u8(Tag.ping.rawValue); w.u32(n); w.f64(t)
        case .pong(let n, let t): w.u8(Tag.pong.rawValue); w.u32(n); w.f64(t)
        case .bye: w.u8(Tag.bye.rawValue)
        }
        return w.data
    }

    // MARK: - decode

    /// Omitted NPC seeds decode as 0 here (tests, tools); clients use `decode(_:seeds:)`.
    static func decode(_ d: Data) -> NetMsg? {
        if case .ok(let m) = decodeChecked(d, seeds: nil) { return m }
        return nil
    }
    /// Client: snapshots fill omitted NPC seeds from `seeds` (and leave out characters it has no seed for yet).
    static func decode(_ d: Data, seeds: SeedCache) -> NetMsg? {
        if case .ok(let m) = decodeChecked(d, seeds: seeds) { return m }
        return nil
    }

    private enum Decoded { case ok(NetMsg), schemaMismatch, bad }

    /// hello / lobby / start end with the sender's schema: parsed fine but another schema = .schemaMismatch.
    private static func schemaOK(_ r: inout ByteReader) -> Bool {
        guard r.ok else { return false }
        let s = r.u32()
        return r.ok && s == schema
    }

    private static func decodeChecked(_ d: Data, seeds: SeedCache?) -> Decoded {
        var r = ByteReader(d)
        guard r.u8() == version, let tag = Tag(rawValue: r.u8()) else { return .bad }
        var out: NetMsg?
        switch tag {
        case .hello:
            let p = getInfo(&r)
            guard r.ok else { return .bad }
            guard schemaOK(&r) else { return .schemaMismatch }
            out = .hello(p)
        case .lobby:
            let n = Int(r.u8())
            guard n <= 8 else { return .bad }
            var ps: [PlayerInfo] = []
            for _ in 0..<n { ps.append(getInfo(&r)); if !r.ok { return .bad } }
            guard schemaOK(&r) else { return .schemaMismatch }
            out = .lobby(ps)
        case .start:
            let seed = r.u64(); let shift = Int(r.u16()); let n = Int(r.u8())
            guard n <= 8 else { return .bad }
            var ps: [PlayerInfo] = []
            for _ in 0..<n { ps.append(getInfo(&r)); if !r.ok { return .bad } }
            let mp = MapKind(rawValue: r.u8()) ?? .mall
            guard r.ok else { return .bad }
            guard schemaOK(&r) else { return .schemaMismatch }
            out = .start(StartInfo(seed: seed, shift: shift, players: ps, map: mp))
        case .input: out = .input(getInput(&r))
        case .action: out = .action(getAction(&r))
        case .snapshot: out = getSnapshot(&r, seeds: seeds).map { .snapshot($0) }
        case .events:
            let n = Int(r.u16())
            guard n * 2 <= r.remaining else { return .bad }
            var es: [GameEvent] = []
            es.reserveCapacity(n)
            for _ in 0..<n { es.append(getEvent(&r)); if !r.ok { return .bad } }
            out = .events(es)
        case .control:
            guard let c = ControlMsg(rawValue: r.u8()) else { return .bad }
            out = .control(c)
        case .ping: let n = r.u32(); out = .ping(n, r.f64())
        case .pong: let n = r.u32(); out = .pong(n, r.f64())
        case .bye: out = .bye
        }
        if r.ok, let m = out { return .ok(m) }
        return .bad
    }

    // MARK: - helpers

    private static func en<E: RawRepresentable>(_ r: inout ByteReader, _ def: E) -> E where E.RawValue == UInt8 {
        let v = r.u8()
        if let e = E(rawValue: v) { return e }
        r.ok = false
        return def
    }
    private static func putP(_ w: inout ByteWriter, _ p: V3) { w.i16(qi(p.x, posScale)); w.i16(qi(p.y, posScale)); w.i16(qi(p.z, posScale)) }
    private static func getP(_ r: inout ByteReader) -> V3 {
        V3(Float(r.i16()) / posScale, Float(r.i16()) / posScale, Float(r.i16()) / posScale)
    }
    private static func putV(_ w: inout ByteWriter, _ p: V3) { w.i16(qi(p.x, velScale)); w.i16(qi(p.y, velScale)); w.i16(qi(p.z, velScale)) }
    private static func getV(_ r: inout ByteReader) -> V3 {
        V3(Float(r.i16()) / velScale, Float(r.i16()) / velScale, Float(r.i16()) / velScale)
    }
    private static func putA(_ w: inout ByteWriter, _ a: Float) { w.i16(qi(a.isFinite ? wrapAngle(a) : 0, angScale)) }
    private static func getA(_ r: inout ByteReader) -> Float { Float(r.i16()) / angScale }
    private static func putIDs(_ w: inout ByteWriter, _ ids: [UInt16], max m: Int) {
        let n = min(ids.count, m); w.u8(UInt8(n)); for i in 0..<n { w.u16(ids[i]) }
    }
    private static func getIDs(_ r: inout ByteReader, max m: Int) -> [UInt16] {
        let n = Int(r.u8())
        guard n <= m, n * 2 <= r.remaining else { r.ok = false; return [] }
        var a: [UInt16] = []; a.reserveCapacity(n)
        for _ in 0..<n { a.append(r.u16()) }
        return a
    }
    private static func count(_ r: inout ByteReader, minSize: Int) -> Int {
        let n = Int(r.u16())
        if n * minSize > r.remaining { r.ok = false; return 0 }
        return n
    }

    // MARK: - PlayerInfo / Look

    private static func putInfo(_ w: inout ByteWriter, _ p: PlayerInfo) {
        w.u8(UInt8(truncatingIfNeeded: p.slot)); w.str(p.name); w.str(p.peer)
        let l = p.look
        for b in [l.skin, l.hair, l.hairColor, l.facial, l.body, l.height, l.eyes, l.hat, l.glasses, l.top, l.topColor,
                  l.bottom, l.bottomColor, l.shoeColor] { w.u8(b) }
        w.u8((p.ready ? 1 : 0) | (p.bot ? 2 : 0))
        w.u8(p.character.rawValue); w.u8(p.role.rawValue)
    }
    private static func getInfo(_ r: inout ByteReader) -> PlayerInfo {
        let slot = Int(r.u8()); let name = r.str(); let peer = r.str()
        var l = Look()
        l.skin = r.u8(); l.hair = r.u8(); l.hairColor = r.u8(); l.facial = r.u8(); l.body = r.u8(); l.height = r.u8()
        l.eyes = r.u8(); l.hat = r.u8(); l.glasses = r.u8(); l.top = r.u8(); l.topColor = r.u8(); l.bottom = r.u8()
        l.bottomColor = r.u8(); l.shoeColor = r.u8()
        let f = r.u8()
        let ch = GuardCharacter(rawValue: r.u8()) ?? .terry
        let ro = GuardRole(rawValue: r.u8()) ?? .newbie
        return PlayerInfo(slot: slot, name: name, look: l, peer: peer, ready: f & 1 != 0, bot: f & 2 != 0, character: ch, role: ro)
    }

    // MARK: - Input / Action

    private static func putInput(_ w: inout ByteWriter, _ i: PlayerInput) {
        w.u8(i.slot); w.u32(i.seq); w.v3(i.pos); putV(&w, i.vel); putA(&w, i.yaw); putA(&w, i.pitch)
        w.u8(i.level); w.i8(i.esc); w.i8(qs8(i.move.x)); w.i8(qs8(i.move.y))
        w.u8((i.sprint ? 1 : 0) | (i.grounded ? 2 : 0) | (i.veh != 0 ? 4 : 0))
        w.u8(i.held.rawValue)
        if i.veh != 0 {
            w.u8(i.veh); w.v3(i.vehPos); putA(&w, i.vehYaw); w.i16(qi(i.vehSpeed, 100)); w.i8(qs8(i.vehSteer))
        }
    }
    private static func getInput(_ r: inout ByteReader) -> PlayerInput {
        var i = PlayerInput()
        i.slot = r.u8(); i.seq = r.u32(); i.pos = r.v3(); i.vel = getV(&r); i.yaw = getA(&r); i.pitch = getA(&r)
        i.level = r.u8(); i.esc = r.i8()
        i.move = V2(Float(r.i8()) / 127, Float(r.i8()) / 127)
        let f = r.u8()
        i.sprint = f & 1 != 0; i.grounded = f & 2 != 0
        i.held = HoldKeys(rawValue: r.u8())
        if f & 4 != 0 {
            i.veh = r.u8(); i.vehPos = r.v3(); i.vehYaw = getA(&r); i.vehSpeed = Float(r.i16()) / 100; i.vehSteer = Float(r.i8()) / 127
        }
        if !i.pos.x.isFinite || !i.pos.y.isFinite || !i.pos.z.isFinite { r.ok = false }
        return i
    }

    private static func putAction(_ w: inout ByteWriter, _ a: PlayerAction) {
        w.u8(a.slot); w.u32(a.seq); w.u8(a.kind.rawValue); w.u8(a.ctx.rawValue); w.u16(a.target)
        w.v3(a.eye); putA(&w, a.yaw); putA(&w, a.pitch); w.i16(a.arg)
    }
    private static func getAction(_ r: inout ByteReader) -> PlayerAction {
        var a = PlayerAction()
        a.slot = r.u8(); a.seq = r.u32(); a.kind = en(&r, .punch); a.ctx = en(&r, .none); a.target = r.u16()
        a.eye = r.v3(); a.yaw = getA(&r); a.pitch = getA(&r); a.arg = r.i16()
        if !a.eye.x.isFinite || !a.eye.y.isFinite || !a.eye.z.isFinite { r.ok = false }
        return a
    }

    // MARK: - Events

    private static func putEvent(_ w: inout ByteWriter, _ e: GameEvent) {
        var m: UInt8 = 0
        if e.a != 0 { m |= 1 }
        if e.b != 0 { m |= 2 }
        if e.pos != .zero { m |= 4 }
        if e.vec != .zero { m |= 8 }
        if e.value != 0 { m |= 16 }
        if e.text != 0 { m |= 32 }
        w.u8(e.kind.rawValue); w.u8(m)
        if m & 1 != 0 { w.u16(e.a) }
        if m & 2 != 0 { w.u16(e.b) }
        if m & 4 != 0 { putP(&w, e.pos) }
        if m & 8 != 0 { putV(&w, e.vec) }
        if m & 16 != 0 { w.i32(e.value) }
        if m & 32 != 0 { w.u16(e.text) }
    }
    private static func getEvent(_ r: inout ByteReader) -> GameEvent {
        var e = GameEvent(kind: en(&r, .punch))
        let m = r.u8()
        if m & 1 != 0 { e.a = r.u16() }
        if m & 2 != 0 { e.b = r.u16() }
        if m & 4 != 0 { e.pos = getP(&r) }
        if m & 8 != 0 { e.vec = getV(&r) }
        if m & 16 != 0 { e.value = r.i32() }
        if m & 32 != 0 { e.text = r.u16() }
        return e
    }

    // MARK: - Snapshot
    // Budget: a 50-character snapshot must stay well under 3 KB (MPC unreliable datagrams: one lost fragment = the whole
    // snapshot lost). Per character: [id u16][arch|slot u8][mask u8][ext u8?]...; GuardStats as varints with a mask.

    /// Every GuardStats counter in wire order (points travel separately). Append new counters at the END.
    static let statPaths: [WritableKeyPath<GuardStats, UInt16>] = [
        \.arrests, \.resolved, \.tasks, \.punches, \.slaps, \.tackles, \.suplexes, \.armbars, \.tases, \.friendlyTases,
        \.tasedTaken, \.knockedDown, \.yeets, \.railingYeets, \.complaints, \.runOvers, \.falls,
        \.strikes, \.kos, \.takedowns, \.subs, \.shots, \.interviews, \.solved, \.wrongAccuse, \.monsterGrabs, \.fumbles,
    ]

    private static func putVar(_ w: inout ByteWriter, _ v: UInt32) {
        var x = v
        while x >= 0x80 { w.u8(UInt8(truncatingIfNeeded: x) | 0x80); x >>= 7 }
        w.u8(UInt8(x))
    }
    private static func getVar(_ r: inout ByteReader) -> UInt32 {
        var x: UInt32 = 0
        var s: UInt32 = 0
        for _ in 0..<5 {
            let b = r.u8()
            x |= UInt32(b & 0x7F) << s
            if b & 0x80 == 0 { return x }
            s += 7
        }
        r.ok = false
        return x
    }

    /// [mask varint: bit 0 = points, bit k+1 = statPaths[k] nonzero][points zigzag varint][nonzero counters varint]
    private static func putStats(_ w: inout ByteWriter, _ g: GuardStats) {
        var mask: UInt32 = g.points != 0 ? 1 : 0
        for k in 0..<statPaths.count where g[keyPath: statPaths[k]] != 0 { mask |= 1 << UInt32(k + 1) }
        putVar(&w, mask)
        if g.points != 0 { putVar(&w, UInt32(bitPattern: (g.points << 1) ^ (g.points >> 31))) }
        for k in 0..<statPaths.count where mask & (1 << UInt32(k + 1)) != 0 { putVar(&w, UInt32(g[keyPath: statPaths[k]])) }
    }
    private static func getStats(_ r: inout ByteReader) -> GuardStats {
        var g = GuardStats()
        let mask = getVar(&r)
        if mask >> UInt32(statPaths.count + 1) != 0 { r.ok = false; return g }
        if mask & 1 != 0 {
            let z = getVar(&r)
            g.points = Int32(bitPattern: z >> 1) ^ -Int32(bitPattern: z & 1)
        }
        for k in 0..<statPaths.count where mask & (1 << UInt32(k + 1)) != 0 {
            let v = getVar(&r)
            if v > 0xFFFF { r.ok = false; return g }
            g[keyPath: statPaths[k]] = UInt16(v)
        }
        return g
    }

    private static func putSnapshot(_ w: inout ByteWriter, _ s: WorldSnapshot, seedMask: [Bool]? = nil) {
        w.u32(s.tick); w.f64(s.time)
        let t = s.team
        w.u8(t.shift); w.u8(t.phase.rawValue); w.f32(t.phaseT); w.f32(t.clock); w.u16(qu(t.rating, 100))
        w.i32(t.stolen); w.i32(t.damage); w.u16(t.resolved); w.u16(t.failed); w.u16(t.complaints); w.u8(t.grade)
        w.u8(t.exitsLocked); w.u8(t.lights)
        w.u8(s.escStopped)

        let nc = min(s.chars.count, 65535)
        w.u16(UInt16(nc))
        for i in 0..<nc {
            var keep = true
            if let mk = seedMask, i < mk.count { keep = mk[i] }
            putChar(&w, s.chars[i], sendSeed: keep)
        }

        let nv = min(s.vehs.count, 255)
        w.u8(UInt8(nv))
        for i in 0..<nv {
            let v = s.vehs[i]
            w.u8(v.id); w.u8(v.kind.rawValue); putP(&w, v.pos); putA(&w, v.yaw); w.i16(qi(v.speed, velScale)); w.i8(qs8(v.steer))
            w.u8(v.level); w.u16(v.driver); putIDs(&w, v.riders, max: 4); w.u8(v.flags.rawValue)
        }

        let ni = min(s.incs.count, 255)
        w.u8(UInt8(ni))
        for i in 0..<ni {
            let n = s.incs[i]
            w.u16(n.id); w.u8(n.kind.rawValue); w.u8(n.state.rawValue); putP(&w, n.pos); w.u8(n.level)
            w.f32(n.t); w.f32(n.timeLeft); w.i16(n.store); w.u8(n.variant); w.u8(qu8(n.progress)); w.bool(n.spotted)
            putIDs(&w, n.suspects, max: 4)
            w.u8(n.flags.rawValue); w.u8(n.clues.rawValue); w.i8(n.assigned); putIDs(&w, n.witnesses, max: 3)
        }

        // decals: kind high bit = the normal is straight up (floor decals: 3 bytes saved)
        let nd = min(s.decals.count, 65535)
        w.u16(UInt16(nd))
        for i in 0..<nd {
            let d = s.decals[i]
            let nx = qs8(d.normal.x), ny = qs8(d.normal.y), nz = qs8(d.normal.z)
            let up = nx == 0 && ny == 127 && nz == 0 && d.kind.rawValue < 128
            w.u16(d.id); w.u8(d.kind.rawValue | (up ? 0x80 : 0)); putP(&w, d.pos)
            if !up { w.i8(nx); w.i8(ny); w.i8(nz) }
            w.u16(qu(d.size, 1000)); w.u8(qu8(d.amount)); w.u8(d.level); w.u8(d.seed)
        }

        // props: level high bit = held (heldBy follows)
        let np = min(s.props.count, 65535)
        w.u16(UInt16(np))
        for i in 0..<np {
            let p = s.props[i]
            w.u16(p.id); w.u8(p.kind.rawValue); putP(&w, p.pos); putA(&w, p.yaw)
            w.u8(min(p.level, 127) | (p.heldBy != 0 ? 0x80 : 0))
            if p.heldBy != 0 { w.u16(p.heldBy) }
        }

        let nt = min(s.tasks.count, 255)
        w.u8(UInt8(nt))
        for i in 0..<nt {
            let k = s.tasks[i]
            w.i8(k.slot); w.u8(k.kind.rawValue); putP(&w, k.target); w.u8(k.level); w.u8(qu8(k.progress)); w.u16(k.text); w.i16(k.store)
        }

        for i in 0..<maxPlayers { putStats(&w, i < s.stats.count ? s.stats[i] : GuardStats()) }
        for i in 0..<maxPlayers {
            let g = i < s.gear.count ? s.gear[i] : GuardGear()
            w.u8(g.weapon.rawValue); w.u8(g.cartridges); w.u8(g.rounds); w.u8(qu8(g.reload)); w.u16(g.wired)
        }
    }

    // Character layout (formatRev 4):
    //   id u16 | A u8 | m u8 | [x u8] | [arch u8 + slot i8 when A >> 5 == 7]
    //   A = arch (5 bits) | k << 5: k = slot + 1 (0 = NPC, 1...4 = guard slot 0...3), 5 = NPC whose seed this snapshot
    //       leaves out (SeedPlan / SeedCache), 7 = escape
    //   m: 1 seed, 2 vel, 4 hold, 8 heldBy, 16 veh, 32 inc, 64 pitch, 128 = x follows
    //   x: 1 esc, 2 partner, 4 weapon, 8 vel.y, 16 speed (else |vel.xz|), 32 flags high byte, 64 unpacked
    //   packed:   P u8 = pose (5 bits) | (poseT >= poseTLong) << 5 | level << 6 ;  K u8 = act (7 bits) | on the floor << 7
    //   unpacked: pose u8, level u8, act u8 (y and poseT always follow)
    //   [seed u32] x i16 [y i16 unless on the floor: Mall.floorY[level]] z i16 [vel x,z i16] [vel y i16]
    //   yaw (guards i16, NPCs i8) [pitch i16] [poseT u16] [actT u16 when act != .none] [speed u16]
    //   flags-lo u8 [flags-hi u8] [hold u16] [heldBy u16] [veh u8] [inc u16] [esc i8] [partner u16] [weapon u8]
    @inline(__always) private static func derivedSpeed(_ vx: Int16, _ vz: Int16) -> UInt16 {
        qu(simd_length(SIMD2<Float>(Float(vx) / velScale, Float(vz) / velScale)), 100)
    }
    @inline(__always) private static func floorQ(_ level: UInt8) -> Int16? {
        Int(level) < Mall.floorY.count ? qi(Mall.floorY[Int(level)], posScale) : nil
    }
    /// NPC yaw in 1/256 turns (-128...128; 128 wraps to -128 = the same angle).
    @inline(__always) private static func qYaw8(_ a: Float) -> Int8 {
        guard a.isFinite else { return 0 }
        return Int8(truncatingIfNeeded: Int((wrapAngle(a) * yaw8Scale).rounded()))
    }

    private static func putChar(_ w: inout ByteWriter, _ c: CharSnap, sendSeed: Bool = true) {
        let vx = qi(c.vel.x, velScale), vy = qi(c.vel.y, velScale), vz = qi(c.vel.z, velScale)
        let hasVel = vx != 0 || vy != 0 || vz != 0
        let spd = qu(c.speed, 100)
        let packA = c.arch.rawValue < 31 && c.slot >= -1 && c.slot <= 3
        let omitSeed = packA && !sendSeed && c.slot < 0 && c.seed != 0
        let packed = c.pose.rawValue < 32 && c.level < 4 && c.act.rawValue < 128
        let qy = qi(c.pos.y, posScale)
        let onFloor = packed && floorQ(c.level) == qy
        let longPose = packed && c.poseT >= poseTLong
        var m: UInt8 = 0
        if c.seed != 0 && !omitSeed { m |= 1 }
        if hasVel { m |= 2 }
        if c.hold != 0 { m |= 4 }
        if c.heldBy != 0 { m |= 8 }
        if c.veh != 0 { m |= 16 }
        if c.inc != 0 { m |= 32 }
        if c.pitch != 0 { m |= 64 }
        var x: UInt8 = 0
        if c.esc != -1 { x |= 1 }
        if c.partner != 0 { x |= 2 }
        if c.weapon != .hands { x |= 4 }
        if vy != 0 { x |= 8 }
        if spd != (hasVel ? derivedSpeed(vx, vz) : 0) { x |= 16 }
        if c.flags.rawValue > 0xFF { x |= 32 }
        if !packed { x |= 64 }
        if x != 0 { m |= 128 }
        w.u16(c.id)
        w.u8(packA ? c.arch.rawValue | ((omitSeed ? 5 : UInt8(c.slot + 1)) << 5) : 0xFF)
        w.u8(m)
        if x != 0 { w.u8(x) }
        if !packA { w.u8(c.arch.rawValue); w.i8(c.slot) }
        if packed {
            w.u8(c.pose.rawValue | (longPose ? 32 : 0) | (c.level << 6))
            w.u8(c.act.rawValue | (onFloor ? 128 : 0))
        } else {
            w.u8(c.pose.rawValue); w.u8(c.level); w.u8(c.act.rawValue)
        }
        if m & 1 != 0 { w.u32(c.seed) }
        w.i16(qi(c.pos.x, posScale))
        if !onFloor { w.i16(qy) }
        w.i16(qi(c.pos.z, posScale))
        if m & 2 != 0 {
            w.i16(vx); w.i16(vz)
            if x & 8 != 0 { w.i16(vy) }
        }
        if c.slot >= 0 { putA(&w, c.yaw) } else { w.i8(qYaw8(c.yaw)) }
        if m & 64 != 0 { putA(&w, c.pitch) }
        if !longPose { w.u16(qu(min(c.poseT, poseTLong), 100)) }
        if c.act != .none { w.u16(qu(c.actT, 100)) }
        if x & 16 != 0 { w.u16(spd) }
        w.u8(UInt8(truncatingIfNeeded: c.flags.rawValue))
        if x & 32 != 0 { w.u8(UInt8(truncatingIfNeeded: c.flags.rawValue >> 8)) }
        if m & 4 != 0 { w.u16(c.hold) }
        if m & 8 != 0 { w.u16(c.heldBy) }
        if m & 16 != 0 { w.u8(c.veh) }
        if m & 32 != 0 { w.u16(c.inc) }
        if x & 1 != 0 { w.i8(c.esc) }
        if x & 2 != 0 { w.u16(c.partner) }
        if x & 4 != 0 { w.u8(c.weapon.rawValue) }
    }

    /// `seedOmitted`: this NPC's seed was left out (the caller fills it from a SeedCache).
    private static func getChar(_ r: inout ByteReader, seedOmitted: inout Bool) -> CharSnap {
        var c = CharSnap()
        c.id = r.u16()
        let a = r.u8()
        let m = r.u8()
        let x: UInt8 = m & 128 != 0 ? r.u8() : 0
        let k = a >> 5
        seedOmitted = false
        if k == 7 {
            c.arch = en(&r, .shopper); c.slot = r.i8()
        } else {
            if let ar = Archetype(rawValue: a & 31) { c.arch = ar } else { r.ok = false }
            if k == 5 { c.slot = -1; seedOmitted = true } else if k <= 4 { c.slot = Int8(k) - 1 } else { r.ok = false }
        }
        var onFloor = false, longPose = false
        if x & 64 != 0 {
            c.pose = en(&r, .stand); c.level = r.u8(); c.act = en(&r, .none)
        } else {
            let p = r.u8()
            if let ps = Pose(rawValue: p & 31) { c.pose = ps } else { r.ok = false }
            longPose = p & 32 != 0
            c.level = p >> 6
            let q = r.u8()
            if let ac = Act(rawValue: q & 127) { c.act = ac } else { r.ok = false }
            onFloor = q & 128 != 0
        }
        if m & 1 != 0 { c.seed = r.u32() }
        let px = r.i16()
        var py: Int16 = 0
        if onFloor { if let f = floorQ(c.level) { py = f } else { r.ok = false } } else { py = r.i16() }
        let pz = r.i16()
        c.pos = V3(Float(px) / posScale, Float(py) / posScale, Float(pz) / posScale)
        var vx: Int16 = 0, vz: Int16 = 0
        if m & 2 != 0 {
            vx = r.i16(); vz = r.i16()
            let vy: Int16 = x & 8 != 0 ? r.i16() : 0
            c.vel = V3(Float(vx) / velScale, Float(vy) / velScale, Float(vz) / velScale)
        }
        c.yaw = c.slot >= 0 ? getA(&r) : Float(r.i8()) / yaw8Scale
        if m & 64 != 0 { c.pitch = getA(&r) }
        c.poseT = longPose ? poseTLong : Float(r.u16()) / 100
        if c.act != .none { c.actT = Float(r.u16()) / 100 }
        c.speed = x & 16 != 0 ? Float(r.u16()) / 100 : (m & 2 != 0 ? Float(derivedSpeed(vx, vz)) / 100 : 0)
        var f = UInt16(r.u8())
        if x & 32 != 0 { f |= UInt16(r.u8()) << 8 }
        c.flags = CharFlags(rawValue: f)
        if m & 4 != 0 { c.hold = r.u16() }
        if m & 8 != 0 { c.heldBy = r.u16() }
        if m & 16 != 0 { c.veh = r.u8() }
        if m & 32 != 0 { c.inc = r.u16() }
        if x & 1 != 0 { c.esc = r.i8() }
        if x & 2 != 0 { c.partner = r.u16() }
        if x & 4 != 0 { c.weapon = en(&r, .hands) }
        return c
    }

    private static func getSnapshot(_ r: inout ByteReader, seeds: SeedCache?) -> WorldSnapshot? {
        var s = WorldSnapshot()
        s.tick = r.u32(); s.time = r.f64()
        s.team.shift = r.u8(); s.team.phase = en(&r, .briefing); s.team.phaseT = r.f32(); s.team.clock = r.f32()
        s.team.rating = Float(r.u16()) / 100
        s.team.stolen = r.i32(); s.team.damage = r.i32(); s.team.resolved = r.u16(); s.team.failed = r.u16()
        s.team.complaints = r.u16(); s.team.grade = r.u8()
        s.team.exitsLocked = r.u8(); s.team.lights = r.u8()
        s.escStopped = r.u8()
        if !r.ok { return nil }

        let nc = count(&r, minSize: 12)
        s.chars.reserveCapacity(nc)
        var omitted = false
        for _ in 0..<nc {
            var c = getChar(&r, seedOmitted: &omitted)
            if !r.ok { return nil }
            if let cache = seeds {
                if omitted {
                    guard let sd = cache.seed(c.id) else { continue }    // never got its look yet: show it next time
                    c.seed = sd
                } else if c.slot < 0 && c.seed != 0 {
                    cache.store(c.id, c.seed)
                }
            }
            s.chars.append(c)
        }

        let nv = Int(r.u8())
        if nv * 14 > r.remaining { return nil }
        for _ in 0..<nv {
            var v = VehSnap()
            v.id = r.u8(); v.kind = en(&r, .scooter); v.pos = getP(&r); v.yaw = getA(&r); v.speed = Float(r.i16()) / velScale
            v.steer = Float(r.i8()) / 127; v.level = r.u8(); v.driver = r.u16(); v.riders = getIDs(&r, max: 4)
            v.flags = VehFlags(rawValue: r.u8())
            s.vehs.append(v)
        }
        if !r.ok { return nil }

        let ni = Int(r.u8())
        if ni * 20 > r.remaining { return nil }
        for _ in 0..<ni {
            var n = IncSnap()
            n.id = r.u16(); n.kind = en(&r, .shoplifter); n.state = en(&r, .active); n.pos = getP(&r); n.level = r.u8()
            n.t = r.f32(); n.timeLeft = r.f32(); n.store = r.i16(); n.variant = r.u8(); n.progress = Float(r.u8()) / 255
            n.spotted = r.bool(); n.suspects = getIDs(&r, max: 4)
            n.flags = IncFlags(rawValue: r.u8()); n.clues = IncClues(rawValue: r.u8()); n.assigned = r.i8()
            n.witnesses = getIDs(&r, max: 3)
            s.incs.append(n)
        }
        if !r.ok { return nil }

        let nd = count(&r, minSize: 14)
        for _ in 0..<nd {
            var d = DecalSnap()
            d.id = r.u16()
            let k = r.u8()
            if let dk = DecalKind(rawValue: k & 0x7F) { d.kind = dk } else { r.ok = false }
            d.pos = getP(&r)
            if k & 0x80 != 0 { d.normal = V3(0, 1, 0) } else { d.normal = V3(Float(r.i8()) / 127, Float(r.i8()) / 127, Float(r.i8()) / 127) }
            d.size = Float(r.u16()) / 1000; d.amount = Float(r.u8()) / 255; d.level = r.u8(); d.seed = r.u8()
            s.decals.append(d)
            if !r.ok { return nil }
        }

        let np = count(&r, minSize: 12)
        for _ in 0..<np {
            var p = PropSnap()
            p.id = r.u16(); p.kind = en(&r, .lootBag); p.pos = getP(&r); p.yaw = getA(&r)
            let l = r.u8()
            p.level = l & 0x7F
            if l & 0x80 != 0 { p.heldBy = r.u16() }
            s.props.append(p)
            if !r.ok { return nil }
        }

        let nt = Int(r.u8())
        if nt * 10 > r.remaining { return nil }
        for _ in 0..<nt {
            var k = TaskSnap()
            k.slot = r.i8(); k.kind = en(&r, .none); k.target = getP(&r); k.level = r.u8(); k.progress = Float(r.u8()) / 255
            k.text = r.u16(); k.store = r.i16()
            s.tasks.append(k)
        }
        if !r.ok { return nil }

        for i in 0..<maxPlayers { s.stats[i] = getStats(&r) }
        for i in 0..<maxPlayers {
            var g = GuardGear()
            g.weapon = en(&r, .hands); g.cartridges = r.u8(); g.rounds = r.u8(); g.reload = Float(r.u8()) / 255; g.wired = r.u16()
            s.gear[i] = g
        }
        return r.ok ? s : nil
    }
}

extension ByteReader {
    /// Bytes not yet consumed.
    var remaining: Int { max(0, data.endIndex - i) }
}
