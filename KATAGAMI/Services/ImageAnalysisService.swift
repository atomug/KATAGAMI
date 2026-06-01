import ImageIO
import UIKit
import Vision

enum ImageAnalysisService {
    static func analyze(image: UIImage) -> PatternDraft {
        guard let cgImage = image.cgImage else {
            return PatternDraft(marker: fallbackMarker, targets: fallbackTargets)
        }

        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        let marker = detectMarker(in: cgImage, orientation: orientation) ?? fallbackMarker
        let detectedTargets = detectTargets(in: cgImage, orientation: orientation, excluding: marker)
        let targets: [PatternTarget]
        if detectedTargets.isEmpty {
            let outline = detectOutline(in: cgImage, orientation: orientation) ?? fallbackOutline
            targets = [PatternTarget(corners: outline)]
        } else {
            targets = detectedTargets
        }

        return PatternDraft(marker: marker, targets: targets)
    }

    static func colorMatchedTarget(in image: UIImage, at point: CGPoint) -> PatternTarget? {
        guard let raster = RasterImage(image: image),
              let region = raster.connectedColorRegion(from: point)
        else { return nil }

        let outline = contourPoints(from: region) ?? boundaryFallbackPoints(from: region)
        guard outline.count >= 3 else { return nil }
        return PatternTarget(corners: cornerPins(from: outline))
    }

    static func tracedTarget(in image: UIImage, along points: [CGPoint]) -> PatternTarget? {
        let trace = points.filter { $0.x >= 0 && $0.x <= 1 && $0.y >= 0 && $0.y <= 1 }
        guard trace.count >= 2,
              let raster = RasterImage(image: image),
              let region = raster.connectedColorRegion(along: trace)
        else { return nil }

        let outline = contourPoints(from: region) ?? boundaryFallbackPoints(from: region)
        guard outline.count >= 3 else { return nil }
        return PatternTarget(corners: cornerPins(from: outline))
    }

    static func colorMatchedMarker(in image: UIImage, at point: CGPoint) -> NormalizedQuad? {
        guard let raster = RasterImage(image: image),
              let region = raster.connectedColorRegion(from: point)
        else {
            return squareMarker(centeredAt: point, side: 0.16)
        }

        let padding: CGFloat = 0.006
        let unitRect = CGRect(x: 0, y: 0, width: 1, height: 1)
        let bounds = region.bounds.insetBy(dx: -padding, dy: -padding).intersection(unitRect)
        guard !bounds.isNull, bounds.width > 0.006, bounds.height > 0.006 else {
            return squareMarker(centeredAt: point, side: 0.16)
        }

        return NormalizedQuad(
            topLeft: CGPoint(x: bounds.minX, y: bounds.minY),
            topRight: CGPoint(x: bounds.maxX, y: bounds.minY),
            bottomRight: CGPoint(x: bounds.maxX, y: bounds.maxY),
            bottomLeft: CGPoint(x: bounds.minX, y: bounds.maxY)
        )
    }

    private static func squareMarker(centeredAt point: CGPoint, side: CGFloat) -> NormalizedQuad {
        let half = side / 2
        let bounds = CGRect(
            x: min(max(point.x - half, 0), max(1 - side, 0)),
            y: min(max(point.y - half, 0), max(1 - side, 0)),
            width: side,
            height: side
        )
        return NormalizedQuad(
            topLeft: CGPoint(x: bounds.minX, y: bounds.minY),
            topRight: CGPoint(x: bounds.maxX, y: bounds.minY),
            bottomRight: CGPoint(x: bounds.maxX, y: bounds.maxY),
            bottomLeft: CGPoint(x: bounds.minX, y: bounds.maxY)
        )
    }

