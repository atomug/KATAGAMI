import CoreGraphics
import Foundation
import SwiftUI

enum PatternGeometry {
    static let pointsPerMillimeter: CGFloat = 72 / 25.4

    static func imageRect(for imageSize: CGSize, in bounds: CGRect) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return bounds }
        let imageRatio = imageSize.width / imageSize.height
        let boundsRatio = bounds.width / max(bounds.height, 1)

        if imageRatio > boundsRatio {
            let width = bounds.width
            let height = width / imageRatio
            return CGRect(x: bounds.minX, y: bounds.midY - height / 2, width: width, height: height)
        } else {
            let height = bounds.height
            let width = height * imageRatio
            return CGRect(x: bounds.midX - width / 2, y: bounds.minY, width: width, height: height)
        }
    }

    static func point(from normalizedPoint: CGPoint, in imageRect: CGRect) -> CGPoint {
        CGPoint(
            x: imageRect.minX + normalizedPoint.x * imageRect.width,
            y: imageRect.minY + normalizedPoint.y * imageRect.height
        )
    }

    static func normalizedPoint(from point: CGPoint, in imageRect: CGRect) -> CGPoint? {
        guard imageRect.contains(point), imageRect.width > 0, imageRect.height > 0 else { return nil }
        return CGPoint(
            x: (point.x - imageRect.minX) / imageRect.width,
            y: (point.y - imageRect.minY) / imageRect.height
        ).clampedToUnit()
    }

    static func path(for normalizedPoints: [CGPoint], in imageRect: CGRect, closed: Bool = true) -> Path {
        var path = Path()
        guard let first = normalizedPoints.first else { return path }
        path.move(to: point(from: first, in: imageRect))
        for point in normalizedPoints.dropFirst() {
            path.addLine(to: self.point(from: point, in: imageRect))
        }
        if closed {
            path.closeSubpath()
        }
        return path
    }

    static func correctedOutlineMM(for document: PatternDocument) -> [CGPoint] {
        correctedPointsMM(document.outline, document: document)
    }

    static func correctedTargetOutlinesMM(for document: PatternDocument) -> [[CGPoint]] {
        document.targets.map { correctedPointsMM($0.corners, document: document) }
    }

    static func correctedTargetOutlinesMMWithIDs(for document: PatternDocument) -> [(targetID: UUID, points: [CGPoint])] {
        document.targets.map { target in
            (target.id, correctedPointsMM(target.corners, document: document))
        }
    }

    static func correctedPointMM(_ point: CGPoint, document: PatternDocument) -> CGPoint {
        guard let homography = Homography(marker: document.marker, markerSizeMM: document.markerSizeMM) else {
            let normalizedPerMM = max(document.marker.averageEdgeLength / max(document.markerSizeMM, 1), 0.0001)
            return CGPoint(x: point.x / normalizedPerMM, y: point.y / normalizedPerMM) * document.scaleFineTune
        }
        return homography.transform(point) * document.scaleFineTune
    }

    static func correctedPointsMM(_ points: [CGPoint], document: PatternDocument) -> [CGPoint] {
        points.map { correctedPointMM($0, document: document) }
    }

    static func bounds(of points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .zero }
        var minX = first.x
        var minY = first.y
        var maxX = first.x
        var maxY = first.y
        for point in points.dropFirst() {
            minX = min(minX, point.x)
            minY = min(minY, point.y)
            maxX = max(maxX, point.x)
            maxY = max(maxY, point.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    static func bounds(of pointGroups: [[CGPoint]]) -> CGRect {
        bounds(of: pointGroups.flatMap { $0 })
    }

    static func cornerMarkers(for points: [CGPoint]) -> [CGPoint] {
        let bounds = bounds(of: points)
        guard bounds.width > 0, bounds.height > 0 else { return points.map { $0.clampedToUnit() } }
        return [
            CGPoint(x: bounds.minX, y: bounds.minY),
            CGPoint(x: bounds.maxX, y: bounds.minY),
            CGPoint(x: bounds.maxX, y: bounds.maxY),
            CGPoint(x: bounds.minX, y: bounds.maxY)
        ].map { $0.clampedToUnit() }
    }

    static func polygonArea(_ points: [CGPoint]) -> CGFloat {
        guard points.count > 2 else { return 0 }
        var area: CGFloat = 0
        for index in points.indices {
            let nextIndex = points.index(after: index) == points.endIndex ? points.startIndex : points.index(after: index)
            area += points[index].x * points[nextIndex].y - points[nextIndex].x * points[index].y
        }
        return abs(area) / 2
    }

    static func radialOffset(points: [CGPoint], amount: CGFloat) -> [CGPoint] {
        guard !points.isEmpty else { return points }
        let center = points.reduce(.zero, +) / CGFloat(points.count)
        return points.map { point in
            let vector = point - center
            let length = max(sqrt(vector.x * vector.x + vector.y * vector.y), 0.001)
            return point + vector / length * amount
        }
    }

    static func sortedClockwise(_ points: [CGPoint]) -> [CGPoint] {
        guard points.count > 2 else { return points }
        let center = points.reduce(.zero, +) / CGFloat(points.count)
        return points.sorted { first, second in
            atan2(first.y - center.y, first.x - center.x) < atan2(second.y - center.y, second.x - center.x)
        }
    }
}

struct PatternLayoutItem: Identifiable {
    var targetID: UUID
    var outline: [CGPoint]
    var sourceBounds: CGRect
    var originMM: CGPoint
    var placedOutline: [CGPoint]
    var placedBounds: CGRect

    var id: UUID { targetID }
}

enum PatternLayoutEngine {
    static let marginMM: CGFloat = 10
    static let spacingMM: CGFloat = 8

    static func items(for document: PatternDocument) -> [PatternLayoutItem] {
        let outlines = PatternGeometry.correctedTargetOutlinesMMWithIDs(for: document)
        var placementMap: [UUID: CGPoint] = [:]
        for placement in normalizedPlacements(for: document) {
            placementMap[placement.targetID] = placement.originMM
        }

        return outlines.compactMap { targetID, outline in
            guard outline.count >= 3 else { return nil }
            let sourceBounds = PatternGeometry.bounds(of: outline)
            let origin = placementMap[targetID] ?? CGPoint(x: marginMM, y: marginMM)
            let placedOutline = outline.map { point in
                CGPoint(
                    x: point.x - sourceBounds.minX + origin.x,
                    y: point.y - sourceBounds.minY + origin.y
                )
            }
            return PatternLayoutItem(
                targetID: targetID,
                outline: outline,
                sourceBounds: sourceBounds,
                originMM: origin,
                placedOutline: placedOutline,
                placedBounds: PatternGeometry.bounds(of: placedOutline)
            )
        }
    }

    static func placedTargetOutlinesMM(for document: PatternDocument) -> [[CGPoint]] {
        items(for: document).map(\.placedOutline)
    }

    static func normalizedPlacements(for document: PatternDocument) -> [PatternPlacement] {
        let validIDs = Set(document.targets.map(\.id))
        let existing = document.targetPlacements.filter { validIDs.contains($0.targetID) }
        let existingIDs = Set(existing.map(\.targetID))
        let missingTargets = document.targets.filter { !existingIDs.contains($0.id) && $0.corners.count >= 3 }
        guard !missingTargets.isEmpty else { return existing }

        var draft = document
        draft.targetPlacements = existing
        let generated = defaultPlacements(for: draft, targets: missingTargets)
        return existing + generated
    }

    static func defaultPlacements(for document: PatternDocument) -> [PatternPlacement] {
        defaultPlacements(for: document, targets: document.targets.filter { $0.corners.count >= 3 })
    }

    private static func defaultPlacements(for document: PatternDocument, targets: [PatternTarget]) -> [PatternPlacement] {
        var placements: [PatternPlacement] = []
        var cursor = CGPoint(x: marginMM, y: marginMM)
        var rowHeight: CGFloat = 0
        let usableWidth = max(document.paperSizeMM.width - marginMM * 2, 1)

        for target in targets {
            let outline = PatternGeometry.correctedPointsMM(target.corners, document: document)
            let bounds = PatternGeometry.bounds(of: outline)
            let width = max(bounds.width, 1)
            let height = max(bounds.height, 1)

            if cursor.x > marginMM, cursor.x + width > marginMM + usableWidth {
                cursor.x = marginMM
                cursor.y += rowHeight + spacingMM
                rowHeight = 0
            }

            placements.append(PatternPlacement(targetID: target.id, originMM: cursor))
            cursor.x += width + spacingMM
            rowHeight = max(rowHeight, height)
        }

        return placements
    }

    static func clampedOrigin(_ origin: CGPoint, itemSize: CGSize, paperSize: CGSize) -> CGPoint {
        CGPoint(
            x: min(max(origin.x, marginMM), max(paperSize.width - marginMM - itemSize.width, marginMM)),
            y: min(max(origin.y, marginMM), max(paperSize.height - marginMM - itemSize.height, marginMM))
        )
    }
}

struct Homography {
    private let values: [CGFloat]

    init?(marker: NormalizedQuad, markerSizeMM: CGFloat) {
        let source = marker.points
        let size = markerSizeMM
        let destination = [
            CGPoint(x: 0, y: 0),
            CGPoint(x: size, y: 0),
            CGPoint(x: size, y: size),
            CGPoint(x: 0, y: size)
        ]
        guard let solved = Self.solve(source: source, destination: destination) else { return nil }
        values = solved
    }

    func transform(_ point: CGPoint) -> CGPoint {
        let x = point.x
        let y = point.y
        let denominator = values[6] * x + values[7] * y + 1
        guard abs(denominator) > 0.000001 else { return .zero }
        return CGPoint(
            x: (values[0] * x + values[1] * y + values[2]) / denominator,
            y: (values[3] * x + values[4] * y + values[5]) / denominator
        )
    }

    private static func solve(source: [CGPoint], destination: [CGPoint]) -> [CGFloat]? {
        guard source.count == 4, destination.count == 4 else { return nil }
        var matrix = Array(repeating: Array(repeating: CGFloat(0), count: 9), count: 8)

        for index in 0..<4 {
            let sourcePoint = source[index]
            let destinationPoint = destination[index]
            let row = index * 2

            matrix[row][0] = sourcePoint.x
            matrix[row][1] = sourcePoint.y
            matrix[row][2] = 1
            matrix[row][6] = -destinationPoint.x * sourcePoint.x
            matrix[row][7] = -destinationPoint.x * sourcePoint.y
            matrix[row][8] = destinationPoint.x

            matrix[row + 1][3] = sourcePoint.x
            matrix[row + 1][4] = sourcePoint.y
            matrix[row + 1][5] = 1
            matrix[row + 1][6] = -destinationPoint.y * sourcePoint.x
            matrix[row + 1][7] = -destinationPoint.y * sourcePoint.y
            matrix[row + 1][8] = destinationPoint.y
        }

        for column in 0..<8 {
            var pivotRow = column
            var pivotValue = abs(matrix[column][column])
            for row in (column + 1)..<8 {
                let value = abs(matrix[row][column])
                if value > pivotValue {
                    pivotValue = value
                    pivotRow = row
                }
            }

            guard pivotValue > 0.0000001 else { return nil }
            if pivotRow != column {
                matrix.swapAt(pivotRow, column)
            }

            let pivot = matrix[column][column]
            for entry in column..<9 {
                matrix[column][entry] /= pivot
            }

            for row in 0..<8 where row != column {
                let factor = matrix[row][column]
                guard factor != 0 else { continue }
                for entry in column..<9 {
                    matrix[row][entry] -= factor * matrix[column][entry]
                }
            }
        }

        return (0..<8).map { matrix[$0][8] }
    }
}

extension CGPoint {
    static func + (left: CGPoint, right: CGPoint) -> CGPoint {
        CGPoint(x: left.x + right.x, y: left.y + right.y)
    }

    static func - (left: CGPoint, right: CGPoint) -> CGPoint {
        CGPoint(x: left.x - right.x, y: left.y - right.y)
    }

    static func * (point: CGPoint, scalar: CGFloat) -> CGPoint {
        CGPoint(x: point.x * scalar, y: point.y * scalar)
    }

    static func / (point: CGPoint, scalar: CGFloat) -> CGPoint {
        CGPoint(x: point.x / scalar, y: point.y / scalar)
    }
}
