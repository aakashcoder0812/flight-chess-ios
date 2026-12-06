import Foundation

enum PieceColor: String, Codable { case white, black
    var opposite: PieceColor { self == .white ? .black : .white }
}

enum PieceKind: String, Codable { case king, queen, rook, bishop, knight, pawn }

struct Piece: Equatable, Codable {
    let kind: PieceKind
    let color: PieceColor

    var symbol: String {
        switch (color, kind) {
        case (.white, .king): return "♔"
        case (.white, .queen): return "♕"
        case (.white, .rook): return "♖"
        case (.white, .bishop): return "♗"
        case (.white, .knight): return "♘"
        case (.white, .pawn): return "♙"
        case (.black, .king): return "♚"
        case (.black, .queen): return "♛"
        case (.black, .rook): return "♜"
        case (.black, .bishop): return "♝"
        case (.black, .knight): return "♞"
        case (.black, .pawn): return "♟︎"
        }
    }
}

/// Square index 0...63, a1 = 0, h1 = 7, a8 = 56.
struct Move: Equatable, Codable, Hashable {
    let from: Int
    let to: Int
    var promotion: PieceKind? = nil
}

enum GameResult: Equatable {
    case ongoing
    case checkmate(winner: PieceColor)
    case stalemate
    case drawFiftyMove
    case drawRepetition
    case drawMaterial
    case resigned(winner: PieceColor)
    case agreedDraw

    var text: String {
        switch self {
        case .ongoing: return ""
        case .checkmate(let w): return "Checkmate — \(w == .white ? "White" : "Black") wins"
        case .stalemate: return "Stalemate — draw"
        case .drawFiftyMove: return "Draw (50-move rule)"
        case .drawRepetition: return "Draw (threefold repetition)"
        case .drawMaterial: return "Draw (insufficient material)"
        case .resigned(let w): return "\(w == .white ? "Black" : "White") resigned — \(w == .white ? "White" : "Black") wins"
        case .agreedDraw: return "Draw agreed"
        }
    }
}

struct Board {
    var squares: [Piece?] = Array(repeating: nil, count: 64)
    var turn: PieceColor = .white
    // castling rights
    var wK = true, wQ = true, bK = true, bQ = true
    var enPassant: Int? = nil
    var halfmoveClock = 0

    static func file(_ s: Int) -> Int { s % 8 }
    static func rank(_ s: Int) -> Int { s / 8 }
    static func sq(_ f: Int, _ r: Int) -> Int? { (0..<8).contains(f) && (0..<8).contains(r) ? r * 8 + f : nil }

    static func initial() -> Board {
        var b = Board()
        let back: [PieceKind] = [.rook, .knight, .bishop, .queen, .king, .bishop, .knight, .rook]
        for f in 0..<8 {
            b.squares[f] = Piece(kind: back[f], color: .white)
            b.squares[8 + f] = Piece(kind: .pawn, color: .white)
            b.squares[48 + f] = Piece(kind: .pawn, color: .black)
            b.squares[56 + f] = Piece(kind: back[f], color: .black)
        }
        return b
    }

    /// Position key for repetition detection.
    var key: String {
        var s = squares.map { p -> String in
            guard let p = p else { return "." }
            let c: String
            switch p.kind {
            case .king: c = "k"; case .queen: c = "q"; case .rook: c = "r"
            case .bishop: c = "b"; case .knight: c = "n"; case .pawn: c = "p"
            }
            return p.color == .white ? c.uppercased() : c
        }.joined()
        s += turn == .white ? "w" : "b"
        s += (wK ? "K" : "") + (wQ ? "Q" : "") + (bK ? "k" : "") + (bQ ? "q" : "")
        s += enPassant.map { String($0) } ?? "-"
        return s
    }

    func kingSquare(_ c: PieceColor) -> Int? {
        squares.firstIndex { $0 == Piece(kind: .king, color: c) }
    }

