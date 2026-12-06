import Foundation
import MultipeerConnectivity
import UIKit

struct ChatMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let fromMe: Bool
    let sender: String
}

/// Finds nearby iPhones running this app (Bluetooth / peer-to-peer Wi-Fi, no internet)
/// and exchanges text messages with the connected one.
final class PeerManager: NSObject, ObservableObject {
    static let serviceType = "fltchat" // must match NSBonjourServices in Info.plist

    @Published var nearby: [MCPeerID] = []
    @Published var connected: [MCPeerID] = []
    @Published var messages: [ChatMessage] = []
    @Published var status: String = "Idle"
    @Published var pendingInvite: (peer: MCPeerID, reply: (Bool, MCSession?) -> Void)?

    let myPeer: MCPeerID
    private let session: MCSession
    private let advertiser: MCNearbyServiceAdvertiser
    private let browser: MCNearbyServiceBrowser

    override init() {
        let name = UserDefaults.standard.string(forKey: "displayName") ?? UIDevice.current.name
        myPeer = MCPeerID(displayName: String(name.prefix(60)))
        session = MCSession(peer: myPeer, securityIdentity: nil, encryptionPreference: .required)
        advertiser = MCNearbyServiceAdvertiser(peer: myPeer, discoveryInfo: nil, serviceType: Self.serviceType)
        browser = MCNearbyServiceBrowser(peer: myPeer, serviceType: Self.serviceType)
        super.init()
        session.delegate = self
        advertiser.delegate = self
        browser.delegate = self
    }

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

    func send(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !session.connectedPeers.isEmpty else { return }
        do {
            try session.send(Data(trimmed.utf8), toPeers: session.connectedPeers, with: .reliable)
            messages.append(ChatMessage(text: trimmed, fromMe: true, sender: myPeer.displayName))
        } catch {
            status = "Send failed: \(error.localizedDescription)"
        }
    }
}

extension PeerManager: MCSessionDelegate {
    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        DispatchQueue.main.async {
            self.connected = session.connectedPeers
            switch state {
            case .connected: self.status = "Connected to \(peerID.displayName)"
            case .connecting: self.status = "Connecting to \(peerID.displayName)…"
            case .notConnected: self.status = "Disconnected from \(peerID.displayName)"
            @unknown default: break
            }
        }
    }

    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        let text = String(decoding: data, as: UTF8.self)
        DispatchQueue.main.async {
            self.messages.append(ChatMessage(text: text, fromMe: false, sender: peerID.displayName))
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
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
