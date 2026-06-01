import CoreGraphics
import Foundation
import UIKit

struct PatternDocument: Identifiable {
    let id = UUID()
    var title: String
    var image: UIImage
    var marker: NormalizedQuad
    var targets: [PatternTarget]
    var historyID: UUID?
    var markerSizeMM: CGFloat = 100
    var seamAllowanceMM: CGFloat = 10
    var scaleFineTune: CGFloat = 1
    var paperSizeMM: CGSize = PatternPaperPreset.a4.sizeMM
    var targetPlacements: [PatternPlacement] = []
    var elements: [PatternElement] = []

    var imageAspectRatio: CGFloat {
        guard image.size.height > 0 else { return 1 }
        return image.size.width / image.size.height
    }

    var outline: [CGPoint] {
        get { targets.first?.corners ?? [] }
        set {
            if targets.isEmpty {
                targets = [PatternTarget(corners: newValue)]
            } else {
                targets[0].corners = newValue
            }
        }
    }

    init(
        title: String,
        image: UIImage,
        marker: NormalizedQuad,
        outline: [CGPoint]? = nil,
        targets: [PatternTarget]? = nil,
        historyID: UUID? = nil,
        markerSizeMM: CGFloat = 100,
        seamAllowanceMM: CGFloat = 10,
        scaleFineTune: CGFloat = 1,
        paperSizeMM: CGSize = PatternPaperPreset.a4.sizeMM,
        targetPlacements: [PatternPlacement] = [],
        elements: [PatternElement] = []
    ) {
        self.title = title
        self.image = image
        self.marker = marker
        self.targets = Self.normalizedTargets(targets: targets, outline: outline)
        self.historyID = historyID
        self.markerSizeMM = markerSizeMM
        self.seamAllowanceMM = seamAllowanceMM
        self.scaleFineTune = scaleFineTune
        self.paperSizeMM = paperSizeMM
        self.targetPlacements = targetPlacements
        self.elements = elements
    }

    private static func normalizedTargets(targets: [PatternTarget]?, outline: [CGPoint]?) -> [PatternTarget] {
        let usableTargets = (targets ?? []).filter { !$0.corners.isEmpty }
        if !usableTargets.isEmpty { return usableTargets }
        guard let outline, !outline.isEmpty else { return [] }
        return [PatternTarget(corners: outline)]
    }
}

struct PatternDraft {
    var marker: NormalizedQuad
    var targets: [PatternTarget]

    var outline: [CGPoint] {
        targets.first?.corners ?? []
    }
}

struct PatternImportSelection: Identifiable {
    let id = UUID()
    var title: String
    var image: UIImage
    var marker: NormalizedQuad
    var targets: [PatternTarget]
    var markerSizeMM: CGFloat = 100
    var paperSizeMM: CGSize = PatternPaperPreset.a4.sizeMM
    var targetPlacements: [PatternPlacement] = []
}

struct PatternTarget: Identifiable, Equatable, Codable {
    var id: UUID
    var corners: [CGPoint]

    init(id: UUID = UUID(), corners: [CGPoint]) {
        self.id = id
        self.corners = corners.map { $0.clampedToUnit() }
    }
}

struct PatternPlacement: Identifiable, Equatable, Codable {
    var targetID: UUID
    var originMM: CGPoint

    var id: UUID { targetID }
}

enum PatternPaperPreset: String, CaseIterable, Identifiable {
    case a4
    case a3
    case b4
    case letter
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .a4: return "A4"
        case .a3: return "A3"
        case .b4: return "B4"
        case .letter: return "Letter"
        case .custom: return "自由"
        }
    }

    var sizeMM: CGSize {
        switch self {
        case .a4: return CGSize(width: 210, height: 297)
        case .a3: return CGSize(width: 297, height: 420)
        case .b4: return CGSize(width: 257, height: 364)
        case .letter: return CGSize(width: 215.9, height: 279.4)
        case .custom: return CGSize(width: 210, height: 297)
        }
    }

    static func matching(_ size: CGSize) -> PatternPaperPreset {
        let tolerance: CGFloat = 0.5
        return allCases.first { preset in
            guard preset != .custom else { return false }
            return abs(preset.sizeMM.width - size.width) < tolerance
                && abs(preset.sizeMM.height - size.height) < tolerance
        } ?? .custom
    }
}