    private static func contourPoints(from region: ColorRegion) -> [CGPoint]? {
        let gray = region.maskBytes()
        guard let provider = CGDataProvider(data: Data(gray) as CFData),
              let maskImage = CGImage(
                width: region.width,
                height: region.height,
                bitsPerComponent: 8,
                bitsPerPixel: 8,
                bytesPerRow: region.width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
              )
        else { return nil }

        let request = VNDetectContoursRequest()
        request.contrastAdjustment = 1
        request.detectsDarkOnLight = false
        request.maximumImageDimension = max(region.width, region.height)

        let handler = VNImageRequestHandler(cgImage: maskImage, orientation: .up)
        try? handler.perform([request])
        guard let observation = request.results?.first else { return nil }

        var bestPoints: [CGPoint] = []
        var bestArea: CGFloat = 0

        for contour in observation.topLevelContours {
            let normalizedPoints = contour.normalizedPoints
            let points = (0..<contour.pointCount).map { index in
                let vector = normalizedPoints[index]
                return CGPoint(x: CGFloat(vector.x), y: 1 - CGFloat(vector.y)).clampedToUnit()
            }
            let area = PatternGeometry.polygonArea(points)
            if area > bestArea, points.count >= 3 {
                bestArea = area
                bestPoints = points
            }
        }

        return bestArea > 0.00001 ? bestPoints : nil
    }

    private static func boundaryFallbackPoints(from region: ColorRegion) -> [CGPoint] {
        var points: [CGPoint] = []
        let mask = region.mask
        for index in mask.indices where mask[index] {
            let x = index % region.width
            let y = index / region.width
            let isBoundary = x == 0 || y == 0 || x == region.width - 1 || y == region.height - 1
                || !mask[index - 1]
                || !mask[index + 1]
                || !mask[index - region.width]
                || !mask[index + region.width]
            if isBoundary {
                points.append(CGPoint(
                    x: (CGFloat(x) + 0.5) / CGFloat(region.width),
                    y: (CGFloat(y) + 0.5) / CGFloat(region.height)
                ))
            }
        }
        return PatternGeometry.sortedClockwise(points)
    }

    private static func detectMarker(in cgImage: CGImage, orientation: CGImagePropertyOrientation) -> NormalizedQuad? {
        let request = VNDetectRectanglesRequest()
        request.maximumObservations = 12
        request.minimumConfidence = 0.35
        request.minimumAspectRatio = 0.78
        request.maximumAspectRatio = 1.22
        request.quadratureTolerance = 20

        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation)
        try? handler.perform([request])

        let candidates = (request.results ?? [])
            .map { NormalizedQuad(observation: $0) }
            .filter { quad in
                let area = PatternGeometry.polygonArea(quad.points)
                return area > 0.002 && area < 0.35
            }

