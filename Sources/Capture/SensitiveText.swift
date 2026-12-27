import Foundation

enum SensitiveText {
    /// Keep Vision's original indices. Removing spaces would join separate phone numbers,
    /// and matching a label as part of its value would hide the surrounding message.
    static func ranges(in text: String) -> [Range<String.Index>] {
        let line = normalized(text)
        let whole = NSRange(location: 0, length: line.utf16.count)
        var hits: [Range<String.Index>] = []
        for rule in fields {
            for match in rule.matches(in: line, range: whole) {
                if let value = Range(match.range(at: 1), in: text) { hits.append(value) }
            }
        }
        for match in labeledMobile.matches(in: line, range: whole) {
            guard let value = Range(match.range(at: 1), in: text),
                  text[value].filter(\.isLetter).count <= 3 else { continue }
            hits.append(value)
        }
        for match in possibleCard.matches(in: line, range: whole) {
            guard let value = Range(match.range(at: 1), in: text), passesLuhn(text[value]),
                  !hits.contains(where: { $0.contains(value.lowerBound) }) else { continue }
            hits.append(value)
        }

        // A phone number can also be the local part of an email. Merge only overlapping
        // matches, leaving independently selectable fields on the same line.
        var result: [Range<String.Index>] = []
        for hit in hits.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = result.last, last.overlaps(hit) {
                result[result.count - 1] = last.lowerBound..<max(last.upperBound, hit.upperBound)
            } else {
                result.append(hit)
            }
        }
        return result
    }

    // A free-form run of digits and spaces can absorb a timestamp or a second number.
    private static let card = #"""
        (?:[0-9]{13,19}
        |62[0-9]{2}(?:[\h-][0-9]{4}){3}[\h-][0-9]{3}
        |[0-9]{4}(?:[\h-][0-9]{4}){3}
        |[0-9]{4}[\h-][0-9]{6}[\h-][0-9]{5})
        """#
    // Consume an explicitly labelled order without capturing a phone or card inside it.
    private static let order = #"""
        (?:订单号?|单号|order(?:\h*(?:id|number))?)\h*[:=\x23]?\h*
        (?:\#(card)|[0-9](?:-?[0-9]){7,})
        """#

    private static let label = #"\h*+(?:(?:是|为|is\h+)\h*+)?(?:[:=]\h*+)?"#
    private static let country = #"(?:(?:\+|00)\h*86[\h-]{0,3})?"#
    // Only tolerate OCR lookalikes under a phone label and in an 11-digit mobile layout.
    private static let labeledMobile = try! NSRegularExpression(pattern: #"""
        (?:(?:手机|电话)(?:号码?)?|(?<![a-z])(?:phone|mobile|tel)(?:\h+number)?)\#(label)
        (\#(country)[1il][3-9][0-9ilo](?:[\h-]?[0-9ilo]{4}){2}) (?![a-z0-9_])
        """#, options: [.caseInsensitive, .allowCommentsAndWhitespace])

    // Each rule captures the value in group 1. Use explicit ASCII boundaries so adjacent
    // Chinese words stay outside the mask even without whitespace.
    private static let fields: [NSRegularExpression] = {
        let digit = #"(?:[\h•·-]{0,3}[0-9])"#
        let mobile = #"\#(country)1\h?[3-9](?:\#(digit){9}|[0-9](?:\.[0-9]{4}){2})"#
        let area = #"0(?:10|2[0-9]|[3-9][0-9]{2})"#
        let landline = #"(?:\(\h*\#(area)\h*\)|\#(area))\#(digit){7}[0-9]?"#
        let service = #"[48]00\#(digit){7}"#
        let domestic = #"(?:\#(mobile)|\#(landline)|\#(service))"#
        // Try known lengths first so a following list item or phone stays independent.
        let internationalDigit = #"(?:[.()\h-]{0,4}[0-9])"#
        let international = #"""
            (?:\+|00)\h*(?:
                (?:1|44|81)\#(internationalDigit){10}
              | (?:65|852)\#(internationalDigit){8}
              | (?:61|886)\#(internationalDigit){9}
              | [1-9]\#(internationalDigit){7}
                (?:(?!\h+\#(domestic)(?![0-9]))\#(internationalDigit)){0,7}(?<!\h[0-9])
            )
            """#

        // Apostrophes inside a name belong to the address. An opening
        // quotation mark before it does not. Keep the atom runs disjoint.
        // Immediately after a matched address, the same punctuation can
        // separate two addresses. Keep it outside both captured values.
        let mailboxStart = #"(?:\G[\h&'‘’]++ | (?<![a-z0-9_%+&.-]) (?<![a-z0-9_%+&-]['’]))"#
        let atom = #"[a-z0-9_%+&-]++(?:['’][a-z0-9_%+&-]++)*+"#
        let local = #"\#(atom)(?:\.\#(atom))*+"#
        // After the first dot, ". " can also end the sentence. Continue
        // through it only for another label chain or a familiar suffix.
        let dot = #"""
            (?: \h*\.(?=[a-z0-9-]) | \h+\.\h+
              | \.\h+(?=[a-z0-9-]++\.[a-z0-9-]|(?:com|org|net|edu|gov|io|cn|uk|jp|hk|tw|au)(?![a-z0-9-])) )
            """#
        let domain = #"[a-z0-9-]++\h*\.\h*(?:[a-z0-9-]++\#(dot))*[a-z]{2,63}"#
        // OCR may detach the @. With a gap, require a handle-like identifier
        // to avoid treating ordinary phrases such as "meet @ noon" as names.
        let telegram = #"@(?:\h+(?=[a-z]*[0-9_]))?[a-z](?:[a-z0-9]|\h*_){3,31}|(?:https?://)?t\.me(?:/[a-z0-9_+-]+)+"#
        let qq = #"[1-9][0-9]{4,11}|[1-9][0-9]{2,3}(?:[\h-][0-9]{2,4}){1,2}"#
        // Vision sometimes reads 证 as 让 or f as t at small sizes. Require the rest of the label.
        let chineseCode = #"[验驗]\h*[证證让]\h*[码碼]"#
        let codeLabel = #"\#(chineseCode)|(?<![a-z])(?:otp|veri[ft]ication\h+code|one[-\h]time\h+code)"#
        // Keep spaced digits in groups of 4, 6 or 8 to leave a following "5 min" out.
        let code = #"""
            [0-9]{4}[\h-]+[0-9]{4}
          | [0-9]{3}[\h-]+[0-9]{3}
          | [0-9]{2}(?:[\h-]+[0-9]{2}){1,2}
          | [0-9](?:\h+[0-9]\h+[0-9]){1,3}\h+[0-9]
          | (?=[a-z]{0,7}[0-9])[a-z0-9]{4,8}
        """#
        // For unbracketed English prose, preserve the case of the original
        // token. "This is your OTP" and "OTP: expired" are not codes.
        let capitals = #"(?-i:[A-Z]{4,8}+)"#
        let expiry = #"(?:valid\h+(?:for|until)|expire[sd]\h+(?:in|on|at))\b"#
        let trailingLetters = #"(?!\#(expiry))\#(capitals)"#
        let codeEnd = #"(?![a-z0-9]|[:/-][0-9])"#
        let chinesePrefix = #"\#(chineseCode)\h*+[是为為]?\h*+"#
        let chineseLink = #"[是为為]\h*+(?:[您你]的?)?\h*+(?:登录|登錄|登入|短信|簡訊)?"#
        let beforeLabel = #"""
            (?:\#(chineseLink) | is\h+(?:(?:your|the)\h+)?)
            (?:\#(codeLabel)) (?![a-z0-9])
        """#
        let openCode = #"[【「『\[(]"#
        let closeCode = #"[】」』\])]"#
        // Common lead-ins may also be uppercase. Keep bracketed values
        // and codes following the label eligible even for these words.
        let codeSeparator = #"\h*+ (?:\#(closeCode)\h*+)?"#
        let leadingLetters = #"(?!(?:here|this|that|what)\#(codeSeparator)is\h)\#(capitals)"#
        // Vision can read [ as I or L, and ] as I. The possessive capture
        // keeps all four to eight letters. Treat an extra letter as a
        // bracket only with the other bracket present and a code label.
        let misreadOpen = #"(?-i:[IL])(?=[a-z]{8}\h*+\#(closeCode))"#
        let capitalStart = #"(?:\#(openCode)\h*+ | \#(misreadOpen))"#
        // Before a label there is no fixed starting point. Check for a
        // real opening bracket before any spaces and for a whole word
        // after them. Never reinterpret the I in [IMPORTANT] as a bracket.
        let leadingStart = #"""
            (?:\#(openCode)\h*+
             | (?<!\h)(?<!\#(openCode))\h*+ (?<![a-z0-9_-])\#(misreadOpen))
            """#
        let capitalEnd = #"(?:\h*+\#(closeCode) | (?=(?-i:I)?\h*+[.。·・]?\h*$))"#
        // In an all-caps introduction, prefer the value actually supplied
        // after the label over a preceding word such as "CODE".
        // A bracketed code is unambiguous. For a bare word, check the
        // same boundaries as the actual value rules, including dates.
        let followingValue = #"""
            \h*+[:=]\h*+ (?:
                \#(openCode)?\h*+ (?:\#(code))\#(codeEnd)
              | \#(capitalStart)\#(capitals)\#(capitalEnd)
              | \#(trailingLetters) (?![a-z0-9])
            )
            """#
        let octet = #"(?:25[0-5]|2[0-4][0-9]|[01]?[0-9]?[0-9])"#
        let birth = #"(?:19|20)[0-9]{2}[\h-]?(?:0[1-9]|1[012])[\h-]?(?:0[1-9]|[12][0-9]|3[01])"#
        let credential = #"(?:密\h*码|password|secret|token|(?:api|access|secret)[\h_-]*key)\h*(?:[:=]|[是为]\h*[:=]?)"#
        return [
            #"\#(order) | (?<![a-z0-9]) (\#(domestic)|\#(international)) (?![0-9]|:[0-9]{2})"#,
            #"\#(mailboxStart) (\#(local)\h*@\h*(?:\#(domain))) (?![a-z0-9-])"#,
            #"(?<![a-z0-9_]) (\#(telegram)|wxid_[a-z0-9_-]{4,}) (?![a-z0-9_])"#,
            #"(?:微\h*信\h*号|wechat[\h_-]*id)\#(label) ([a-z0-9][a-z0-9_-]{2,})"#,
            #"(?<![a-z])(?:q\h*q(?:\h*(?:号码?|id))?|0q\h*号)\#(label) (\#(qq)) (?![0-9]|:[0-9]{2})"#,
            // Require an explicit delimiter for letters alone. In English, avoid
            // mistaking ordinary status words such as "expired" for a code.
            #"\#(chinesePrefix)[:=]\h* ([a-z]{4,8}) (?![a-z0-9])"#,
            #"(?:\#(codeLabel))\h*[:=]\h* (\#(trailingLetters)) (?![a-z0-9])"#,
            #"\#(chinesePrefix)[:=]?\h*+ \#(openCode)\h* ([a-z]{4,8}) \h*\#(closeCode)"#,
            #"\#(openCode)\h* ([a-z]{4,8}) \h*\#(closeCode)\h* \#(chineseLink)\#(chineseCode) (?![a-z0-9])"#,
            #"(?:\#(codeLabel))\#(label) \#(capitalStart) (\#(capitals)) \#(capitalEnd)"#,
            #"(?:\#(codeLabel))\#(label) \#(openCode)?\h* (\#(code)) \#(codeEnd)"#,
            #"(?<![a-z0-9_-]) (\#(code)) \#(codeSeparator)\#(beforeLabel)"#,
            #"\#(leadingStart) (\#(capitals)) (?:\h*+\#(closeCode)|(?-i:I))\h*+ \#(beforeLabel)"#,
            #"(?<![a-z0-9_-]) (\#(leadingLetters)) \#(codeSeparator)\#(beforeLabel) (?!\#(followingValue))"#,
            #"(?:护照号?|passport)\#(label) ([a-z]{1,2}[0-9]{7,8}) (?![0-9])"#,
            #"(?<![0-9]) (\#(octet)(?:\h*\.\h*\#(octet)){3}) (?![0-9]|\h*\.\h*[0-9])"#,
            #"(?<![0-9]) ([1-9][0-9]{5}[\h-]?\#(birth)[\h-]?[0-9]{3}[0-9x]) (?![0-9])"#,
            #"(?:银行卡号?|卡号|card\h+number)\#(label) (\#(card)) (?![0-9])"#,
            #"\#(credential)\h*["“] ([^"”\r\n]+) ["”]"#,
            #"\#(credential)\h*['‘] ([^'’\r\n]+) ['’]"#,
            #"\#(credential)\h*(?:bearer\h+)? ([\x21-\x7E&&[^"',;]]+) (?<![.!?])"#,
            #"bearer\h+ ([a-z0-9._-]{8,}) (?<!\.)"#,
            #"(?<![a-z0-9]) ((?:sk-|gh[pousr]_|github_pat_)[a-z0-9._-]{8,}) (?<!\.)"#
        ].map { try! NSRegularExpression(pattern: $0, options: [.caseInsensitive, .allowCommentsAndWhitespace]) }
    }()

    // A phone's final four digits followed by a card can look like another card.
    // Zero-width lookahead lets the next group start a candidate as well.
    private static let possibleCard = try! NSRegularExpression(
        pattern: #"\#(order)|(?<![a-z0-9])(?=[3-6])(?=(\#(card))(?![a-z0-9]))"#,
        options: [.caseInsensitive, .allowCommentsAndWhitespace]
    )

    private static func passesLuhn(_ number: Substring) -> Bool {
        var sum = 0
        for (index, digit) in number.reversed().compactMap(\.wholeNumberValue).enumerated() {
            let value = index.isMultiple(of: 2) ? digit : digit * 2
            sum += value > 9 ? value - 9 : value
        }
        return sum.isMultiple(of: 10)
    }

    // One UTF-16 code unit in, one out, including full-width punctuation and OCR dashes.
    private static func normalized(_ text: String) -> String {
        let units = text.utf16.map { unit -> UInt16 in
            switch unit {
            case 0xFF01...0xFF5E: unit - 0xFEE0
            case 0x2010...0x2015, 0x2212: 0x2D
            case 0x200B: 0x20
            default: unit
            }
        }
        return String(decoding: units, as: UTF16.self)
    }
}
