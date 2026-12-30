import Foundation
import simd

// Parts of HUDBuilder (render thread, ~15x/s): button options, role-filtered radio, objective choice, banners,
// the supervisor's BACKUP ping, the interview panel state.

/// UI (main thread) -> builder (render thread) requests: close the interview panel, open a case file.
final class HUDRequests {
    static let shared = HUDRequests()
    private let lock = NSLock()
    private var close = false
    private var open: IncID = 0
    func closeInterview() { lock.lock(); close = true; open = 0; lock.unlock() }
    func openCase(_ id: IncID) { lock.lock(); open = id; close = false; lock.unlock() }
    func take() -> (close: Bool, open: IncID) {
        lock.lock(); defer { close = false; open = 0; lock.unlock() }
        return (close, open)
    }
}

extension HUDBuilder {
    // MARK: hits + my own move events

    /// Hit flash amount from this batch of events; also records my own strikes / shots (bots too) for the combo glow
    /// and the "button presses itself" flash.
    static func scanHits(_ h: inout HUDState, recent: [GameEvent], myId: CharID, myPos: V3) -> Float {
        guard myId != 0 else { return 0 }
        var flash: Float = 0
        func mine(_ m: MoveKind) { h.flashMove = m; h.flashT = 0 }
        for e in recent {
            switch e.kind {
            case .punch, .slap:
                if e.a == myId { h.punchCount += 1 }
                if e.b == myId { flash = 1 }
            case .stagger, .knockdown, .tased, .slip, .runOver:
                if e.a == myId { flash = 1 }
            case .tackleHit, .groundPound, .driveStun, .monsterGrab, .monsterThrow:
                if e.b == myId { flash = 1 }
                if e.a == myId && e.kind == .groundPound { mine(.groundPound); h.evMove = .groundPound; h.evMoveAge = 0 }
            case .land:
                if e.a == myId && e.value > 300 { flash = 1 }
            case .strike:
                let m = MoveKind(rawValue: UInt8(truncatingIfNeeded: e.value & 0xFF)) ?? .none
                let res = StrikeResult(rawValue: UInt8(truncatingIfNeeded: (e.value >> 8) & 0xFF)) ?? .hit
                if e.b == myId { flash = max(flash, res == .blocked ? 0.35 : 1) }
                if e.a == myId { h.evMove = m; h.evMoveAge = 0; mine(m); h.punchCount += 1 }
            case .takedown:
                if e.b == myId && e.value == 1 { flash = 1 }
                if e.a == myId { mine(.takedown); h.evMove = .takedown; h.evMoveAge = 0 }
            case .clinch:
                if e.a == myId { mine(.clinch); h.evMove = .clinch; h.evMoveAge = 0 }
            case .position:
                if e.a == myId {
                    let p = Pose(rawValue: UInt8(truncatingIfNeeded: e.value)) ?? .stand
                    let m: MoveKind = p == .mountTop ? .mount : (p == .backTop ? .takeBack : (p == .pinning ? .armbar : .none))
                    if m != .none { mine(m); h.evMove = m; h.evMoveAge = 0 }
                }
            case .choke:
                if e.b == myId { flash = max(flash, 0.6) }
                if e.a == myId { mine(.choke) }
            case .taserProbe:
                if e.b == myId { flash = 1 }
                if e.a == myId && e.value == 0 { h.fireFlash = 1 }
            case .gunshot:
                if e.b == myId { flash = 1 }
                if e.a == myId { h.fireFlash = 1 }
            case .faceplant:
                if e.a == myId { flash = max(flash, 0.6) }
            case .cuffStart:
                if e.a == myId { mine(.cuff) }
            case .jumpScare:
                if dist2(e.pos, myPos) < 16 { h.scare = 1 }
            default: break
            }
        }
        return flash
    }

    // MARK: options

