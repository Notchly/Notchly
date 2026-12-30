import Foundation
import NaturalLanguage

nonisolated struct TranslationRequest: Sendable {
    let id: UUID
    let text: String
    let source: String
    let target: String
    let explicitSource: Bool
    let modelURL: URL
}

nonisolated protocol TranslationEngine: Sendable {
    func translate(_ request: TranslationRequest, onGenerating: @escaping @Sendable () -> Void) async throws -> String
    func cancel(_ id: UUID) async
    func unload() async
}

nonisolated enum TranslationFailure: Error, Equatable {
    case inputTooLong, incomplete, empty, engine
}

nonisolated enum TranslationLanguage: String, CaseIterable, Identifiable, Sendable {
    case ar, zh, cs, nl, en, fr, de, it, ja, ko, pl, pt, ru, es, sv, tr, uk

    var id: String { rawValue }

    // These names also go directly into the model's English prompt.
    var name: String {
        switch self {
        case .ar: "Arabic"
        case .zh: "Chinese"
        case .cs: "Czech"
        case .nl: "Dutch"
        case .en: "English"
        case .fr: "French"
        case .de: "German"
        case .it: "Italian"
        case .ja: "Japanese"
        case .ko: "Korean"
        case .pl: "Polish"
        case .pt: "Portuguese"
        case .ru: "Russian"
        case .es: "Spanish"
        case .sv: "Swedish"
        case .tr: "Turkish"
        case .uk: "Ukrainian"
        }
    }

    static func preferred(in languages: [String] = Locale.preferredLanguages) -> Self {
        for language in languages {
            if let code = Locale.Language(identifier: language).languageCode?.identifier,
               let match = Self(rawValue: code) { return match }
        }
        return .en
    }

    static func detect(_ input: String, preferring pair: [Self] = [.en, .ru]) -> Self? {
        let letters = input.lazy.filter(\.isLetter).prefix(4).count
        guard letters >= 2 else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(input)
        let scores = recognizer.languageHypotheses(withMaximum: allCases.count)
        guard let best = scores.values.max() else { return nil }

        // Keep unrestricted probabilities. Both Chinese scripts count toward
        // the same model language. Short CJK words can use just two letters.
        var supported: [Self: Double] = [:]
        for (key, score) in scores {
            let code = key == .simplifiedChinese || key == .traditionalChinese ? "zh" : key.rawValue
            if let language = Self(rawValue: code) { supported[language, default: 0] += score }
        }
        if (supported[.ru] != nil || supported[.uk] != nil), input.count <= 80 {
            let text = input.lowercased()
            if text.contains(where: { "іїєґў".contains($0) }) { supported[.ru] = nil }
            if text.contains(where: { "ыэёъў".contains($0) }) { supported[.uk] = nil }
        }
        guard let (language, score) = supported.max(by: { $0.value < $1.value }),
              letters == 4 || [.zh, .ja, .ko].contains(language) else { return nil }
        if score >= 0.70 { return language }

        // Only break ties on short inputs. A confident unsupported language
        // must stay unsupported, even when the user has chosen a similar one.
        guard best < 0.70, input.count <= 80 else { return nil }
        // Give the pair a 2× prior but require independent evidence and a
        // clear lead. Single words such as “Hello” can score as low as 13%.
        let ranked = supported.map { (language: $0.key, weight: pair.contains($0.key) ? $0.value * 2 : $0.value) }
            .sorted { $0.weight > $1.weight }
        guard let winner = ranked.first,
              winner.weight >= 1.20 * (ranked.dropFirst().first?.weight ?? 0),
              let original = supported[winner.language],
              original >= max(pair.contains(winner.language) ? 0.10 : 0.30, best * 0.3) else { return nil }
        return winner.language
    }
}
