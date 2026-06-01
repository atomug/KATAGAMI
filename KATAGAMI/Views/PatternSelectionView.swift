import SwiftUI
import UIKit

struct PatternSelectionView: View {
    @Binding var selection: PatternImportSelection
    var onCancel: () -> Void
    var onProceed: (PatternImportSelection) -> Void

    @State private var editMode: SelectionEditMode = .target
    @State private var selectedTargetID: PatternTarget.ID?
    @State private var selectedCorner: TargetCornerSelection?
    @State private var undoStack: [PatternImportSelection] = []
    @State private var redoStack: [PatternImportSelection] = []
    @State private var pendingInteractionSnapshot: PatternImportSelection?

    init(
        selection: Binding<PatternImportSelection>,
        onCancel: @escaping () -> Void,
        onProceed: @escaping (PatternImportSelection) -> Void
    ) {
        _selection = selection
        self.onCancel = onCancel
        self.onProceed = onProceed
        _selectedTargetID = State(initialValue: selection.wrappedValue.targets.first?.id)
    }

    var body: some View {
        VStack(spacing: 0) {
            SelectionCanvas(
                selection: $selection,
                editMode: $editMode,
                selectedTargetID: $selectedTargetID,
                selectedCorner: $selectedCorner,
                onBeginChange: beginInteractiveChange,
                onEndChange: endInteractiveChange,
                onImageTap: handleImageTap,
                onTraceComplete: applyTrace
            )

            Divider()

            VStack(spacing: 12) {
                SelectionModeBar(editMode: $editMode)

                modeSpecificControls

                HStack(spacing: 10) {
                    Button {
                        undoChange()
                    } label: {
                        Label("戻す", systemImage: "arrow.uturn.backward")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(undoStack.isEmpty)

                    Button {
                        redoChange()
                    } label: {
                        Label("進める", systemImage: "arrow.uturn.forward")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(redoStack.isEmpty)

                    Button {
                        proceed()
                    } label: {
                        Label("次へ", systemImage: "arrow.right")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canProceed)
                }
            }
            .padding(16)
            .background(Color(uiColor: .secondarySystemGroupedBackground))
        }
        .navigationTitle("対象を選択")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("戻る", action: onCancel)
            }
        }
        .onAppear {
            normalizeSelectionState()
        }
        .onChange(of: editMode) { _, newMode in
            if newMode != .target {
                selectedCorner = nil
            }
            if newMode == .layout {
                normalizeSelectionState()
            }
        }
        .onChange(of: selection.targets) { _, _ in
            normalizeSelectionState()
        }
    }

    @ViewBuilder
    private var modeSpecificControls: some View {
        switch editMode {
        case .target:
            targetControls
        case .marker:
            markerControls
        case .trace:
            traceControls
        case .scale:
            scaleControls
        case .layout:
            layoutControls
        }
    }

