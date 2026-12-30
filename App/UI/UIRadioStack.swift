import SwiftUI

// Radio stack (top right). Collapsed: the current objective card + a count badge ("6 ACTIVE", red "SURGE" while
// the dispatcher is slammed); the funny dispatcher line shows for a few seconds when a new call comes in. Tap: expands
// to the list (3 rows visible, scroll for more; assigned-to-me / LOCKUP / monster / surge / scary first). Tap a row:
// GPS goes there. SUPERVISOR: the row opens ASSIGN chips (each guard + ME) and CALL BACKUP. Investigations: OPEN CASE.
// Rows say "ASSIGNED: <gamer tag>". Collapses by itself after a few seconds or when a fight starts.

struct IncIcon: View {
    let kind: IncKind
    var size: CGFloat = 32
    var body: some View {
        Image(systemName: IncMeta.icon(kind)).font(.system(size: size * 0.47, weight: .black)).foregroundStyle(.black)
            .frame(width: size, height: size)
            .background(Circle().fill(Color(hex: IncMeta.color(kind))))
    }
}

struct CountBadge: View {
    let count: Int
    let surge: Bool
    var body: some View {
        Text(surge ? "SURGE · \(count)" : "\(count) ACTIVE")
            .font(UI.font(11, .black))
            .foregroundStyle(surge ? .white : Color(hex: 0x1A1205))
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(Capsule().fill(surge ? UI.red : UI.gold))
            .fixedSize()
    }
}

struct TagChip: View {
    let text: String
    let color: Color
    var dark = false
    var body: some View {
        Text(text).font(UI.font(9, .black))
            .foregroundStyle(dark ? Color(hex: 0x1A1205) : .white)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(Capsule().fill(color))
            .lineLimit(1).fixedSize()
    }
}

/// NEWBIE extra radio hint: what to press, in order.
struct HintLine: View {
    let text: String
    var size: CGFloat = 11
    var body: some View {
        HStack(alignment: .top, spacing: 4) {
            Image(systemName: "lightbulb.fill").font(.system(size: size - 1, weight: .black)).foregroundStyle(UI.gold)
            Text(text).font(UI.font(size, .bold)).foregroundStyle(.white.opacity(0.92)).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
        }
    }
}

struct RadioStack: View {
    @EnvironmentObject var session: GameSession
    let h: HUDState
    var forceExpanded = false
    var forceChips: IncID = 0
    @State private var expanded = false
    @State private var chipsFor: IncID = 0
    @State private var touch = 0

    static let width: CGFloat = 256

    /// In a fight / grapple / held / driving the bottom-right buttons reach up the right edge: the card shrinks to
    /// one line so it never sits on them (and the screen stays clean while the hands are busy).
    static func isCompact(_ h: HUDState) -> Bool {
        !h.fan.isEmpty || h.wiggleOpt != nil || h.fireOpt != nil || (h.seat == 0 && !h.drive.isEmpty) || h.downText != nil
    }
    private var compact: Bool { RadioStack.isCompact(h) }

    var body: some View {
        let open = expanded || forceExpanded
        Group {
            if open { list } else if compact { slim } else { card }
        }
        .frame(width: RadioStack.width, alignment: .trailing)
        .task(id: touch) {
            guard expanded else { return }
            try? await Task.sleep(nanoseconds: 9_000_000_000)
            expanded = false
            chipsFor = 0
        }
        .onChange(of: h.fan.isEmpty) { _, empty in if !empty { expanded = false; chipsFor = 0 } }
    }

    // MARK: collapsed

