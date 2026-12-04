import Foundation
import PDFKit

enum SchematicSearch {
    struct Hit: Equatable {
        let page: Int
        let range: NSRange
    }

    struct Result {
        var hits: [Hit] = []
        var hasText = false
    }

    static let limit = 2_000

    static func ranges(in text: NSString, query: String, limit: Int) -> [NSRange] {
        guard !query.isEmpty, limit > 0 else { return [] }
        var matches: [NSRange] = []
        var offset = 0
        while offset < text.length, matches.count < limit {
            let match = text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive],
                                   range: NSRange(location: offset, length: text.length - offset))
            guard match.location != NSNotFound, match.length > 0 else { break }
            matches.append(match)
            offset = NSMaxRange(match)
        }
        return matches
    }

    /// A separate PDFDocument keeps PDFKit objects used for rendering on the UI thread.
    static func find(_ query: String, in source: URL, cancelled: () -> Bool) -> Result {
        guard let document = PDFDocument(url: source), !document.isLocked else { return Result() }
        var result = Result()
        for index in 0..<document.pageCount {
            if cancelled() { return Result() }
            autoreleasepool {
                guard let text = document.page(at: index)?.string,
                      text.rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines.inverted) != nil else { return }
                result.hasText = true
                let remaining = limit - result.hits.count
                result.hits.append(contentsOf: ranges(in: text as NSString, query: query, limit: remaining)
                    .map { Hit(page: index, range: $0) })
            }
            if result.hits.count >= limit { break }
        }
        return result
    }
}