    private var targetControls: some View {
        HStack(spacing: 10) {
            targetPicker

            Button {
                addTarget()
            } label: {
                Image(systemName: "plus")
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("型紙対象を追加")

            Button(role: .destructive) {
                deleteSelectedCorner()
            } label: {
                Image(systemName: "trash")
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.bordered)
            .disabled(!canDeleteSelectedCorner)
            .accessibilityLabel("選択中の点を削除")
        }
    }

    private var markerControls: some View {
        HStack(spacing: 10) {
            SelectionMeasurementBadge(title: "マーカー", value: selection.markerSizeMM)

            Button {
                squareUpMarker()
            } label: {
                Label("正方形", systemImage: "square")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
    }

    private var traceControls: some View {
        HStack(spacing: 10) {
            targetPicker

            Button {
                addTarget()
            } label: {
                Label("対象追加", systemImage: "plus")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
    }

    private var scaleControls: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                SelectionMeasurementBadge(title: "幅", value: measuredBounds.width)
                SelectionMeasurementBadge(title: "高さ", value: measuredBounds.height)
                SelectionMeasurementBadge(title: "基準", value: selection.markerSizeMM)
            }

            Stepper(value: markerSizeBinding, in: 20...500, step: 5) {
                Text("基準マーカー \(formatted(selection.markerSizeMM)) mm")
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
    }

    private var layoutControls: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Picker("用紙", selection: paperPresetBinding) {
                    ForEach(PatternPaperPreset.allCases) { preset in
                        Text(preset.title).tag(preset)
                    }
                }
                .pickerStyle(.menu)

                Button {
                    rotatePaper()
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("用紙の向きを切り替え")

                Button {
                    autoArrangeTargets()
                } label: {
                    Label("自動配置", systemImage: "rectangle.3.group")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }

            HStack(spacing: 10) {
                Stepper(value: paperDimensionBinding(\.width), in: 80...1200, step: 5) {
                    Text("幅 \(formatted(selection.paperSizeMM.width)) mm")
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }

                Stepper(value: paperDimensionBinding(\.height), in: 80...1200, step: 5) {
                    Text("高さ \(formatted(selection.paperSizeMM.height)) mm")
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
            .font(.subheadline)
        }
    }

    private var targetPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(selection.targets.enumerated()), id: \.element.id) { index, target in
                    Button {
                        selectedTargetID = target.id
                        selectedCorner = nil
                    } label: {
                        Text("対象 \(index + 1)")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .frame(minWidth: 72)
                    }
                    .buttonStyle(.bordered)
                    .tint(target.id == selectedTargetID ? .accentColor : .secondary)
                }
            }
            .padding(.vertical, 1)
        }
    }

    private var markerSizeBinding: Binding<Double> {
        Binding(
            get: { Double(selection.markerSizeMM) },
            set: { newValue in
                performChange { draft in
                    draft.markerSizeMM = CGFloat(newValue)
                }
            }
        )
    }

    private var paperPresetBinding: Binding<PatternPaperPreset> {
        Binding(
            get: { PatternPaperPreset.matching(selection.paperSizeMM) },
            set: { preset in
                guard preset != .custom else { return }
                performChange { draft in
                    draft.paperSizeMM = preset.sizeMM
                }
            }
        )
    }

    private func paperDimensionBinding(_ keyPath: WritableKeyPath<CGSize, CGFloat>) -> Binding<Double> {
        Binding(
            get: { Double(selection.paperSizeMM[keyPath: keyPath]) },
            set: { newValue in
                performChange { draft in
                    draft.paperSizeMM[keyPath: keyPath] = CGFloat(newValue)
                }
            }
        )
    }

    private var canProceed: Bool {
        selection.targets.contains { $0.corners.count >= 3 }
    }

    private var canDeleteSelectedCorner: Bool {
        guard let selectedCorner,
              let targetIndex = selection.targets.firstIndex(where: { $0.id == selectedCorner.targetID })
        else { return false }
        return selection.targets[targetIndex].corners.indices.contains(selectedCorner.cornerIndex)
            && selection.targets[targetIndex].corners.count > 3
    }

    private var measuredBounds: CGRect {
        PatternGeometry.bounds(of: PatternGeometry.correctedTargetOutlinesMM(for: previewDocument))
    }

    private var previewDocument: PatternDocument {
        PatternDocument(
            title: selection.title,
            image: selection.image,
            marker: selection.marker,
            targets: selection.targets,
            markerSizeMM: selection.markerSizeMM,
            paperSizeMM: selection.paperSizeMM,
            targetPlacements: selection.targetPlacements
        )
    }

    private func performChange(_ change: (inout PatternImportSelection) -> Void) {
        undoStack.append(selection)
        redoStack.removeAll()
        change(&selection)
        normalizeSelectionState()
    }

    private func beginInteractiveChange() {
        guard pendingInteractionSnapshot == nil else { return }
        pendingInteractionSnapshot = selection
    }

    private func endInteractiveChange() {
        guard let snapshot = pendingInteractionSnapshot else { return }
        undoStack.append(snapshot)
        redoStack.removeAll()
        pendingInteractionSnapshot = nil
        normalizeSelectionState()
    }

    private func undoChange() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(selection)
        selection = previous
        normalizeSelectionState()
    }

