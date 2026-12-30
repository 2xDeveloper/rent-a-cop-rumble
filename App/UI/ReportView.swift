import SwiftUI

// End-of-shift report card: grade stamp, rating, numbers, scoreboard, funny awards.

struct AwardResult: Identifiable {
    var id: String { title }
    var title: String
    var icon: String
    var color: UInt32
    var name: String
    var slot: Int
    var detail: String
}

enum Awards {
    private struct Def {
        let title: String
        let icon: String
        let color: UInt32
        let value: (GuardStats) -> Int
        let quip: (Int) -> String
    }

    private static let defs: [Def] = [
        Def(title: "EMPLOYEE OF THE SHIFT", icon: "star.fill", color: 0xFFC53D, value: { Int($0.points) }, quip: { "\($0) points. Management is suspicious." }),
        // awards (GuardStats fields)
        Def(title: "KO ARTIST", icon: "figure.boxing", color: 0xFF5C5F, value: { Int($0.kos) }, quip: { "\($0) knockouts. Hands registered with the state." }),
        Def(title: "SUBMISSION SPECIALIST", icon: "figure.martial.arts", color: 0x7DFF4F, value: { Int($0.subs) }, quip: { "\($0) taps. Nap time, every time." }),
        Def(title: "SHERLOCK", icon: "magnifyingglass", color: 0x8C6CFF, value: { Int($0.solved) }, quip: { "Solved \($0) cases. Elementary. Mostly guessing." }),
        Def(title: "TRIGGER HAPPY", icon: "scope", color: 0xFF9F43, value: { Int($0.shots) }, quip: { "\($0) training rounds. Training who?" }),
        Def(title: "WRONG GUY", icon: "person.fill.questionmark", color: 0xFF4FA3, value: { Int($0.wrongAccuse) }, quip: { "Accused the wrong person \($0)x. Confidently." }),
        Def(title: "MONSTER CHOW", icon: "exclamationmark.octagon.fill", color: 0xB07CFF, value: { Int($0.monsterGrabs) }, quip: { "Grabbed by the thing \($0)x. It liked you." }),
        Def(title: "BUTTERFINGERS", icon: "hand.raised.slash.fill", color: 0x56B4FF, value: { Int($0.fumbles) }, quip: { "Dropped the taser \($0)x. It's not soap." }),
        Def(title: "MOST TASED", icon: "bolt.fill", color: 0x56B4FF, value: { Int($0.tasedTaken) }, quip: { "Tased \($0)x. Slow learner." }),
        Def(title: "LIABILITY", icon: "exclamationmark.triangle.fill", color: 0xFF9F43, value: { Int($0.complaints) }, quip: { "\($0) complaints. HR has a folder." }),
        Def(title: "TASER HAPPY", icon: "bolt.circle.fill", color: 0x3DD8FF, value: { Int($0.tases) }, quip: { "\($0) shots fired. It is a tool, not a hobby." }),
        Def(title: "SUPLEX CITY", icon: "arrow.uturn.up.circle.fill", color: 0xFF5C5F, value: { Int($0.suplexes) }, quip: { "\($0) suplexes. Mayor of Suplex City." }),
        Def(title: "FRIENDLY FIRE CHAMPION", icon: "person.2.slash.fill", color: 0xFF4FA3, value: { Int($0.friendlyTases) }, quip: { "Tased a coworker \($0)x. On purpose, probably." }),
        Def(title: "RAN OVER THE MOST SHOPPERS", icon: "figure.walk.motion", color: 0xFFC53D, value: { Int($0.runOvers) }, quip: { "\($0) shoppers flattened. Scooter license revoked." }),
        Def(title: "GRAVITY TESTER", icon: "arrow.down.to.line", color: 0x9B5DE5, value: { Int($0.falls) }, quip: { "Fell \($0)x. Gravity still works." }),
        Def(title: "YEET MASTER", icon: "arrow.up.forward.circle.fill", color: 0x7DFF4F, value: { Int($0.yeets) + Int($0.railingYeets) }, quip: { "\($0) yeets. Zero regrets." }),
        Def(title: "ARMBAR ENTHUSIAST", icon: "figure.martial.arts", color: 0xFF8A3D, value: { Int($0.armbars) }, quip: { "\($0) armbars. Tap, tap, tap." }),
        Def(title: "TOP COP", icon: "lock.fill", color: 0x56B4FF, value: { Int($0.arrests) }, quip: { "\($0) arrests. Paperwork pending." }),
    ]

