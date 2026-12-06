import Foundation
import CoreGraphics

enum SplitDirection: String, Codable, Sendable {
    case horizontal // left | right
    case vertical   // top / bottom
}

enum NavigationDirection: String, Codable, Sendable {
    case left, right, up, down
}

enum PaneDropZone: String, Codable, Equatable, Sendable {
    case center, left, right, top, bottom
}

struct PaneLayoutFrame: Equatable, Identifiable, Sendable {
    var id: UUID { paneID }
    let paneID: UUID
    let rect: CGRect
}

struct SplitDividerLayout: Equatable, Identifiable, Sendable {
    let id: UUID
    let direction: SplitDirection
    let splitBounds: CGRect
    let dividerFrame: CGRect
}

indirect enum SplitNode: Identifiable, Equatable, Codable, Sendable {
    case leaf(paneID: UUID)
    case split(id: UUID, direction: SplitDirection, ratio: CGFloat, first: SplitNode, second: SplitNode)

    private enum CodingKeys: String, CodingKey {
        case type, paneID, id, direction, ratio, first, second
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)
        switch type {
        case "leaf":
            let paneID = try container.decode(UUID.self, forKey: .paneID)
            self = .leaf(paneID: paneID)
        case "split":
            let id = try container.decode(UUID.self, forKey: .id)
            let direction = try container.decode(SplitDirection.self, forKey: .direction)
            let ratio = try container.decode(CGFloat.self, forKey: .ratio)
            let first = try container.decode(SplitNode.self, forKey: .first)
            let second = try container.decode(SplitNode.self, forKey: .second)
            self = .split(id: id, direction: direction, ratio: ratio, first: first, second: second)
        default:
            throw DecodingError.dataCorruptedError(forKey: .type, in: container, debugDescription: "Unknown SplitNode type: \(type)")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .leaf(let paneID):
            try container.encode("leaf", forKey: .type)
            try container.encode(paneID, forKey: .paneID)
        case .split(let id, let direction, let ratio, let first, let second):
            try container.encode("split", forKey: .type)
            try container.encode(id, forKey: .id)
            try container.encode(direction, forKey: .direction)
            try container.encode(ratio, forKey: .ratio)
            try container.encode(first, forKey: .first)
            try container.encode(second, forKey: .second)
        }
    }

    var id: UUID {
        switch self {
        case .leaf(let paneID): return paneID
        case .split(let id, _, _, _, _): return id
        }
    }

    var allPaneIDs: [UUID] {
        switch self {
        case .leaf(let paneID):
            return [paneID]
        case .split(_, _, _, let first, let second):
            return first.allPaneIDs + second.allPaneIDs
        }
    }

    func contains(paneID: UUID) -> Bool {
        switch self {
        case .leaf(let id):
            return id == paneID
        case .split(_, _, _, let first, let second):
            return first.contains(paneID: paneID) || second.contains(paneID: paneID)
        }
    }

    func splitting(
        targetPaneID: UUID,
        newPaneID: UUID,
        direction: SplitDirection,
        insertFirst: Bool = false
    ) -> SplitNode {
        switch self {
        case .leaf(let id):
            if id == targetPaneID {
                return .split(
                    id: UUID(),
                    direction: direction,
                    ratio: 0.5,
                    first: insertFirst ? .leaf(paneID: newPaneID) : .leaf(paneID: id),
                    second: insertFirst ? .leaf(paneID: id) : .leaf(paneID: newPaneID)
                )
            }
            return self
        case .split(let id, let dir, let ratio, let first, let second):
            return .split(
                id: id,
                direction: dir,
                ratio: ratio,
                first: first.splitting(targetPaneID: targetPaneID, newPaneID: newPaneID, direction: direction, insertFirst: insertFirst),
                second: second.splitting(targetPaneID: targetPaneID, newPaneID: newPaneID, direction: direction, insertFirst: insertFirst)
            )
        }
    }

    func removing(targetPaneID: UUID) -> SplitNode? {
        switch self {
        case .leaf(let id):
            return id == targetPaneID ? nil : self
        case .split(let id, let dir, let ratio, let first, let second):
            let newFirst = first.removing(targetPaneID: targetPaneID)
            let newSecond = second.removing(targetPaneID: targetPaneID)
            switch (newFirst, newSecond) {
            case (nil, nil):
                return nil
            case (let remaining?, nil):
                return remaining
            case (nil, let remaining?):
                return remaining
            case (let f?, let s?):
                return .split(id: id, direction: dir, ratio: ratio, first: f, second: s)
            }
        }
    }

    func updatingRatio(splitID: UUID, ratio: CGFloat) -> SplitNode {
        let clamped = min(max(ratio, 0.12), 0.88)
        switch self {
        case .leaf:
            return self
        case .split(let id, let dir, let currentRatio, let first, let second):
            return .split(
                id: id,
                direction: dir,
                ratio: id == splitID ? clamped : currentRatio,
                first: first.updatingRatio(splitID: splitID, ratio: clamped),
                second: second.updatingRatio(splitID: splitID, ratio: clamped)
            )
        }
    }

    /// Nudge the nearest ancestor split matching `axis` that contains `paneID`
    func nudgingRatio(containing paneID: UUID, axis: SplitDirection, delta: CGFloat) -> SplitNode {
        switch self {
        case .leaf:
            return self
        case .split(let id, let dir, let ratio, let first, let second):
            let inFirst = first.contains(paneID: paneID)
            let inSecond = second.contains(paneID: paneID)
            guard inFirst || inSecond else { return self }

            // First try deeper split matching the axis
            let updatedFirst = first.nudgingRatio(containing: paneID, axis: axis, delta: delta)
            if updatedFirst != first {
                return .split(id: id, direction: dir, ratio: ratio, first: updatedFirst, second: second)
            }
            let updatedSecond = second.nudgingRatio(containing: paneID, axis: axis, delta: delta)
            if updatedSecond != second {
                return .split(id: id, direction: dir, ratio: ratio, first: first, second: updatedSecond)
            }

            if dir == axis {
                let clamped = min(max(ratio + delta, 0.12), 0.88)
                return .split(id: id, direction: dir, ratio: clamped, first: first, second: second)
            }
            return self
        }
    }

    func equalizingRatios() -> SplitNode {
        switch self {
        case .leaf:
            return self
        case .split(let id, let dir, _, let first, let second):
            return .split(
                id: id,
                direction: dir,
                ratio: 0.5,
                first: first.equalizingRatios(),
                second: second.equalizingRatios()
            )
        }
    }

    func computeLayout(in rect: CGRect) -> (panes: [PaneLayoutFrame], dividers: [SplitDividerLayout]) {
        switch self {
        case .leaf(let paneID):
            return ([PaneLayoutFrame(paneID: paneID, rect: rect)], [])
        case .split(let splitID, let direction, let ratio, let first, let second):
            let dividerThickness: CGFloat = 1
            if direction == .horizontal {
                let usable = max(rect.width - dividerThickness, 2)
                let firstW = floor(usable * ratio)
                let secondW = max(usable - firstW, 1)
                let firstRect = CGRect(x: rect.minX, y: rect.minY, width: firstW, height: rect.height)
                let divRect = CGRect(x: rect.minX + firstW, y: rect.minY, width: dividerThickness, height: rect.height)
                let secondRect = CGRect(x: rect.minX + firstW + dividerThickness, y: rect.minY, width: secondW, height: rect.height)
                let left = first.computeLayout(in: firstRect)
                let right = second.computeLayout(in: secondRect)
                return (
                    left.panes + right.panes,
                    left.dividers + right.dividers + [
                        SplitDividerLayout(id: splitID, direction: .horizontal, splitBounds: rect, dividerFrame: divRect)
                    ]
                )
            } else {
                let usable = max(rect.height - dividerThickness, 2)
                let firstH = floor(usable * ratio)
                let secondH = max(usable - firstH, 1)
                let firstRect = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: firstH)
                let divRect = CGRect(x: rect.minX, y: rect.minY + firstH, width: rect.width, height: dividerThickness)
                let secondRect = CGRect(x: rect.minX, y: rect.minY + firstH + dividerThickness, width: rect.width, height: secondH)
                let top = first.computeLayout(in: firstRect)
                let bottom = second.computeLayout(in: secondRect)
                return (
                    top.panes + bottom.panes,
                    top.dividers + bottom.dividers + [
                        SplitDividerLayout(id: splitID, direction: .vertical, splitBounds: rect, dividerFrame: divRect)
                    ]
                )
            }
        }
    }

    /// Directional neighbor lookup across the binary split tree
    func neighbor(of paneID: UUID, direction: NavigationDirection) -> UUID? {
        let targetAxis: SplitDirection = (direction == .left || direction == .right) ? .horizontal : .vertical
        let moveForward = (direction == .right || direction == .down)
        return findNeighbor(of: paneID, axis: targetAxis, forward: moveForward)
    }

    private func findNeighbor(of paneID: UUID, axis: SplitDirection, forward: Bool) -> UUID? {
        switch self {
        case .leaf:
            return nil
        case .split(_, let dir, _, let first, let second):
            if first.contains(paneID: paneID) {
                if let inner = first.findNeighbor(of: paneID, axis: axis, forward: forward) {
                    return inner
                }
                if dir == axis && forward {
                    return second.allPaneIDs.first
                }
            } else if second.contains(paneID: paneID) {
                if let inner = second.findNeighbor(of: paneID, axis: axis, forward: forward) {
                    return inner
                }
                if dir == axis && !forward {
                    return first.allPaneIDs.last
                }
            }
            return nil
        }
    }
}