    private func redoChange() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(selection)
        selection = next
        normalizeSelectionState()
    }

    private func handleImageTap(_ point: CGPoint) {
        switch editMode {
        case .target:
            applyTarget(ImageAnalysisService.colorMatchedTarget(in: selection.image, at: point))
        case .marker:
            guard let marker = ImageAnalysisService.colorMatchedMarker(in: selection.image, at: point) else { return }
            performChange { draft in
                draft.marker = marker
            }
        case .trace, .scale, .layout:
            break
        }
    }

    private func applyTrace(_ points: [CGPoint]) {
        guard editMode == .trace else { return }
        applyTarget(ImageAnalysisService.tracedTarget(in: selection.image, along: points))
    }

    private func applyTarget(_ target: PatternTarget?) {
        guard let target else { return }
        let targetID = selectedTargetID ?? selection.targets.first?.id ?? target.id

        performChange { draft in
            if let targetIndex = draft.targets.firstIndex(where: { $0.id == targetID }) {
                draft.targets[targetIndex].corners = target.corners
            } else {
                draft.targets.append(PatternTarget(id: targetID, corners: target.corners))
            }
        }

        selectedTargetID = targetID
        selectedCorner = nil
    }

    private func addTarget() {
        let targetID = UUID()
        performChange { draft in
            draft.targets.append(PatternTarget(id: targetID, corners: []))
        }
        selectedTargetID = targetID
        selectedCorner = nil
        editMode = .target
    }

    private func deleteSelectedCorner() {
        guard canDeleteSelectedCorner,
              let selectedCorner,
              let targetIndex = selection.targets.firstIndex(where: { $0.id == selectedCorner.targetID })
        else { return }

        performChange { draft in
            draft.targets[targetIndex].corners.remove(at: selectedCorner.cornerIndex)
        }
        self.selectedCorner = nil
    }

    private func squareUpMarker() {
        let bounds = PatternGeometry.bounds(of: selection.marker.points)
        guard bounds.width > 0, bounds.height > 0 else { return }
        let side = max(bounds.width, bounds.height)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let square = CGRect(
            x: min(max(center.x - side / 2, 0), max(1 - side, 0)),
            y: min(max(center.y - side / 2, 0), max(1 - side, 0)),
            width: min(side, 1),
            height: min(side, 1)
        )
        performChange { draft in
            draft.marker = NormalizedQuad(
                topLeft: CGPoint(x: square.minX, y: square.minY),
                topRight: CGPoint(x: square.maxX, y: square.minY),
                bottomRight: CGPoint(x: square.maxX, y: square.maxY),
                bottomLeft: CGPoint(x: square.minX, y: square.maxY)
            )
        }
    }

    private func rotatePaper() {
        performChange { draft in
            draft.paperSizeMM = CGSize(width: draft.paperSizeMM.height, height: draft.paperSizeMM.width)
        }
    }

    private func autoArrangeTargets() {
        performChange { draft in
            var document = previewDocument
            document.paperSizeMM = draft.paperSizeMM
            document.targetPlacements = []
            draft.targetPlacements = PatternLayoutEngine.defaultPlacements(for: document)
        }
    }

    private func normalizeSelectionState() {
        let validIDs = Set(selection.targets.map(\.id))
        selection.targetPlacements.removeAll { !validIDs.contains($0.targetID) }

        if let selectedTargetID, !validIDs.contains(selectedTargetID) {
            self.selectedTargetID = selection.targets.first?.id
            selectedCorner = nil
        } else if selectedTargetID == nil {
            selectedTargetID = selection.targets.first?.id
        }

        if let selectedCorner,
           let targetIndex = selection.targets.firstIndex(where: { $0.id == selectedCorner.targetID }),
           !selection.targets[targetIndex].corners.indices.contains(selectedCorner.cornerIndex) {
            self.selectedCorner = nil
        }

        var document = previewDocument
        document.targetPlacements = PatternLayoutEngine.normalizedPlacements(for: document)
        let items = PatternLayoutEngine.items(for: document)
        let itemSizes = Dictionary(uniqueKeysWithValues: items.map { ($0.targetID, $0.sourceBounds.size) })
        selection.targetPlacements = document.targetPlacements.map { placement in
            guard let itemSize = itemSizes[placement.targetID] else { return placement }
            return PatternPlacement(
                targetID: placement.targetID,
                originMM: PatternLayoutEngine.clampedOrigin(
                    placement.originMM,
                    itemSize: itemSize,
                    paperSize: selection.paperSizeMM
                )
            )
        }
    }

    private func proceed() {
        var preparedSelection = selection
        preparedSelection.targets = preparedSelection.targets.filter { $0.corners.count >= 3 }
        let validIDs = Set(preparedSelection.targets.map(\.id))
        preparedSelection.targetPlacements = preparedSelection.targetPlacements.filter { validIDs.contains($0.targetID) }

        var document = PatternDocument(
            title: preparedSelection.title,
            image: preparedSelection.image,
            marker: preparedSelection.marker,
            targets: preparedSelection.targets,
            markerSizeMM: preparedSelection.markerSizeMM,
            paperSizeMM: preparedSelection.paperSizeMM,
            targetPlacements: preparedSelection.targetPlacements
        )
        document.targetPlacements = PatternLayoutEngine.normalizedPlacements(for: document)
        preparedSelection.targetPlacements = document.targetPlacements
        onProceed(preparedSelection)
    }

    private func formatted(_ value: CGFloat) -> String {
        Double(value).formatted(.number.precision(.fractionLength(1)))
    }
}