    /// ActionOptions.find from LocalView, grouped for the action bar. Also the vehicle seat state + the layout key.
    static func buildOptions(_ h: inout HUDState, snap: WorldSnapshot, local: LocalView, mine: CharSnap?, eye: V3, mall: Mall) {
        h.weapon = local.gear.weapon
        h.gear = local.gear
        h.seat = local.seat
        h.chaseCam = local.chaseCam
        h.vehKind = nil; h.vehSpeed = 0; h.siren = false
        if local.seat >= 0, let v = snap.veh(local.veh) {
            h.vehKind = v.kind; h.vehSpeed = abs(v.speed); h.siren = v.flags.contains(.siren)
        }
        var opts: [ActionOption] = []
        if let me = mine, me.pose != .gone {
            var oi = OptionInput(snap: snap, mall: mall, me: me, eye: eye, yaw: local.yaw, pitch: local.pitch)
            oi.role = local.role
            oi.gear = local.gear
            oi.stick = local.stick
            oi.sprinting = local.sprinting
            oi.speed = local.speed
            // combo NEXT: my own press (instant) or my own strike event (bots, lag), whichever is newer
            if local.moveAge <= h.evMoveAge { oi.lastMove = local.lastMove; oi.lastMoveAge = local.moveAge }
            else { oi.lastMove = h.evMove; oi.lastMoveAge = h.evMoveAge }
            // context buttons only in first person / riding
            if !(local.firstPerson || local.pose == .ride) { oi.context = ContextChoice(kind: .none, target: 0, label: "", pos: .zero) }
            opts = ActionOptions.find(oi)
        }
        h.primary = ActionOptions.primary(opts)
        var fan = ActionOptions.group(opts, .fan)
        fan.sort { stableKey($0) < stableKey($1) }    // positions don't jump around when NEXT changes
        h.fan = fan
        h.weaponOpt = ActionOptions.group(opts, .weapon).first
        h.fireOpt = ActionOptions.group(opts, .fire).first
        h.wiggleOpt = ActionOptions.group(opts, .wiggle).first
        h.drive = ActionOptions.group(opts, .drive)
        // patrol car driver without a pad in the options: GAS / BRAKE / E-BRAKE / HORN holds + SIREN
        if h.drive.isEmpty && h.seat == 0 && h.vehKind == .patrolCar { h.drive = fallbackDrive() }
        h.reloadOpt = opts.first { $0.kind == .reload }
        if h.wiggleOpt == nil && (h.held || (mine?.pose.isGrappleBottom ?? false)) {
            h.wiggleOpt = ActionOption(kind: .wiggle, label: "WIGGLE", icon: "arrow.left.and.right", slot: .wiggle, prio: 100)
        }
        // RELOAD whenever the drawn weapon isn't full (the options may already have a .reload)
        if h.reloadOpt == nil, let f = h.fireOpt, h.weapon != .hands, f.count >= 0, f.count < f.countMax, h.gear.reload <= 0.001 {
            h.reloadOpt = ActionOption(kind: .reload, label: "RELOAD", icon: "arrow.clockwise", slot: .fire, prio: 0)
        }
        // patrol car driver: hands on the wheel
        if h.seat == 0 && (h.vehKind == .patrolCar || !h.drive.isEmpty) {
            h.fan = []; h.weaponOpt = nil; h.fireOpt = nil; h.reloadOpt = nil
        }
        if let p = h.primary, p.kind == .context, p.ctx != .none {
            h.context = ContextChoice(kind: p.ctx, target: p.target, label: p.label, pos: p.pos)
        } else {
            h.context = nil
        }
        // layout key: when it changes, held keys (BLOCK, pedals, horn) are released
        var k = 0
        if h.seat >= 0 { k |= 1 }
        if h.seat == 0 { k |= 2 }
        if h.wiggleOpt != nil { k |= 4 }
        if h.downText != nil { k |= 8 }
        if !h.fan.isEmpty { k |= 16 }
        if !h.drive.isEmpty { k |= 32 }
        h.modeKey = k
    }

    /// The driving pad when OptionsVehicles has none: pedals are hold-only (never sent as presses), SIREN is a tap.
    static func fallbackDrive() -> [ActionOption] {
        func pedal(_ label: String, _ icon: String, _ k: HoldKeys, _ n: Int16, _ prio: Int) -> ActionOption {
            var o = ActionOption(kind: .cancel, arg: n, label: label, icon: icon, slot: .drive, prio: prio)
            o.hold = true
            o.holdKey = k
            return o
        }
        var horn = pedal("HORN", "speaker.wave.3.fill", .horn, 4, 20)
        horn.kind = .horn
        return [pedal("GAS", "arrowtriangle.up.fill", .gas, 1, 50), pedal("BRAKE", "arrowtriangle.down.fill", .brake, 2, 40),
                pedal("E-BRAKE", "exclamationmark.circle.fill", .handbrake, 3, 30), horn,
                ActionOption(kind: .siren, label: "SIREN", icon: "light.beacon.max.fill", slot: .drive, prio: 10)]
    }

