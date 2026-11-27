import Foundation
import CryptoKit
import SwiftData
import UniformTypeIdentifiers

/// Stores receipt photos, scans and PDFs (Part 18) in a folder with complete file
/// protection. Files are named by UUID, never by the user's original file name.
/// Application-level encryption of attachments is added with backups in Phase 8.
@MainActor
final class AttachmentStore {
    private let context: ModelContext
    let root: URL

    static let maxBytes = 25 * 1024 * 1024

    enum AttachmentError: LocalizedError {
        case tooLarge, unsupportedType
        var errorDescription: String? {
            switch self {
            case .tooLarge: return "The file is larger than 25 MB."
            case .unsupportedType: return "Only photos and PDF documents can be attached."
            }
        }
    }

    init(context: ModelContext, root: URL = URL.applicationSupportDirectory.appending(path: "MyFinance/Attachments", directoryHint: .isDirectory)) {
        self.context = context
        self.root = root
    }

    func attachments(for transactionID: UUID) -> [AttachmentRecord] {
        let id = transactionID
        let descriptor = FetchDescriptor<AttachmentRecord>(predicate: #Predicate { $0.transactionID == id },
                                                           sortBy: [SortDescriptor(\.createdAt)])
        return (try? context.fetch(descriptor)) ?? []
    }

    func url(for record: AttachmentRecord) -> URL {
        root.appending(path: record.transactionID.uuidString).appending(path: "\(record.id.uuidString).\(record.fileExtension)")
    }

    @discardableResult
    func add(data: Data, type: UTType, originalName: String, to transactionID: UUID) throws -> AttachmentRecord {
        guard data.count <= Self.maxBytes else { throw AttachmentError.tooLarge }
        guard type.conforms(to: .image) || type.conforms(to: .pdf) else { throw AttachmentError.unsupportedType }
        let id = UUID()
        let ext = type.preferredFilenameExtension ?? (type.conforms(to: .pdf) ? "pdf" : "jpg")
        let folder = root.appending(path: transactionID.uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "\(id.uuidString).\(ext)")
        #if os(iOS)
        try data.write(to: file, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: file, options: [.atomic])
        #endif
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let record = AttachmentRecord(id: id, transactionID: transactionID, fileName: originalName, fileExtension: ext,
                                      contentType: type.identifier, byteCount: data.count, sha256: hash)
        context.insert(record)
        do { try context.save() } catch {
            try? FileManager.default.removeItem(at: file)
            context.rollback()
            throw error
        }
        return record
    }

    func remove(_ record: AttachmentRecord) throws {
        let file = url(for: record)
        context.delete(record)
        try context.save()
        try? FileManager.default.removeItem(at: file)
    }

    func replace(_ record: AttachmentRecord, with data: Data, type: UTType, originalName: String) throws {
        let transactionID = record.transactionID
        try add(data: data, type: type, originalName: originalName, to: transactionID)
        try remove(record)
    }

    /// Removes every attachment of a transaction (used when it is permanently deleted).
    func removeAll(for transactionID: UUID) throws {
        for record in attachments(for: transactionID) { context.delete(record) }
        try context.save()
        try? FileManager.default.removeItem(at: root.appending(path: transactionID.uuidString))
    }
}
