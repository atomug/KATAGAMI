import SwiftUI
import UIKit

struct PatternEditorView: View {
    @Binding var document: PatternDocument
    var onStartOver: () -> Void
    var onSaveHistory: () throws -> Void

    @State private var mode: EditorMode = .outline
    @State private var exportedFile: ExportedFile?
    @State private var exportError: String?
    @State private var didSaveHistory = false
    @State private var historySaveError: String?
    @State private var undoStack: [PatternDocument] = []
    @State private var redoStack: [PatternDocument] = []
    @State private var pendingInteractionSnapshot: PatternDocument?

    var body: some View {
        VStack(spacing: 0) {
            ModeBar(mode: $mode)

            Divider()

            PatternCanvas(
                document: $document,
                mode: $mode,
                onBeginChange: beginInteractiveChange,
                onEndChange: endInteractiveChange
            )

            Divider()

            EditorControlPanel(
                document: $document,
                canUndo: !undoStack.isEmpty,
                canRedo: !redoStack.isEmpty,
                applyChange: performDocumentChange,
                onUndo: undoChange,
                onRedo: redoChange
            )
        }
        .navigationTitle("型紙編集")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    saveHistory()
                } label: {
                    Image(systemName: "tray.and.arrow.down")
                }
                .accessibilityLabel("履歴に保存")

                Button {
                    exportPDF()
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("PDFを出力")

                Button {
                    onStartOver()
                } label: {
                    Image(systemName: "doc.badge.plus")
                }
                .accessibilityLabel("新しい型紙を作成")
            }
        }
        .sheet(item: $exportedFile) { file in
            ShareSheet(activityItems: [file.url])
        }
        .alert(
            "PDF出力に失敗しました",
            isPresented: Binding(
                get: { exportError != nil },
                set: { if !$0 { exportError = nil } }
            )
        ) {
            Button("OK", role: .cancel) {
                exportError = nil
            }
        } message: {
            Text(exportError ?? "")
        }
        .alert("履歴に保存しました", isPresented: $didSaveHistory) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("開始画面の取り込み履歴から再開できます。")
        }
        .alert(
            "履歴保存に失敗しました",
            isPresented: Binding(
                get: { historySaveError != nil },
                set: { if !$0 { historySaveError = nil } }
            )
        ) {
            Button("OK", role: .cancel) {
                historySaveError = nil
            }
        } message: {
            Text(historySaveError ?? "")
        }
    }

    private func saveHistory() {
        do {
            try onSaveHistory()
            didSaveHistory = true
        } catch {
            historySaveError = error.localizedDescription
        }
    }

    private func exportPDF() {
        do {
            exportedFile = ExportedFile(url: try PDFExportService.export(document: document))
        } catch {
            exportError = error.localizedDescription
        }
    }

    private func performDocumentChange(_ change: (inout PatternDocument) -> Void) {
        undoStack.append(document)
        redoStack.removeAll()
        change(&document)
    }

    private func beginInteractiveChange() {
        guard pendingInteractionSnapshot == nil else { return }
        pendingInteractionSnapshot = document
    }

    private func endInteractiveChange() {
        guard let snapshot = pendingInteractionSnapshot else { return }
        undoStack.append(snapshot)
        redoStack.removeAll()
        pendingInteractionSnapshot = nil
    }

    private func undoChange() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(document)
        document = previous
    }

    private func redoChange() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(document)
        document = next
    }
}

private struct ModeBar: View {
    @Binding var mode: EditorMode

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(EditorMode.allCases) { candidate in
                    Button {
                        mode = candidate
                    } label: {
                        Label(candidate.title, systemImage: candidate.symbolName)
                            .labelStyle(.iconOnly)
                            .frame(width: 42, height: 36)
                    }
                    .buttonStyle(.bordered)
                    .tint(mode == candidate ? .accentColor : .secondary)
                    .accessibilityLabel(candidate.title)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(Color(uiColor: .secondarySystemGroupedBackground))
    }
}

private struct PatternCanvas: View {
    @Binding var document: PatternDocument
    @Binding var mode: EditorMode
    var onBeginChange: () -> Void
    var onEndChange: () -> Void

    private let coordinateSpaceName = "KATAGAMI.PatternCanvas"
    private let minimumZoomScale: CGFloat = 1
    private let maximumZoomScale: CGFloat = 5

