import PhotosUI
import SwiftUI
import UIKit

struct ContentView: View {
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var document: PatternDocument?
    @State private var importSelection: PatternImportSelection?
    @State private var isShowingCamera = false
    @State private var isAnalyzing = false
    @State private var importError: String?
    @State private var historyEntries: [ImportHistoryEntry]

    init() {
        _document = State(initialValue: DemoPatternFactory.makeIfRequested())
        _historyEntries = State(initialValue: ImportHistoryStore.loadEntries())
    }

    var body: some View {
        NavigationStack {
            Group {
                if document != nil {
                    PatternEditorView(
                        document: Binding(
                            get: { document ?? emptyDocument },
                            set: { document = $0 }
                        ),
                        onStartOver: {
                            selectedPhotoItem = nil
                            importSelection = nil
                            document = nil
                        },
                        onSaveHistory: saveCurrentDocumentToHistory
                    )
                } else if importSelection != nil {
                    PatternSelectionView(
                        selection: Binding(
                            get: { importSelection ?? emptySelection },
                            set: { importSelection = $0 }
                        ),
                        onCancel: {
                            selectedPhotoItem = nil
                            importSelection = nil
                        },
                        onProceed: completeImport
                    )
                } else {
                    StartView(
                        selectedPhotoItem: $selectedPhotoItem,
                        isShowingCamera: $isShowingCamera,
                        isAnalyzing: isAnalyzing,
                        historyEntries: historyEntries,
                        onOpenHistory: openHistory,
                        onDeleteHistory: deleteHistory
                    )
                }
            }
            .navigationTitle("KATAGAMI")
            .sheet(isPresented: $isShowingCamera) {
                CameraCaptureView { image in
                    load(image: image)
                }
            }
            .alert(
                "画像を読み込めませんでした",
                isPresented: Binding(
                    get: { importError != nil },
                    set: { if !$0 { importError = nil } }
                )
            ) {
                Button("OK", role: .cancel) {
                    importError = nil
                }
            } message: {
                Text(importError ?? "")
            }
            .onChange(of: selectedPhotoItem) { _, newItem in
                guard let newItem else { return }
                Task {
                    await importPhoto(newItem)
                }
            }
        }
    }

    private var emptyDocument: PatternDocument {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 800, height: 600))
        let image = renderer.image { context in
            UIColor.systemBackground.setFill()
            context.fill(CGRect(origin: .zero, size: CGSize(width: 800, height: 600)))
        }
        let draft = ImageAnalysisService.analyze(image: image)
        return PatternDocument(title: "KATAGAMI", image: image, marker: draft.marker, targets: draft.targets)
    }

    private var emptySelection: PatternImportSelection {
        let document = emptyDocument
        return PatternImportSelection(
            title: "新規型紙",
            image: document.image,
            marker: document.marker,
            targets: document.targets
        )
    }

    @MainActor
    private func importPhoto(_ item: PhotosPickerItem) async {
        isAnalyzing = true
        defer { isAnalyzing = false }

        do {
            guard let data = try await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else {
                importError = "選択した写真を画像として開けません。別の写真を選択してください。"
                return
            }
            prepareSelection(from: image)
        } catch {
            importError = error.localizedDescription
        }
    }

    private func load(image: UIImage) {
        isAnalyzing = true
        DispatchQueue.main.async {
            prepareSelection(from: image)
            isAnalyzing = false
        }
    }

    private func prepareSelection(from image: UIImage) {
        let draft = ImageAnalysisService.analyze(image: image)
        document = nil
        importSelection = PatternImportSelection(title: "新規型紙", image: image, marker: draft.marker, targets: draft.targets)
    }

    private func completeImport(_ selection: PatternImportSelection) {
        var newDocument = PatternDocument(
            title: selection.title,
            image: selection.image,
            marker: selection.marker,
            targets: selection.targets,
            markerSizeMM: selection.markerSizeMM,
            paperSizeMM: selection.paperSizeMM,
            targetPlacements: selection.targetPlacements
        )
        do {
            historyEntries = try ImportHistoryStore.save(document: &newDocument)
        } catch {
            importError = "型紙は読み込めましたが、履歴に保存できませんでした。\n\(error.localizedDescription)"
        }
        selectedPhotoItem = nil
        importSelection = nil
        document = newDocument
    }

    private func saveCurrentDocumentToHistory() throws {
        guard var currentDocument = document else { return }
        historyEntries = try ImportHistoryStore.save(document: &currentDocument)
        document = currentDocument
    }

    private func openHistory(_ entry: ImportHistoryEntry) {
        do {
            selectedPhotoItem = nil
            importSelection = nil
            document = try ImportHistoryStore.loadDocument(for: entry)
        } catch {
            importError = "履歴を開けませんでした。\n\(error.localizedDescription)"
            historyEntries = ImportHistoryStore.loadEntries()
        }
    }

    private func deleteHistory(_ entry: ImportHistoryEntry) {
        do {
            historyEntries = try ImportHistoryStore.delete(entry)
            if document?.historyID == entry.id {
                document?.historyID = nil
            }
        } catch {
            importError = "履歴を削除できませんでした。\n\(error.localizedDescription)"
        }
    }
}