    static func stableKey(_ o: ActionOption) -> Int {
        Int(o.kind.rawValue) * 100_000 + Int(o.move.rawValue) * 1000 + Int(o.ctx.rawValue) * 10 + Int(max(0, min(9, o.arg)))
    }

    // MARK: radio

    /// Role filter: the SUPERVISOR sees everything; everyone else sees their floor +-1 / within 60 m, what was assigned
    /// to them, and the loud stuff (surge, scary, backup, LOCKUP, the monster).
    static func radioVisible(_ inc: IncSnap, h: HUDState, myPos: V3, myLevel: Int) -> Bool {
        if RolePerks.seesAllCallouts(h.role) { return true }
        if Int(inc.assigned) == h.mySlot { return true }
        if inc.flags.contains(.surge) || inc.flags.contains(.scary) || inc.flags.contains(.backup) { return true }
        if inc.kind.isScary || inc.kind == .lockup || inc.kind == .monster { return true }
        if abs(Int(inc.level) - myLevel) <= 1 { return true }
        return dist2(inc.pos, myPos) <= 60
    }

    static func radioTier(_ it: RadioItem) -> Int {
        if it.mine { return 0 }
        if it.kind == .monster || it.kind == .lockup { return 1 }
        if it.flags.contains(.surge) || it.flags.contains(.scary) || it.flags.contains(.backup) || it.kind.isScary { return 2 }
        return 3
    }

    /// Assigned-to-me first, then LOCKUP / monster, then surge / scary / backup (newest first), then nearest.
    static func sortRadio(_ items: inout [RadioItem]) {
        items.sort { a, b in
            let ta = radioTier(a), tb = radioTier(b)
            if ta != tb { return ta < tb }
            if ta < 3 { return a.age != b.age ? a.age < b.age : a.id > b.id }
            let da = Float(a.dist) + Float(abs(a.floor)) * 14
            let db = Float(b.dist) + Float(abs(b.floor)) * 14
            return da != db ? da < db : a.id < b.id
        }
    }

    static func clueCount(_ c: IncClues) -> Int { c.rawValue.nonzeroBitCount }

    static func newbieHint(_ k: IncKind) -> String { Lines.text("hud.hint.\(k)") }

    /// GPS target: a fresh assignment wins until I pick something else, then my pick, anything assigned to me, the
    /// monster / LOCKUP, else the nearest callout.
    static func pickObjective(_ h: inout HUDState, items: [RadioItem], selected: IncID, recent: [GameEvent], myId: CharID) -> RadioItem? {
        for e in recent where e.kind == .assigned && e.a == myId && myId != 0 && e.value != 0 {
            h.assignInc = IncID(truncatingIfNeeded: e.value)
            h.assignSel = selected
        }
        if h.assignInc != 0, selected == h.assignSel, let it = items.first(where: { $0.id == h.assignInc && $0.mine }) { return it }
        if selected != 0, let it = items.first(where: { $0.id == selected }) { return it }
        if let it = items.first(where: { $0.mine }) { return it }
        if let it = items.first(where: { $0.kind == .monster }) ?? items.first(where: { $0.kind == .lockup }) { return it }
        var best: RadioItem? = nil
        var bestD: Float = .greatestFiniteMagnitude
        for it in items {
            let d = Float(it.dist) + Float(abs(it.floor)) * 14
            if d < bestD { bestD = d; best = it }
        }
        return best
    }

    // MARK: banners