    private var card: some View {
        let item = h.radio.first { $0.id == h.objInc } ?? h.radio.first
        return Button {
            UI.tap()
            expanded = true
            touch += 1
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: 11, weight: .black)).foregroundStyle(UI.gold)
                    Text("DISPATCH").font(UI.font(11, .black)).foregroundStyle(UI.gold)
                    Spacer()
                    if h.radioCount > 0 { CountBadge(count: h.radioCount, surge: h.surgeOn) }
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .black)).foregroundStyle(.white.opacity(0.6))
                }
                if let it = item {
                    HStack(spacing: 8) {
                        IncIcon(kind: it.kind, size: 34)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(it.title).font(UI.font(15, .black)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
                            Text(it.place).font(UI.font(11, .bold)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                        }
                        Spacer(minLength: 2)
                        VStack(alignment: .trailing, spacing: 1) {
                            Text("\(it.dist)m").font(UI.font(15, .black)).foregroundStyle(.white).monospacedDigit()
                            if it.floor != 0 {
                                Text((it.floor > 0 ? "↑ L" : "↓ L") + "\(it.level + 1)").font(UI.font(11, .black)).foregroundStyle(UI.gold)
                            }
                        }
                    }
                    tags(it)
                    if !it.hint.isEmpty { HintLine(text: it.hint) }
                    if h.radioFlash > 0 {
                        Text(it.line).font(UI.font(11, .semibold)).foregroundStyle(.white.opacity(0.9)).lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                    }
                } else {
                    Text("All quiet. Suspiciously quiet.").font(UI.font(12, .semibold)).foregroundStyle(.white.opacity(0.8))
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .frame(width: RadioStack.width, alignment: .leading)
            .hudPanel(corner: 12, fill: 0.55)
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(h.surgeOn ? UI.red : UI.gold, lineWidth: h.radioFlash > 0 || h.surgeOn ? 2.5 : 0))
        }
        .buttonStyle(.plain)
    }

    /// One line: icon, title, distance, the count badge. Tap = expand (same as the card).
    private var slim: some View {
        let item = h.radio.first { $0.id == h.objInc } ?? h.radio.first
        return Button {
            UI.tap()
            expanded = true
            touch += 1
        } label: {
            HStack(spacing: 7) {
                if let it = item {
                    IncIcon(kind: it.kind, size: 24)
                    Text(it.title).font(UI.font(13, .black)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
                    Spacer(minLength: 2)
                    Text("\(it.dist)m").font(UI.font(13, .black)).foregroundStyle(.white).monospacedDigit()
                } else {
                    Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: 12, weight: .black)).foregroundStyle(UI.gold)
                    Text("DISPATCH").font(UI.font(12, .black)).foregroundStyle(UI.gold)
                    Spacer(minLength: 2)
                }
                if h.radioCount > 1 || h.surgeOn { CountBadge(count: h.radioCount, surge: h.surgeOn) }
            }
            .padding(.horizontal, 8).frame(width: RadioStack.width, height: 36)
            .hudPanel(corner: 12, fill: 0.5)
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(UI.red, lineWidth: h.surgeOn ? 2 : 0))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func tags(_ it: RadioItem) -> some View {
        let any = it.mine || !it.assignedName.isEmpty || it.flags.contains(.surge) || it.flags.contains(.backup) ||
            it.flags.contains(.investigate) || it.kind == .lockup || it.kind == .monster
        if any {
            HStack(spacing: 4) {
                if it.mine { TagChip(text: "ASSIGNED TO YOU", color: UI.gold, dark: true) }
                else if !it.assignedName.isEmpty { TagChip(text: "ASSIGNED: \(it.assignedName)", color: UI.slot(it.assigned)) }
                if it.flags.contains(.surge) { TagChip(text: "SURGE", color: UI.red) }
                if it.flags.contains(.backup) { TagChip(text: "BACKUP", color: Color(hex: 0x2F80ED)) }
                if it.flags.contains(.investigate) { TagChip(text: "\(it.clues) CLUES", color: Color(hex: 0x7A5CFF)) }
                if it.kind == .lockup { TagChip(text: "\(Int((it.progress * 100).rounded()))% DONE", color: UI.greenDeep) }
                if it.kind == .monster && it.timeLeft > 0 {
                    TagChip(text: "SURVIVE \(Int(it.timeLeft) / 60):" + String(format: "%02d", Int(it.timeLeft) % 60), color: Color(hex: 0x7A2BBF))
                }
            }
        }
    }

    // MARK: expanded

    private var list: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: 11, weight: .black)).foregroundStyle(UI.gold)
                Text("DISPATCH").font(UI.font(12, .black)).foregroundStyle(UI.gold)
                CountBadge(count: h.radioCount, surge: h.surgeOn)
                Spacer()
                Button { UI.tap(); expanded = false; chipsFor = 0 } label: {
                    Image(systemName: "chevron.up").font(.system(size: 12, weight: .black)).foregroundStyle(.white)
                        .frame(width: 30, height: 26).background(Capsule().fill(Color.white.opacity(0.14)))
                }
                .buttonStyle(.plain)
            }
            if h.radio.isEmpty {
                Text("All quiet. Suspiciously quiet.").font(UI.font(12, .semibold)).foregroundStyle(.white.opacity(0.8))
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 5) {
                        ForEach(h.radio, id: \.id) { it in
                            row(it)
                            if (chipsFor == it.id || forceChips == it.id) { chips(it) }
                        }
                    }
                }
                .frame(maxHeight: (chipsFor != 0 || forceChips != 0) ? 250 : 156)
            }
        }
        .padding(8)
        .frame(width: RadioStack.width)
        .hudPanel(corner: 14, fill: 0.68)
    }

    private func row(_ it: RadioItem) -> some View {
        let sel = it.id == h.objInc
        return Button {
            UI.tap()
            touch += 1
            session.selectIncident(it.id)
            let hasChips = RolePerks.canAssign(h.role) || it.flags.contains(.investigate)
            chipsFor = hasChips && chipsFor != it.id ? it.id : 0
        } label: {
            HStack(spacing: 8) {
                IncIcon(kind: it.kind, size: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(it.title).font(UI.font(13, .black)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
                    tags(it)
                    if sel && !it.hint.isEmpty { HintLine(text: it.hint, size: 10) }
                }
                Spacer(minLength: 2)
                VStack(alignment: .trailing, spacing: 0) {
                    Text("\(it.dist)m").font(UI.font(13, .black)).foregroundStyle(.white).monospacedDigit()
                    if it.floor != 0 {
                        Text((it.floor > 0 ? "↑ L" : "↓ L") + "\(it.level + 1)").font(UI.font(10, .black)).foregroundStyle(UI.gold)
                    }
                }
            }
            .padding(.horizontal, 7).frame(minHeight: 46)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(sel ? UI.gold.opacity(0.2) : Color.white.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(sel ? UI.gold : Color.clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
    }

    /// SUPERVISOR: ASSIGN to a guard (tap again = unassign) + CALL BACKUP. Everyone: OPEN CASE on investigations.
    private func chips(_ it: RadioItem) -> some View {
        VStack(spacing: 5) {
            if RolePerks.canAssign(h.role) {
                Text("ASSIGN TO").font(UI.font(10, .black)).foregroundStyle(.white.opacity(0.6)).frame(maxWidth: .infinity, alignment: .leading)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 5), GridItem(.flexible(), spacing: 5)], spacing: 5) {
                    ForEach(h.team, id: \.slot) { r in
                        let on = it.assigned == r.slot
                        Button {
                            UI.tap(); touch += 1
                            session.press(InputPress(kind: .assign, target: it.id, arg: Int16(on ? -1 : r.slot)))
                        } label: {
                            HStack(spacing: 4) {
                                Circle().fill(UI.slot(r.slot)).frame(width: 8, height: 8)
                                Text(r.me ? "ME" : r.name).font(UI.font(12, .black)).lineLimit(1).minimumScaleFactor(0.6)
                                if on { Image(systemName: "checkmark").font(.system(size: 10, weight: .black)) }
                            }
                            .foregroundStyle(on ? Color(hex: 0x1A1205) : .white)
                            .frame(maxWidth: .infinity, minHeight: 32)
                            .background(Capsule().fill(on ? UI.slot(r.slot) : Color.white.opacity(0.14)))
                        }
                        .buttonStyle(.plain)
                    }
                }
                let cd = h.backupCD
                Button {
                    guard cd <= 0 else { return }
                    UI.tap(); touch += 1
                    session.press(InputPress(kind: .backup, target: it.id))
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "light.beacon.max.fill")
                        Text(cd > 0 ? "BACKUP \(Int(cd.rounded(.up)))s" : "CALL BACKUP")
                    }
                    .font(UI.font(13, .black)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 34)
                    .background(Capsule().fill(cd > 0 ? Color.white.opacity(0.12) : UI.red))
                }
                .buttonStyle(.plain)
            }
            if it.flags.contains(.investigate) || it.kind == .dispute {
                Button {
                    UI.tap(); touch += 1
                    HUDRequests.shared.openCase(it.id)
                    expanded = false
                } label: {
                    HStack(spacing: 6) { Image(systemName: "folder.fill"); Text("OPEN CASE") }
                        .font(UI.font(13, .black)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .background(Capsule().fill(Color(hex: 0x7A5CFF)))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.3)))
    }
}
