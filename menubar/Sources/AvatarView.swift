import AppKit

enum AgentKind {
    case claude, codex, antigravity, deepseek

    var bodyColor: NSColor {
        switch self {
        case .claude: return NSColor(calibratedRed: 0.85, green: 0.47, blue: 0.34, alpha: 1)
        case .codex: return NSColor(calibratedRed: 0.25, green: 0.55, blue: 0.95, alpha: 1)
        case .antigravity: return NSColor(calibratedRed: 0.58, green: 0.42, blue: 0.98, alpha: 1)
        case .deepseek: return NSColor(calibratedRed: 0.30, green: 0.42, blue: 0.996, alpha: 1)
        }
    }

    /// Rows 0-4 above the head: each agent's own silhouette cue.
    var hat: [(Int, Int, Character)] {
        switch self {
        case .claude: // four-point spark
            return [(5, 1, "B"), (6, 1, "B"), (4, 2, "B"), (5, 2, "B"), (6, 2, "B"), (7, 2, "B"), (5, 3, "B"), (6, 3, "B")]
        case .codex: // antenna
            return [(5, 1, "B"), (6, 1, "B"), (5, 2, "B"), (6, 2, "B"), (5, 3, "D"), (5, 4, "D")]
        case .antigravity: // halo
            return [(4, 1, "Y"), (5, 1, "Y"), (6, 1, "Y"), (7, 1, "Y"), (3, 2, "Y"), (8, 2, "Y"),
                    (4, 3, "Y"), (5, 3, "Y"), (6, 3, "Y"), (7, 3, "Y")]
        case .deepseek: // whale spout
            return [(3, 1, "S"), (8, 1, "S"), (4, 2, "S"), (7, 2, "S"), (5, 3, "S"), (6, 3, "S"), (5, 4, "S"), (6, 4, "S")]
        }
    }

    var floats: Bool { self == .antigravity }
}

/// Builds a 16x16 character grid for one agent; "." is transparent.
enum AgentSprite {
    static let size = 16

    private static let body = [
        "................",
        "................",
        "................",
        "................",
        "................",
        "...DDDDDD.......",
        "..DBBBBBBD......",
        ".DBBBBBBBBD.....",
        ".DBBBBBBBBD.....",
        ".DBBBBBBBBD.....",
        ".DBBBBBBBBD.....",
        ".DBBBBBBBBD.....",
        ".DBBBBBBBBD.....",
        "..DBBBBBBD......",
        "...DDDDDD.......",
        "...D....D.......",
    ]

    static func grid(kind: AgentKind, state: AgentMoodState, frame: Int) -> [[Character]] {
        var g = body.map { Array($0) }
        let ghost = state.mood == .ghost
        if kind.floats || ghost { g[15] = Array(repeating: ".", count: size) }

        func put(_ points: [(Int, Int, Character)], dy: Int = 0) {
            for (x, y, c) in points where y + dy >= 0 && y + dy < size {
                g[y + dy][x] = c
            }
        }

        if !ghost { put(kind.hat) }
        let alt = frame % 2 == 1

        switch state.mood {
        case .energetic, .recharged:
            put([(4, 8, "K"), (4, 9, "K"), (7, 8, "K"), (7, 9, "K"),
                 (4, 11, "K"), (7, 11, "K"), (5, 12, "K"), (6, 12, "K")])
            if state.mood == .recharged {
                put([(13, 4, "Y"), (12, 5, "Y"), (13, 5, "Y"), (12, 6, "Y"), (13, 6, "Y"), (14, 6, "Y"), (13, 7, "Y"), (12, 8, "Y")])
            } else if alt {
                put([(13, 3, "Y"), (12, 4, "Y"), (14, 4, "Y"), (13, 5, "Y")])
            }
        case .busy:
            put([(4, 8, "K"), (4, 9, "K"), (7, 8, "K"), (7, 9, "K"), (5, 12, "K"), (6, 12, "K")])
            put([(11, 6, "S"), (11, 7, "S"), (12, 7, "S")], dy: alt ? 1 : 0)
        case .sleepy:
            put([(3, 9, "K"), (4, 9, "K"), (7, 9, "K"), (8, 9, "K"), (5, 12, "K")])
            put([(11, 2, "Z"), (12, 2, "Z"), (13, 2, "Z"), (14, 2, "Z"), (13, 3, "Z"), (12, 4, "Z"),
                 (11, 5, "Z"), (12, 5, "Z"), (13, 5, "Z"), (14, 5, "Z")],
                dy: alt ? -1 : 0)
        case .coffee:
            put([(4, 8, "D"), (7, 8, "D"), (4, 9, "K"), (7, 9, "K"), (5, 12, "K"), (6, 12, "K")])
            put([(11, 10, "K"), (12, 10, "K"), (13, 10, "K"),
                 (11, 11, "C"), (12, 11, "C"), (13, 11, "C"), (14, 11, "C"),
                 (11, 12, "C"), (12, 12, "C"), (13, 12, "C"), (14, 12, "C"),
                 (11, 13, "C"), (12, 13, "C"), (13, 13, "C")])
            put(alt ? [(12, 8, "G"), (13, 7, "G")] : [(12, 7, "G"), (13, 8, "G")])
        case .exhausted:
            put([(3, 9, "K"), (4, 9, "K"), (7, 9, "K"), (8, 9, "K"),
                 (5, 11, "K"), (6, 11, "K"), (5, 12, "K"), (6, 12, "K"), (11, 7, "S"), (11, 8, "S")])
            if !alt {
                put([(11, 12, "R"), (12, 12, "R"), (13, 12, "R"),
                     (11, 13, "R"), (13, 13, "R"), (14, 13, "R"),
                     (11, 14, "R"), (12, 14, "R"), (13, 14, "R")])
            }
        case .ghost:
            for y in 0..<size {
                for x in 0..<size where g[y][x] == "B" || g[y][x] == "D" { g[y][x] = "Z" }
            }
            put([(4, 8, "K"), (4, 9, "K"), (7, 8, "K"), (7, 9, "K"), (5, 11, "K"), (6, 11, "K")])
        }

        if state.bandage && !ghost { put([(6, 6, "P"), (7, 6, "W"), (8, 6, "P")]) }
        if state.overtime && !ghost { put([(12, 1, "Y"), (13, 1, "Y"), (14, 1, "Y"), (12, 2, "Y"), (13, 2, "K"), (14, 2, "Y"), (12, 3, "Y"), (13, 3, "Y"), (14, 3, "Y")]) }
        if state.mood == .energetic && alt && !kind.floats {
            // Small hop: shift the whole sprite up one pixel.
            g.removeFirst()
            g.append(Array(repeating: ".", count: size))
        }
        return g
    }
}

