import Foundation

/// Turns pasted text into task titles, one per line.
///
/// Lists copied out of notes and documents arrive with their markers on, and a
/// task called "- [ ] jam" is not what anyone meant.
enum PastedLines {
    static func titles(in text: String) -> [String] {
        text.components(separatedBy: .newlines).compactMap { line in
            let title = line
                .trimmingCharacters(in: .whitespaces)
                // A bullet, a tick box, or both. The bullet needs the space
                // after it, so "-5 degrees" keeps its minus.
                .replacingOccurrences(
                    of: #"^([-*•]\s+)?(\[[ xX]?\]\s*)?"#,
                    with: "",
                    options: .regularExpression
                )
                .trimmingCharacters(in: .whitespaces)
            return title.isEmpty ? nil : title
        }
    }
}