    static func compute(_ r: ShiftReport) -> [AwardResult] {
        var out: [AwardResult] = []
        for d in defs {
            var best = -1
            var bestV = 0
            for p in r.players {
                let s = min(max(p.slot, 0), maxPlayers - 1)
                let v = d.value(r.stats[s])
                if v > bestV { bestV = v; best = p.slot }
            }
            if best >= 0, bestV > 0 {
                let name = r.players.first { $0.slot == best }?.name ?? "GUARD"
                out.append(AwardResult(title: d.title, icon: d.icon, color: d.color, name: name, slot: best, detail: d.quip(bestV)))
            }
        }
        return Array(out.prefix(8))
    }
}

struct ReportView: View {
    @EnvironmentObject var session: GameSession

    private static let gradeLetters = ["A", "B", "C", "D", "F"]
    private static let gradeTitles = ["SUPERSTAR", "SOLID", "MEH", "BARELY", "NOT GREAT"]
    private static let gradeColors: [UInt32] = [0x3DDC84, 0x9BDC3D, 0xFFC53D, 0xFF8A3D, 0xFF4B4B]

    var body: some View {
        let r = session.report ?? SampleData.report(fired: false)
        let g = min(Int(r.team.grade), 4)
        let gc = Color(hex: Self.gradeColors[g])
        let awards = Awards.compute(r)
        ZStack {
            LinearGradient(colors: [Color(hex: 0x0F1A38), Color(hex: 0x070C1A)], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            HStack(alignment: .top, spacing: 14) {
                // left: stamp + numbers
                VStack(spacing: 8) {
                    Text("SHIFT \(r.team.shift) · \(IncMeta.dayName(Int(r.team.shift)))")
                        .font(UI.font(15, .black)).foregroundStyle(UI.gold).lineLimit(1).minimumScaleFactor(0.6)
                    ZStack {
                        RoundedRectangle(cornerRadius: 14).strokeBorder(gc, lineWidth: 6).frame(width: 112, height: 112)
                        RoundedRectangle(cornerRadius: 9).strokeBorder(gc.opacity(0.5), lineWidth: 2).frame(width: 98, height: 98)
                        VStack(spacing: -4) {
                            Text(Self.gradeLetters[g]).font(.system(size: 66, weight: .black, design: .rounded)).foregroundStyle(gc)
                            Text(Self.gradeTitles[g]).font(UI.font(9, .black)).foregroundStyle(gc)
                        }
                    }
                    .rotationEffect(.degrees(-7))
                    .padding(.vertical, 4)
                    StarRow(rating: r.team.rating)
                    VStack(spacing: 4) {
                        row("RESOLVED", "\(r.team.resolved)", Color(hex: 0x7DFF9B))
                        row("FAILED", "\(r.team.failed)", Color(hex: 0xFF8A8A))
                        row("COMPLAINTS", "\(r.team.complaints)", Color(hex: 0xFFC27A))
                        row("STOLEN", "$\(r.team.stolen)", Color(hex: 0xFF8A8A))
                        row("DAMAGE", "$\(r.team.damage)", Color(hex: 0xFFC27A))
                    }
                    .padding(8).menuPanel(corner: 12)
                    Spacer(minLength: 0)
                }
                .frame(width: 210)

                // right: scoreboard + awards + buttons
                VStack(spacing: 8) {
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 8) {
                            scoreboard(r)
                            if !awards.isEmpty {
                                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                                    ForEach(awards) { a in awardCard(a) }
                                }
                            }
                        }
                    }
                    HStack(spacing: 10) {
                        ChunkyButton(title: "QUIT", icon: "xmark", style: ChunkyStyle(top: Color(hex: 0x4A5C86), bottom: Color(hex: 0x1F2C4E), text: .white, size: 14, height: 46)) {
                            session.leave()
                        }
                        .frame(width: 110)
                        if session.isHost {
                            ChunkyButton(title: "NEXT SHIFT", icon: "forward.fill", style: ChunkyStyle(top: Color(hex: 0x5BF09B), bottom: UI.greenDeep, text: Color(hex: 0x06210F), size: 20, height: 46)) {
                                AudioManager.shared.ui(.start)
                                session.nextShift()
                            }
                        } else {
                            Text("WAITING FOR THE HOST…").font(UI.font(15, .black)).foregroundStyle(.white.opacity(0.8))
                                .frame(maxWidth: .infinity, minHeight: 46).menuPanel(corner: 14)
                        }
                    }
                }
            }
            .padding(.horizontal, 22).padding(.vertical, 10)
        }
    }

    private func row(_ t: String, _ v: String, _ c: Color) -> some View {
        HStack {
            Text(t).font(UI.font(11, .bold)).foregroundStyle(.white.opacity(0.65))
            Spacer()
            Text(v).font(UI.font(15, .black)).foregroundStyle(c).monospacedDigit()
        }
    }

    private func scoreboard(_ r: ShiftReport) -> some View {
        let sorted = r.players.sorted { $0.slot < $1.slot }.sorted { Int(r.stats[min(max($0.slot, 0), 3)].points) > Int(r.stats[min(max($1.slot, 0), 3)].points) }
        return VStack(spacing: 4) {
            ForEach(Array(sorted.enumerated()), id: \.element.slot) { i, p in
                let st = r.stats[min(max(p.slot, 0), 3)]
                HStack(spacing: 8) {
                    Image(systemName: i == 0 ? "medal.fill" : "\(i + 1).circle.fill").font(.system(size: 16, weight: .black))
                        .foregroundStyle(i == 0 ? UI.gold : .white.opacity(0.4)).frame(width: 22)
                    Circle().fill(UI.slot(p.slot)).frame(width: 10, height: 10)
                    Text(p.name).font(UI.font(16, .black)).foregroundStyle(.white).lineLimit(1)
                    Spacer()
                    Text("\(st.arrests) arrests").font(UI.font(10, .bold)).foregroundStyle(.white.opacity(0.5))
                    Text("\(st.points)").font(UI.font(18, .black)).foregroundStyle(UI.gold).monospacedDigit().frame(width: 60, alignment: .trailing)
                }
                .padding(.horizontal, 10).frame(height: 27)
            }
        }
        .padding(.vertical, 5).menuPanel(corner: 12)
    }

    private func awardCard(_ a: AwardResult) -> some View {
        HStack(spacing: 8) {
            Image(systemName: a.icon).font(.system(size: 18, weight: .black)).foregroundStyle(.black)
                .frame(width: 36, height: 36).background(Circle().fill(Color(hex: a.color)))
            VStack(alignment: .leading, spacing: 1) {
                Text(a.title).font(UI.font(10, .black)).foregroundStyle(Color(hex: a.color)).lineLimit(1).minimumScaleFactor(0.55)
                HStack(spacing: 4) {
                    Circle().fill(UI.slot(a.slot)).frame(width: 7, height: 7)
                    Text(a.name).font(UI.font(14, .black)).foregroundStyle(.white).lineLimit(1)
                }
                Text(a.detail).font(UI.font(10, .semibold)).foregroundStyle(.white.opacity(0.65)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
        .menuPanel(corner: 12)
    }
}
