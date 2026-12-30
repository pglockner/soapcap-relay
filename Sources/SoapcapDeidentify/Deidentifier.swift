import Foundation

public struct Deidentified: Equatable, Sendable {
    public let text: String
    /// One line, e.g. "4 identifying details replaced (first name, phone)".
    public let summary: String
    /// Whether any of what was replaced is a name (first name, last name,
    /// username). A model that has stopped working still finds dates and
    /// numbers, so the summary alone can't say this.
    public let namesFound: Bool

    public init(text: String, summary: String, namesFound: Bool = true) {
        self.text = text
        self.summary = summary
        self.namesFound = namesFound
    }
}

public enum DeidentifyError: Error, LocalizedError {
    case lineCountChanged

    public var errorDescription: String? { "De-identifying changed the number of lines, so the result was discarded." }
}

/// Replaces identifying text with numbered tokens. Best effort: the model
/// misses things, so the result still needs reading before it is shared.
/// Any failure throws; text is never passed through unchanged by mistake.
public struct Deidentifier: Sendable {
    let detector: any PIIDetector

    public init(detector: any PIIDetector) { self.detector = detector }

    public func deidentify(_ text: String, kind: LabeledText.Kind) async throws -> Deidentified {
        let labeled = LabeledText(text, kind: kind)
        let body = labeled.body
        var spans: [Span] = []
        if !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            spans = SpanFilter.usable(try await detector.spans(in: body), in: body) + Rules.spans(in: body)
            spans = SpanFilter.splitAtLineBreaks(spans, in: body)
            // The names found give way to all that is to go for them.
            spans = spans.filter { !Self.nameLabels.contains($0.label) } + RepeatNames.spans(in: body, found: spans)
            spans = SpanFilter.mergingOverlaps(spans)
            // Then places, and last initials, each only where nothing else goes, so no name changes for them.
            spans = SpanFilter.mergingOverlaps(spans + RepeatPlaces.spans(in: body, found: spans))
            spans += SpanFilter.apart(Initials.spans(in: body), from: spans)
        }
        let (redacted, summary) = Redactor.redact(body, spans)
        guard let joined = labeled.rejoined(with: redacted) else { throw DeidentifyError.lineCountChanged }
        // Of the merged spans: a name inside a longer one wasn't replaced as a name.
        let namesFound = spans.contains { Self.nameLabels.contains($0.label) }
        return Deidentified(text: joined, summary: summary, namesFound: namesFound)
    }

    /// The labels that are a person's name. USERNAME counts: the model
    /// sometimes takes a lone first name for one.
    static let nameLabels: Set<String> = ["FIRST_NAME", "LAST_NAME", "USERNAME"]
}
