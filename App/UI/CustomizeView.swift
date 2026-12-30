import SwiftUI

// Customize: pick your guard (TINY TERRY / LUKE WARM / DEPUTY DEB / SGT. NACHO: 4 cards over a live 3D stage), your role
// (SUPERVISOR / DETECTIVE / NEWBIE) and your gamer tag (the name tag). The cards + chips are shared with the lobby
// (UILobbyPicks.swift).

struct CustomizeView: View {
    @EnvironmentObject var session: GameSession
    @FocusState private var nameFocused: Bool

    var body: some View {
        ZStack {
            MallBackdrop()
            Color.black.opacity(0.5).ignoresSafeArea()
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    BackButton { finish() }
                    Text("YOUR GUARD").font(UI.font(24, .black)).foregroundStyle(UI.gold)
                        .shadow(color: .black.opacity(0.5), radius: 0, x: 0, y: 2).fixedSize()
                    HStack(spacing: 8) {
                        Image(systemName: "person.text.rectangle.fill").foregroundStyle(UI.gold)
                        TextField("GAMER TAG", text: nameBinding)
                            .font(UI.font(20, .black)).foregroundStyle(.white)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .submitLabel(.done)
                            .focused($nameFocused)
                        Text("\(session.me.name.count)/14").font(UI.font(11, .bold)).foregroundStyle(.white.opacity(0.5))
                    }
                    .padding(.horizontal, 12).frame(height: 44)
                    .menuPanel(corner: 12)
                    Button { UI.tap(); finish() } label: {
                        HStack(spacing: 6) { Image(systemName: "checkmark"); Text("DONE") }
                    }
                    .buttonStyle(ChunkyStyle(top: Color(hex: 0x5BF09B), bottom: UI.greenDeep, text: Color(hex: 0x06210F), size: 16, height: 44))
                    .fixedSize()
                }
                CharacterPicker(height: 230)
                RolePicker()
            }
            .padding(.horizontal, 22).padding(.vertical, 10)
        }
    }

    private var nameBinding: Binding<String> {
        Binding(get: { session.me.name }, set: { v in
            let cleaned = String(v.uppercased().filter { $0.isLetter || $0.isNumber || $0 == " " || $0 == "_" || $0 == "-" || $0 == "." }.prefix(14))
            if cleaned != session.me.name { session.me.name = cleaned }
        })
    }

    private func finish() {
        if session.me.name.trimmingCharacters(in: .whitespaces).isEmpty { session.me.name = "ROOKIE" }
        nameFocused = false
        session.saveProfile()
        session.screen = .title
    }
}
