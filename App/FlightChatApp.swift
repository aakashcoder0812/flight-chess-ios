import SwiftUI
import MultipeerConnectivity

@main
struct FlightChatApp: App {
    @StateObject private var peers = PeerManager()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(peers)
                .onAppear { peers.start() }
                .preferredColorScheme(.dark)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var peers: PeerManager

    var body: some View {
        NavigationView {
            Group {
                if peers.isConnected || peers.localMode {
                    GameView()
                } else {
                    LobbyView()
                }
            }
            .alert(item: Binding(
                get: { peers.pendingInvite.map { InviteBox(name: $0.peer.displayName) } },
                set: { _ in }
            )) { box in
                Alert(
                    title: Text("\(box.name) wants to play"),
                    primaryButton: .default(Text("Accept")) { peers.answerInvite(true) },
                    secondaryButton: .cancel(Text("Decline")) { peers.answerInvite(false) }
                )
            }
        }
        .navigationViewStyle(.stack)
    }
}

struct InviteBox: Identifiable {
    let name: String
    var id: String { name }
}

// MARK: - Lobby

struct LobbyView: View {
    @EnvironmentObject var peers: PeerManager

    var body: some View {
        List {
            Section(header: Text("Nearby phones"), footer: Text(peers.status)) {
                if peers.nearby.isEmpty {
                    HStack {
                        ProgressView()
                        Text("  Looking… keep Bluetooth ON and this app open on both phones.")
                            .foregroundColor(.secondary)
                    }
                }
                ForEach(peers.nearby, id: \.self) { peer in
                    Button {
                        peers.invite(peer)
                    } label: {
                        HStack {
                            Image(systemName: "iphone.radiowaves.left.and.right")
                            Text(peer.displayName)
                            Spacer()
                            Text("Connect").foregroundColor(.accentColor)
                        }
                    }
                }
            }
            Section(footer: Text("You are: \(peers.myPeer.displayName)")) {
                Button {
                    peers.startLocalGame()
                } label: {
                    Label("Play on this phone (pass & play)", systemImage: "person.2")
                }
            }
        }
        .navigationTitle("♞ Flight Chess")
    }
}

// MARK: - Game

struct GameView: View {
    @EnvironmentObject var peers: PeerManager
    @State private var selected: Int? = nil
    @State private var promotionMove: Move? = nil
    @State private var showChat = false
    @State private var confirmResign = false

    private var flipped: Bool { !peers.localMode && peers.myColor == .black }

    private var statusLine: String {
        let r = peers.game.result
        if r != .ongoing { return r.text }
        let b = peers.game.board
        let side = b.turn == .white ? "White" : "Black"
        var s: String
        if peers.localMode {
            s = "\(side) to move"
        } else {
            s = b.turn == peers.myColor ? "Your move (\(side))" : "\(peers.opponentName) is thinking…"
        }
        if b.inCheck(b.turn) { s += " — CHECK" }
        return s
    }

