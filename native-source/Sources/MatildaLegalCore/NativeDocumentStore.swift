import CryptoKit
import Foundation

/// Public, path-independent metadata persisted beside an immutable cached original.
/// `localName` and `mime` are display metadata only and are never interpreted as paths.
public struct NativeLegalDocumentRecord: Codable, Equatable, Sendable {
    public let documentId: String
    public let sha256: String
    public let localName: String
    public let mime: String?

    public init(documentId: String, sha256: String, localName: String, mime: String? = nil) {
        self.documentId = documentId
        self.sha256 = sha256
        self.localName = localName
        self.mime = mime
    }
}

public enum NativeDocumentStoreError: LocalizedError, Equatable, Sendable {
    case invalidDataRoot
    case invalidDocumentID
    case invalidSHA256
    case digestMismatch
    case conflictingCache
    case cacheWriteFailed

    public var errorDescription: String? {
        switch self {
        case .invalidDataRoot:
            return "The native document cache requires an explicit local file data root."
        case .invalidDocumentID:
            return "The legal document identifier is invalid."
        case .invalidSHA256:
            return "The legal document SHA-256 must be 64 lowercase hexadecimal characters."
        case .digestMismatch:
            return "The imported document bytes do not match the service-returned SHA-256."
        case .conflictingCache:
            return "An incompatible or damaged native document cache entry already exists."
        case .cacheWriteFailed:
            return "The native document cache file or directory could not be created."
        }
    }
}

/// A small, root-confined cache for bytes already imported by the legal service.
///
/// Every successful access is made from the safe document ID, not a retained source path.
/// Cached originals are content-verified on every lookup. There is deliberately no fallback
/// to an old import location, global application data, a network URL, or an unindexed file.
public struct NativeDocumentStore: Sendable {
    public let dataRoot: URL

    private static let documentsDirectoryName = "documents"
    private static let indexDirectoryName = "document-index"
    private static let maximumIndexBytes = 16 * 1_024
    private static let validIDBytes = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._:-".utf8)
    private static let validDigestBytes = Set("0123456789abcdef".utf8)

    public init(dataRoot: URL) {
        // Preserve a non-file URL as invalid rather than converting it into a local path.
        self.dataRoot = dataRoot.isFileURL ? dataRoot.standardizedFileURL : dataRoot
    }

    /// Stores a service-verified original and a minimal relaunch-safe index record.
    /// An existing identical, valid pair is returned without rewriting either file.
    @discardableResult
    public func store(data: Data, documentId: String, expectedSHA256: String) throws -> URL? {
        let record = NativeLegalDocumentRecord(
            documentId: documentId,
            sha256: expectedSHA256,
            localName: documentId
        )
        return try store(data: data, record: record)
    }

    /// Retains the service-returned display name and MIME type without persisting the
    /// complete service document, private source paths, or authentication material.
    @discardableResult
    public func store(data: Data, document: LegalDocument) throws -> URL? {
        let record = NativeLegalDocumentRecord(
            documentId: document.id,
            sha256: document.sha256,
            localName: document.name,
            mime: document.mime
        )
        return try store(data: data, record: record)
    }

    /// Returns only the exact, indexed cache file whose current bytes match the digest.
    public func url(documentId: String, expectedSHA256: String) -> URL? {
        do {
            return try verifiedSource(documentId: documentId, expectedSHA256: expectedSHA256)?.url
        } catch {
            return nil
        }
    }

    /// Restores only display metadata for a currently valid cached original.
    public func sourceFor(documentId: String, expectedSHA256: String) -> NativeLegalDocumentRecord? {
        do {
            return try verifiedSource(documentId: documentId, expectedSHA256: expectedSHA256)?.record
        } catch {
            return nil
        }
    }