        return candidates.min { first, second in
            let firstScore = abs(first.averageEdgeLength - 0.16)
            let secondScore = abs(second.averageEdgeLength - 0.16)
            return firstScore < secondScore
        }
    }

    private static func detectOutline(in cgImage: CGImage, orientation: CGImagePropertyOrientation) -> [CGPoint]? {
        let request = VNDetectContoursRequest()
        request.contrastAdjustment = 1.15
        request.detectsDarkOnLight = true
        request.maximumImageDimension = 900

        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation)
        try? handler.perform([request])
        guard let observation = request.results?.first else { return nil }

        var bestContour: [CGPoint] = []
        var bestArea: CGFloat = 0

        for contour in observation.topLevelContours {
            let normalizedPoints = contour.normalizedPoints
            let points = (0..<contour.pointCount).map { index in
                let vector = normalizedPoints[index]
                return CGPoint(x: CGFloat(vector.x), y: 1 - CGFloat(vector.y)).clampedToUnit()
            }
            let area = PatternGeometry.polygonArea(points)
            if area > bestArea, points.count >= 5 {
                bestArea = area
                bestContour = points
            }
        }

        guard bestArea > 0.01 else { return nil }
        return cornerPins(from: bestContour)
    }

    private static func detectTargets(
        in cgImage: CGImage,
        orientation: CGImagePropertyOrientation,
        excluding marker: NormalizedQuad
    ) -> [PatternTarget] {
        let request = VNDetectContoursRequest()
        request.contrastAdjustment = 1.15
        request.detectsDarkOnLight = true
        request.maximumImageDimension = 900

        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation)
        try? handler.perform([request])
        guard let observation = request.results?.first else { return [] }

        let markerBounds = PatternGeometry.bounds(of: marker.points).insetBy(dx: -0.03, dy: -0.03)
        let markerArea = max(PatternGeometry.polygonArea(marker.points), 0.0001)

        let candidates = observation.topLevelContours.compactMap { contour -> (area: CGFloat, target: PatternTarget)? in
            let normalizedPoints = contour.normalizedPoints
            let points = (0..<contour.pointCount).map { index in
                let vector = normalizedPoints[index]
                return CGPoint(x: CGFloat(vector.x), y: 1 - CGFloat(vector.y)).clampedToUnit()
            }

            let area = PatternGeometry.polygonArea(points)
            guard area > 0.01 else { return nil }

            let corners = cornerPins(from: points)
            let candidateBounds = PatternGeometry.bounds(of: corners)
            let candidateCenter = CGPoint(x: candidateBounds.midX, y: candidateBounds.midY)
            let candidateArea = max(candidateBounds.width * candidateBounds.height, 0.0001)
            let isReferenceMarker = markerBounds.contains(candidateCenter) || (candidateBounds.intersects(markerBounds) && abs(candidateArea - markerArea) < markerArea * 0.85)
            guard !isReferenceMarker else { return nil }

            return (area, PatternTarget(corners: corners))
        }

        return candidates
            .sorted { $0.area > $1.area }
            .prefix(8)
            .map(\.target)
    }

    private static func cornerPins(from points: [CGPoint]) -> [CGPoint] {
        let contour = cleanedContour(points)
        guard contour.count > 6 else { return contour }

        let bounds = PatternGeometry.bounds(of: contour)
        let diagonal = sqrt(bounds.width * bounds.width + bounds.height * bounds.height)
        guard diagonal > 0.0001 else { return contour }

        let candidates = prominentCornerCandidates(in: contour, diagonal: diagonal)
        let selected = selectCornerCandidates(candidates, pointCount: contour.count, diagonal: diagonal)
            .sorted { $0.index < $1.index }
            .map(\.point)
        let corners = removeNearCollinearPoints(selected, diagonal: diagonal)

        guard corners.count >= 3 else {
            return PatternGeometry.cornerMarkers(for: contour)
        }
        return corners
    }

    private static func cleanedContour(_ points: [CGPoint]) -> [CGPoint] {
        let minimumDistance: CGFloat = 0.001
        var cleaned: [CGPoint] = []

        for point in points {
            let clampedPoint = point.clampedToUnit()
            guard cleaned.last?.distance(to: clampedPoint) ?? .infinity > minimumDistance else { continue }
            cleaned.append(clampedPoint)
        }

        if cleaned.count > 1,
           let first = cleaned.first,
           let last = cleaned.last,
           first.distance(to: last) <= minimumDistance {
            cleaned.removeLast()
        }

        return cleaned
    }

    private struct CornerCandidate {
        var index: Int
        var point: CGPoint
        var score: CGFloat
    }

    private static func prominentCornerCandidates(in points: [CGPoint], diagonal: CGFloat) -> [CornerCandidate] {
        let count = points.count
        let window = max(2, min(12, count / 32))
        let localRadius = max(2, window * 2)
        let minimumTurn = CGFloat.pi / 7
        let turns = points.indices.map { turnScore(at: $0, in: points, window: window, diagonal: diagonal) }

        return points.indices.compactMap { index in
            guard let turn = turns[index],
                  turn.value >= minimumTurn
            else { return nil }

            let isLocalMaximum = (1...localRadius).allSatisfy { offset in
                let previous = turns[wrappedIndex(index - offset, count: count)]?.score ?? 0
                let next = turns[wrappedIndex(index + offset, count: count)]?.score ?? 0
                return previous <= turn.score && next <= turn.score
            }
            guard isLocalMaximum else { return nil }

            return CornerCandidate(index: index, point: points[index], score: turn.score)
        }
    }

    private static func turnScore(
        at index: Int,
        in points: [CGPoint],
        window: Int,
        diagonal: CGFloat
    ) -> (value: CGFloat, score: CGFloat)? {
        let count = points.count
        let point = points[index]
        let previous = points[wrappedIndex(index - window, count: count)]
        let next = points[wrappedIndex(index + window, count: count)]
        let previousVector = previous - point
        let nextVector = next - point
        let previousLength = sqrt(previousVector.x * previousVector.x + previousVector.y * previousVector.y)
        let nextLength = sqrt(nextVector.x * nextVector.x + nextVector.y * nextVector.y)
        guard previousLength > diagonal * 0.005,
              nextLength > diagonal * 0.005
        else { return nil }

        let dot = previousVector.x * nextVector.x + previousVector.y * nextVector.y
        let cosine = min(max(dot / (previousLength * nextLength), -1), 1)
        let turn = CGFloat.pi - acos(cosine)
        return (turn, turn * min(previousLength, nextLength))
    }

    private static func selectCornerCandidates(
        _ candidates: [CornerCandidate],
        pointCount: Int,
        diagonal: CGFloat
    ) -> [CornerCandidate] {
        let maximumCornerCount = 18
        let minimumIndexSeparation = max(2, pointCount / 64)
        let minimumPointDistance = diagonal * 0.02
        var selected: [CornerCandidate] = []

        for candidate in candidates.sorted(by: { $0.score > $1.score }) {
            guard selected.count < maximumCornerCount else { break }
            let isSeparated = selected.allSatisfy { existing in
                cyclicDistance(candidate.index, existing.index, count: pointCount) >= minimumIndexSeparation
                    && candidate.point.distance(to: existing.point) >= minimumPointDistance
            }
            if isSeparated {
                selected.append(candidate)
            }
        }

        return selected
    }

    private static func removeNearCollinearPoints(_ points: [CGPoint], diagonal: CGFloat) -> [CGPoint] {
        guard points.count > 3 else { return points }
        var simplified = points
        var removedPoint = true

        while simplified.count > 3, removedPoint {
            removedPoint = false
            for index in simplified.indices {
                let previous = simplified[wrappedIndex(index - 1, count: simplified.count)]
                let point = simplified[index]
                let next = simplified[wrappedIndex(index + 1, count: simplified.count)]
                guard let turn = turnValue(previous: previous, point: point, next: next, diagonal: diagonal),
                      turn < CGFloat.pi / 18
                else { continue }

                simplified.remove(at: index)
                removedPoint = true
                break
            }
        }

        return simplified
    }

    private static func turnValue(previous: CGPoint, point: CGPoint, next: CGPoint, diagonal: CGFloat) -> CGFloat? {
        let previousVector = previous - point
        let nextVector = next - point
        let previousLength = sqrt(previousVector.x * previousVector.x + previousVector.y * previousVector.y)
        let nextLength = sqrt(nextVector.x * nextVector.x + nextVector.y * nextVector.y)
        guard previousLength > diagonal * 0.005,
              nextLength > diagonal * 0.005
        else { return nil }

        let dot = previousVector.x * nextVector.x + previousVector.y * nextVector.y
        let cosine = min(max(dot / (previousLength * nextLength), -1), 1)
        return CGFloat.pi - acos(cosine)
    }

    private static func wrappedIndex(_ index: Int, count: Int) -> Int {
        let remainder = index % count
        return remainder >= 0 ? remainder : remainder + count
    }

    private static func cyclicDistance(_ first: Int, _ second: Int, count: Int) -> Int {
        let direct = abs(first - second)
        return min(direct, count - direct)
    }

    private static let fallbackMarker = NormalizedQuad(
        topLeft: CGPoint(x: 0.66, y: 0.66),
        topRight: CGPoint(x: 0.86, y: 0.66),
        bottomRight: CGPoint(x: 0.86, y: 0.86),
        bottomLeft: CGPoint(x: 0.66, y: 0.86)
    )

    private static let fallbackOutline = [
        CGPoint(x: 0.18, y: 0.24),
        CGPoint(x: 0.82, y: 0.24),
        CGPoint(x: 0.86, y: 0.50),
        CGPoint(x: 0.82, y: 0.76),
        CGPoint(x: 0.18, y: 0.76),
        CGPoint(x: 0.14, y: 0.50)
    ]

    private static var fallbackTargets: [PatternTarget] {
        [PatternTarget(corners: fallbackOutline)]
    }
}

