import CoreGraphics
import Foundation
import UIKit

enum PDFExportService {
    static func export(document: PatternDocument) throws -> URL {
        let pattern = PDFPattern(document: document)
        let timestamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("KATAGAMI-\(timestamp).pdf")
        try? FileManager.default.removeItem(at: url)

        let pageSize = CGSize(
            width: document.paperSizeMM.width * PatternGeometry.pointsPerMillimeter,
            height: document.paperSizeMM.height * PatternGeometry.pointsPerMillimeter
        )
        let marginPoints = 10 * PatternGeometry.pointsPerMillimeter

        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: pageSize))
        try renderer.writePDF(to: url) { context in
            context.beginPage()
            drawPageChrome(
                context: context.cgContext,
                pageSize: pageSize,
                page: 1,
                pageCount: 1,
                title: document.title
            )

            let cgContext = context.cgContext
            cgContext.saveGState()
            let clipRect = CGRect(
                x: marginPoints,
                y: marginPoints,
                width: pageSize.width - marginPoints * 2,
                height: pageSize.height - marginPoints * 2
            )
            cgContext.addRect(clipRect)
            cgContext.clip()
            cgContext.scaleBy(x: PatternGeometry.pointsPerMillimeter, y: PatternGeometry.pointsPerMillimeter)
            draw(pattern: pattern, in: cgContext)
            cgContext.restoreGState()
        }

        return url
    }

    private static func draw(pattern: PDFPattern, in context: CGContext) {
        context.setLineCap(.round)
        context.setLineJoin(.round)

        for outline in pattern.outlines {
            context.setStrokeColor(UIColor.black.cgColor)
            context.setLineWidth(0.28)
            context.addPath(path(points: outline, closed: true))
            context.strokePath()
        }

        context.setStrokeColor(UIColor.systemBlue.cgColor)
        context.setLineDash(phase: 0, lengths: [5, 2])
        for seam in pattern.seams {
            context.setLineWidth(0.24)
            context.addPath(path(points: seam, closed: true))
            context.strokePath()
        }
        context.setLineDash(phase: 0, lengths: [])
    }

    private static func drawPageChrome(
        context: CGContext,
        pageSize: CGSize,
        page: Int,
        pageCount: Int,
        title: String
    ) {
        let margin = 10 * PatternGeometry.pointsPerMillimeter
        let contentRect = CGRect(x: margin, y: margin, width: pageSize.width - margin * 2, height: pageSize.height - margin * 2)

        context.setStrokeColor(UIColor(white: 0.65, alpha: 1).cgColor)
        context.setLineWidth(0.4)
        context.stroke(contentRect)

        let titleAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 10, weight: .semibold),
            .foregroundColor: UIColor.darkGray
        ]
        let pageWidthMM = pageSize.width / PatternGeometry.pointsPerMillimeter
        let pageHeightMM = pageSize.height / PatternGeometry.pointsPerMillimeter
        let pageText = "\(title)  \(Int(pageWidthMM)) x \(Int(pageHeightMM)) mm  \(page)/\(pageCount)"
        pageText.draw(at: CGPoint(x: margin, y: 8), withAttributes: titleAttributes)

        let calibrationLength = 100 * PatternGeometry.pointsPerMillimeter
        let calibrationY = pageSize.height - margin + 10
        context.setStrokeColor(UIColor.black.cgColor)
        context.setLineWidth(0.8)
        context.move(to: CGPoint(x: margin, y: calibrationY))
        context.addLine(to: CGPoint(x: margin + calibrationLength, y: calibrationY))
        context.strokePath()

        let labelAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedDigitSystemFont(ofSize: 8, weight: .regular),
            .foregroundColor: UIColor.darkGray
        ]
        "100 mm".draw(at: CGPoint(x: margin, y: calibrationY + 3), withAttributes: labelAttributes)
    }

    private static func path(points: [CGPoint], closed: Bool) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        path.move(to: first)
        for point in points.dropFirst() {
            path.addLine(to: point)
        }
        if closed {
            path.closeSubpath()
        }
        return path
    }
}

private struct PDFPattern {
    var outlines: [[CGPoint]]
    var seams: [[CGPoint]]
    var bounds: CGRect

    init(document: PatternDocument) {
        outlines = PatternLayoutEngine.placedTargetOutlinesMM(for: document)
        seams = outlines.map { PatternGeometry.radialOffset(points: $0, amount: document.seamAllowanceMM) }
        bounds = PatternGeometry.bounds(of: outlines + seams)
    }
}