private struct SelectionCanvas: View {
    @Binding var selection: PatternImportSelection
    @Binding var editMode: SelectionEditMode
    @Binding var selectedTargetID: PatternTarget.ID?
    @Binding var selectedCorner: TargetCornerSelection?
    var onBeginChange: () -> Void
    var onEndChange: () -> Void
    var onImageTap: (CGPoint) -> Void
    var onTraceComplete: ([CGPoint]) -> Void

    @State private var tracePoints: [CGPoint] = []
    @State private var activePlacementID: UUID?
    @State private var placementDragStart: CGPoint?

    private let coordinateSpaceName = "KATAGAMI.PatternSelectionCanvas"

    var body: some View {
        GeometryReader { proxy in
            let bounds = CGRect(origin: .zero, size: proxy.size)

            if editMode == .layout {
                layoutCanvas(in: bounds)
            } else {
                let imageRect = PatternGeometry.imageRect(for: selection.image.size, in: bounds.insetBy(dx: 12, dy: 12))
                imageCanvas(in: imageRect)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemBackground))
    }

    private func imageCanvas(in imageRect: CGRect) -> some View {
        ZStack {
            Color(uiColor: .systemBackground)

            Image(uiImage: selection.image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: imageRect.width, height: imageRect.height)
                .position(x: imageRect.midX, y: imageRect.midY)
                .shadow(color: .black.opacity(0.12), radius: 10, y: 4)

            Canvas { context, _ in
                draw(selection: selection, imageRect: imageRect, context: &context)
                drawTrace(in: imageRect, context: &context)
            }

            if editMode == .target {
                targetHandles(in: imageRect)
            }

            if editMode == .marker {
                markerHandles(in: imageRect)
            }
        }
        .coordinateSpace(name: coordinateSpaceName)
        .contentShape(Rectangle())
        .clipped()
        .gesture(
            SpatialTapGesture(coordinateSpace: .named(coordinateSpaceName))
                .onEnded { value in
                    guard editMode == .target || editMode == .marker,
                          let normalized = PatternGeometry.normalizedPoint(from: value.location, in: imageRect)
                    else { return }
                    onImageTap(normalized)
                }
        )
        .simultaneousGesture(traceGesture(in: imageRect))
    }