final class AvatarStripView: NSView {
    struct Agent {
        let kind: AgentKind
        let state: AgentMoodState
    }

    static let gap: CGFloat = 3
    static func preferredWidth(count: Int) -> CGFloat {
        CGFloat(count) * CGFloat(AgentSprite.size) + gap * CGFloat(max(count - 1, 0))
    }

    var agents: [Agent] = []
    var frameIndex = 0
    var onMouseEntered: (() -> Void)?
    var onMouseExited: (() -> Void)?
    private var trackingAreaRef: NSTrackingArea?

    override func updateTrackingAreas() {
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingAreaRef = area
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) { onMouseEntered?() }
    override func mouseExited(with event: NSEvent) { onMouseExited?() }

    override func draw(_ dirtyRect: NSRect) {
        let pixel: CGFloat = 1
        let spriteH = CGFloat(AgentSprite.size) * pixel
        let top = (bounds.height + spriteH) / 2
        for (idx, agent) in agents.enumerated() {
            let originX = CGFloat(idx) * (CGFloat(AgentSprite.size) * pixel + Self.gap)
            let grid = AgentSprite.grid(kind: agent.kind, state: agent.state, frame: frameIndex)
            let alpha: CGFloat = agent.state.mood == .ghost ? 0.55 : 1
            for (row, line) in grid.enumerated() {
                for (col, ch) in line.enumerated() {
                    guard let color = color(for: ch, kind: agent.kind, mood: agent.state.mood) else { continue }
                    color.withAlphaComponent(alpha).setFill()
                    NSRect(x: originX + CGFloat(col) * pixel, y: top - CGFloat(row + 1) * pixel, width: pixel, height: pixel).fill()
                }
            }
        }
    }

    private func color(for ch: Character, kind: AgentKind, mood: AgentMood) -> NSColor? {
        var bodyColor = kind.bodyColor
        if mood == .exhausted {
            bodyColor = bodyColor.blended(withFraction: 0.45, of: .gray) ?? bodyColor
        }
        switch ch {
        case "B": return bodyColor
        case "D": return bodyColor.blended(withFraction: 0.45, of: .black)
        case "K": return NSColor(white: 0.08, alpha: 1)
        case "W": return .white
        case "C": return NSColor(calibratedRed: 0.55, green: 0.33, blue: 0.20, alpha: 1)
        case "S": return NSColor(calibratedRed: 0.40, green: 0.75, blue: 1.0, alpha: 1)
        case "P": return NSColor(calibratedRed: 1.0, green: 0.62, blue: 0.70, alpha: 1)
        case "Y": return NSColor(calibratedRed: 1.0, green: 0.80, blue: 0.15, alpha: 1)
        case "Z", "G": return NSColor(white: 0.62, alpha: 1)
        case "R": return .systemRed
        default: return nil
        }
    }
}