    func isAttacked(_ s: Int, by c: PieceColor) -> Bool {
        let f = Board.file(s), r = Board.rank(s)
        // pawns
        let pr = c == .white ? r - 1 : r + 1
        for df in [-1, 1] {
            if let t = Board.sq(f + df, pr), squares[t] == Piece(kind: .pawn, color: c) { return true }
        }
        // knights
        for (df, dr) in [(1, 2), (2, 1), (-1, 2), (-2, 1), (1, -2), (2, -1), (-1, -2), (-2, -1)] {
            if let t = Board.sq(f + df, r + dr), squares[t] == Piece(kind: .knight, color: c) { return true }
        }
        // king
        for df in -1...1 { for dr in -1...1 where df != 0 || dr != 0 {
            if let t = Board.sq(f + df, r + dr), squares[t] == Piece(kind: .king, color: c) { return true }
        } }
        // sliders
        let straight = [(1, 0), (-1, 0), (0, 1), (0, -1)]
        let diag = [(1, 1), (1, -1), (-1, 1), (-1, -1)]
        for (dirs, kinds) in [(straight, [PieceKind.rook, .queen]), (diag, [PieceKind.bishop, .queen])] {
            for (df, dr) in dirs {
                var ff = f + df, rr = r + dr
                while let t = Board.sq(ff, rr) {
                    if let p = squares[t] {
                        if p.color == c && kinds.contains(p.kind) { return true }
                        break
                    }
                    ff += df; rr += dr
                }
            }
        }
        return false
    }

    func inCheck(_ c: PieceColor) -> Bool {
        guard let k = kingSquare(c) else { return false }
        return isAttacked(k, by: c.opposite)
    }

    func pseudoMoves() -> [Move] {
        var moves: [Move] = []
        let c = turn
        for s in 0..<64 {
            guard let p = squares[s], p.color == c else { continue }
            let f = Board.file(s), r = Board.rank(s)
            func add(_ t: Int) {
                if p.kind == .pawn && (Board.rank(t) == 7 || Board.rank(t) == 0) {
                    for k in [PieceKind.queen, .rook, .bishop, .knight] { moves.append(Move(from: s, to: t, promotion: k)) }
                } else {
                    moves.append(Move(from: s, to: t))
                }
            }
            switch p.kind {
            case .pawn:
                let dir = c == .white ? 1 : -1
                let start = c == .white ? 1 : 6
                if let t = Board.sq(f, r + dir), squares[t] == nil {
                    add(t)
                    if r == start, let t2 = Board.sq(f, r + 2 * dir), squares[t2] == nil { add(t2) }
                }
                for df in [-1, 1] {
                    if let t = Board.sq(f + df, r + dir) {
                        if let q = squares[t], q.color != c { add(t) }
                        else if t == enPassant { add(t) }
                    }
                }
            case .knight:
                for (df, dr) in [(1, 2), (2, 1), (-1, 2), (-2, 1), (1, -2), (2, -1), (-1, -2), (-2, -1)] {
                    if let t = Board.sq(f + df, r + dr), squares[t]?.color != c { add(t) }
                }
            case .king:
                for df in -1...1 { for dr in -1...1 where df != 0 || dr != 0 {
                    if let t = Board.sq(f + df, r + dr), squares[t]?.color != c { add(t) }
                } }
                // castling
                let home = c == .white ? 4 : 60
                if s == home && !isAttacked(home, by: c.opposite) {
                    let kRight = c == .white ? wK : bK
                    let qRight = c == .white ? wQ : bQ
                    if kRight, squares[home + 1] == nil, squares[home + 2] == nil,
                       squares[home + 3] == Piece(kind: .rook, color: c),
                       !isAttacked(home + 1, by: c.opposite), !isAttacked(home + 2, by: c.opposite) {
                        moves.append(Move(from: home, to: home + 2))
                    }
                    if qRight, squares[home - 1] == nil, squares[home - 2] == nil, squares[home - 3] == nil,
                       squares[home - 4] == Piece(kind: .rook, color: c),
                       !isAttacked(home - 1, by: c.opposite), !isAttacked(home - 2, by: c.opposite) {
                        moves.append(Move(from: home, to: home - 2))
                    }
                }
            case .rook, .bishop, .queen:
                var dirs: [(Int, Int)] = []
                if p.kind != .bishop { dirs += [(1, 0), (-1, 0), (0, 1), (0, -1)] }
                if p.kind != .rook { dirs += [(1, 1), (1, -1), (-1, 1), (-1, -1)] }
                for (df, dr) in dirs {
                    var ff = f + df, rr = r + dr
                    while let t = Board.sq(ff, rr) {
                        if let q = squares[t] {
                            if q.color != c { add(t) }
                            break
                        }
                        add(t)
                        ff += df; rr += dr
                    }
                }
            }
        }
        return moves
    }