    private func layoutCanvas(in bounds: CGRect) -> some View {
        let document = previewDocument
        let paperRect = PatternGeometry.imageRect(for: document.paperSizeMM, in: bounds.insetBy(dx: 18, dy: 18))
        let scale = min(
            paperRect.width / max(document.paperSizeMM.width, 1),
            paperRect.height / max(document.paperSizeMM.height, 1)
        )

        return ZStack {
            Color(uiColor: .systemGroupedBackground)

            Canvas { context, _ in
                drawLayout(document: document, paperRect: paperRect, scale: scale, context: &context)
            }

            layoutDragAreas(document: document, paperRect: paperRect, scale: scale)
        }
        .coordinateSpace(name: coordinateSpaceName)
        .clipped()
    }

    @ViewBuilder
    private func targetHandles(in imageRect: CGRect) -> some View {
        ForEach(selection.targets.indices, id: \.self) { targetIndex in
            ForEach(selection.targets[targetIndex].corners.indices, id: \.self) { cornerIndex in
                let targetID = selection.targets[targetIndex].id
                let point = selection.targets[targetIndex].corners[cornerIndex]
                pointHandle(
                    at: point,
                    in: imageRect,
                    color: selectedCorner == TargetCornerSelection(targetID: targetID, cornerIndex: cornerIndex) ? .orange : .blue
                ) { newPoint in
                    selectedTargetID = targetID
                    selectedCorner = TargetCornerSelection(targetID: targetID, cornerIndex: cornerIndex)
                    guard selection.targets.indices.contains(targetIndex),
                          selection.targets[targetIndex].corners.indices.contains(cornerIndex)
                    else { return }
                    selection.targets[targetIndex].corners[cornerIndex] = newPoint
                }
                .onTapGesture {
                    selectedTargetID = targetID
                    selectedCorner = TargetCornerSelection(targetID: targetID, cornerIndex: cornerIndex)
                }
            }
        }
    }

    @ViewBuilder
    private func markerHandles(in imageRect: CGRect) -> some View {
        ForEach(MarkerCorner.allCases) { corner in
            pointHandle(at: markerPoint(corner), in: imageRect, color: .green) { newPoint in
                setMarkerPoint(newPoint, corner: corner)
            }
        }
    }

    @ViewBuilder
    private func layoutDragAreas(document: PatternDocument, paperRect: CGRect, scale: CGFloat) -> some View {
        ForEach(PatternLayoutEngine.items(for: document)) { item in
            let displayBounds = rectOnPaper(item.placedBounds, paperRect: paperRect, scale: scale)
            Rectangle()
                .fill(.clear)
                .contentShape(Rectangle())
                .frame(width: max(displayBounds.width, 44), height: max(displayBounds.height, 44))
                .position(x: displayBounds.midX, y: displayBounds.midY)
                .gesture(
                    DragGesture(coordinateSpace: .named(coordinateSpaceName))
                        .onChanged { value in
                            onBeginChange()
                            selectedTargetID = item.targetID
                            if activePlacementID != item.targetID {
                                activePlacementID = item.targetID
                                placementDragStart = item.originMM
                            }
                            let start = placementDragStart ?? item.originMM
                            let proposed = CGPoint(
                                x: start.x + value.translation.width / max(scale, 0.0001),
                                y: start.y + value.translation.height / max(scale, 0.0001)
                            )
                            setPlacement(
                                targetID: item.targetID,
                                origin: PatternLayoutEngine.clampedOrigin(
                                    proposed,
                                    itemSize: item.sourceBounds.size,
                                    paperSize: selection.paperSizeMM
                                )
                            )
                        }
                        .onEnded { _ in
                            activePlacementID = nil
                            placementDragStart = nil
                            onEndChange()
                        }
                )
                .onTapGesture {
                    selectedTargetID = item.targetID
                    selectedCorner = nil
                }
        }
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
            .shadow(color: .black.opacity(0.22), radius: 3, y: 1)
            .frame(width: 24, height: 24)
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

    private func traceGesture(in imageRect: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(coordinateSpaceName))
            .onChanged { value in
                guard editMode == .trace,
                      let normalized = PatternGeometry.normalizedPoint(from: value.location, in: imageRect)
                else { return }

                if tracePoints.last?.distance(to: normalized) ?? .infinity > 0.004 {
                    tracePoints.append(normalized)
                }
            }
            .onEnded { value in
                guard editMode == .trace else { return }
                if let normalized = PatternGeometry.normalizedPoint(from: value.location, in: imageRect) {
                    tracePoints.append(normalized)
                }
                let points = tracePoints
                tracePoints.removeAll()
                onTraceComplete(points)
            }
    }

