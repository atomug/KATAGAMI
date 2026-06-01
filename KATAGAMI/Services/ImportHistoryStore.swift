import Foundation
import UIKit

struct ImportHistoryEntry: Identifiable, Codable, Equatable {
    var id: UUID
    var title: String
    var imageFilename: String
    var createdAt: Date
    var updatedAt: Date
    var imageWidth: CGFloat
    var imageHeight: CGFloat
    var marker: NormalizedQuad
    var outline: [CGPoint]
    var targets: [PatternTarget]?
    var markerSizeMM: CGFloat
    var seamAllowanceMM: CGFloat
    var scaleFineTune: CGFloat
    var paperWidthMM: CGFloat?
    var paperHeightMM: CGFloat?
    var targetPlacements: [PatternPlacement]?
    var elements: [PatternElement]
}

enum ImportHistoryStore {
    static func loadEntries() -> [ImportHistoryEntry] {
        ((try? readEntries()) ?? []).sorted { $0.updatedAt > $1.updatedAt }
    }

    static func save(document: inout PatternDocument) throws -> [ImportHistoryEntry] {
        try ensureStorageExists()

        var entries = try readEntries()
        let now = Date()
        let id = document.historyID ?? UUID()
        let existingIndex = entries.firstIndex { $0.id == id }
        let existingEntry = existingIndex.map { entries[$0] }
        let imageFilename = existingEntry?.imageFilename ?? "\(id.uuidString).jpg"

        guard let imageData = document.image.jpegData(compressionQuality: 0.9) ?? document.image.pngData() else {
            throw ImportHistoryError.imageEncodingFailed
        }

        try imageData.write(to: imagesDirectory().appendingPathComponent(imageFilename), options: [.atomic])

        let entry = ImportHistoryEntry(
            id: id,
            title: document.title,
            imageFilename: imageFilename,
            createdAt: existingEntry?.createdAt ?? now,
            updatedAt: now,
            imageWidth: document.image.size.width * document.image.scale,
            imageHeight: document.image.size.height * document.image.scale,
            marker: document.marker,
            outline: document.outline,
            targets: document.targets,
            markerSizeMM: document.markerSizeMM,
            seamAllowanceMM: document.seamAllowanceMM,
            scaleFineTune: document.scaleFineTune,
            paperWidthMM: document.paperSizeMM.width,
            paperHeightMM: document.paperSizeMM.height,
            targetPlacements: document.targetPlacements,
            elements: document.elements
        )

        if let existingIndex {
            entries[existingIndex] = entry
        } else {
            entries.append(entry)
        }

        entries.sort { $0.updatedAt > $1.updatedAt }
        try writeEntries(entries)
        document.historyID = id
        return entries
    }

    static func loadDocument(for entry: ImportHistoryEntry) throws -> PatternDocument {
        let imageURL = imagesDirectory().appendingPathComponent(entry.imageFilename)
        guard let image = UIImage(contentsOfFile: imageURL.path) else {
            throw ImportHistoryError.imageNotFound
        }

        return PatternDocument(
            title: entry.title,
            image: image,
            marker: entry.marker,
            outline: entry.outline,
            targets: entry.targets,
            historyID: entry.id,
            markerSizeMM: entry.markerSizeMM,
            seamAllowanceMM: entry.seamAllowanceMM,
            scaleFineTune: entry.scaleFineTune,
            paperSizeMM: CGSize(
                width: entry.paperWidthMM ?? PatternPaperPreset.a4.sizeMM.width,
                height: entry.paperHeightMM ?? PatternPaperPreset.a4.sizeMM.height
            ),
            targetPlacements: entry.targetPlacements ?? [],
            elements: entry.elements
        )
    }

    static func thumbnail(for entry: ImportHistoryEntry) -> UIImage? {
        UIImage(contentsOfFile: imagesDirectory().appendingPathComponent(entry.imageFilename).path)
    }

    static func delete(_ entry: ImportHistoryEntry) throws -> [ImportHistoryEntry] {
        var entries = try readEntries()
        entries.removeAll { $0.id == entry.id }

        let imageURL = imagesDirectory().appendingPathComponent(entry.imageFilename)
        if FileManager.default.fileExists(atPath: imageURL.path) {
            try FileManager.default.removeItem(at: imageURL)
        }

        try writeEntries(entries)
        return entries.sorted { $0.updatedAt > $1.updatedAt }
    }

    private static func readEntries() throws -> [ImportHistoryEntry] {
        let url = manifestURL()
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }

        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([ImportHistoryEntry].self, from: data)
    }

    private static func writeEntries(_ entries: [ImportHistoryEntry]) throws {
        try ensureStorageExists()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(entries)
        try data.write(to: manifestURL(), options: [.atomic])
    }

    private static func ensureStorageExists() throws {
        try FileManager.default.createDirectory(at: storageDirectory(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: imagesDirectory(), withIntermediateDirectories: true)
    }

    private static func storageDirectory() throws -> URL {
        guard let applicationSupportURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw ImportHistoryError.storageUnavailable
        }

        return applicationSupportURL
            .appendingPathComponent("KATAGAMI", isDirectory: true)
            .appendingPathComponent("ImportHistory", isDirectory: true)
    }

    private static func imagesDirectory() -> URL {
        do {
            return try storageDirectory().appendingPathComponent("Images", isDirectory: true)
        } catch {
            return URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("KATAGAMIImportHistoryImages", isDirectory: true)
        }
    }

    private static func manifestURL() -> URL {
        do {
            return try storageDirectory().appendingPathComponent("manifest.json")
        } catch {
            return URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("KATAGAMIImportHistory.json")
        }
    }
}

private enum ImportHistoryError: LocalizedError {
    case storageUnavailable
    case imageEncodingFailed
    case imageNotFound

    var errorDescription: String? {
        switch self {
        case .storageUnavailable:
            return "履歴の保存先を作成できませんでした。"
        case .imageEncodingFailed:
            return "画像データを保存用に変換できませんでした。"
        case .imageNotFound:
            return "履歴の画像ファイルが見つかりませんでした。"
        }
    }
}
