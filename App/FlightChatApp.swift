import SwiftUI
import MultipeerConnectivity

@main
struct FlightChatApp: App {
    @StateObject private var peers = PeerManager()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(peers)
                .onAppear { peers.start() }
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var peers: PeerManager
    @State private var draft = ""

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                Text(peers.status)
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .padding(.vertical, 6)

                if peers.connected.isEmpty {
                    List {
                        Section(header: Text("Nearby phones")) {
                            if peers.nearby.isEmpty {
                                Text("Looking… keep Bluetooth ON and this app open on both phones.")
                                    .foregroundColor(.secondary)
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
                        Section(footer: Text("You are: \(peers.myPeer.displayName)")) { EmptyView() }
                    }
                } else {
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
                            if let last = msgs.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                        }
                    }
                    HStack {
                        TextField("Message", text: $draft)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit(sendDraft)
                        Button("Send", action: sendDraft)
                            .buttonStyle(.borderedProminent)
                    }
                    .padding()
                }
            }
            .navigationTitle("Flight Chat")
            .alert(item: Binding(
                get: { peers.pendingInvite.map { InviteBox(name: $0.peer.displayName) } },
                set: { _ in }
            )) { box in
                Alert(
                    title: Text("\(box.name) wants to connect"),
                    primaryButton: .default(Text("Accept")) { peers.answerInvite(true) },
                    secondaryButton: .cancel(Text("Decline")) { peers.answerInvite(false) }
                )
            }
        }
    }

    private func sendDraft() {
        peers.send(draft)
        draft = ""
    }
}

struct InviteBox: Identifiable {
    let name: String
    var id: String { name }
}