    private func draw(selection: PatternImportSelection, imageRect: CGRect, context: inout GraphicsContext) {
        for target in selection.targets {
            let path = PatternGeometry.path(for: target.corners, in: imageRect, closed: target.corners.count > 2)
            let isSelected = target.id == selectedTargetID
            context.fill(path, with: .color((isSelected ? Color.orange : Color.blue).opacity(0.12)))
            context.stroke(path, with: .color(isSelected ? .orange : .blue), style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
        }

        let markerPath = PatternGeometry.path(for: selection.marker.points, in: imageRect)
        context.stroke(markerPath, with: .color(.green), style: StrokeStyle(lineWidth: 2.5, lineJoin: .round, dash: [8, 4]))
    }

    private func drawTrace(in imageRect: CGRect, context: inout GraphicsContext) {
        guard editMode == .trace, tracePoints.count > 1 else { return }
        let path = PatternGeometry.path(for: tracePoints, in: imageRect, closed: false)
        context.stroke(path, with: .color(.orange), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
    }

    private func drawLayout(document: PatternDocument, paperRect: CGRect, scale: CGFloat, context: inout GraphicsContext) {
        let pagePath = Path(roundedRect: paperRect, cornerRadius: 2)
        context.fill(pagePath, with: .color(.white))
        context.stroke(pagePath, with: .color(.gray.opacity(0.7)), style: StrokeStyle(lineWidth: 1.2))

        let marginRect = CGRect(
            x: paperRect.minX + PatternLayoutEngine.marginMM * scale,
            y: paperRect.minY + PatternLayoutEngine.marginMM * scale,
            width: max(paperRect.width - PatternLayoutEngine.marginMM * scale * 2, 0),
            height: max(paperRect.height - PatternLayoutEngine.marginMM * scale * 2, 0)
        )
        context.stroke(
            Path(marginRect),
            with: .color(.gray.opacity(0.35)),
            style: StrokeStyle(lineWidth: 1, dash: [5, 4])
        )

        for item in PatternLayoutEngine.items(for: document) {
            let path = paperPath(for: item.placedOutline, paperRect: paperRect, scale: scale)
            let isSelected = item.targetID == selectedTargetID
            context.fill(path, with: .color((isSelected ? Color.orange : Color.blue).opacity(0.12)))
            context.stroke(path, with: .color(isSelected ? .orange : .blue), style: StrokeStyle(lineWidth: isSelected ? 2.4 : 1.8, lineJoin: .round))
        }
    }

    private var previewDocument: PatternDocument {
        PatternDocument(
            title: selection.title,
            image: selection.image,
            marker: selection.marker,
            targets: selection.targets,
            markerSizeMM: selection.markerSizeMM,
            paperSizeMM: selection.paperSizeMM,
            targetPlacements: selection.targetPlacements
        )
    }

    private func paperPath(for points: [CGPoint], paperRect: CGRect, scale: CGFloat) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: pointOnPaper(first, paperRect: paperRect, scale: scale))
        for point in points.dropFirst() {
            path.addLine(to: pointOnPaper(point, paperRect: paperRect, scale: scale))
        }
        path.closeSubpath()
        return path
    }