    static func scanBanners(_ h: inout HUDState, snap: WorldSnapshot, recent: [GameEvent], myId: CharID, myPos: V3, myLevel: Int,
                            dt: Float, name: (CharID) -> String) {
        var banner = h.banner
        if banner != nil { banner!.age += dt; if banner!.age > 3.6 { banner = nil } }
        func now(_ title: String, _ sub: String, red: Bool = false, icon: String = "") {
            banner = BannerItem(id: h.nextId, title: title, sub: sub, age: 0, red: red, icon: icon); h.nextId += 1
        }
        func once(_ key: String, _ title: String, _ sub: String, red: Bool = false, icon: String = "") {
            if h.bannerKeys.contains(key) { return }
            h.bannerKeys.insert(key)
            now(title, sub, red: red, icon: icon)
        }
        let sh = Int(snap.team.shift)
        if snap.team.phase == .briefing || (snap.team.phase == .open && snap.team.phaseT < 3) {
            let t = sh >= 6 ? "SHIFT \(sh) — OVERTIME" : "SHIFT \(sh) — \(IncMeta.dayName(sh))"
            once("s\(sh)", t, IncMeta.dayLine(sh))
        }
        let closing = ("CLOSING TIME", "Shoppers are leaving. Finish what you started.")
        let fired = ("YOU'RE FIRED", "The mall has seen enough.")
        let lockup = ("LOCK UP", "Lock every exit. Sweep the stores.")
        if snap.team.phase == .closing { once("c\(sh)", closing.0, closing.1) }
        if snap.team.phase == .fired { once("f\(sh)", fired.0, fired.1, red: true) }
        if snap.team.phase == .lockup { once("l\(sh)", lockup.0, lockup.1, icon: "lock.shield.fill") }
        for e in recent {
            switch e.kind {
            case .closing: once("c\(sh)", closing.0, closing.1)
            case .fired: once("f\(sh)", fired.0, fired.1, red: true)
            case .lockupStart: once("l\(sh)", lockup.0, lockup.1, icon: "lock.shield.fill")
            case .surge:
                now("ALL UNITS", e.value > 0 ? "WE'RE SLAMMED · \(e.value) CALLS" : "WE'RE SLAMMED", red: true, icon: "light.beacon.max.fill")
            case .allLocked:
                once("al\(sh)", "ALL EXITS LOCKED", "Nobody gets in. Nobody gets out.", icon: "lock.fill")
            case .monsterSpawn:
                once("m\(sh)", "SOMETHING IS OUTSIDE", "Get to the office. Or the car. Run.", red: true, icon: "exclamationmark.octagon.fill")
            case .survived:
                once("v\(sh)", "YOU SURVIVED", e.value > 0 ? "\(e.value) of you made it." : "Somehow.", icon: "sunrise.fill")
            case .safe where e.a == myId && myId != 0:
                once("safe\(sh)", "SAFE", e.value == 1 ? "In the car. Doors locked." : "In the office. Door locked.", icon: "checkmark.shield.fill")
            case .lightsOut:
                if myLevel >= 0 && myLevel < 8 && (e.value >> Int32(myLevel)) & 1 == 1 {
                    now("LIGHTS OUT", "Find the breaker panel.", red: true, icon: "lightbulb.slash.fill")
                }
            case .investigate:
                let inc = snap.inc(IncID(truncatingIfNeeded: e.value))
                if inc.map({ dist2($0.pos, myPos) < 45 }) ?? false {
                    now("INVESTIGATE", "Talk to people. Find who started it.", icon: "magnifyingglass")
                }
            case .accuse:
                let right = e.vec.x > 0.5
                if e.a == myId || dist2(e.pos, myPos) < 45 {
                    now(right ? "CASE SOLVED" : "WRONG GUY", right ? "\(name(e.a)) got the right one." : "The real one walked. Complaint filed.",
                        red: !right, icon: right ? "checkmark.seal.fill" : "xmark.seal.fill")
                }
            case .assigned where e.a == myId && myId != 0 && e.value != 0 && e.b != myId:
                let title = snap.inc(IncID(truncatingIfNeeded: e.value)).map { IncMeta.title($0.kind, variant: $0.variant) } ?? "CALLOUT"
                now("ASSIGNED TO YOU", "\(title) · \(name(e.b)) says go", icon: "person.fill.checkmark")
            case .backupCall where e.a != myId:
                now("BACKUP REQUESTED", "\(name(e.a)) needs help", red: true, icon: "light.beacon.max.fill")
            default: break
            }
        }
        h.banner = banner
        if h.bannerKeys.count > 40 { h.bannerKeys.removeAll() }
    }

    // MARK: backup ping

