import Foundation

/// "Los cipotes" said at a normal pace has one "s", not two, so Parakeet writes "los hipotes" (beta 31). No push for "cipotes"
/// got it back on the Mac: the sound isn't there. The spelling tells, though: after a word that ends in "s" comes one that
/// doesn't exist, and with a "c", "s" or "z" for its first letter it would be on the lists.
public enum SwallowedS {
    typealias Token = SpokenCleanup.Token

    /// - Parameter isReal: a word that exists: never touched.
    public static func restore(_ text: String, words: HintWords, isReal: (String) -> Bool) -> HintSplice.Result {
        guard !words.isEmpty else { return .init(text: text, changes: 0) }
        var pieces = text.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        var changes = 0
        for index in pieces.indices.dropFirst() {
            let before = Token(pieces[index - 1])
            // Said without a stop between them.
            guard before.trail.isEmpty, before.key.hasSuffix("s") else { continue }
            var token = Token(pieces[index])
            // A capital makes it somebody's name ("This is Amaria").
            guard token.lead.isEmpty, token.core.count >= 4, token.core.first?.isLowercase == true, !words.contains(token.core), !isReal(token.core),
                  let whole = whole(token.core, words: words) else { continue }
            token.core = whole
            pieces[index] = token.text
            changes += 1
        }
        return .init(text: changes > 0 ? pieces.joined(separator: " ") : text, changes: changes)
    }

    /// "hipotes" or "ipotes" → "cipotes", when exactly one listed word fits.
    private static func whole(_ word: String, words: HintWords) -> String? {
        let letters = word.lowercased()
        guard let first = letters.first else { return nil }
        let rest = first == "h" ? String(letters.dropFirst()) : letters
        // The sound is an "s" only before a vowel, and "c" only says it before "e" and "i".
        guard let vowel = rest.first, "aeiouáéíóú".contains(vowel) else { return nil }
        let fits = ("eiéí".contains(vowel) ? ["c", "s", "z"] : ["s", "z"]).map { $0 + rest }.filter(words.contains)
        return fits.count == 1 ? fits[0] : nil
    }
}