private struct ColorRegion {
    var width: Int
    var height: Int
    var mask: [Bool]
    var pixelCount: Int
    var bounds: CGRect

    func maskBytes() -> [UInt8] {
        mask.map { $0 ? 255 : 0 }
    }
}

private struct RasterImage {
    let width: Int
    let height: Int
    let pixels: [UInt8]

    init?(image: UIImage, maximumDimension: CGFloat = 900) {
        guard image.size.width > 0, image.size.height > 0 else { return nil }

        let scale = min(maximumDimension / max(image.size.width, image.size.height), 1)
        let renderSize = CGSize(
            width: max(round(image.size.width * scale), 1),
            height: max(round(image.size.height * scale), 1)
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true

        let renderedImage = UIGraphicsImageRenderer(size: renderSize, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: renderSize))
        }

        guard let cgImage = renderedImage.cgImage else { return nil }
        let pixelWidth = cgImage.width
        let pixelHeight = cgImage.height

        var data = [UInt8](repeating: 0, count: pixelWidth * pixelHeight * 4)
        let didDraw = data.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: pixelWidth,
                height: pixelHeight,
                bitsPerComponent: 8,
                bytesPerRow: pixelWidth * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            ) else { return false }

            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
            return true
        }

        guard didDraw else { return nil }
        width = pixelWidth
        height = pixelHeight
        pixels = data
    }

    func connectedColorRegion(from normalizedPoint: CGPoint) -> ColorRegion? {
        let seed = pixelIndex(for: normalizedPoint)
        let seedColor = color(at: seed)
        let threshold = colorThreshold(around: seed, baseColor: seedColor)
        return connectedColorRegion(from: seed, targetColor: seedColor, threshold: threshold)
    }

    func connectedColorRegion(along points: [CGPoint]) -> ColorRegion? {
        let sampleIndices = points.map(pixelIndex(for:))
        let colors = sampleIndices.map(color(at:))
        guard let targetColor = PixelColor.average(colors) else { return nil }

        let seed = sampleIndices.min { first, second in
            color(at: first).distance(to: targetColor) < color(at: second).distance(to: targetColor)
        } ?? sampleIndices[points.count / 2]
        let threshold = max(colorThreshold(around: seed, baseColor: targetColor), 0.18)
        return connectedColorRegion(from: seed, targetColor: targetColor, threshold: threshold)
    }

    private func connectedColorRegion(from seed: Int, targetColor: PixelColor, threshold: CGFloat) -> ColorRegion? {
        guard pixels.indices.contains(seed * 4) else { return nil }

        var visited = [Bool](repeating: false, count: width * height)
        var mask = [Bool](repeating: false, count: width * height)
        var queue = [seed]
        var cursor = 0
        visited[seed] = true

        var minX = seed % width
        var maxX = minX
        var minY = seed / width
        var maxY = minY
        var count = 0

        while cursor < queue.count {
            let index = queue[cursor]
            cursor += 1
            let pixelColor = color(at: index)

            guard pixelColor.distance(to: targetColor) <= threshold else { continue }

            mask[index] = true
            count += 1

            let x = index % width
            let y = index / width
            minX = min(minX, x)
            maxX = max(maxX, x)
            minY = min(minY, y)
            maxY = max(maxY, y)

            appendNeighbor(x: x - 1, y: y, visited: &visited, queue: &queue)
            appendNeighbor(x: x + 1, y: y, visited: &visited, queue: &queue)
            appendNeighbor(x: x, y: y - 1, visited: &visited, queue: &queue)
            appendNeighbor(x: x, y: y + 1, visited: &visited, queue: &queue)
        }

        guard count > max(18, width * height / 60000) else { return nil }

        let normalizedBounds = CGRect(
            x: CGFloat(minX) / CGFloat(width),
            y: CGFloat(minY) / CGFloat(height),
            width: CGFloat(max(maxX - minX, 1)) / CGFloat(width),
            height: CGFloat(max(maxY - minY, 1)) / CGFloat(height)
        )

        return ColorRegion(width: width, height: height, mask: mask, pixelCount: count, bounds: normalizedBounds)
    }

    private func appendNeighbor(x: Int, y: Int, visited: inout [Bool], queue: inout [Int]) {
        guard x >= 0, x < width, y >= 0, y < height else { return }
        let index = y * width + x
        guard !visited[index] else { return }
        visited[index] = true
        queue.append(index)
    }

    private func pixelIndex(for point: CGPoint) -> Int {
        let x = min(max(Int(point.x * CGFloat(width)), 0), width - 1)
        let y = min(max(Int(point.y * CGFloat(height)), 0), height - 1)
        return y * width + x
    }

    private func color(at index: Int) -> PixelColor {
        let offset = index * 4
        return PixelColor(
            red: CGFloat(pixels[offset]) / 255,
            green: CGFloat(pixels[offset + 1]) / 255,
            blue: CGFloat(pixels[offset + 2]) / 255
        )
    }

    private func colorThreshold(around seed: Int, baseColor: PixelColor) -> CGFloat {
        let seedX = seed % width
        let seedY = seed / width
        var distances: [CGFloat] = []

        for y in max(seedY - 3, 0)...min(seedY + 3, height - 1) {
            for x in max(seedX - 3, 0)...min(seedX + 3, width - 1) {
                distances.append(color(at: y * width + x).distance(to: baseColor))
            }
        }

        let averageDistance = distances.reduce(0, +) / max(CGFloat(distances.count), 1)
        return min(max(averageDistance * 2.4 + 0.10, 0.13), 0.30)
    }
}