    static func updateBackup(_ h: inout HUDState, snap: WorldSnapshot, recent: [GameEvent], myId: CharID, myPos: V3, myLevel: Int,
                             yaw: Float, dt: Float, name: (CharID) -> String) {
        for e in recent where e.kind == .backupCall {
            if e.a == myId && myId != 0 { h.backupCD = Tune.backupCooldown; continue }
            let slot = Int(snap.char(e.a)?.slot ?? -1)
            h.backup = BackupPing(pos: e.pos, level: Mall.levelOf(y: e.pos.y), by: name(e.a), slot: slot, age: 0,
                                  inc: IncID(truncatingIfNeeded: e.value))
        }
        if var b = h.backup {
            b.age += dt
            // the ping sits on its callout: follow it while it's live (a fleeing suspect drags the marker along)
            if b.inc != 0, let inc = snap.inc(b.inc), inc.state == .active {
                b.pos = inc.pos
                b.level = min(2, max(0, Int(inc.level)))
            }
            let d = dist2(b.pos, myPos)
            b.dist = Int(d)
            b.floor = b.level - myLevel
            let v = V2(b.pos.x - myPos.x, b.pos.z - myPos.z)
            b.rel = simd_length(v) < 0.5 ? 0 : wrapAngle(yawOf(v) - yaw)
            h.backup = (b.age > 25 || (d < 5 && b.floor == 0)) ? nil : b
        }
    }

    // MARK: interview panel

    static func shortDesc(_ s: String) -> String {
        if let r = s.range(of: " in the ") { return String(s[r.upperBound...]).uppercased() }
        return s.uppercased()
    }

    static func accuseTargets(_ inc: IncSnap, _ snap: WorldSnapshot) -> [AccuseTarget] {
        guard inc.flags.contains(.investigate) || inc.kind == .dispute else { return [] }
        var out: [AccuseTarget] = []
        for id in inc.suspects.prefix(2) {
            if let c = snap.char(id) { out.append(AccuseTarget(id: id, who: shortDesc(PersonDesc.describe(c)))) }
        }
        return out
    }

    static func newInterview(_ inc: IncSnap, speaker: CharID, snap: WorldSnapshot, notes: [String]) -> InterviewInfo {
        var who = "CASE FILE"
        var tag = "CASE"
        if speaker != 0, let c = snap.char(speaker) {
            who = PersonDesc.describe(c).uppercased()
            tag = c.flags.contains(.witness) || inc.witnesses.contains(speaker) ? "WITNESS" : "INVOLVED"
        }
        return InterviewInfo(inc: inc.id, speaker: speaker, who: who, tag: tag, progress: speaker == 0 ? 1 : 0, statement: "", lie: false,
                             accuse: accuseTargets(inc, snap), notes: notes, clueCount: clueCount(inc.clues),
                             solved: inc.flags.contains(.solved), title: IncMeta.title(inc.kind, variant: inc.variant))
    }

    /// The person I'm interviewing: nearest witness / involved person (or anyone talking) right in front of me.
    static func findSpeaker(_ snap: WorldSnapshot, me: CharSnap, yaw: Float) -> CharSnap? {
        var best: CharSnap? = nil
        var bestS: Float = .greatestFiniteMagnitude
        let f = fwd2(yaw)
        for c in snap.chars where c.id != me.id && c.arch != .officer && c.pose != .gone {
            if abs(c.pos.y - me.pos.y) > 1.5 { continue }
            let v = V2(c.pos.x - me.pos.x, c.pos.z - me.pos.z)
            let d = simd_length(v)
            if d > 3.2 { continue }
            let front = d < 0.01 ? 1 : simd_dot(v / d, f)
            var s = d - front * 0.8
            if c.flags.contains(.witness) || c.flags.contains(.involved) { s -= 2 }
            if c.act == .talk { s -= 0.5 }
            if s < bestS { bestS = s; best = c }
        }
        return best
    }

    /// The newest open investigation (CCTV desk with no target).
    static func newestCase(_ snap: WorldSnapshot) -> IncSnap? {
        var best: IncSnap? = nil
        for i in snap.incs where i.state == .active && (i.flags.contains(.investigate) || i.kind == .dispute) {
            if best == nil || i.t < best!.t { best = i }
        }
        return best
    }

