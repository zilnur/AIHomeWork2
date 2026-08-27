import Foundation

/// Приведение «сырой» строки суммы к тому виду, который принимает `Money`.
///
/// `Money(amountString:currency:)` намеренно строгий: только точка как
/// десятичный разделитель, никаких разделителей разрядов. Это контракт,
/// и чинить его нельзя — грязь разгребается здесь, в пакете импорта.
///
/// Что понимает:
/// - `150,00` — запятая как десятичный разделитель;
/// - `1 234,56`, `1 234,56` (неразрывный пробел), `1 234.56` (узкий) — разряды пробелами;
/// - `1,234,567.89` и `1.234.567,89` — разряды запятыми или точками;
/// - `(42.50)` — бухгалтерские скобки для отрицательной суммы;
/// - `−42,50` (юникодный минус), `42.50-` (знак в конце), `+7`;
/// - `1'234.56` — апостроф как разделитель разрядов.
///
/// Что осознанно отвергает: `1.2.3`, `12,34,56` и прочие последовательности,
/// в которых группы разрядов не по три цифры. Такое лучше показать человеку
/// строкой в `issues`, чем угадать и молча ошибиться в тысячу раз.
///
/// Разбора через число с плавающей точкой здесь нет и быть не может:
/// строка нормализуется как строка и уходит в `Decimal` внутри `Money`.
enum AmountNormalizer {

    /// Возвращает строку в формате `Money` или `nil`, если сумму не понять.
    static func normalize(_ raw: String) -> String? {
        var scalars = Array(raw.unicodeScalars).filter { !isNoise($0) }
        guard !scalars.isEmpty else { return nil }

        // Знак считаем, а не накапливаем: «(-5)» и «-5-» — это не −5,
        // а мусор. Двойное отрицание нельзя толковать «как получится»:
        // в деньгах ошибка знака дороже отказа.
        var signMarkers = 0

        // Бухгалтерские скобки: (42.50) — это −42.50.
        if scalars.count >= 2, scalars.first == "(", scalars.last == ")" {
            signMarkers += 1
            scalars = Array(scalars.dropFirst().dropLast())
        }
        guard !scalars.isEmpty else { return nil }

        // Знак встречается и спереди, и сзади.
        if let first = scalars.first {
            if isMinus(first) {
                signMarkers += 1
                scalars.removeFirst()
            } else if first == "+" {
                scalars.removeFirst()
            }
        }
        guard !scalars.isEmpty else { return nil }
        if let last = scalars.last {
            if isMinus(last) {
                signMarkers += 1
                scalars.removeLast()
            } else if last == "+" {
                scalars.removeLast()
            }
        }
        guard !scalars.isEmpty, signMarkers <= 1 else { return nil }
        let negative = signMarkers == 1

        // Дальше допустимы только цифры и два вида разделителей.
        guard scalars.allSatisfy({ isDigit($0) || $0 == "." || $0 == "," }) else { return nil }
        guard scalars.contains(where: isDigit) else { return nil }

        guard let parts = split(scalars) else { return nil }
        let integerDigits = parts.integer.isEmpty ? "0" : parts.integer
        let body = parts.fraction.isEmpty ? integerDigits : integerDigits + "." + parts.fraction
        return negative ? "-" + body : body
    }

    // MARK: - Разделители

