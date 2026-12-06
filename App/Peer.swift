import Foundation
import MultipeerConnectivity
import UIKit

struct ChatMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let fromMe: Bool
    let sender: String
}

/// What the two phones send to each other.
struct Wire: Codable {
    enum Kind: String, Codable { case chat, newGame, sync, resign, drawOffer, drawAccept, drawDecline }
    var kind: Kind
    var text: String? = nil
    var moves: [Move]? = nil
    /// For newGame/sync: the colour the RECEIVER plays.
    var yourColor: PieceColor? = nil
    /// For resign: colour of the winner.
    var winner: PieceColor? = nil
}

/// Finds nearby iPhones running this app (Bluetooth / peer-to-peer Wi-Fi, no internet),
/// carries chat and the chess game between them.
final class PeerManager: NSObject, ObservableObject {
    static let serviceType = "fltchat" // must match NSBonjourServices in Info.plist

    @Published var nearby: [MCPeerID] = []
    @Published var connected: [MCPeerID] = []
    @Published var messages: [ChatMessage] = []
    @Published var unread = 0
    @Published var status: String = "Idle"
    @Published var pendingInvite: (peer: MCPeerID, reply: (Bool, MCSession?) -> Void)?

    // Game state
    @Published var game = ChessGame()
    @Published var myColor: PieceColor = .white
    @Published var localMode = false        // pass-and-play on one phone
    @Published var drawOffered = false      // the other player offered a draw
    @Published var notice: String? = nil

    let myPeer: MCPeerID
    private let session: MCSession
    private let advertiser: MCNearbyServiceAdvertiser
    private let browser: MCNearbyServiceBrowser

    override init() {
        // iOS 16+ reports just "iPhone" for every device, so add a stable short tag.
        let tagKey = "deviceTag"
        let tag = UserDefaults.standard.string(forKey: tagKey) ?? {
            let t = String(UUID().uuidString.prefix(4))
            UserDefaults.standard.set(t, forKey: tagKey)
            return t
        }()
        let name = "\(UIDevice.current.name)-\(tag)"
        myPeer = MCPeerID(displayName: String(name.prefix(60)))
        session = MCSession(peer: myPeer, securityIdentity: nil, encryptionPreference: .required)
        advertiser = MCNearbyServiceAdvertiser(peer: myPeer, discoveryInfo: nil, serviceType: Self.serviceType)
        browser = MCNearbyServiceBrowser(peer: myPeer, serviceType: Self.serviceType)
        super.init()
        session.delegate = self
        advertiser.delegate = self
        browser.delegate = self
    }

    var isConnected: Bool { !connected.isEmpty }
    var opponentName: String { connected.first?.displayName ?? "Opponent" }

    func start() {
        advertiser.startAdvertisingPeer()
        browser.startBrowsingForPeers()
        status = "Searching for nearby phones…"
    }

    func invite(_ peer: MCPeerID) {
        browser.invitePeer(peer, to: session, withContext: nil, timeout: 30)
        status = "Inviting \(peer.displayName)…"
    }

    func answerInvite(_ accept: Bool) {
        guard let inv = pendingInvite else { return }
        inv.reply(accept, accept ? session : nil)
        pendingInvite = nil
    }

    func disconnect() {
        session.disconnect()
        connected = []
    }

    // MARK: sending

    private func sendWire(_ w: Wire) {
        guard !session.connectedPeers.isEmpty, let data = try? JSONEncoder().encode(w) else { return }
        do {
            try session.send(data, toPeers: session.connectedPeers, with: .reliable)
        } catch {
            status = "Send failed: \(error.localizedDescription)"
        }
    }

    func sendChat(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, isConnected else { return }
        sendWire(Wire(kind: .chat, text: trimmed))
        messages.append(ChatMessage(text: trimmed, fromMe: true, sender: myPeer.displayName))
    }

    // MARK: game actions

    func startLocalGame() {
        localMode = true
        game = ChessGame()
        myColor = .white
    }

