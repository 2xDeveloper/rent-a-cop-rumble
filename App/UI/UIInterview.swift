import SwiftUI

// Interview panel (left-center, over the 3D view; the action bar stays usable on the right). Opens when my guard
// starts INTERVIEW on a person (or CCTV at the desk, or OPEN CASE from the radio stack): who is talking, a progress
// bar while the statement is taken, the statement, a "DOESN'T ADD UP" hint for detectives, question chips (ASK),
// ACCUSE buttons for the two involved people, and the team's case notes. Only its buttons take touches: the panel
// itself lets them through to the joystick / look pad underneath (walk away = it closes).

struct InterviewPanel: View {
    @EnvironmentObject var session: GameSession
    let iv: InterviewInfo
    let role: GuardRole

    static func question(_ n: Int) -> String {
        let s = Lines.text("q.\(n)")
        if !s.isEmpty { return s }
        return ["WHERE WERE YOU?", "WHO STARTED IT?", "WHAT HAPPENED?"][max(0, min(2, n))]
    }

    private var tagColor: Color {
        switch iv.tag {
        case "WITNESS": return Color(hex: 0x56B4FF)
        case "INVOLVED": return UI.gold
        case "CCTV": return Color(hex: 0x7A5CFF)
        default: return UI.steel
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            header
            if iv.speaker != 0 || iv.tag == "CCTV" { speaker.allowsHitTesting(false) }
            if iv.progress < 1 {
                progress.allowsHitTesting(false)
            } else if !iv.statement.isEmpty {
                statement.allowsHitTesting(false)
            }
            if iv.speaker != 0 && iv.progress >= 1 && !iv.solved { questions }
            if !iv.accuse.isEmpty && !iv.solved { accuse }
            if iv.solved {
                Label("CASE SOLVED", systemImage: "checkmark.seal.fill").font(UI.font(16, .black)).foregroundStyle(UI.green)
                    .allowsHitTesting(false)
            }
            if !iv.notes.isEmpty { notes.allowsHitTesting(false) }
        }
        .padding(12)
        .frame(width: 400, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: 0x1B2D58, alpha: 0.9), Color(hex: 0x0E1A36, alpha: 0.92)], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(tagColor.opacity(0.7), lineWidth: 2))
                .allowsHitTesting(false)
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.leading, 56).padding(.top, 58)
        .transition(.move(edge: .leading).combined(with: .opacity))
    }

    private var header: some View {
        HStack(spacing: 8) {
            Group {
                Text(iv.tag).font(UI.font(11, .black)).foregroundStyle(Color(hex: 0x0A1224))
                    .padding(.horizontal, 7).padding(.vertical, 2).background(Capsule().fill(tagColor)).fixedSize()
                Text(iv.title).font(UI.font(15, .black)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
                Spacer(minLength: 4)
                HStack(spacing: 3) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .black))
                    Text("\(iv.clueCount)").monospacedDigit()
                }
                .font(UI.font(13, .black)).foregroundStyle(UI.gold)
            }
            .allowsHitTesting(false)
            Button { UI.tap(); HUDRequests.shared.closeInterview() } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .black)).foregroundStyle(.white)
                    .frame(width: 32, height: 32).background(Circle().fill(Color.white.opacity(0.16)))
            }
            .buttonStyle(.plain)
        }
    }

    private var speaker: some View {
        HStack(spacing: 8) {
            Image(systemName: iv.tag == "CCTV" ? "video.fill" : "person.fill.questionmark")
                .font(.system(size: 16, weight: .black)).foregroundStyle(tagColor).frame(width: 22)
            Text(iv.who).font(UI.font(17, .black)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.55)
        }
    }

    private var progress: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(iv.tag == "CCTV" ? "REWINDING THE TAPE…" : "TAKING A STATEMENT…").font(UI.font(12, .black)).foregroundStyle(.white.opacity(0.75))
            Capsule().fill(Color.white.opacity(0.15)).frame(height: 8)
                .overlay(alignment: .leading) {
                    GeometryReader { g in
                        Capsule().fill(LinearGradient(colors: [UI.gold, UI.goldDeep], startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(8, g.size.width * CGFloat(iv.progress)))
                    }
                }
            if role == .detective { Text("DETECTIVE: 2X FASTER").font(UI.font(10, .black)).foregroundStyle(UI.gold.opacity(0.8)) }
        }
    }

    private var statement: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("“\(iv.statement)”").font(UI.font(15, .semibold)).foregroundStyle(.white)
                .lineLimit(4).minimumScaleFactor(0.75).fixedSize(horizontal: false, vertical: true)
            if iv.lie {
                Label("DOESN'T ADD UP", systemImage: "exclamationmark.triangle.fill")
                    .font(UI.font(12, .black)).foregroundStyle(.white)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(UI.red))
            }
        }
    }

    private var questions: some View {
        HStack(spacing: 6) {
            ForEach(0..<3, id: \.self) { n in
                Button {
                    UI.tap()
                    session.press(InputPress(kind: .ask, target: iv.speaker, arg: Int16(n)))
                } label: {
                    Text(InterviewPanel.question(n)).font(UI.font(11, .black)).foregroundStyle(.white)
                        .lineLimit(2).minimumScaleFactor(0.7).multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(hex: 0x2F80ED).opacity(0.85)))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white.opacity(0.3), lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var accuse: some View {
        HStack(spacing: 6) {
            ForEach(iv.accuse, id: \.id) { t in
                Button {
                    UI.tap()
                    session.press(InputPress(kind: .accuse, target: t.id, arg: Int16(truncatingIfNeeded: Int(iv.inc))))
                } label: {
                    VStack(spacing: 0) {
                        Text("ACCUSE").font(UI.font(11, .black)).foregroundStyle(.white.opacity(0.85))
                        Text(t.who).font(UI.font(13, .black)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.55)
                    }
                    .padding(.horizontal, 6)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(LinearGradient(colors: [Color(hex: 0xFF5C5F), UI.redDeep], startPoint: .top, endPoint: .bottom)))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.4), lineWidth: 1.5))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("CASE NOTES").font(UI.font(10, .black)).foregroundStyle(UI.gold.opacity(0.85))
            ForEach(Array(iv.notes.suffix(2).enumerated()), id: \.offset) { _, n in
                Text(n).font(UI.font(11, .semibold)).foregroundStyle(.white.opacity(0.75)).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 2)
    }
}
