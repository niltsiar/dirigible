import Testing

@testable import DirigibleAudio

/// Decision 0065 D7b. The drop of episode 360: in piece 2, whisper.cpp gives the segment 103.91 s to
/// 116.45 s with 10 words, and a fresh call on 103.45 s to 117.20 s gives 29 words (`redecoded`).
struct ThinSegmentsTests {
    /// Rows "start end words" as segments with consecutive word ranges.
    static func segments(_ rows: String) -> [DecodedSegment] {
        let numbers = rows.split(whereSeparator: \.isWhitespace).map { Int($0)! }
        var segments: [DecodedSegment] = []
        for row in stride(from: 0, to: numbers.count, by: 3) {
            let first = segments.last?.words.upperBound ?? 0
            segments.append(
                DecodedSegment(start: numbers[row], end: numbers[row + 1], words: first..<(first + numbers[row + 2])))
        }
        return segments
    }

    /// Triples "text start end" as words.
    static func words(_ triples: String) -> [TimedWord] {
        let parts = triples.split(whereSeparator: \.isWhitespace).map(String.init)
        return stride(from: 0, to: parts.count, by: 3).map {
            TimedWord(text: parts[$0], start: Int(parts[$0 + 1])!, end: Int(parts[$0 + 2])!)
        }
    }

    static func distinct(_ count: Int) -> [TimedWord] {
        (0..<count).map { TimedWord(text: "w\($0)", start: 10391 + $0, end: 10392 + $0) }
    }

    static func ticks(samples: Int) -> Int { (samples + 159) / 160 }

    /// The first pass of piece 2 from 101.41 s to 121.12 s: the segment before, the thin segment, and
    /// the segment after, whose "Esto" starts at 117.09 s, inside the span.
    static let firstPass = words(
        """
        Esta 10141 10142  es 10146 10152  la 10152 10164  última 10164 10202  que 10202 10208  tengo 10223 10252
        en 10252 10262  la 10270 10275  memoria. 10280 10353
        Y 10383 10419  bueno, 10419 10613  pues 10613 10702  necesita 10731 10933  que 10970 11029  haya 11029 11067
        menos 11094 11279  mano 11279 11390  de 11390 11468  obra. 11501 11648
        Esto 11709 11720  no 11720 11721  tiene 11721 11725  por 11725 11734  qué 11734 11754  afectar 11754 11801
        a 11802 11806  todos, 11806 11852  pero 11852 11878  claro, 11878 11924  yo 11925 11937  no 11937 11949
        tengo 11958 11983  la 11983 11996  bola 11996 12022  de 12022 12040  cristal. 12040 12112
        """)
    static let pieceSegments = segments("10141 10345 9  10391 11645 10  11720 12112 17")
    static let dropSpan = ThinSpan(start: 10345, end: 11720, thin: [pieceSegments[1]], speech: nil)
    /// The fresh call on the span: "o" starts at the span start, before the thin segment start 103.91 s.
    static let redecoded = words(
        """
        o 10345 10353  bajas 10383 10402  voluntarias, 10402 10518  llámalo 10522 10553  como 10553 10572
        quieras, 10572 10622  porque 10622 10650  tiene 10658 10675  que 10685 10703  hacerse 10703 10754
        cargo 10761 10803  del 10803 10812  soporte 10845 10939  de 10939 10966  todo 10966 11020  el 11020 11067
        contexto 11094 11155  de 11155 11161  la 11176 11177  inteligencia 11185 11251  artificial 11251 11305
        y 11313 11321  necesita 11353 11408  que 11408 11440  haya 11440 11468  menos 11501 11531  mano 11535 11577
        de 11577 11598  obra. 11598 11648
        """)

    static func spans(_ rows: String, samples: Int, language: String = "es", speech: [Range<Int>]? = nil)
        -> [ThinSpan]
    {
        ThinSegments.spans(of: segments(rows), pieceEnd: ticks(samples: samples), language: language, speech: speech)
    }

    /// The three thin segments of the S1 t1 table: 10.68 s to 42.81 s, 42.81 s to 57.35 s, and 55.07 s to 76.97 s.
    @Test func overlappingOrAdjacentSpansMergeIntoOneCall() throws {
        let track = try #require(ThinSegmentsTables.trialTracks.first { $0.name == "S1-t1" })
        let spans = Self.spans(track.rows, samples: track.samples)
        #expect(spans.map { $0.start..<$0.end } == [1068..<7697])
        #expect(spans.map { $0.thin.map(\.start) } == [[1068, 4281, 5735]])
    }

    /// Five disjoint thin segments of 10 s with 3, 4, 5, 6, and 2 words. The first span is 12 s long
    /// and the others 18 s, so at 2.8 words per second they miss 30.6, 46.4, 45.4, 44.4, and 48.4 words.
    static let fiveThinSpans = [3, 4, 5, 6, 2].enumerated().map { n, words in
        "\(2000 * n + 100) \(2000 * n + 1100) \(words)  \(2000 * n + 1200) \(2000 * n + 1400) 3"
    }.joined(separator: "  ")

