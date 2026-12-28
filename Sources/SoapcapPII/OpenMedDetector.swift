import Foundation
import OpenMedKit
import SoapcapDeidentify
import Tokenizers

/// OpenMed's on-device PII model, loaded from a folder that holds its
/// weights and tokenizer. It never uses the network.
public actor OpenMedDetector: PIIDetector {
    public static let confidence: Float = 0.5
    /// How one pass cuts the text: chunks of `limit` tokens, each sharing
    /// `overlap` with the next.
    public typealias Window = (limit: Int, overlap: Int)

    /// The detection pass: short chunks that half-overlap, so every word is
    /// at least a quarter-chunk from an edge in one of them.
    public static let detection: Window = (limit: 128, overlap: 64)
    /// The context pass: soapcap's long layout, just under the model's
    /// 512-token ceiling, which gives each word the most surrounding text.
    public static let context: Window = (limit: 480, overlap: 128)

    /// The text is read once per pass and the findings are merged. The
    /// model's score for a word shifts with what else is in its chunk, so
    /// one cut alone misses things another catches.
    ///
    /// soapcap's helper pairs the context pass with 256/32 instead. In this
    /// runtime that pair left an employer and an insurer in soapcap's sample
    /// 06; this pair removes everything the helper removes from its samples.
    public static let windows = [detection, context]

    private let directory: URL
    private let windows: [Window]
    private var model: (pii: OpenMed, tokenizer: any Tokenizer)?

    public init(directory: URL = ModelFiles.directory, windows: [Window] = OpenMedDetector.windows) {
        self.directory = directory
        self.windows = windows
    }

    /// The runtime keeps the memory the model took for later use, which is
    /// most of it, until it is told not to.
    isolated deinit {
        guard model != nil else { return }
        model = nil
        OpenMed.clearRuntimeMemoryCache()
    }

    public func spans(in text: String) async throws -> [Span] {
        let model = try await loaded()
        let windows = windows
        return try Self.spans(in: text, tokens: { model.tokenizer.tokenize(text: $0) }) { read in
            try windows.flatMap { window in
                try model.pii.extractPIIChunked(read, confidenceThreshold: Self.confidence,
                                                chunkTokenLimit: window.limit, tokenOverlap: window.overlap)
            }
        }
    }

    /// What one reading of `text` gives: `find` reads a copy the tokenizer
    /// can follow, and its findings are placed in the text as written.
    static func spans(in text: String, tokens: (String) -> [String],
                      find: (String) throws -> [EntityPrediction]) throws -> [Span] {
        let read = Legible.copy(of: text, tokens: tokens)
        return try find(read).map { try span($0, in: text) } + Legible.addresses(in: text, copiedAs: read)
    }

    /// Where a finding stands in `text`. One that is empty or lies past the
    /// end has lost its place, and then none of the model's work can be
    /// trusted to be where it says.
    static func span(_ entity: EntityPrediction, in text: String) throws -> Span {
        // Offsets are Unicode scalars; a span must not split a character.
        guard entity.start >= 0, entity.start < entity.end, entity.end <= text.unicodeScalars.count,
              let whole = entity.snappedToGraphemeBoundaries(in: text), let range = whole.range(in: text)
        else { throw UnplacedFinding() }
        return Span(range, Policy.canonicalLabel(for: whole.label), confidence: Double(whole.confidence))
    }

    /// The model, loaded on first use. Its files are checked first, so a
    /// copy that changed since it was installed is never loaded.
    private func loaded() async throws -> (pii: OpenMed, tokenizer: any Tokenizer) {
        if let model { return model }
        try ModelFiles.verify(in: directory)
        let tokenizer = try await AutoTokenizer.from(modelFolder: directory)
        // Someone else may have asked meanwhile, and one in memory is enough.
        if let model { return model }
        let fresh = (try OpenMed(backend: .mlx(modelDirectoryURL: directory), allowNetworkAccess: false), tokenizer)
        model = fresh
        return fresh
    }
}

struct UnplacedFinding: LocalizedError {
    var errorDescription: String? { "The de-identification model lost its place in the text, so nothing was de-identified." }
}