    func newOnlineGame() {
        localMode = false
        myColor = Bool.random() ? .white : .black
        game = ChessGame()
        drawOffered = false
        sendWire(Wire(kind: .newGame, moves: [], yourColor: myColor.opposite))
    }

    var canMove: Bool {
        game.result == .ongoing && (localMode || (isConnected && game.board.turn == myColor))
    }

    func play(_ m: Move) {
        guard canMove, game.play(m) else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if !localMode { sendWire(Wire(kind: .sync, moves: game.moves, yourColor: myColor.opposite)) }
    }

    func resign() {
        let winner = localMode ? game.board.turn.opposite : myColor.opposite
        game.endOverride = .resigned(winner: winner)
        if !localMode { sendWire(Wire(kind: .resign, winner: winner)) }
    }

    func offerDraw() {
        guard !localMode else { game.endOverride = .agreedDraw; return }
        sendWire(Wire(kind: .drawOffer))
        notice = "Draw offered"
    }

    func answerDraw(_ accept: Bool) {
        drawOffered = false
        if accept { game.endOverride = .agreedDraw }
        sendWire(Wire(kind: accept ? .drawAccept : .drawDecline))
    }

    // MARK: receiving

    private func handle(_ w: Wire, from peer: MCPeerID) {
        switch w.kind {
        case .chat:
            messages.append(ChatMessage(text: w.text ?? "", fromMe: false, sender: peer.displayName))
            unread += 1
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .newGame:
            localMode = false
            myColor = w.yourColor ?? .black
            game = ChessGame()
            drawOffered = false
            notice = "New game — you are \(myColor == .white ? "White" : "Black")"
        case .sync:
            guard let mv = w.moves else { return }
            // Accept the longer (newer) history; ignore stale ones.
            if mv.count >= game.moves.count, let g = ChessGame.replay(mv) {
                localMode = false
                if let c = w.yourColor { myColor = c }
                let wasEnd = game.endOverride
                game = g
                if mv.count == game.moves.count { game.endOverride = wasEnd }
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
        case .resign:
            game.endOverride = .resigned(winner: w.winner ?? myColor)
        case .drawOffer:
            drawOffered = true
        case .drawAccept:
            game.endOverride = .agreedDraw
            notice = "Draw accepted"
        case .drawDecline:
            notice = "Draw declined"
        }
    }
}

extension PeerManager: MCSessionDelegate {
    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        DispatchQueue.main.async {
            self.connected = session.connectedPeers
            switch state {
            case .connected:
                self.status = "Connected to \(peerID.displayName)"
                // Re-sync a game in progress after a reconnect.
                if !self.game.moves.isEmpty && !self.localMode {
                    self.sendWire(Wire(kind: .sync, moves: self.game.moves, yourColor: self.myColor.opposite))
                }
            case .connecting: self.status = "Connecting to \(peerID.displayName)…"
            case .notConnected: self.status = "Disconnected from \(peerID.displayName)"
            @unknown default: break
            }
        }
    }

    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        guard let w = try? JSONDecoder().decode(Wire.self, from: data) else { return }
        DispatchQueue.main.async { self.handle(w, from: peerID) }
    }

    func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
}

extension PeerManager: MCNearbyServiceAdvertiserDelegate {
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID, withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        DispatchQueue.main.async { self.pendingInvite = (peerID, invitationHandler) }
    }

    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        DispatchQueue.main.async { self.status = "Advertise error: \(error.localizedDescription)" }
    }
}

extension PeerManager: MCNearbyServiceBrowserDelegate {
    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        DispatchQueue.main.async {
            if !self.nearby.contains(peerID) { self.nearby.append(peerID) }
        }
    }

    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        DispatchQueue.main.async { self.nearby.removeAll { $0 == peerID } }
    }

    func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        DispatchQueue.main.async { self.status = "Browse error: \(error.localizedDescription)" }
    }
}
