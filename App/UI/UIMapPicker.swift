import SwiftUI

// Map choice (title screen for solo, host lobby for multiplayer). Tap cycles MEGA MALL → MALWART → DELAYED INTL.

struct MapPickerButton: View {
    @EnvironmentObject var session: GameSession
    var compact = false

    var body: some View {
        Button {
            AudioManager.shared.ui(.tap)
            let all = MapKind.allCases
            let i = all.firstIndex(of: session.map) ?? 0
            session.map = all[(i + 1) % all.count]
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: compact ? 15 : 18, weight: .black))
                    .foregroundStyle(Color(red: 1, green: 0.77, blue: 0.24))
                VStack(alignment: .leading, spacing: 1) {
                    Text("MAP · \(session.map.title)")
                        .font(.system(size: compact ? 12 : 14, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    if !compact {
                        Text(session.map.blurb)
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right.circle.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white.opacity(0.75))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, compact ? 7 : 9)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 0.16, green: 0.22, blue: 0.38), Color(red: 0.09, green: 0.12, blue: 0.22)],
                                         startPoint: .top, endPoint: .bottom))
            )
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.white.opacity(0.18), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var icon: String {
        switch session.map {
        case .mall: return "building.2.fill"
        case .supermarket: return "cart.fill"
        case .airport: return "airplane"
        }
    }
}
