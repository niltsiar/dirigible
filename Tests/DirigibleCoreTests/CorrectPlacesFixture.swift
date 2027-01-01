import Foundation

@testable import DirigibleCore

/// A session with `text` on the host track: each part between white space is a word of 1 000 frames, or the whole text
/// is one cue.
func phraseSession(_ text: String, asCue: Bool = false) throws -> Session {
    var session = try transcriptSession()
    try session.place(Clip(id: "H", file: "h", start: 0, offset: 0, length: 1_000_000), on: "host")
    let parts = asCue ? [text] : text.split(separator: " ").map(String.init)
    session.addWords(
        parts.enumerated().map { ($0 + 1, Frames($0 * 1_000)..<Frames(($0 + 1) * 1_000), $1) }, file: "h")
    return session
}

extension Session {
    var hostText: String { words(on: ["host"]).map(\.text).joined(separator: " ") }

    /// The host text with the new text of each place put in by position.
    func hostText(with places: [CorrectionPlace]) -> String {
        var parts: [String] = []
        var starts: [WordOccurrence: Int] = [:]
        for word in words(on: ["host"]) {
            starts[word.occurrence] = parts.count
            parts += word.text.split(separator: " ").map(String.init)
        }
        for place in places.reversed() {
            let start = starts[place.words[0].occurrence]! + place.parts.lowerBound
            parts.replaceSubrange(
                start..<(start + place.parts.count), with: place.newText.split(separator: " ").map(String.init))
        }
        return parts.joined(separator: " ")
    }
}

/// The texts of the rule for a place (decision 0055, All places).
enum PlaceCases {
    /// A text, the old phrase, the new one, and the text after the correction of all places.
    static let all: [(text: String, old: String, new: String, want: String)] = [
        ("uso Cloud, Codex y cloud. Cloud es", "Cloud,", "Claude,", "uso Claude, Codex y Claude. Claude es"),
        ("Cloud, y cloud.", "Cloud,", "Claude", "Claude y Claude."),
        ("La gente dice. la gente, no", "la gente", "el agente", "El agente dice. el agente, no"),
        ("Iphone y iphone.", "iphone", "iPhone", "iPhone y iPhone."),
        ("C, (C) c.", "C", "C#", "C#, (C#) C#."),
        ("Cloud, y cloud", "cloud", "Cloud Code", "Cloud Code, y Cloud Code"),
        ("Claude Code y Claude, no", "Claude", "Claude Code", "Claude Code y Claude Code, no"),
        ("el agente y la gente", "gente", "persona", "el agente y la persona"),
        (
            "Con cloud, con el chatgpt", "con Cloud, con el ChatGPT", "con Claude, con el ChatGPT",
            "Con Claude, con el chatgpt"
        ),
        ("pod cast, Pod cast.", "pod cast", "podcast", "podcast, Podcast."),
        ("no no no", "no no", "si", "si no"),
        ("net y Net.", "net", ".NET", ".NET y .NET."),
        ("so - so, so so", "so so", "so", "so, so"),
        ("uh, hola Uh.", "uh", "", "hola"),
        ("usa Claude Code. Claude Code, no", "Claude Code", "Claude", "usa Claude. Claude, no"),
        ("The store. the store", "the store", "store", "Store. store"),
        ("one two three, four", "one two three", "one three", "one three, four"),
        ("a b, c", "a b c", "a c", "a, c"),
        ("Cloud Cloud", "cloud", "Claude", "Claude Claude"),
        ("cloud cloud", "cloud", "Cloud Code", "Cloud Code Cloud Code"),
        ("José y Jose, jose.", "Jose", "José", "José y José, José."),
        ("C y C# y .NET", "C", "Go", "Go y C# y .NET"),
        ("C# y C, c#.", "C", "C#", "C# y C#, c#."),
        (".NET y net, \".NET\" y (net)", "net", ".NET", ".NET y .NET, \".NET\" y (.NET)"),
        ("usa .net. .NET, no", ".net", ".NET", "usa .NET. .NET, no"),
        ("C++ y C, C", "C", "C++", "C++ y C++, C++"),
        ("dice \"cloud\" y «Cloud».", "cloud", "Claude", "dice \"Claude\" y «Claude»."),
        ("el pais, \"el pais\" y «el pais»", "el pais", "\"El País\"", "\"El País\", \"El País\" y «El País»"),
        ("Yahoo, Yahoo! y Yahoo.", "Yahoo", "Yahoo!", "Yahoo!, Yahoo! y Yahoo!."),
        ("Cloud, Codex y cloud Codex", "Cloud, Codex", "Claude Code, Codex", "Claude Code, Codex y Claude Code Codex"),
        ("uno dos y Uno, dos", "uno dos", "uno, dos", "uno, dos y Uno, dos"),
        ("el papa y mi papá, Papa", "papa", "Papa", "el Papa y mi papá, Papa"),
        ("un año, un ano", "ano", "año", "un año, un año"),
        ("Claude, claude. CLAUDE", "claude", "Claude", "Claude, Claude. Claude"),
        ("...cloud y .cloud", "cloud", "Claude", "...Claude y .cloud"),
        ("Tom & Jerry, Tom Jerry", "Tom Jerry", "Tom y Jerry", "Tom & Jerry, Tom y Jerry"),
        ("A & B", "&", "y", "A & B"),
        ("...net y \u{2026}net", "net", ".NET", "\u{2026}.NET y \u{2026}.NET"),
        ("Cloud, cloud, y Cloud", "Cloud,", "Cloud.", "Cloud. Cloud. y Cloud"),
        ("cloud code y cloud", "cloud", "Cloud Code", "cloud code y Cloud Code"),
        ("¿Cloud? ¡cloud!", "cloud", "Claude", "¿Claude? ¡Claude!"),
        ("cloud\u{FF0C} cloud\u{3002}", "cloud\u{FF0C}", "Claude\u{FF0C}", "Claude\u{FF0C} Claude\u{3002}"),
        ("\u{FF02}cloud\u{FF02}", "cloud", "\"Claude\"", "\u{FF02}Claude\u{FF02}"),
        ("C\u{FF03} y C\u{FF0C}", "C", "Go", "C\u{FF03} y Go\u{FF0C}"),
    ]