    private func store(data: Data, record: NativeLegalDocumentRecord) throws -> URL? {
        try validate(documentId: record.documentId, expectedSHA256: record.sha256)
        guard Self.sha256(data) == record.sha256 else { throw NativeDocumentStoreError.digestMismatch }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let encodedRecord = try encoder.encode(record)
        guard encodedRecord.count <= Self.maximumIndexBytes else { throw NativeDocumentStoreError.cacheWriteFailed }

        let originalURL = originalURL(for: record.documentId)
        let indexURL = indexURL(for: record.documentId)

        // Fast path for an immutable hit also avoids changing directory timestamps and modes.
        let existingOriginal = try verifiedOriginal(at: originalURL, expectedSHA256: record.sha256)
        let existingRecord = try recordIfPresent(at: indexURL, documentId: record.documentId, expectedSHA256: record.sha256)
        if existingOriginal != nil && existingRecord != nil { return originalURL }

        try ensureDirectories()

        // Re-read after creating the cache directories, failing closed rather than replacing
        // an entry that appeared or changed while this call was in progress.
        let currentOriginal = try verifiedOriginal(at: originalURL, expectedSHA256: record.sha256)
        let currentRecord = try recordIfPresent(at: indexURL, documentId: record.documentId, expectedSHA256: record.sha256)
        if currentOriginal != nil && currentRecord != nil { return originalURL }

        var createdOriginal = false
        do {
            if currentOriginal == nil {
                try writeNewFileAtomically(data, to: originalURL)
                createdOriginal = true
            }
            if currentRecord == nil {
                try writeNewFileAtomically(encodedRecord, to: indexURL)
            }
        } catch {
            // Only an original successfully installed by this call is a rollback candidate.
            // Never remove an older entry, the imported source, or any shared user data.
            if createdOriginal { try? FileManager.default.removeItem(at: originalURL) }
            throw error
        }
        return originalURL
    }

    private func verifiedSource(
        documentId: String,
        expectedSHA256: String
    ) throws -> (record: NativeLegalDocumentRecord, url: URL)? {
        try validate(documentId: documentId, expectedSHA256: expectedSHA256)
        let originalURL = originalURL(for: documentId)
        let indexURL = indexURL(for: documentId)
        guard try verifiedOriginal(at: originalURL, expectedSHA256: expectedSHA256) != nil,
              let record = try recordIfPresent(at: indexURL, documentId: documentId, expectedSHA256: expectedSHA256) else {
            return nil
        }
        return (record, originalURL)
    }

    private func validate(documentId: String, expectedSHA256: String) throws {
        guard dataRoot.isFileURL else { throw NativeDocumentStoreError.invalidDataRoot }
        guard Self.isValidDocumentID(documentId) else { throw NativeDocumentStoreError.invalidDocumentID }
        guard Self.isValidDigest(expectedSHA256) else { throw NativeDocumentStoreError.invalidSHA256 }
    }

    private static func isValidDocumentID(_ documentId: String) -> Bool {
        let bytes = documentId.utf8
        return (1...128).contains(bytes.count)
            && documentId != "."
            && documentId != ".."
            && bytes.allSatisfy(validIDBytes.contains)
    }

    private static func isValidDigest(_ digest: String) -> Bool {
        digest.utf8.count == 64 && digest.utf8.allSatisfy(validDigestBytes.contains)
    }

