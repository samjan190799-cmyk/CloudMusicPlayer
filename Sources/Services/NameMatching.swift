import Foundation

/// Сравнение имён и названий с точностью до транслита.
/// Apple Music пишет исполнителя кириллицей («Арам Асатрян») или армянскими буквами, а на YouTube тот же
/// исполнитель — латиницей («Aram Asatryan»); буква в букву эти записи не совпадают, и верный ролик
/// отбрасывался («нет на YouTube»). Оба имени сводятся к «скелету» — согласные латиницей без повторов:
/// «Арам Асатрян», «Aram Asatryan» и «Արամ Ասատրյան» дают один и тот же «rmstrn».
enum NameMatching {
    /// Кириллица и армянские буквы → латиница (как пишут имена: я → ya, х → kh)
    private static let letters: [Character: String] = {
        let pairs: [(String, String)] = [
            ("а", "a"), ("б", "b"), ("в", "v"), ("г", "g"), ("д", "d"), ("е", "e"),
            ("ё", "yo"), ("ж", "zh"), ("з", "z"), ("и", "i"), ("й", "y"), ("к", "k"),
            ("л", "l"), ("м", "m"), ("н", "n"), ("о", "o"), ("п", "p"), ("р", "r"),
            ("с", "s"), ("т", "t"), ("у", "u"), ("ф", "f"), ("х", "kh"), ("ц", "ts"),
            ("ч", "ch"), ("ш", "sh"), ("щ", "shch"), ("ъ", ""), ("ы", "y"), ("ь", ""),
            ("э", "e"), ("ю", "yu"), ("я", "ya"), ("і", "i"), ("ї", "yi"), ("є", "ye"),
            ("ґ", "g"),
            ("ա", "a"), ("բ", "b"), ("գ", "g"), ("դ", "d"), ("ե", "e"), ("զ", "z"),
            ("է", "e"), ("ը", "e"), ("թ", "t"), ("ժ", "zh"), ("ի", "i"), ("լ", "l"),
            ("խ", "kh"), ("ծ", "ts"), ("կ", "k"), ("հ", "h"), ("ձ", "dz"), ("ղ", "gh"),
            ("ճ", "ch"), ("մ", "m"), ("յ", "y"), ("ն", "n"), ("շ", "sh"), ("ո", "o"),
            ("չ", "ch"), ("պ", "p"), ("ջ", "j"), ("ռ", "r"), ("ս", "s"), ("վ", "v"),
            ("տ", "t"), ("ր", "r"), ("ց", "ts"), ("ւ", "u"), ("փ", "p"), ("ք", "k"),
            ("օ", "o"), ("ֆ", "f"), ("և", "ev")
        ]
        var map: [Character: String] = [:]
        for (from, to) in pairs {
            if let character = from.first { map[character] = to }
        }
        return map
    }()

    /// Всё латиницей, строчными (кириллица и армянский переводятся, остальное — как есть)
    static func latinized(_ text: String) -> String {
        var result = ""
        for character in text.precomposedStringWithCanonicalMapping.lowercased() {
            if let mapped = letters[character] {
                result += mapped
            } else {
                result.append(character)
            }
        }
        return result
    }

    /// Имя латиницей для поискового запроса («Арам Асатрян» → «Aram Asatryan»); nil — переводить нечего
    static func latinName(_ text: String) -> String? {
        let latin = latinized(text)
        guard latin != text.precomposedStringWithCanonicalMapping.lowercased(), !latin.isEmpty else { return nil }
        return latin.capitalized
    }

    /// «Скелет» для сравнения: латиница, без диакритики, по словам; согласные без повторов
    static func skeleton(_ text: String) -> String {
        let latin = latinized(text).folding(options: .diacriticInsensitive, locale: nil)
        var result = ""
        var word = ""
        for scalar in latin.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                word.unicodeScalars.append(scalar)
            } else {
                result += consonants(of: word)
                word = ""
            }
        }
        result += consonants(of: word)
        return result
    }

    /// Разные написания одного звука сводятся к одному («kh» и «h», «ts» и «c», «x» и «ks»), гласные убираются
    private static func consonants(of word: String) -> String {
        guard !word.isEmpty else { return "" }
        var text = word
        let replacements: [(String, String)] = [
            ("shch", "s"), ("sch", "s"), ("sh", "s"), ("ch", "c"), ("ts", "c"), ("tz", "c"), ("zh", "j"),
            ("kh", "h"), ("gh", "g"), ("ph", "f"), ("dz", "z"), ("ck", "k"), ("q", "k"), ("x", "ks"), ("w", "v")
        ]
        for (from, to) in replacements {
            text = text.replacingOccurrences(of: from, with: to)
        }
        var result = ""
        var last: Character? = nil
        for character in text where !"aeiouy".contains(character) {
            if character != last { result.append(character) }
            last = character
        }
        return result
    }

    /// Одно и то же имя/название с точностью до транслита (равны или одно начинается с другого).
    /// Слишком короткие скелеты не сравниваем — слишком много случайных совпадений
    static func alike(_ first: String, _ second: String, minLength: Int = 4) -> Bool {
        let a = skeleton(first)
        let b = skeleton(second)
        guard a.count >= minLength, b.count >= minLength else { return false }
        return a == b || a.hasPrefix(b) || b.hasPrefix(a)
    }

    /// В тексте (подпись ролика, канал) встречается имя `wanted` — с точностью до транслита
    static func contains(_ text: String, _ wanted: String, minLength: Int = 3) -> Bool {
        let key = skeleton(wanted)
        guard key.count >= minLength else { return false }
        return skeleton(text).contains(key)
    }
}
