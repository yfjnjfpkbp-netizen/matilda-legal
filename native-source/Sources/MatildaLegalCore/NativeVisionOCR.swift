import CoreGraphics
import CoreVideo
import Foundation
import PDFKit
import Vision

/// Host-native, read-only OCR for PDF bytes that the caller is already permitted to read.
///
/// PDF pages are rasterised with PDFKit/CoreGraphics and recognised locally by Vision.
/// No PDF text extraction, network service, model, or runtime relay is used. Work is
/// actor-isolated but deliberately not isolated to the main actor.
public actor NativeVisionOCR {
    public static let absoluteMaximumPagesPerRequest = 50
    public static let absoluteMaximumRenderDimension = 4_096

    /// A rectangle in normalised PDF media-box coordinates (origin at bottom-left).
    public struct NormalizedCrop: Sendable, Equatable, Codable {
        public var x: Double
        public var y: Double
        public var width: Double
        public var height: Double

        public init(x: Double, y: Double, width: Double, height: Double) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }

        public static let fullPage = NormalizedCrop(x: 0, y: 0, width: 1, height: 1)

        fileprivate var isValid: Bool {
            let values = [x, y, width, height]
            return values.allSatisfy { $0.isFinite }
                && x >= 0 && y >= 0 && width > 0 && height > 0
                && x + width <= 1 && y + height <= 1
        }
    }

    public struct Request: Sendable {
        public var pdfData: Data
        /// One-based source PDF page numbers. Nil selects every page, subject to the limit.
        public var pageNumbers: [Int]?
        /// Crop applied to every selected page in normalised PDF media-box coordinates.
        public var crop: NormalizedCrop
        public var maximumPageCount: Int
        /// Maximum pixel width or height of an individual rendered page (including crops).
        public var maximumRenderDimension: Int

        public init(
            pdfData: Data,
            pageNumbers: [Int]? = nil,
            crop: NormalizedCrop = .fullPage,
            maximumPageCount: Int = 25,
            maximumRenderDimension: Int = 2_600
        ) {
            self.pdfData = pdfData
            self.pageNumbers = pageNumbers
            self.crop = crop
            self.maximumPageCount = maximumPageCount
            self.maximumRenderDimension = maximumRenderDimension
        }
    }

    public enum PageStatus: String, Sendable, Equatable, Codable {
        /// Vision returned at least one non-empty text candidate.
        case recognised
        /// Vision completed but found no non-empty text candidates.
        case empty
        /// The source page could not be accessed or rasterised.
        case unreadable
        /// Vision attempted the page but returned an error.
        case recognitionFailed
    }

    public struct PageResult: Sendable, Equatable, Codable {
        /// Original one-based PDF page number, independent of selection order.
        public var pageNumber: Int
        public var status: PageStatus
        public var text: String
        /// Arithmetic mean of the first candidates returned for recognised observations.
        public var meanConfidence: Double?
        public var observationCount: Int
        public var errorDescription: String?

        public init(
            pageNumber: Int,
            status: PageStatus,
            text: String = "",
            meanConfidence: Double? = nil,
            observationCount: Int = 0,
            errorDescription: String? = nil
        ) {
            self.pageNumber = pageNumber
            self.status = status
            self.text = text
            self.meanConfidence = meanConfidence
            self.observationCount = observationCount
            self.errorDescription = errorDescription
        }
    }

    public struct Report: Sendable, Equatable, Codable {
        public var pages: [PageResult]
        public var totalPDFPageCount: Int
        public var requestedPageNumbers: [Int]?
        public var processedPageCount: Int
        public var recognisedPageCount: Int
        public var emptyPageCount: Int
        public var failedOrUnreadablePageCount: Int
        /// True only when the results account for every page in the source PDF.
        public var coversEntireDocument: Bool

        public init(
            pages: [PageResult],
            totalPDFPageCount: Int,
            requestedPageNumbers: [Int]?,
            coversEntireDocument: Bool
        ) {
            self.pages = pages
            self.totalPDFPageCount = totalPDFPageCount
            self.requestedPageNumbers = requestedPageNumbers
            self.processedPageCount = pages.count
            self.recognisedPageCount = pages.filter { $0.status == .recognised }.count
            self.emptyPageCount = pages.filter { $0.status == .empty }.count
            self.failedOrUnreadablePageCount = pages.filter {
                $0.status == .recognitionFailed || $0.status == .unreadable
            }.count
            self.coversEntireDocument = coversEntireDocument
        }
    }

    public enum OCRInputError: Error, Sendable, Equatable, CustomStringConvertible {
        case invalidPDF
        case invalidPageNumber(Int)
        case duplicatePageNumber(Int)
        case emptyPageSelection
        case invalidMaximumPageCount
        case pageLimitExceeded(requested: Int, limit: Int)
        case invalidMaximumRenderDimension
        case invalidCrop

        public var description: String {
            switch self {
            case .invalidPDF:
                return "The input bytes are not a readable PDF document."
            case .invalidPageNumber(let page):
                return "PDF page numbers are one-based and must be positive; received \(page)."
            case .duplicatePageNumber(let page):
                return "PDF page \(page) occurs more than once in the selection."
            case .emptyPageSelection:
                return "An explicit PDF page selection must not be empty."
            case .invalidMaximumPageCount:
                return "maximumPageCount must be between 1 and \(NativeVisionOCR.absoluteMaximumPagesPerRequest)."
            case .pageLimitExceeded(let requested, let limit):
                return "The selection requires \(requested) pages, exceeding the request limit of \(limit)."
            case .invalidMaximumRenderDimension:
                return "maximumRenderDimension must be between 256 and \(NativeVisionOCR.absoluteMaximumRenderDimension) pixels."
            case .invalidCrop:
                return "The crop must be finite, have positive size, and fit within normalised PDF bounds."
            }
        }
    }

    public init() {}

    public func recognise(_ request: Request) async throws -> Report {
        try validate(request)
        guard let document = PDFDocument(data: request.pdfData) else {
            throw OCRInputError.invalidPDF
        }

        let totalPageCount = document.pageCount
        let selectedPages: [Int]
        if let requested = request.pageNumbers {
            selectedPages = requested
        } else {
            guard totalPageCount <= request.maximumPageCount else {
                throw OCRInputError.pageLimitExceeded(
                    requested: totalPageCount,
                    limit: request.maximumPageCount
                )
            }
            selectedPages = totalPageCount == 0 ? [] : Array(1...totalPageCount)
        }

        var results: [PageResult] = []
        results.reserveCapacity(selectedPages.count)
        for pageNumber in selectedPages {
            try Task.checkCancellation()
            guard pageNumber <= totalPageCount, let page = document.page(at: pageNumber - 1) else {
                results.append(PageResult(
                    pageNumber: pageNumber,
                    status: .unreadable,
                    errorDescription: "Source PDF page \(pageNumber) does not exist; document has \(totalPageCount) pages."
                ))
                continue
            }
            results.append(recognise(page: page, pageNumber: pageNumber, request: request))
            try Task.checkCancellation()
        }

        let resultNumbers = Set(results.map(\.pageNumber))
        let allDocumentPages = Set(1...max(totalPageCount, 1))
        let coversEntireDocument = totalPageCount == 0
            ? resultNumbers.isEmpty
            : resultNumbers.count == totalPageCount && resultNumbers == allDocumentPages
        return Report(
            pages: results,
            totalPDFPageCount: totalPageCount,
            requestedPageNumbers: request.pageNumbers,
            coversEntireDocument: coversEntireDocument
        )
    }

    private func validate(_ request: Request) throws {
        guard request.maximumPageCount > 0,
              request.maximumPageCount <= Self.absoluteMaximumPagesPerRequest else {
            throw OCRInputError.invalidMaximumPageCount
        }
        guard request.maximumRenderDimension >= 256,
              request.maximumRenderDimension <= Self.absoluteMaximumRenderDimension else {
            throw OCRInputError.invalidMaximumRenderDimension
        }
        guard request.crop.isValid else { throw OCRInputError.invalidCrop }

        if let pages = request.pageNumbers {
            guard !pages.isEmpty else { throw OCRInputError.emptyPageSelection }
            var seen = Set<Int>()
            for page in pages {
                guard page > 0 else { throw OCRInputError.invalidPageNumber(page) }
                guard seen.insert(page).inserted else {
                    throw OCRInputError.duplicatePageNumber(page)
                }
            }
            guard pages.count <= request.maximumPageCount else {
                throw OCRInputError.pageLimitExceeded(
                    requested: pages.count,
                    limit: request.maximumPageCount
                )
            }
        }
    }

    private func recognise(
        page: PDFPage,
        pageNumber: Int,
        request: Request
    ) -> PageResult {
        guard let pixelBuffer = render(page: page, request: request) else {
            return PageResult(
                pageNumber: pageNumber,
                status: .unreadable,
                errorDescription: "PDFKit/CoreGraphics could not rasterise source PDF page \(pageNumber)."
            )
        }

        let visionRequest = VNRecognizeTextRequest()
        // Revision 1 is the native local recogniser available on the macOS 13 baseline.
        // Pinning avoids host OS changes to the default request revision.
        visionRequest.revision = VNRecognizeTextRequestRevision1
        visionRequest.recognitionLevel = .fast
        visionRequest.recognitionLanguages = ["en-US"]
        visionRequest.usesLanguageCorrection = true
        do {
            try Task.checkCancellation()
            let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
            try handler.perform([visionRequest])
        } catch {
            let nsError = error as NSError
            return PageResult(
                pageNumber: pageNumber,
                status: .recognitionFailed,
                errorDescription: "Vision recognition failed: \(String(reflecting: error)); domain=\(nsError.domain); code=\(nsError.code); description=\(nsError.localizedDescription); userInfo=\(nsError.userInfo)"
            )
        }

        let observations = visionRequest.results ?? []
        let lines = observations.compactMap { observation in
            observation.topCandidates(1).first
        }.filter { !$0.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !lines.isEmpty else {
            return PageResult(pageNumber: pageNumber, status: .empty)
        }
        let confidence = lines.reduce(0.0) { $0 + Double($1.confidence) } / Double(lines.count)
        return PageResult(
            pageNumber: pageNumber,
            status: .recognised,
            text: lines.map(\.string).joined(separator: "\n"),
            meanConfidence: confidence,
            observationCount: lines.count
        )
    }

    private func render(page: PDFPage, request: Request) -> CVPixelBuffer? {
        let mediaBox = page.bounds(for: .mediaBox)
        guard mediaBox.width.isFinite, mediaBox.height.isFinite,
              mediaBox.width > 0, mediaBox.height > 0 else { return nil }

        let crop = request.crop
        let cropBounds = CGRect(
            x: mediaBox.origin.x + mediaBox.width * crop.x,
            y: mediaBox.origin.y + mediaBox.height * crop.y,
            width: mediaBox.width * crop.width,
            height: mediaBox.height * crop.height
        )
        let scale = min(
            CGFloat(request.maximumRenderDimension) / max(cropBounds.width, cropBounds.height),
            4.0
        )
        guard scale.isFinite, scale > 0 else { return nil }
        let pixelWidth = Int((cropBounds.width * scale).rounded(.up))
        let pixelHeight = Int((cropBounds.height * scale).rounded(.up))
        guard pixelWidth > 0, pixelHeight > 0,
              pixelWidth <= Self.absoluteMaximumRenderDimension,
              pixelHeight <= Self.absoluteMaximumRenderDimension else { return nil }

        var optionalBuffer: CVPixelBuffer?
        let attributes: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
        ]
        guard CVPixelBufferCreate(
            kCFAllocatorDefault,
            pixelWidth,
            pixelHeight,
            kCVPixelFormatType_32BGRA,
            attributes as CFDictionary,
            &optionalBuffer
        ) == kCVReturnSuccess, let pixelBuffer = optionalBuffer,
              CVPixelBufferLockBaseAddress(pixelBuffer, []) == kCVReturnSuccess,
              let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

        guard let context = CGContext(
            data: baseAddress,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        ) else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
        context.interpolationQuality = .high
        context.saveGState()
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -cropBounds.origin.x, y: -cropBounds.origin.y)
        page.draw(with: .mediaBox, to: context)
        context.restoreGState()
        return pixelBuffer
    }
}