    private static func sha256(_ data: Data) -> String {
        CryptoKit.SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private var documentsDirectory: URL {
        dataRoot.appendingPathComponent(Self.documentsDirectoryName, isDirectory: true).standardizedFileURL
    }

    private var indexDirectory: URL {
        dataRoot.appendingPathComponent(Self.indexDirectoryName, isDirectory: true).standardizedFileURL
    }

    private func originalURL(for documentId: String) -> URL {
        documentsDirectory.appendingPathComponent(documentId, isDirectory: false).standardizedFileURL
    }

    private func indexURL(for documentId: String) -> URL {
        indexDirectory.appendingPathComponent("\(documentId).json", isDirectory: false).standardizedFileURL
    }

    private func verifiedOriginal(at url: URL, expectedSHA256: String) throws -> Data? {
        guard let data = try readRegularFile(at: url, maximumBytes: nil) else { return nil }
        guard Self.sha256(data) == expectedSHA256 else { throw NativeDocumentStoreError.conflictingCache }
        return data
    }

    private func recordIfPresent(
        at url: URL,
        documentId: String,
        expectedSHA256: String
    ) throws -> NativeLegalDocumentRecord? {
        guard let data = try readRegularFile(at: url, maximumBytes: Self.maximumIndexBytes) else { return nil }
        guard let record = try? JSONDecoder().decode(NativeLegalDocumentRecord.self, from: data),
              record.documentId == documentId,
              record.sha256 == expectedSHA256,
              Self.isValidDocumentID(record.documentId),
              Self.isValidDigest(record.sha256) else {
            throw NativeDocumentStoreError.conflictingCache
        }
        return record
    }

    private func readRegularFile(at url: URL, maximumBytes: Int?) throws -> Data? {
        guard isResolvedCachePath(url) else { throw NativeDocumentStoreError.conflictingCache }
        let attributes: [FileAttributeKey: Any]
        do {
            attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        } catch {
            if Self.isMissingFileError(error) { return nil }
            throw error
        }
        guard attributes[.type] as? FileAttributeType == .typeRegular else {
            throw NativeDocumentStoreError.conflictingCache
        }
        if let maximumBytes {
            guard let size = (attributes[.size] as? NSNumber)?.int64Value,
                  size >= 0 && size <= Int64(maximumBytes) else {
                throw NativeDocumentStoreError.conflictingCache
            }
        }
        return try Data(contentsOf: url, options: [.mappedIfSafe])
    }

    /// Resolves existing ancestors before comparing paths, so a cache-directory or final-file
    /// symlink cannot turn the validated ID into a reference outside the explicit root.
    private func isResolvedCachePath(_ url: URL) -> Bool {
        guard dataRoot.isFileURL, url.isFileURL else { return false }
        let resolvedRoot = dataRoot.resolvingSymlinksInPath().standardizedFileURL
        let resolvedURL = url.resolvingSymlinksInPath().standardizedFileURL
        let actualParent = resolvedURL.deletingLastPathComponent().path
        let allowedParents = [
            resolvedRoot.appendingPathComponent(Self.documentsDirectoryName, isDirectory: true).standardizedFileURL.path,
            resolvedRoot.appendingPathComponent(Self.indexDirectoryName, isDirectory: true).standardizedFileURL.path,
        ]
        return allowedParents.contains(actualParent)
    }

    private func ensureDirectories() throws {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: dataRoot.path, isDirectory: &isDirectory) {
            guard isDirectory.boolValue else { throw NativeDocumentStoreError.cacheWriteFailed }
        } else {
            try FileManager.default.createDirectory(
                at: dataRoot,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dataRoot.path)
        }
        try ensurePrivateDirectory(documentsDirectory)
        try ensurePrivateDirectory(indexDirectory)
    }

    private func ensurePrivateDirectory(_ url: URL) throws {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType == .typeDirectory else {
                throw NativeDocumentStoreError.cacheWriteFailed
            }
        } catch {
            guard Self.isMissingFileError(error) else { throw error }
            try FileManager.default.createDirectory(
                at: url,
                withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700]
            )
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        }
    }

    /// The destination appears only after a fully synchronised, mode-0600 temporary file is
    /// renamed within its cache directory. `.withoutOverwriting` protects even a temp-name hit.
    private func writeNewFileAtomically(_ data: Data, to destination: URL) throws {
        let temporary = destination.deletingLastPathComponent()
            .appendingPathComponent(".native-document-\(UUID().uuidString).tmp", isDirectory: false)
        var temporaryCreated = false
        var openHandle: FileHandle?
        do {
            try Data().write(to: temporary, options: [.withoutOverwriting])
            temporaryCreated = true
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path)
            let handle = try FileHandle(forWritingTo: temporary)
            openHandle = handle
            try handle.write(contentsOf: data)
            try handle.synchronize()
            try handle.close()
            openHandle = nil
            try FileManager.default.moveItem(at: temporary, to: destination)
        } catch {
            if let openHandle { try? openHandle.close() }
            if temporaryCreated { try? FileManager.default.removeItem(at: temporary) }
            throw error
        }
    }

    private static func isMissingFileError(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileReadNoSuchFileError
    }
}