struct NormalizedQuad: Equatable, Codable {
    var topLeft: CGPoint
    var topRight: CGPoint
    var bottomRight: CGPoint
    var bottomLeft: CGPoint

    var points: [CGPoint] {
        get { [topLeft, topRight, bottomRight, bottomLeft] }
        set {
            guard newValue.count == 4 else { return }
            topLeft = newValue[0]
            topRight = newValue[1]
            bottomRight = newValue[2]
            bottomLeft = newValue[3]
        }
    }

    var averageEdgeLength: CGFloat {
        let distances = [
            topLeft.distance(to: topRight),
            topRight.distance(to: bottomRight),
            bottomRight.distance(to: bottomLeft),
            bottomLeft.distance(to: topLeft)
        ]
        return distances.reduce(0, +) / CGFloat(distances.count)
    }
}

enum EditorMode: String, CaseIterable, Identifiable {
    case marker
    case outline

    var id: String { rawValue }

    var title: String {
        switch self {
        case .marker: return "基準"
        case .outline: return "型紙"
        }
    }

    var symbolName: String {
        switch self {
        case .marker: return "viewfinder"
        case .outline: return "lasso"
        }
    }
}

enum MarkerCorner: Int, CaseIterable, Identifiable {
    case topLeft
    case topRight
    case bottomRight
    case bottomLeft

    var id: Int { rawValue }
}

enum PatternElement: Identifiable, Equatable, Codable {
    case hole(HoleElement)
    case fold(LineElement)
    case cut(LineElement)
    case notch(NotchElement)

    var id: UUID {
        switch self {
        case .hole(let element): return element.id
        case .fold(let element): return element.id
        case .cut(let element): return element.id
        case .notch(let element): return element.id
        }
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case hole
        case fold
        case cut
        case notch
    }

    private enum ElementType: String, Codable {
        case hole
        case fold
        case cut
        case notch
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(ElementType.self, forKey: .type)
        switch type {
        case .hole:
            self = .hole(try container.decode(HoleElement.self, forKey: .hole))
        case .fold:
            self = .fold(try container.decode(LineElement.self, forKey: .fold))
        case .cut:
            self = .cut(try container.decode(LineElement.self, forKey: .cut))
        case .notch:
            self = .notch(try container.decode(NotchElement.self, forKey: .notch))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .hole(let element):
            try container.encode(ElementType.hole, forKey: .type)
            try container.encode(element, forKey: .hole)
        case .fold(let element):
            try container.encode(ElementType.fold, forKey: .type)
            try container.encode(element, forKey: .fold)
        case .cut(let element):
            try container.encode(ElementType.cut, forKey: .type)
            try container.encode(element, forKey: .cut)
        case .notch(let element):
            try container.encode(ElementType.notch, forKey: .type)
            try container.encode(element, forKey: .notch)
        }
    }
}

struct HoleElement: Identifiable, Equatable, Codable {
    var id = UUID()
    var position: CGPoint
    var diameterMM: CGFloat = 4
}

struct LineElement: Identifiable, Equatable, Codable {
    var id = UUID()
    var start: CGPoint
    var end: CGPoint
}

struct NotchElement: Identifiable, Equatable, Codable {
    var id = UUID()
    var position: CGPoint
    var depthMM: CGFloat = 5
}

struct ExportedFile: Identifiable {
    let id = UUID()
    let url: URL
}

extension CGPoint {
    func clampedToUnit() -> CGPoint {
        CGPoint(x: min(max(x, 0), 1), y: min(max(y, 0), 1))
    }

    func distance(to other: CGPoint) -> CGFloat {
        let dx = x - other.x
        let dy = y - other.y
        return sqrt(dx * dx + dy * dy)
    }
}
