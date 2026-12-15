import UIKit

public func findSubstringRanges(in string: String, query: String) -> ([Range<String.Index>], String) {
    var ranges: [Range<String.Index>] = []
    let queryWords = query.split { !$0.isLetter && !$0.isNumber && $0 != "#" && $0 != "@" }.filter { !$0.isEmpty && !["#", "@"].contains($0) }.map { $0.lowercased() }
    
    let text = string.lowercased()
    let searchRange = text.startIndex ..< text.endIndex
    text.enumerateSubstrings(in: searchRange, options: .byWords) { (rawSubstring, rawRange, _, _) in
        guard let rawSubstring = rawSubstring else {
            return
        }
        var substrings: [(String, Range<String.Index>)] = []
        if let index = rawSubstring.firstIndex(of: "'") {
            let leftString = String(rawSubstring[..<index])
            let rightString = String(rawSubstring[rawSubstring.index(after: index)...])
            if !leftString.isEmpty {
                substrings.append((leftString, rawRange.lowerBound ..< text.index(rawRange.lowerBound, offsetBy: leftString.count)))
            }
            if !rightString.isEmpty {
                substrings.append((rightString, text.index(rawRange.lowerBound, offsetBy: leftString.count + 1) ..< rawRange.upperBound))
            }
        } else {
            substrings.append((rawSubstring, rawRange))
        }
        
        for (substring, range) in substrings {
            for var word in queryWords {
                var hasLeadingSymbol = false
                if word.hasPrefix("#") || word.hasPrefix("@") {
                    hasLeadingSymbol = true
                    word.removeFirst()
                }
                if word.isEmpty {
                    continue
                }
                // Highlight the exact occurrences of the query word inside this
                // word, not just matches at its start: a query may occur in the
                // middle of a word (notably CJK text, where a word can be a whole
                // unbroken run), and only the matched characters should light up.
                var foundAny = false
                var searchFrom = substring.startIndex
                while searchFrom < substring.endIndex, let found = substring[searchFrom...].range(of: word) {
                    let startOffset = substring.distance(from: substring.startIndex, to: found.lowerBound)
                    let endOffset = substring.distance(from: substring.startIndex, to: found.upperBound)
                    var matchRange = text.index(range.lowerBound, offsetBy: startOffset) ..< text.index(range.lowerBound, offsetBy: endOffset)
                    if hasLeadingSymbol && matchRange.lowerBound > searchRange.lowerBound {
                        let before = text.index(before: matchRange.lowerBound)
                        if text[before] == "#" || text[before] == "@" {
                            matchRange = before ..< matchRange.upperBound
                        }
                    }
                    ranges.append(matchRange)
                    foundAny = true
                    searchFrom = found.upperBound
                }
                if foundAny {
                    continue
                }
                // No exact occurrence: fall back to the previous fuzzy prefix
                // match, highlighting only the matched prefix.
                var count = 0
                inner: for (c1, c2) in zip(word, substring) {
                    if c1 != c2 {
                        break inner
                    }
                    count += 1
                }
                if count > 0 {
                    let length = Double(max(word.count, substring.count))
                    if length > 0 {
                        let difference = abs(length - Double(count))
                        let rating = difference / length
                        if rating < 0.37 {
                            var matchRange = range.lowerBound ..< text.index(range.lowerBound, offsetBy: count)
                            if hasLeadingSymbol && matchRange.lowerBound > searchRange.lowerBound {
                                let before = text.index(before: matchRange.lowerBound)
                                if text[before] == "#" || text[before] == "@" {
                                    matchRange = before ..< matchRange.upperBound
                                }
                            }
                            ranges.append(matchRange)
                        }
                    }
                }
            }
        }
    }
    return (ranges, text)
}