    /// The marks of a sentence in other scripts: full width, ideographic, Arabic, and the danda.
    static let marksOfOtherScripts = [
        "\u{FF01}", "\u{FF02}", "\u{FF07}", "\u{FF0C}", "\u{FF0E}", "\u{FF1A}", "\u{FF1B}", "\u{FF1F}",
        "\u{3001}", "\u{3002}", "\u{FF61}", "\u{FF64}", "\u{60C}", "\u{61B}", "\u{61F}", "\u{6D4}", "\u{964}",
        "\u{965}",
    ]

    private static let names = [
        "C", "C#", "c", "C++", ".NET", "net", "Net", "F#", "Yahoo", "Yahoo!", "AT&T", "AT", "&", "R&D", "@home", "home",
        "5%", "5", "Claude", "claude", "Code", "Cloud", "cloud", "Jose", "José", "papa", "papá", "ano", "año", "iPhone",
        "iphone", "El", "el", "País", "no", "so", "example.com", "Inc", "Inc.", "S.A.", "e-commerce", "Cloud's", "¿Qué",
        "\"El", "País\"", "(C)", "y,",
    ]
    private static let leads = Array(repeating: "", count: 8) + ["\"", "«", "(", "¿", "¡", "...", "-", "'"]
    private static let trails =
        Array(repeating: "", count: 6) + [",", ".", "?", "!", "...", "\"", "»", ")", ";", ":", "\",", ")."]

    /// A random text with places of a random old phrase, and a new phrase.
    static func random(_ random: inout some RandomNumberGenerator) -> (text: String, old: String, new: String) {
        func phrase(_ most: Int) -> String {
            (0..<Int.random(in: 1...most, using: &random)).map { _ in names.randomElement(using: &random)! }
                .joined(separator: " ")
        }
        let old = phrase(3)
        var new = Int.random(in: 0..<100, using: &random) < 97 ? phrase(3) : ""
        if Int.random(in: 0..<10, using: &random) < 3 {
            new = [
                old + " " + phrase(1), phrase(1) + " " + old,
                old + ["!", "#", ",", "."].randomElement(using: &random)!,
                "\"" + old + "\"", "." + old,
            ].randomElement(using: &random)!
        }
        let parts = (0..<Int.random(in: 1...7, using: &random)).map { _ -> String in
            let cased = [old.lowercased(), old.uppercased(), old.capitalized].randomElement(using: &random)!
            let core = [old, old, new, cased, phrase(1), phrase(1)].randomElement(using: &random)!
            return leads.randomElement(using: &random)! + core + trails.randomElement(using: &random)!
                + (Int.random(in: 0..<13, using: &random) == 0 ? " -" : "")
        }
        return (parts.joined(separator: " ").split(separator: " ").joined(separator: " "), old, new)
    }

    /// True when the new phrase and the words beside it can make the old phrase again, as "no no" to "no". A second call
    /// can then change more.
    static func rebuilds(_ old: String, from new: String) -> Bool {
        /// One period at the start is a part of the word.
        func bare(_ text: String) -> [String] {
            text.lowercased().split(separator: " ").compactMap { part in
                let core = part.trimmingCharacters(in: CharacterSet(charactersIn: ",.:;?!¿¡\u{2026}\"'«»()-"))
                guard !core.isEmpty, let range = part.range(of: core) else { return nil }
                let lead = part[..<range.lowerBound]
                return lead.hasSuffix(".") && !lead.hasSuffix("..") ? "." + core : core
            }
        }
        let (old, new) = (bare(old), bare(new))
        if new.isEmpty
            || (new.count < old.count && (0...(old.count - new.count)).contains { old[$0...].starts(with: new) })
        {
            return true
        }
        return (1...min(old.count, new.count)).contains {
            new.suffix($0).elementsEqual(old.prefix($0)) || new.prefix($0).elementsEqual(old.suffix($0))
        }
    }
}