    static func updateInterview(_ h: inout HUDState, snap: WorldSnapshot, recent: [GameEvent], local: LocalView, mine: CharSnap?,
                                mall: Mall, dt: Float, storeFor: (IncSnap) -> String, levelName: (Int) -> String) {
        let myPos = local.pos
        let req = HUDRequests.shared.take()
        let act = mine?.act ?? .none
        let interviewing = act == .interview
        let inspecting = act == .inspect
        h.interviewAge = (interviewing || inspecting) ? 0 : h.interviewAge + dt
        func desc(_ id: CharID) -> String { snap.char(id).map { PersonDesc.describe($0) } ?? "someone" }
        func text(_ e: GameEvent) -> String {
            let raw = Lines.text(e.text, variant: Int(e.a))
            if raw.isEmpty { return "" }
            let name = e.b != 0 ? desc(e.b) : "someone"
            guard let inc = snap.inc(IncID(truncatingIfNeeded: e.value)) else { return Lines.fill(raw, name: name) }
            return Lines.fill(raw, store: storeFor(inc), level: levelName(Int(inc.level)), exit: "", name: name)
        }

        var iv = h.interview
        if req.close { iv = nil }
        if req.open != 0, let inc = snap.inc(req.open) {
            iv = newInterview(inc, speaker: 0, snap: snap, notes: h.notes[inc.id] ?? [])
        }
        // my act just turned into INTERVIEW: open on the person in front of me
        if interviewing && h.prevAct != .interview, let me = mine, let sp = findSpeaker(snap, me: me, yaw: local.yaw) {
            let incId = sp.inc != 0 ? sp.inc : (snap.incs.first { $0.suspects.contains(sp.id) || $0.witnesses.contains(sp.id) }?.id ?? 0)
            // only cases get the panel (the massage-chair hog / the proposal INTERVIEW is just a timed ask)
            if let inc = snap.inc(incId), inc.flags.contains(.investigate) || inc.kind == .dispute {
                iv = newInterview(inc, speaker: sp.id, snap: snap, notes: h.notes[incId] ?? [])
            }
        }
        // CCTV desk
        if inspecting && h.prevAct != .inspect && h.prevCtx == .cctv {
            let inc = snap.inc(h.prevCtxTarget) ?? newestCase(snap)
            if let inc = inc {
                var n = newInterview(inc, speaker: 0, snap: snap, notes: h.notes[inc.id] ?? [])
                n.tag = "CCTV"; n.who = "SECURITY CAMERAS"; n.progress = 0
                iv = n
            }
        }
        h.prevAct = act
        h.prevCtx = h.primary?.ctx ?? .none
        h.prevCtxTarget = h.primary?.target ?? 0

        // statements + clues: everyone keeps the team's case notes; mine go into the panel
        for e in recent where e.kind == .statement || e.kind == .clue {
            let incId = IncID(truncatingIfNeeded: e.value)
            let t = text(e)
            if t.isEmpty { continue }
            let src = e.kind == .clue ? (e.a == 0 ? "CCTV" : "WITNESS") : "INVOLVED"
            var list = h.notes[incId] ?? []
            let note = "\(src): \(t)"
            if !list.contains(note) { list.append(note); if list.count > 8 { list.removeFirst() } }
            h.notes[incId] = list
            var isMine = false
            if let cur = iv, cur.inc == incId, (cur.speaker != 0 && cur.speaker == e.a) || (cur.tag == "CCTV" && e.a == 0) { isMine = true }
            else if e.a == 0 { isMine = h.interviewAge < 1.5 }
            else if let c = snap.char(e.a) { isMine = h.interviewAge < 1.5 && dist2(c.pos, myPos) < 4 }
            if isMine, let inc = snap.inc(incId) {
                if iv == nil || iv?.inc != incId || (e.a != 0 && iv?.speaker != e.a) {
                    iv = newInterview(inc, speaker: e.a, snap: snap, notes: h.notes[incId] ?? [])
                    if e.a == 0 { iv?.tag = "CCTV"; iv?.who = "SECURITY CAMERAS" }
                }
                iv?.statement = t
                iv?.lie = e.kind == .statement && e.vec.x > 0.5 && RolePerks.seesLies(local.role)
                iv?.progress = 1
            }
        }

        // refresh / progress / close
        if var cur = iv {
            if let inc = snap.inc(cur.inc), inc.state == .active {
                cur.notes = h.notes[cur.inc] ?? []
                cur.clueCount = clueCount(inc.clues)
                cur.solved = inc.flags.contains(.solved)
                cur.accuse = accuseTargets(inc, snap)
                if cur.progress < 1 {
                    let total = cur.tag == "CCTV" ? RolePerks.cctvTime(local.role) : RolePerks.interviewTime(local.role)
                    if interviewing || inspecting {
                        cur.progress = min(0.99, (mine?.actT ?? 0) / max(0.5, total))
                    } else if h.interviewAge > 1.2 {
                        cur.progress = 1        // interrupted / nothing said
                    }
                }
                if cur.speaker != 0, let sp = snap.char(cur.speaker), dist2(sp.pos, myPos) > 7 { iv = nil }   // walked away
                else { iv = cur }
            } else {
                iv = nil
            }
        }
        h.interview = iv
    }
}