    private func pointOnPaper(_ point: CGPoint, paperRect: CGRect, scale: CGFloat) -> CGPoint {
        CGPoint(x: paperRect.minX + point.x * scale, y: paperRect.minY + point.y * scale)
    }

    private func rectOnPaper(_ rect: CGRect, paperRect: CGRect, scale: CGFloat) -> CGRect {
        CGRect(
            x: paperRect.minX + rect.minX * scale,
            y: paperRect.minY + rect.minY * scale,
            width: rect.width * scale,
            height: rect.height * scale
        )
    }

    private func markerPoint(_ corner: MarkerCorner) -> CGPoint {
        selection.marker.points[corner.rawValue]
    }

    private func setMarkerPoint(_ point: CGPoint, corner: MarkerCorner) {
        var points = selection.marker.points
        points[corner.rawValue] = point
        selection.marker.points = points
    }

    private func setPlacement(targetID: UUID, origin: CGPoint) {
        if let placementIndex = selection.targetPlacements.firstIndex(where: { $0.targetID == targetID }) {
            selection.targetPlacements[placementIndex].originMM = origin
        } else {
            selection.targetPlacements.append(PatternPlacement(targetID: targetID, originMM: origin))
        }
    }
}

private struct SelectionModeBar: View {
    @Binding var editMode: SelectionEditMode

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SelectionEditMode.allCases) { mode in
                    Button {
                        editMode = mode
                    } label: {
                        Label(mode.title, systemImage: mode.symbolName)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                    }
                    .buttonStyle(.bordered)
                    .tint(editMode == mode ? .accentColor : .secondary)
                }
            }
            .padding(.vertical, 1)
        }
    }
}

private enum SelectionEditMode: String, CaseIterable, Identifiable {
    case target
    case marker
    case trace
    case scale
    case layout

    var id: String { rawValue }

    var title: String {
        switch self {
        case .target: return "型紙対象"
        case .marker: return "基準"
        case .trace: return "なぞる"
        case .scale: return "長さ"
        case .layout: return "配置"
        }
    }

    var symbolName: String {
        switch self {
        case .target: return "lasso"
        case .marker: return "viewfinder"
        case .trace: return "pencil.and.outline"
        case .scale: return "ruler"
        case .layout: return "rectangle.3.group"
        }
    }
}

private struct TargetCornerSelection: Equatable {
    var targetID: PatternTarget.ID
    var cornerIndex: Int
}

private struct SelectionMeasurementBadge: View {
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

private struct PatternSelectionPreview: View {
    @State private var selection = PatternImportSelection(
        title: "新規型紙",
        image: PatternSelectionPreview.makeImage(),
        marker: NormalizedQuad(
            topLeft: CGPoint(x: 0.72, y: 0.64),
            topRight: CGPoint(x: 0.86, y: 0.64),
            bottomRight: CGPoint(x: 0.86, y: 0.82),
            bottomLeft: CGPoint(x: 0.72, y: 0.82)
        ),
        targets: [
            PatternTarget(corners: [
                CGPoint(x: 0.14, y: 0.20),
                CGPoint(x: 0.67, y: 0.20),
                CGPoint(x: 0.67, y: 0.72),
                CGPoint(x: 0.14, y: 0.72)
            ])
        ]
    )

    var body: some View {
        NavigationStack {
            PatternSelectionView(selection: $selection, onCancel: { }, onProceed: { _ in })
        }
    }

    private static func makeImage() -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 900, height: 700))
        return renderer.image { context in
            UIColor.systemBackground.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 900, height: 700))
            UIColor.systemBrown.setFill()
            UIBezierPath(roundedRect: CGRect(x: 130, y: 140, width: 470, height: 360), cornerRadius: 18).fill()
            UIColor.white.setFill()
            UIBezierPath(rect: CGRect(x: 650, y: 450, width: 120, height: 120)).fill()
        }
    }
}

#Preview {
    PatternSelectionPreview()
}