    var body: some View {
        VStack(spacing: 12) {
            Text(statusLine)
                .font(.headline)
                .padding(.top, 8)
            if !peers.localMode && !peers.isConnected {
                Text("Connection lost — reopen the app on both phones; the game re-syncs when you reconnect.")
                    .font(.footnote).foregroundColor(.orange).multilineTextAlignment(.center)
            }
            BoardView(selected: $selected, flipped: flipped, onTap: tap)
                .padding(.horizontal, 4)
            if let last = peers.game.moves.last {
                Text("Last move: \(name(last.from))→\(name(last.to))   •   Moves: \(peers.game.moves.count)")
                    .font(.footnote).foregroundColor(.secondary)
            }
            HStack(spacing: 12) {
                Button { showChat = true; peers.unread = 0 } label: {
                    Label(peers.unread > 0 ? "Chat (\(peers.unread))" : "Chat", systemImage: "bubble.left.and.bubble.right")
                }
                .buttonStyle(.borderedProminent)
                .disabled(peers.localMode)
                Menu {
                    Button("New game") {
                        selected = nil
                        if peers.localMode { peers.startLocalGame() } else { peers.newOnlineGame() }
                    }
                    Button("Offer draw") { peers.offerDraw() }
                    Button("Resign", role: .destructive) { confirmResign = true }
                    Divider()
                    Button("Leave") {
                        if peers.localMode { peers.localMode = false } else { peers.disconnect() }
                    }
                } label: {
                    Label("Game", systemImage: "ellipsis.circle")
                }
                .buttonStyle(.bordered)
            }
            Spacer(minLength: 0)
        }
        .navigationTitle(peers.localMode ? "Pass & play" : "vs \(peers.opponentName)")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showChat, onDismiss: { peers.unread = 0 }) { ChatView() }
        .confirmationDialog("Promote to", isPresented: Binding(get: { promotionMove != nil }, set: { if !$0 { promotionMove = nil } })) {
            ForEach([PieceKind.queen, .rook, .bishop, .knight], id: \.self) { k in
                Button(k.rawValue.capitalized) {
                    if var m = promotionMove { m.promotion = k; peers.play(m) }
                    promotionMove = nil
                }
            }
        }
        .alert("Resign this game?", isPresented: $confirmResign) {
            Button("Resign", role: .destructive) { peers.resign() }
            Button("Cancel", role: .cancel) {}
        }
        .alert("\(peers.opponentName) offers a draw", isPresented: $peers.drawOffered) {
            Button("Accept") { peers.answerDraw(true) }
            Button("Decline", role: .cancel) { peers.answerDraw(false) }
        }
        .alert(peers.notice ?? "", isPresented: Binding(get: { peers.notice != nil }, set: { if !$0 { peers.notice = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    private func name(_ s: Int) -> String {
        let files = Array("abcdefgh")
        return "\(files[s % 8])\(s / 8 + 1)"
    }

    private func tap(_ s: Int) {
        guard peers.canMove else { return }
        let b = peers.game.board
        if let from = selected {
            let candidates = b.legalMoves().filter { $0.from == from && $0.to == s }
            if candidates.count > 1 {
                promotionMove = Move(from: from, to: s)
                selected = nil
                return
            } else if let m = candidates.first {
                peers.play(m)
                selected = nil
                return
            }
        }
        if let p = b.squares[s], p.color == b.turn {
            selected = s
        } else {
            selected = nil
        }
    }
}

struct BoardView: View {
    @EnvironmentObject var peers: PeerManager
    @Binding var selected: Int?
    let flipped: Bool
    let onTap: (Int) -> Void

    var body: some View {
        let b = peers.game.board
        let targets = Set(selected.map { s in b.legalMoves().filter { $0.from == s }.map { $0.to } } ?? [])
        let last = peers.game.moves.last
        let checkSq = b.inCheck(b.turn) ? b.kingSquare(b.turn) : nil
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height) / 8
            VStack(spacing: 0) {
                ForEach(0..<8, id: \.self) { row in
                    HStack(spacing: 0) {
                        ForEach(0..<8, id: \.self) { col in
                            let rank = flipped ? row : 7 - row
                            let file = flipped ? 7 - col : col
                            let s = rank * 8 + file
                            let light = (rank + file) % 2 == 1
                            ZStack {
                                Rectangle().fill(light ? Color(red: 0.93, green: 0.87, blue: 0.75) : Color(red: 0.55, green: 0.40, blue: 0.28))
                                if s == last?.from || s == last?.to {
                                    Rectangle().fill(Color.yellow.opacity(0.35))
                                }
                                if s == selected {
                                    Rectangle().fill(Color.green.opacity(0.45))
                                }
                                if s == checkSq {
                                    Rectangle().fill(Color.red.opacity(0.55))
                                }
                                if let p = b.squares[s] {
                                    Text(p.symbol)
                                        .font(.system(size: side * 0.78))
                                        .foregroundColor(p.color == .white ? Color.white : Color.black)
                                        .shadow(color: p.color == .white ? Color.black : Color.white.opacity(0.6), radius: 0.8)
                                }
                                if targets.contains(s) {
                                    Circle().fill(Color.black.opacity(0.3)).frame(width: side * 0.3, height: side * 0.3)
                                }
                            }
                            .frame(width: side, height: side)
                            .contentShape(Rectangle())
                            .onTapGesture { onTap(s) }
                        }
                    }
                }
            }
            .frame(width: side * 8, height: side * 8)
            .frame(maxWidth: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

// MARK: - Chat

struct ChatView: View {
    @EnvironmentObject var peers: PeerManager
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    private let quick = ["👍", "😂", "😮", "🔥", "GG", "Your move!"]

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(peers.messages) { msg in
                                HStack {
                                    if msg.fromMe { Spacer() }
                                    Text(msg.text)
                                        .padding(10)
                                        .background(msg.fromMe ? Color.accentColor : Color(.systemGray5))
                                        .foregroundColor(msg.fromMe ? .white : .primary)
                                        .cornerRadius(14)
                                    if !msg.fromMe { Spacer() }
                                }
                                .id(msg.id)
                            }
                        }
                        .padding()
                    }
                    .onChange(of: peers.messages) { msgs in
                        peers.unread = 0
                        if let last = msgs.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(quick, id: \.self) { q in
                            Button(q) { peers.sendChat(q) }.buttonStyle(.bordered)
                        }
                    }
                    .padding(.horizontal)
                }
                HStack {
                    TextField("Message", text: $draft)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(send)
                    Button("Send", action: send)
                        .buttonStyle(.borderedProminent)
                }
                .padding()
            }
            .navigationTitle(peers.opponentName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Board") { dismiss() } }
            }
        }
    }

    private func send() {
        peers.sendChat(draft)
        draft = ""
    }
}