private struct PixelColor {
    var red: CGFloat
    var green: CGFloat
    var blue: CGFloat

    func distance(to other: PixelColor) -> CGFloat {
        let redDelta = red - other.red
        let greenDelta = green - other.green
        let blueDelta = blue - other.blue
        return sqrt(redDelta * redDelta * 0.30 + greenDelta * greenDelta * 0.59 + blueDelta * blueDelta * 0.11)
    }

    static func average(_ colors: [PixelColor]) -> PixelColor? {
        guard !colors.isEmpty else { return nil }
        let total = colors.reduce(PixelColor(red: 0, green: 0, blue: 0)) { partial, color in
            PixelColor(
                red: partial.red + color.red,
                green: partial.green + color.green,
                blue: partial.blue + color.blue
            )
        }
        let count = CGFloat(colors.count)
        return PixelColor(red: total.red / count, green: total.green / count, blue: total.blue / count)
    }
}

private extension NormalizedQuad {
    init(observation: VNRectangleObservation) {
        self.init(
            topLeft: CGPoint(x: CGFloat(observation.topLeft.x), y: 1 - CGFloat(observation.topLeft.y)).clampedToUnit(),
            topRight: CGPoint(x: CGFloat(observation.topRight.x), y: 1 - CGFloat(observation.topRight.y)).clampedToUnit(),
            bottomRight: CGPoint(x: CGFloat(observation.bottomRight.x), y: 1 - CGFloat(observation.bottomRight.y)).clampedToUnit(),
            bottomLeft: CGPoint(x: CGFloat(observation.bottomLeft.x), y: 1 - CGFloat(observation.bottomLeft.y)).clampedToUnit()
        )
    }
}

private extension CGImagePropertyOrientation {
    init(_ orientation: UIImage.Orientation) {
        switch orientation {
        case .up:
            self = .up
        case .upMirrored:
            self = .upMirrored
        case .down:
            self = .down
        case .downMirrored:
            self = .downMirrored
        case .left:
            self = .left
        case .leftMirrored:
            self = .leftMirrored
        case .right:
            self = .right
        case .rightMirrored:
            self = .rightMirrored
        @unknown default:
            self = .up
        }
    }
}
