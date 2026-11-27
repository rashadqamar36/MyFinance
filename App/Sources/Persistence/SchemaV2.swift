import Foundation
import SwiftData

/// Schema version 2 (Phase 3): adds receipt and document attachments.
///
/// V1 models are reused unchanged; only a new entity is added, so the
/// migration from V1 is lightweight (no data transformation).
enum SchemaV2: VersionedSchema {
    static let versionIdentifier = Schema.Version(2, 0, 0)
    static var models: [any PersistentModel.Type] {
        [SchemaV1.AccountRecord.self, SchemaV1.TransactionRecord.self, SchemaV1.PostingRecord.self, AttachmentRecord.self]
    }

    /// Metadata for a file stored in the protected Attachments folder.
    /// The file itself lives at `Attachments/<transactionID>/<id>.<fileExtension>`.
    @Model
    final class AttachmentRecord {
        var id: UUID = UUID()
        var transactionID: UUID = UUID()
        var fileName: String = ""
        var fileExtension: String = "jpg"
        var contentType: String = "public.jpeg"
        var byteCount: Int = 0
        /// SHA-256 of the file, checked again when backups are restored (Phase 8).
        var sha256: String = ""
        var createdAt: Date = Date()

        init(id: UUID, transactionID: UUID, fileName: String, fileExtension: String, contentType: String, byteCount: Int, sha256: String) {
            self.id = id
            self.transactionID = transactionID
            self.fileName = fileName
            self.fileExtension = fileExtension
            self.contentType = contentType
            self.byteCount = byteCount
            self.sha256 = sha256
        }
    }
}

typealias AttachmentRecord = SchemaV2.AttachmentRecord

/// The schema the app currently uses.
enum CurrentSchema {
    static let version: any VersionedSchema.Type = SchemaV3.self
}
