import AppKit

enum AgentKind {
    case claude, codex, antigravity, deepseek, outline

    /// Antigravity's body is split into four quadrants matching its card border:
    /// blue top-left, green top-right, yellow bottom-right, red bottom-left.
    func bodyColor(col: Int, row: Int) -> NSColor {
        switch self {
        case .claude: return NSColor(calibratedRed: 0.85, green: 0.47, blue: 0.34, alpha: 1)
        case .codex: return NSColor(calibratedRed: 0.25, green: 0.55, blue: 0.95, alpha: 1)
        case .deepseek: return NSColor(calibratedRed: 0.30, green: 0.42, blue: 0.996, alpha: 1)
        case .outline: return .clear
        case .antigravity:
            let left = col <= 6, top = row <= 7
            switch (top, left) {
            case (true, true): return NSColor(calibratedRed: 0.259, green: 0.522, blue: 0.957, alpha: 1)
            case (true, false): return NSColor(calibratedRed: 0.204, green: 0.659, blue: 0.325, alpha: 1)
            case (false, false): return NSColor(calibratedRed: 0.984, green: 0.737, blue: 0.020, alpha: 1)
            case (false, true): return NSColor(calibratedRed: 0.918, green: 0.263, blue: 0.208, alpha: 1)
            }
        }
    }
}

/// Builds a wide 23x14 character grid (big head on the left, large mood prop on the right); "." is transparent.
/// Hats/antennas and feet are omitted so the face and side prop fill nearly the full menu bar height.
enum AgentSprite {
    static let gridWidth = 23
    static let gridHeight = 14

    static func width(forHeight height: CGFloat) -> CGFloat {
        ceil(height * CGFloat(gridWidth) / CGFloat(gridHeight))
    }

    private static let body = [
        ".......................",
        "...DDDDDDDD............",
        "..DBBBBBBBBD...........",
        ".DBBBBBBBBBBD..........",
        "DBBBBBBBBBBBBD.........",
        "DBBBBBBBBBBBBD.........",
        "DBBBBBBBBBBBBD.........",
        "DBBBBBBBBBBBBD.........",
        "DBBBBBBBBBBBBD.........",
        "DBBBBBBBBBBBBD.........",
        "DBBBBBBBBBBBBD.........",
        ".DBBBBBBBBBBD..........",
        "..DBBBBBBBBD...........",
        "...DDDDDDDD............",
    ]