private struct StartView: View {
    @Binding var selectedPhotoItem: PhotosPickerItem?
    @Binding var isShowingCamera: Bool
    var isAnalyzing: Bool
    var historyEntries: [ImportHistoryEntry]
    var onOpenHistory: (ImportHistoryEntry) -> Void
    var onDeleteHistory: (ImportHistoryEntry) -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                VStack(spacing: 16) {
                    Image(systemName: "ruler")
                        .font(.system(size: 52, weight: .regular))
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)

                    Text("真上から撮影した写真と10cm基準マーカーから、編集可能な型紙データを作成します。")
                        .font(.headline)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 28)
                }
                .padding(.top, 28)

                VStack(spacing: 14) {
                    Button {
                        isShowingCamera = true
                    } label: {
                        Label("アプリ内で撮影", systemImage: "camera")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)

                    PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                        Label("写真をアップロード", systemImage: "photo.on.rectangle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)

                    NavigationLink {
                        UsageGuideView()
                    } label: {
                        Label("使い方を見る", systemImage: "questionmark.circle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }
                .padding(.horizontal, 28)
                .disabled(isAnalyzing)

                if isAnalyzing {
                    ProgressView("画像を解析中")
                        .padding(.top, 2)
                }

                if !historyEntries.isEmpty {
                    ImportHistorySection(
                        entries: historyEntries,
                        onOpen: onOpenHistory,
                        onDelete: onDeleteHistory
                    )
                    .padding(.top, 4)
                }
            }
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }
}

private struct ImportHistorySection: View {
    var entries: [ImportHistoryEntry]
    var onOpen: (ImportHistoryEntry) -> Void
    var onDelete: (ImportHistoryEntry) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("取り込み履歴")
                .font(.headline)
                .padding(.horizontal, 28)

            VStack(spacing: 8) {
                ForEach(entries) { entry in
                    HStack(spacing: 10) {
                        Button {
                            onOpen(entry)
                        } label: {
                            ImportHistoryRow(entry: entry)
                        }
                        .buttonStyle(.plain)

                        Button(role: .destructive) {
                            onDelete(entry)
                        } label: {
                            Image(systemName: "trash")
                                .frame(width: 36, height: 36)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("\(entry.title)を履歴から削除")
                    }
                    .padding(.trailing, 10)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
            .padding(.horizontal, 16)
        }
    }
}

private struct ImportHistoryRow: View {
    var entry: ImportHistoryEntry

    var body: some View {
        HStack(spacing: 12) {
            thumbnail

            VStack(alignment: .leading, spacing: 4) {
                Text(entry.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(entry.updatedAt.formatted(date: .numeric, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Text("\(Int(entry.imageWidth)) x \(Int(entry.imageHeight)) px")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(entry.title)、\(entry.updatedAt.formatted(date: .numeric, time: .shortened))")
    }

    @ViewBuilder
    private var thumbnail: some View {
        if let image = ImportHistoryStore.thumbnail(for: entry) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        } else {
            Image(systemName: "doc.richtext")
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 56, height: 56)
                .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
    }
}

private enum DemoPatternFactory {
    static func makeIfRequested() -> PatternDocument? {
        guard ProcessInfo.processInfo.arguments.contains("--demo-document") else { return nil }
        return makeDocument()
    }

    private static func makeDocument() -> PatternDocument {
        let size = CGSize(width: 1200, height: 900)
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { context in
            UIColor(red: 0.94, green: 0.93, blue: 0.88, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))

            let product = UIBezierPath()
            product.move(to: CGPoint(x: 230, y: 250))
            product.addLine(to: CGPoint(x: 880, y: 230))
            product.addLine(to: CGPoint(x: 970, y: 450))
            product.addLine(to: CGPoint(x: 820, y: 690))
            product.addLine(to: CGPoint(x: 260, y: 660))
            product.addLine(to: CGPoint(x: 160, y: 450))
            product.close()
            UIColor(red: 0.52, green: 0.37, blue: 0.24, alpha: 1).setFill()
            product.fill()
            UIColor(red: 0.18, green: 0.13, blue: 0.10, alpha: 1).setStroke()
            product.lineWidth = 10
            product.stroke()

            UIColor.white.setFill()
            UIBezierPath(rect: CGRect(x: 890, y: 610, width: 150, height: 150)).fill()
            UIColor.black.setStroke()
            let marker = UIBezierPath(rect: CGRect(x: 890, y: 610, width: 150, height: 150))
            marker.lineWidth = 8
            marker.stroke()
        }

        return PatternDocument(
            title: "検証用型紙",
            image: image,
            marker: NormalizedQuad(
                topLeft: CGPoint(x: 890 / size.width, y: 610 / size.height),
                topRight: CGPoint(x: 1040 / size.width, y: 610 / size.height),
                bottomRight: CGPoint(x: 1040 / size.width, y: 760 / size.height),
                bottomLeft: CGPoint(x: 890 / size.width, y: 760 / size.height)
            ),
            outline: [
                CGPoint(x: 230 / size.width, y: 250 / size.height),
                CGPoint(x: 880 / size.width, y: 230 / size.height),
                CGPoint(x: 970 / size.width, y: 450 / size.height),
                CGPoint(x: 820 / size.width, y: 690 / size.height),
                CGPoint(x: 260 / size.width, y: 660 / size.height),
                CGPoint(x: 160 / size.width, y: 450 / size.height)
            ]
        )
    }
}