    @State private var zoomScale: CGFloat = 1
    @State private var lastZoomScale: CGFloat = 1
    @State private var contentOffset: CGSize = .zero
    @State private var lastContentOffset: CGSize = .zero

    var body: some View {
        GeometryReader { proxy in
            let bounds = CGRect(origin: .zero, size: proxy.size)
            let baseImageRect = PatternGeometry.imageRect(for: document.image.size, in: bounds.insetBy(dx: 12, dy: 12))
            let imageRect = zoomedImageRect(baseImageRect: baseImageRect)

            ZStack {
                Color(uiColor: .systemBackground)

                Image(uiImage: document.image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: imageRect.width, height: imageRect.height)
                    .position(x: imageRect.midX, y: imageRect.midY)
                    .shadow(color: .black.opacity(0.12), radius: 10, y: 4)

                Canvas { context, _ in
                    draw(document: document, imageRect: imageRect, context: &context)
                }

                if mode == .outline {
                    ForEach(document.targets.indices, id: \.self) { targetIndex in
                        ForEach(document.targets[targetIndex].corners.indices, id: \.self) { cornerIndex in
                            pointHandle(at: document.targets[targetIndex].corners[cornerIndex], in: imageRect, color: .blue) { newPoint in
                                guard document.targets.indices.contains(targetIndex),
                                      document.targets[targetIndex].corners.indices.contains(cornerIndex)
                                else { return }
                                document.targets[targetIndex].corners[cornerIndex] = newPoint
                            }
                        }
                    }
                }

                if mode == .marker {
                    ForEach(MarkerCorner.allCases) { corner in
                        pointHandle(at: markerPoint(corner), in: imageRect, color: .green) { newPoint in
                            setMarkerPoint(newPoint, corner: corner)
                        }
                    }
                }

                VStack {
                    HStack {
                        Spacer()
                        CanvasZoomControls(
                            zoomScale: zoomScale,
                            onZoomIn: {
                                setZoomScale(zoomScale + 0.25, baseImageRect: baseImageRect, bounds: bounds)
                            },
                            onZoomOut: {
                                setZoomScale(zoomScale - 0.25, baseImageRect: baseImageRect, bounds: bounds)
                            },
                            onReset: {
                                setZoomScale(minimumZoomScale, baseImageRect: baseImageRect, bounds: bounds)
                            }
                        )
                        .padding(12)
                    }

                    Spacer()
                }
            }
            .coordinateSpace(name: coordinateSpaceName)
            .clipped()
            .gesture(
                SpatialTapGesture(coordinateSpace: .named(coordinateSpaceName))
                    .onEnded { value in
                        guard let normalized = PatternGeometry.normalizedPoint(from: value.location, in: imageRect) else { return }
                        handleTap(normalized)
                    }
            )
            .simultaneousGesture(zoomGesture(baseImageRect: baseImageRect, bounds: bounds))
            .simultaneousGesture(panGesture(baseImageRect: baseImageRect, imageRect: imageRect, bounds: bounds))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemBackground))
    }

    private func zoomedImageRect(baseImageRect: CGRect) -> CGRect {
        let width = baseImageRect.width * zoomScale
        let height = baseImageRect.height * zoomScale
        let center = CGPoint(
            x: baseImageRect.midX + contentOffset.width,
            y: baseImageRect.midY + contentOffset.height
        )
        return CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
    }

    private func zoomGesture(baseImageRect: CGRect, bounds: CGRect) -> some Gesture {
        MagnificationGesture()
            .onChanged { value in
                let nextScale = clampedZoomScale(lastZoomScale * value)
                zoomScale = nextScale
                contentOffset = clampedOffset(contentOffset, baseImageRect: baseImageRect, bounds: bounds, scale: nextScale)
            }
            .onEnded { _ in
                settleZoomState(baseImageRect: baseImageRect, bounds: bounds)
            }
    }

    private func panGesture(baseImageRect: CGRect, imageRect: CGRect, bounds: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .named(coordinateSpaceName))
            .onChanged { value in
                guard shouldPan(from: value.startLocation, in: imageRect) else { return }
                let proposedOffset = CGSize(
                    width: lastContentOffset.width + value.translation.width,
                    height: lastContentOffset.height + value.translation.height
                )
                contentOffset = clampedOffset(proposedOffset, baseImageRect: baseImageRect, bounds: bounds, scale: zoomScale)
            }
            .onEnded { value in
                guard shouldPan(from: value.startLocation, in: imageRect) else { return }
                lastContentOffset = contentOffset
            }
    }

    private func setZoomScale(_ scale: CGFloat, baseImageRect: CGRect, bounds: CGRect) {
        zoomScale = clampedZoomScale(scale)
        settleZoomState(baseImageRect: baseImageRect, bounds: bounds)
    }

    private func settleZoomState(baseImageRect: CGRect, bounds: CGRect) {
        zoomScale = clampedZoomScale(zoomScale)
        contentOffset = zoomScale <= minimumZoomScale ? .zero : clampedOffset(contentOffset, baseImageRect: baseImageRect, bounds: bounds, scale: zoomScale)
        lastZoomScale = zoomScale
        lastContentOffset = contentOffset
    }

    private func clampedZoomScale(_ scale: CGFloat) -> CGFloat {
        min(max(scale, minimumZoomScale), maximumZoomScale)
    }

    private func clampedOffset(_ offset: CGSize, baseImageRect: CGRect, bounds: CGRect, scale: CGFloat) -> CGSize {
        guard scale > minimumZoomScale else { return .zero }

        let scaledWidth = baseImageRect.width * scale
        let scaledHeight = baseImageRect.height * scale
        let horizontalLimit = max((scaledWidth - bounds.width) / 2 + 32, 0)
        let verticalLimit = max((scaledHeight - bounds.height) / 2 + 32, 0)

        return CGSize(
            width: min(max(offset.width, -horizontalLimit), horizontalLimit),
            height: min(max(offset.height, -verticalLimit), verticalLimit)
        )
    }

    private func shouldPan(from location: CGPoint, in imageRect: CGRect) -> Bool {
        guard zoomScale > minimumZoomScale + 0.01 else { return false }

        let editablePoints: [CGPoint]
        switch mode {
        case .marker:
            editablePoints = document.marker.points
        case .outline:
            editablePoints = document.targets.flatMap(\.corners)
        }

        let isNearHandle = editablePoints.contains { point in
            PatternGeometry.point(from: point, in: imageRect).distance(to: location) < 34
        }
        if isNearHandle { return false }

        return true
    }

    private func pointHandle(
        at normalizedPoint: CGPoint,
        in imageRect: CGRect,
        color: Color,
        onChange: @escaping (CGPoint) -> Void
    ) -> some View {
        Circle()
            .fill(color)
            .overlay {
                Circle().stroke(.white, lineWidth: 2)
            }
            .shadow(color: .black.opacity(0.2), radius: 3, y: 1)
            .frame(width: 22, height: 22)
            .position(PatternGeometry.point(from: normalizedPoint, in: imageRect))
            .gesture(
                DragGesture(coordinateSpace: .named(coordinateSpaceName))
                    .onChanged { value in
                        onBeginChange()
                        guard let normalized = PatternGeometry.normalizedPoint(from: value.location, in: imageRect) else { return }
                        onChange(normalized)
                    }
                    .onEnded { _ in
                        onEndChange()
                    }
            )
    }

    private func draw(document: PatternDocument, imageRect: CGRect, context: inout GraphicsContext) {
        for target in document.targets {
            let outlinePath = PatternGeometry.path(for: target.corners, in: imageRect, closed: target.corners.count > 2)
            context.fill(outlinePath, with: .color(.blue.opacity(0.12)))
            context.stroke(outlinePath, with: .color(.blue), style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))

            let previewOffset = document.seamAllowanceMM / max(document.markerSizeMM, 1) * max(document.marker.averageEdgeLength, 0.002)
            let seamPoints = PatternGeometry.radialOffset(points: target.corners, amount: previewOffset)
            let seamPath = PatternGeometry.path(for: seamPoints, in: imageRect, closed: seamPoints.count > 2)
            context.stroke(seamPath, with: .color(.cyan), style: StrokeStyle(lineWidth: 2, lineJoin: .round, dash: [7, 4]))
        }

        let markerPath = PatternGeometry.path(for: document.marker.points, in: imageRect)
        context.stroke(markerPath, with: .color(.green), style: StrokeStyle(lineWidth: 2.5, lineJoin: .round, dash: [8, 4]))
    }

    private func handleTap(_ point: CGPoint) {
        switch mode {
        case .marker:
            break
        case .outline:
            onBeginChange()
            if document.targets.isEmpty {
                document.targets.append(PatternTarget(corners: [point]))
            } else {
                document.targets[0].corners.append(point)
                document.targets[0].corners = PatternGeometry.sortedClockwise(document.targets[0].corners)
            }
            onEndChange()
        }
    }

    private func markerPoint(_ corner: MarkerCorner) -> CGPoint {
        document.marker.points[corner.rawValue]
    }

    private func setMarkerPoint(_ point: CGPoint, corner: MarkerCorner) {
        var points = document.marker.points
        points[corner.rawValue] = point
        document.marker.points = points
    }
}