    static func grid(kind: AgentKind, state: AgentMoodState, frame: Int) -> [[Character]] {
        var g = body.map { Array($0) }
        let ghost = state.mood == .ghost
        let alt = frame % 2 == 1

        func stamp(_ lines: [String], x ox: Int, y oy: Int) {
            for (dy, line) in lines.enumerated() {
                let y = oy + dy
                guard y >= 0 && y < gridHeight else { continue }
                for (dx, ch) in line.enumerated() where ch != "." {
                    let x = ox + dx
                    guard x >= 0 && x < gridWidth else { continue }
                    g[y][x] = ch
                }
            }
        }

        switch state.mood {
        case .energetic:
            // Joyful ^ ^ eyes + wide white-toothed grin + chunky gold 5-point star.
            stamp([
                ".KK....KK.",
                "K..K..K..K",
                "..........",
                ".KKKKKKKK.",
                "..KWWWWK..",
                "...KKKK...",
            ], x: 2, y: 5)
            stamp(alt ? [
                "...OO...",
                "..OYYO..",
                "OOOYYOOO",
                "OYYYYYYO",
                ".OYYYYO.",
                ".OYYYYO.",
                "OYYOOYYO",
                "OO....OO",
            ] : [
                "...OO...",
                "..OYYO..",
                "OOOYYOOO",
                "OYYWYYYO",
                ".OYYYYO.",
                ".OYYYYO.",
                "OYYOOYYO",
                "OO....OO",
            ], x: 15, y: 3)
        case .recharged:
            // Bright gleaming eyes + smile + 100% full green charging battery.
            stamp([
                ".KK....KK.",
                ".KW....KW.",
                ".KK....KK.",
                "..........",
                "..K....K..",
                "...KKKK...",
            ], x: 2, y: 5)
            let gFill = alt ? "M" : "E"
            let bolt = alt ? "Y" : "W"
            stamp([
                "..KKK...",
                "KKKKKKK.",
                "K\(gFill)\(gFill)\(gFill)\(gFill)\(bolt)K.",
                "K\(gFill)\(gFill)\(gFill)\(bolt)\(bolt)K.",
                "K\(gFill)\(gFill)\(bolt)\(bolt)\(bolt)K.",
                "K\(bolt)\(bolt)\(bolt)\(bolt)\(bolt)K.",
                "K\(bolt)\(bolt)\(bolt)\(gFill)\(gFill)K.",
                "K\(bolt)\(bolt)\(gFill)\(gFill)\(gFill)K.",
                "K\(bolt)\(gFill)\(gFill)\(gFill)\(gFill)K.",
                "K\(gFill)\(gFill)\(gFill)\(gFill)\(gFill)K.",
                "KKKKKKK.",
            ], x: 15, y: 2)
        case .busy:
            // Black-rimmed coder glasses looking at a live coding laptop.
            stamp([
                ".KKKK..KKKK.",
                "KKWWKKKKWWKK",
                ".KWKK..KWKK.",
                ".KKKK..KKKK.",
                "............",
                "....KKKK....",
            ], x: 1, y: 5)
            stamp(alt ? [
                ".KKKKKK.",
                "KNNNNNNK",
                "KNEEENNK",
                "KNSSTTNK",
                "KNEEEENK",
                "KNNNNNNK",
                ".KKKKKK.",
                "KKKKKKKK",
                "KLLLLLLK",
                "KKKKKKKK",
            ] : [
                ".KKKKKK.",
                "KNNNNNNK",
                "KNSSTNNK",
                "KNEEEENK",
                "KNSSNNNK",
                "KNNNNNNK",
                ".KKKKKK.",
                "KKKKKKKK",
                "KLLLLLLK",
                "KKKKKKKK",
            ], x: 15, y: 2)
        case .sleepy:
            stamp([
                "KKKK..KKKK",
                "..........",
                "....KK....",
                "....KK....",
            ], x: 2, y: 7)
            stamp([
                "..IIIIII",
                "......II",
                ".....II.",
                "....II..",
                "...II...",
                "..IIIIII",
                "........",
                "IIII....",
                "..II....",
                ".II.....",
                "IIII....",
            ], x: 15, y: alt ? 0 : 1)
        case .coffee:
            stamp([
                "KKKK..KKKK",
                ".KK....KK.",
                "..........",
                "..........",
                "...KKKK...",
            ], x: 2, y: 6)
            stamp(alt ? [
                ".G..G...",
                "..G..G..",
                ".G..G...",
            ] : [
                "..G..G..",
                ".G..G...",
                "..G..G..",
            ], x: 15, y: 1)
            stamp([
                "KKKKKK..",
                "KCCCCK..",
                "KCCCCKKK",
                "KCLCCK.K",
                "KCLCCK.K",
                "KCCCCKKK",
                "KCCCCK..",
                ".KKKK...",
            ], x: 15, y: 5)
        case .exhausted:
            stamp([
                "K.K....K.K",
                ".K......K.",
                "K.K....K.K",
                "..........",
                "...KKKK...",
                "..K....K..",
            ], x: 2, y: 5)
            let fill = alt ? "WWWWW" : "RRRRR"
            if state.overtime {
                stamp([
                    "..KKK...",
                    "KKKKKKK.",
                    "KWWWWWK.",
                    "KWWWWWK.",
                    "KWWWWWK.",
                    "K\(fill)K.",
                    "K\(fill)K.",
                    "KKKKKKK.",
                ], x: 15, y: 6)
            } else {
                stamp([
                    "..KKK...",
                    "KKKKKKK.",
                    "KWWWWWK.",
                    "KWWWWWK.",
                    "KWWWWWK.",
                    "KWWWWWK.",
                    "KWWWWWK.",
                    "K\(fill)K.",
                    "K\(fill)K.",
                    "K\(fill)K.",
                    "KKKKKKK.",
                ], x: 15, y: 2)
            }
        case .depleted:
            // Slumped asleep: heavy closed eyes and a flat mouth, next to an empty, unplugged battery.
            stamp([
                "..........",
                "KKK....KKK",
                "..........",
                "..........",
                "...KKKK...",
            ], x: 2, y: 6)
            let edge = alt ? "R" : "K"
            if state.overtime {
                stamp([
                    "\(edge)\(edge)\(edge)\(edge)\(edge)\(edge)\(edge).",
                    "\(edge)WWWWW\(edge).",
                    "\(edge)WWWWW\(edge).",
                    "\(edge)WWWWW\(edge).",
                    "\(edge)\(edge)\(edge)\(edge)\(edge)\(edge)\(edge).",
                ], x: 15, y: 6)
            } else {
                stamp([
                    "..\(edge)\(edge)\(edge)...",
                    "\(edge)\(edge)\(edge)\(edge)\(edge)\(edge)\(edge).",
                    "\(edge)WWWWW\(edge).",
                    "\(edge)WWWWW\(edge).",
                    "\(edge)WWWWW\(edge).",
                    "\(edge)WWWWW\(edge).",
                    "\(edge)\(edge)\(edge)\(edge)\(edge)\(edge)\(edge).",
                    "........",
                    "K.K.....",
                    "KKK.....",
                    ".K......",
                ], x: 15, y: 0)
            }
        case .ghost:
            for y in 0..<gridHeight {
                for x in 0..<gridWidth {
                    if kind == .outline {
                        if g[y][x] == "D" { g[y][x] = "Z" }
                    } else if g[y][x] == "B" || g[y][x] == "D" {
                        g[y][x] = "Z"
                    }
                }
            }
            stamp([
                ".KK....KK.",
                ".KK....KK.",
                ".KK....KK.",
                "..........",
                "...KKKK...",
                "...K..K...",
                "...KKKK...",
            ], x: 2, y: 5)
            stamp([
                ".KKKK.",
                "KK..KK",
                "....KK",
                "...KK.",
                "..KK..",
                "..KK..",
                "......",
                "..KK..",
                "..KK..",
            ], x: 16, y: 2)
        }

        if state.bandage && !ghost {
            stamp([
                "PPWWPP",
                "PPWWPP",
            ], x: 5, y: 2)
        }
        if state.overtime && !ghost {
            stamp([
                ".KKKKK.",
                "KYYKYYK",
                "KYYKYYK",
                "KYYYYYK",
                "KYYKYYK",
                ".KKKKK.",
            ], x: 15, y: 0)
        }
        if state.mood == .energetic && alt {
            // Small hop: shift the whole sprite up one pixel.
            g.removeFirst()
            g.append(Array(repeating: ".", count: gridWidth))
        }
        return g
    }
}