    func legalMoves() -> [Move] {
        pseudoMoves().filter { m in
            var b = self
            b.apply(m)
            return !b.inCheck(turn)
        }
    }

    mutating func apply(_ m: Move) {
        guard let p = squares[m.from] else { return }
        let captured = squares[m.to]
        var newEP: Int? = nil
        // en passant capture
        if p.kind == .pawn, m.to == enPassant, captured == nil {
            let capSq = p.color == .white ? m.to - 8 : m.to + 8
            squares[capSq] = nil
        }
        if p.kind == .pawn, abs(m.to - m.from) == 16 { newEP = (m.from + m.to) / 2 }
        // castling rook move
        if p.kind == .king, abs(m.to - m.from) == 2 {
            if m.to > m.from { squares[m.from + 1] = squares[m.from + 3]; squares[m.from + 3] = nil }
            else { squares[m.from - 1] = squares[m.from - 4]; squares[m.from - 4] = nil }
        }
        squares[m.to] = m.promotion.map { Piece(kind: $0, color: p.color) } ?? p
        squares[m.from] = nil
        // castling rights
        if p.kind == .king { if p.color == .white { wK = false; wQ = false } else { bK = false; bQ = false } }
        for s in [m.from, m.to] {
            if s == 0 { wQ = false }; if s == 7 { wK = false }
            if s == 56 { bQ = false }; if s == 63 { bK = false }
        }
        halfmoveClock = (p.kind == .pawn || captured != nil) ? 0 : halfmoveClock + 1
        enPassant = newEP
        turn = turn.opposite
    }

    var insufficientMaterial: Bool {
        let pieces = squares.compactMap { $0 }.filter { $0.kind != .king }
        if pieces.isEmpty { return true }
        if pieces.count == 1 && (pieces[0].kind == .bishop || pieces[0].kind == .knight) { return true }
        return false
    }
}

/// Whole game: history of moves so it can be re-synced between phones.
struct ChessGame {
    private(set) var board = Board.initial()
    private(set) var moves: [Move] = []
    private(set) var positions: [String: Int] = [Board.initial().key: 1]
    var endOverride: GameResult? = nil

    mutating func play(_ m: Move) -> Bool {
        guard result == .ongoing, board.legalMoves().contains(m) else { return false }
        board.apply(m)
        moves.append(m)
        positions[board.key, default: 0] += 1
        return true
    }

    static func replay(_ moves: [Move]) -> ChessGame? {
        var g = ChessGame()
        for m in moves { guard g.play(m) else { return nil } }
        return g
    }

    var result: GameResult {
        if let e = endOverride { return e }
        let legal = board.legalMoves()
        if legal.isEmpty { return board.inCheck(board.turn) ? .checkmate(winner: board.turn.opposite) : .stalemate }
        if board.halfmoveClock >= 100 { return .drawFiftyMove }
        if positions.values.contains(where: { $0 >= 3 }) { return .drawRepetition }
        if board.insufficientMaterial { return .drawMaterial }
        return .ongoing
    }
}