private struct CanvasZoomControls: View {
    var zoomScale: CGFloat
    var onZoomIn: () -> Void
    var onZoomOut: () -> Void
    var onReset: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button(action: onZoomOut) {
                Image(systemName: "minus.magnifyingglass")
                    .frame(width: 32, height: 32)
            }
            .accessibilityLabel("縮小")

            Text("\(Int(zoomScale * 100))%")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 46)
                .accessibilityLabel("表示倍率 \(Int(zoomScale * 100))パーセント")

            Button(action: onZoomIn) {
                Image(systemName: "plus.magnifyingglass")
                    .frame(width: 32, height: 32)
            }
            .accessibilityLabel("拡大")

            Button(action: onReset) {
                Image(systemName: "arrow.counterclockwise")
                    .frame(width: 32, height: 32)
            }
            .accessibilityLabel("倍率をリセット")
        }
        .buttonStyle(.plain)
        .padding(6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct EditorControlPanel: View {
    @Binding var document: PatternDocument
    var canUndo: Bool
    var canRedo: Bool
    var applyChange: ((inout PatternDocument) -> Void) -> Void
    var onUndo: () -> Void
    var onRedo: () -> Void

    private var seamAllowanceBinding: Binding<Double> {
        Binding(
            get: { Double(document.seamAllowanceMM) },
            set: { newValue in
                applyChange { draft in
                    draft.seamAllowanceMM = CGFloat(newValue)
                }
            }
        )
    }

    private var markerSizeBinding: Binding<Double> {
        Binding(
            get: { Double(document.markerSizeMM) },
            set: { newValue in
                applyChange { draft in
                    draft.markerSizeMM = CGFloat(newValue)
                }
            }
        )
    }

    private var scaleBinding: Binding<Double> {
        Binding(
            get: { Double(document.scaleFineTune) },
            set: { newValue in
                applyChange { draft in
                    draft.scaleFineTune = CGFloat(newValue)
                }
            }
        )
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                MeasurementBadge(title: "幅", value: measuredBounds.width)
                MeasurementBadge(title: "高さ", value: measuredBounds.height)
                MeasurementBadge(title: "縫い代", value: document.seamAllowanceMM)
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)

            VStack(spacing: 10) {
                Stepper(value: seamAllowanceBinding, in: 0...30, step: 1) {
                    Text("縫い代 \(formatted(document.seamAllowanceMM)) mm")
                }

                Stepper(value: markerSizeBinding, in: 50...300, step: 5) {
                    Text("基準マーカー \(formatted(document.markerSizeMM)) mm")
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("長さ微調整 \(Int((document.scaleFineTune - 1) * 1000) / 10)%")
                        .font(.subheadline)
                    Slider(value: scaleBinding, in: 0.9...1.1, step: 0.001)
                }

                HStack(spacing: 10) {
                    Button {
                        onUndo()
                    } label: {
                        Label("戻す", systemImage: "arrow.uturn.backward")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(!canUndo)

                    Button {
                        onRedo()
                    } label: {
                        Label("進める", systemImage: "arrow.uturn.forward")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(!canRedo)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
        .background(Color(uiColor: .secondarySystemGroupedBackground))
    }

    private var measuredBounds: CGRect {
        PatternGeometry.bounds(of: PatternGeometry.correctedTargetOutlinesMM(for: document))
    }

    private func formatted(_ value: CGFloat) -> String {
        Double(value).formatted(.number.precision(.fractionLength(1)))
    }
}

private struct MeasurementBadge: View {
    var title: String
    var value: CGFloat

    var body: some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text("\(Double(value).formatted(.number.precision(.fractionLength(1)))) mm")
                .font(.caption.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