struct AgentAvatar {
    let kind: AgentKind
    let state: AgentMoodState
}

extension AgentSprite {
    /// Columns `0..<faceColumns` hold the face; the mood prop fills the remaining columns.
    static let faceColumns = 14
    static var propColumnCount: Int { gridWidth - faceColumns }

    /// Tight bounding box of non-transparent prop cells (`col >= faceColumns`), or nil if empty.
    static func propBounds(_ grid: [[Character]]) -> (minCol: Int, maxCol: Int, minRow: Int, maxRow: Int)? {
        var minCol = Int.max, maxCol = -1
        var minRow = Int.max, maxRow = -1
        for (row, line) in grid.enumerated() {
            for col in faceColumns..<gridWidth where line[col] != "." {
                minCol = min(minCol, col)
                maxCol = max(maxCol, col)
                minRow = min(minRow, row)
                maxRow = max(maxRow, row)
            }
        }
        guard maxRow >= 0 else { return nil }
        return (minCol, maxCol, minRow, maxRow)
    }

    /// Menu bar drawing: the face (when `faceRect` is set) fills `faceRect`; the mood prop is fitted
    /// to its tight pixel bounds so it fills `propRect` (centered, square pixels, full height).
    static func drawParts(_ avatar: AgentAvatar, frame: Int, faceRect: NSRect?, propRect: NSRect, view: NSView) {
        let grid = grid(kind: avatar.kind, state: avatar.state, frame: frame)
        let alpha: CGFloat = avatar.state.mood == .ghost ? 0.55 : 1
        let bounds = propBounds(grid)
        let propMetrics: (minCol: Int, minRow: Int, pixel: CGFloat, originX: CGFloat, topY: CGFloat)? = bounds.map { b in
            let cols = CGFloat(b.maxCol - b.minCol + 1)
            let rows = CGFloat(b.maxRow - b.minRow + 1)
            let p = min(propRect.height / rows, propRect.width / cols)
            let drawnW = cols * p
            let drawnH = rows * p
            return (b.minCol, b.minRow, p, propRect.midX - drawnW / 2, propRect.midY + drawnH / 2)
        }
        for (row, line) in grid.enumerated() {
            for (col, ch) in line.enumerated() {
                let cell: NSRect
                if col < faceColumns {
                    guard let faceRect else { continue }
                    let size = faceRect.width / CGFloat(faceColumns)
                    cell = NSRect(x: faceRect.minX + CGFloat(col) * size, y: faceRect.maxY - CGFloat(row + 1) * size, width: size, height: size)
                } else {
                    guard let m = propMetrics else { continue }
                    cell = NSRect(
                        x: m.originX + CGFloat(col - m.minCol) * m.pixel,
                        y: m.topY - CGFloat(row - m.minRow + 1) * m.pixel,
                        width: m.pixel,
                        height: m.pixel
                    )
                }
                guard let color = color(for: ch, kind: avatar.kind, mood: avatar.state.mood, col: col, row: row) else { continue }
                color.withAlphaComponent(alpha).setFill()
                view.backingAlignedRect(cell, options: .alignAllEdgesNearest).fill()
            }
        }
    }

