import Foundation

extension String {

    /// The length the server measures: UTF-16 units, which is JavaScript's
    /// `length` in the Edge Functions. Postgres's `char_length` counts code
    /// points, never more than this, so text within it passes both.
    ///
    /// `count` is not that length. It counts what the student sees, so a
    /// family emoji is 1 there and 11 here: a 200-character title of emoji
    /// passed the app and was refused by the server.
    var serverLength: Int { utf16.count }

    /// This text cut to at most `limit` as the server counts, dropping whole
    /// characters from the end so an emoji or an accent is never split.
    func cappedForServer(_ limit: Int) -> String {
        guard serverLength > limit else { return self }
        var kept = ""
        var used = 0
        for character in self {
            let size = character.utf16.count
            guard used + size <= limit else { break }
            kept.append(character)
            used += size
        }
        return kept
    }
}
