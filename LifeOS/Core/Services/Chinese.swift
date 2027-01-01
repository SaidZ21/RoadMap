import Foundation
import AVFoundation

/// Помощники для китайского: пиньинь и озвучка.
enum Chinese {
    private static let tones: [Character: [Character]] = [
        "a": ["ā", "á", "ǎ", "à"], "e": ["ē", "é", "ě", "è"], "i": ["ī", "í", "ǐ", "ì"],
        "o": ["ō", "ó", "ǒ", "ò"], "u": ["ū", "ú", "ǔ", "ù"], "ü": ["ǖ", "ǘ", "ǚ", "ǜ"]
    ]

    /// «ni3 hao3» → «nǐ hǎo». Цифра тона после слога превращается в знак над нужной гласной.
    static func toneMarks(_ input: String) -> String {
        var result = ""
        var syllable = ""
        func flush(tone: Int?) {
            var s = syllable.replacingOccurrences(of: "v", with: "ü").replacingOccurrences(of: "u:", with: "ü")
            if let tone, (1...4).contains(tone) {
                let lower = Array(s.lowercased())
                // Правило постановки знака: a, затем e, затем o в «ou», иначе последняя гласная.
                var index = lower.firstIndex(of: "a") ?? lower.firstIndex(of: "e")
                if index == nil, let o = lower.firstIndex(of: "o"), o + 1 < lower.count, lower[o + 1] == "u" { index = o }
                if index == nil { index = lower.lastIndex { tones[$0] != nil } }
                if let index, let marked = tones[lower[index]]?[tone - 1] {
                    var chars = Array(s)
                    chars[index] = chars[index].isUppercase ? Character(String(marked).uppercased()) : marked
                    s = String(chars)
                }
            }
            result += s
            syllable = ""
        }
        for char in input {
            if let digit = char.wholeNumberValue, (0...5).contains(digit), !syllable.isEmpty {
                flush(tone: digit)
            } else if char.isLetter || char == ":" {
                syllable.append(char)
            } else {
                flush(tone: nil)
                result.append(char)
            }
        }
        flush(tone: nil)
        return result
    }

    /// Автоматический пиньинь по иероглифам. В многозначных словах система может ошибаться.
    static func pinyin(for hanzi: String) -> String {
        (hanzi.applyingTransform(.mandarinToLatin, reverse: false) ?? "")
            .trimmingCharacters(in: .whitespaces)
    }

    static func containsHanzi(_ text: String) -> Bool { text.contains(where: isHanzi) }

    static func isHanzi(_ character: Character) -> Bool {
        guard let value = character.unicodeScalars.first?.value else { return false }
        return (0x3400...0x4DBF).contains(value) || (0x4E00...0x9FFF).contains(value)
    }

    /// Пиньинь без знаков тонов и пробелов — для сравнения введённого ответа.
    static func plain(_ pinyin: String) -> String {
        pinyin.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .filter { $0.isLetter }
            .replacingOccurrences(of: "ü", with: "u").replacingOccurrences(of: "v", with: "u")
    }
}

/// Озвучка системным голосом нужного языка.
@MainActor
final class Speaker {
    static let shared = Speaker()
    private let synthesizer = AVSpeechSynthesizer()

    /// Без языка он определяется по письменности.
    func speak(_ text: String, _ language: StudyLanguage? = nil) {
        guard !text.isEmpty else { return }
        synthesizer.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: (language ?? .detect(text)).voice)
        utterance.rate = 0.42
        synthesizer.speak(utterance)
    }
}