    /// Draws the sprite filling `rect`'s height with square grid pixels, snapped to device pixels.
    static func draw(_ avatar: AgentAvatar, frame: Int, in rect: NSRect, view: NSView) {
        let pixel = rect.height / CGFloat(gridHeight)
        let grid = grid(kind: avatar.kind, state: avatar.state, frame: frame)
        let alpha: CGFloat = avatar.state.mood == .ghost ? 0.55 : 1
        for (row, line) in grid.enumerated() {
            for (col, ch) in line.enumerated() {
                guard let color = color(for: ch, kind: avatar.kind, mood: avatar.state.mood, col: col, row: row) else { continue }
                color.withAlphaComponent(alpha).setFill()
                let cell = NSRect(x: rect.minX + CGFloat(col) * pixel, y: rect.maxY - CGFloat(row + 1) * pixel, width: pixel, height: pixel)
                view.backingAlignedRect(cell, options: .alignAllEdgesNearest).fill()
            }
        }
    }

    private static func color(for ch: Character, kind: AgentKind, mood: AgentMood, col: Int, row: Int) -> NSColor? {
        if kind == .outline {
            switch ch {
            case "B": return nil
            case "D": return NSColor(white: 0.08, alpha: 1)
            default: break
            }
        }
        var bodyColor = kind.bodyColor(col: col, row: row)
        if mood == .exhausted {
            bodyColor = bodyColor.blended(withFraction: 0.45, of: .gray) ?? bodyColor
        } else if mood == .depleted {
            bodyColor = bodyColor.blended(withFraction: 0.6, of: .gray) ?? bodyColor
        }
        switch ch {
        case "B": return bodyColor
        case "D": return bodyColor.blended(withFraction: 0.45, of: .black)
        case "K": return NSColor(white: 0.08, alpha: 1)
        case "W": return .white
        case "C": return NSColor(calibratedRed: 0.52, green: 0.28, blue: 0.14, alpha: 1)
        case "L": return NSColor(calibratedRed: 0.95, green: 0.86, blue: 0.72, alpha: 1)
        case "E": return NSColor(calibratedRed: 0.10, green: 0.72, blue: 0.28, alpha: 1)
        case "M": return NSColor(calibratedRed: 0.22, green: 0.88, blue: 0.36, alpha: 1)
        case "N": return NSColor(calibratedRed: 0.10, green: 0.14, blue: 0.24, alpha: 1)
        case "S": return NSColor(calibratedRed: 0.35, green: 0.78, blue: 1.0, alpha: 1)
        case "T": return NSColor(calibratedRed: 0.08, green: 0.45, blue: 0.85, alpha: 1)
        case "I": return NSColor(calibratedRed: 0.28, green: 0.34, blue: 0.58, alpha: 1)
        case "P": return NSColor(calibratedRed: 1.0, green: 0.50, blue: 0.62, alpha: 1)
        case "Y": return NSColor(calibratedRed: 1.0, green: 0.84, blue: 0.12, alpha: 1)
        case "O": return NSColor(calibratedRed: 0.85, green: 0.48, blue: 0.0, alpha: 1)
        case "G": return NSColor(white: 0.42, alpha: 1)
        case "Z": return NSColor(white: 0.58, alpha: 1)
        case "R": return .systemRed
        default: return nil
        }
    }
}

/// Renders one pixel-art avatar inside a white pill for the hover mood-legend tooltip.
final class AgentSpritePreviewView: NSView {
    private let avatar: AgentAvatar
    private let frameIndex: Int

    init(state: AgentMoodState, kind: AgentKind = .outline, frameIndex: Int = 0, spriteHeight: CGFloat = 20) {
        self.avatar = AgentAvatar(kind: kind, state: state)
        self.frameIndex = frameIndex
        let spriteW = AgentSprite.width(forHeight: spriteHeight)
        super.init(frame: NSRect(x: 0, y: 0, width: spriteW + 6, height: spriteHeight + 4))
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        let card = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
        NSColor.white.setFill()
        card.fill()
        NSColor(white: 0.82, alpha: 1).setStroke()
        card.lineWidth = 1
        card.stroke()

        let spriteH = bounds.height - 4
        let spriteW = AgentSprite.width(forHeight: spriteH)
        let spriteRect = NSRect(
            x: (bounds.width - spriteW) / 2,
            y: (bounds.height - spriteH) / 2,
            width: spriteW,
            height: spriteH
        )
        AgentSprite.draw(avatar, frame: frameIndex, in: spriteRect, view: self)
    }
}