    /// Делит число на целую и дробную часть, попутно снимая разделители разрядов.
    private static func split(
        _ scalars: [Unicode.Scalar]
    ) -> (integer: String, fraction: String)? {
        let dots = positions(of: ".", in: scalars)
        let commas = positions(of: ",", in: scalars)

        var decimalSeparator: Unicode.Scalar?
        var groupSeparator: Unicode.Scalar?

        if let lastDot = dots.last, let lastComma = commas.last {
            // Оба знака в одном числе: десятичный тот, который правее.
            if lastDot > lastComma {
                decimalSeparator = "."
                groupSeparator = ","
            } else {
                decimalSeparator = ","
                groupSeparator = "."
            }
        } else if !dots.isEmpty {
            // Одна точка — десятичная, несколько — разряды.
            if dots.count == 1 {
                if isAmbiguousSingleSeparator(scalars, at: dots[0]) { return nil }
                decimalSeparator = "."
            } else {
                groupSeparator = "."
            }
        } else if !commas.isEmpty {
            if commas.count == 1 {
                if isAmbiguousSingleSeparator(scalars, at: commas[0]) { return nil }
                decimalSeparator = ","
            } else {
                groupSeparator = ","
            }
        }

        var integerScalars = scalars
        var fractionScalars: [Unicode.Scalar] = []

        if let decimalSeparator {
            let occurrences = positions(of: decimalSeparator, in: scalars)
            guard occurrences.count == 1, let position = occurrences.first else { return nil }
            integerScalars = Array(scalars[..<position])
            fractionScalars = Array(scalars[(position + 1)...])
        }

        guard fractionScalars.allSatisfy(isDigit) else { return nil }
        guard let integer = ungroup(integerScalars, separator: groupSeparator) else { return nil }
        return (integer, text(fractionScalars))
    }

    /// Единственный разделитель, за которым ровно три цифры, — неоднозначен.
    ///
    /// `1,234` это и «одна целая двести тридцать четыре тысячных», и «тысяча
    /// двести тридцать четыре». Разница в тысячу раз. Угадывать здесь нельзя:
    /// в одном и том же файле `1,234` и `1,234.00` означали бы разное, а
    /// ошибка ушла бы в дельту молча. Отдаём человеку строкой в `issues`.
    private static func isAmbiguousSingleSeparator(
        _ scalars: [Unicode.Scalar],
        at position: Int
    ) -> Bool {
        let head = scalars[..<position]
        let tail = scalars[(position + 1)...]
        // Три цифры после разделителя и непустая часть до него — классическая
        // группа разрядов. Два знака после — однозначно копейки.
        return tail.count == 3 && !head.isEmpty && tail.allSatisfy(isDigit)
    }

    /// Убирает разделители разрядов, проверяя, что группы по три цифры.
    private static func ungroup(
        _ scalars: [Unicode.Scalar],
        separator: Unicode.Scalar?
    ) -> String? {
        guard let separator else {
            guard scalars.allSatisfy(isDigit) else { return nil }
            return text(scalars)
        }
        let groups = scalars
            .split(separator: separator, omittingEmptySubsequences: false)
            .map(Array.init)
        guard let head = groups.first, (1...3).contains(head.count), head.allSatisfy(isDigit) else {
            return nil
        }
        guard groups.dropFirst().allSatisfy({ $0.count == 3 && $0.allSatisfy(isDigit) }) else {
            return nil
        }
        return text(groups.flatMap { $0 })
    }

    // MARK: - Мелочи

    private static func positions(
        of scalar: Unicode.Scalar,
        in scalars: [Unicode.Scalar]
    ) -> [Int] {
        scalars.indices.filter { scalars[$0] == scalar }
    }

    private static func text(_ scalars: [Unicode.Scalar]) -> String {
        String(String.UnicodeScalarView(scalars))
    }

    private static func isDigit(_ scalar: Unicode.Scalar) -> Bool {
        (0x30...0x39).contains(scalar.value)
    }

    private static func isMinus(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "-", "\u{2212}", "\u{2013}", "\u{2012}": true
        default: false
        }
    }

    /// Пробелы всех сортов, невидимые символы и апострофы-разделители разрядов.
    private static func isNoise(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.properties.isWhitespace { return true }
        switch scalar {
        case "\u{FEFF}", "\u{200B}", "\u{2060}", "\u{00AD}": return true
        case "'", "\u{2019}", "\u{02BC}": return true
        default: return false
        }
    }
}