    /// A copy of the 1 to 4 first-pass words on each side of the drop span, at an edge of the second
    /// pass, goes; a copy of 5 words is over the cap and stays.
    @Test func anEdgeRunOfUpToFourRepeatedWordsGoes() {
        func kept(_ again: [TimedWord]) -> [TimedWord] {
            ThinSegments.kept(again, first: Self.firstPass, span: Self.dropSpan)
        }
        let (before, after) = (Self.firstPass[0..<9], Self.firstPass[19...])
        for count in 1...4 {
            #expect(kept(Array(before.suffix(count)) + Self.redecoded) == Self.redecoded, "\(count) before")
            #expect(kept(Self.redecoded + Array(after.prefix(count))) == Self.redecoded, "\(count) after")
        }
        let five = Array(before.suffix(5)) + Self.redecoded
        #expect(kept(five) == five)
        let memoria = TimedWord(text: "Memória,", start: 10346, end: 10360)
        #expect(kept([memoria] + Self.redecoded) == Self.redecoded, "case, accents, and punctuation ignored")
        let later = TimedWord(text: "Esto", start: 11830, end: 11840)
        #expect(kept(Self.redecoded + [later]) == Self.redecoded + [later], "1.21 s after the first-pass Esto")
        var stretched = Self.firstPass
        stretched[8] = TimedWord(text: "memoria.", start: 10000, end: 10353)
        let again = [stretched[8]] + Self.redecoded
        let repaired = ThinSegments.kept(again, first: stretched, span: Self.dropSpan)
        #expect(repaired == Self.redecoded, "the ends of the runs are compared")
    }

    /// The shape of X3 t1 r2: the span ends at 160.39 s, and 8 of the 10 second-pass words start there or later.
    @Test func secondPassWordsPastTheSpanEndStayInCallOrder() {
        let first = Self.words(
            """
            bien 14000 14100  O 14131 14300  sea, 14300 14500  que 14600 14800  ahora 14900 15100  estás 15100 15300
            con 15300 15400  los 15400 15500  100 15500 15700  de 15700 15800  esto. 15800 16031  Vale 16039 16100
            """)
        let segments = Self.segments("13900 14131 1  14131 16031 10  16039 16200 1")
        let span = ThinSpan(start: 14131, end: 16039, thin: [segments[1]], speech: nil)
        let again = Self.words(
            """
            o 14131 14140  sea 14140 14200  que 16039 16040  ahora 16040 16041  estás 16041 16042  con 16042 16043
            los 16043 16044  100 16044 16045  de 16045 16046  esto 16046 16047
            """)
        let kept = ThinSegments.kept(again, first: first, span: span)
        #expect(ThinSegments.merge(first, blocks: [(span, kept)]) == [first[0]] + again + [first[11]])
    }

    /// The thin segment of 12.54 s has 10 first-pass words, and its span lasts 13.75 s. With no VAD,
    /// all of it is speech.
    @Test func aLoopADenseOrAThinRedecodeIsRefused() {
        func accepts(_ words: [TimedWord]) -> Bool { ThinSegments.accepts(words, over: Self.dropSpan) }
        func repeated(_ text: String) -> [TimedWord] {
            Self.words(text.split(separator: " ").map { "\($0) 11600 11601" }.joined(separator: " "))
        }
        #expect(!accepts(Array(Self.redecoded[0..<23]) + repeated("mmhmm mmhmm mmhmm mmhmm mmhmm mmhmm")))
        #expect(accepts(Array(Self.redecoded[0..<26]) + repeated("sí sí sí")))
        #expect(accepts(Array(Self.redecoded[0..<21]) + repeated("ha salido de compras ha salido de compras")))
        #expect(!accepts(Self.distinct(83)), "6.04 words per second over the span")
        #expect(accepts(Self.distinct(82)), "5.96 words per second over the span")
        #expect(!accepts(Self.distinct(11)), "1.14 s per word, still thin")
        #expect(accepts(Self.distinct(13)), "0.96 s per word")
    }

    /// A leading quote at the end of segment 0 joins the letters of segment 1: the word is of segment 1.
    @Test func aWordBelongsToTheSegmentOfItsFirstLetterToken() {
        let tokens = [
            WhisperToken(bytes: Array(" Hola".utf8), start: 10, end: 40, isSpecial: false, segment: 0),
            WhisperToken(bytes: Array(" \"".utf8), start: 45, end: 50, isSpecial: false, segment: 0),
            WhisperToken(bytes: Array("Bien".utf8), start: 60, end: 90, isSpecial: false, segment: 1),
            WhisperToken(bytes: Array(" ya".utf8), start: 95, end: 99, isSpecial: false, segment: 2),
        ]
        let joined = WhisperWords.joinWithSegments(tokens)
        #expect(joined.map(\.word.text) == ["Hola", "\"Bien", "ya"])
        #expect(joined.map(\.segment) == [0, 1, 2])
        let segments = ThinSegments.segments([(0, 44), (44, 92), (92, 100), (100, 120)], wordSegments: [0, 1, 2])
        #expect(segments.map(\.words) == [0..<1, 1..<2, 2..<3, 3..<3])
    }
}
