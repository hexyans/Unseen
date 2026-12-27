import Testing
@testable import Unseen

struct SensitiveTextTests {
    private func check(_ text: String, _ expected: [String]) {
        let ranges = SensitiveText.ranges(in: text)
        #expect(ranges.map { String(text[$0]) } == expected, "Source: \(text)")
        #expect(zip(ranges, ranges.dropFirst()).allSatisfy { $0.upperBound <= $1.lowerBound })
    }

    @Test func phonesKeepSurroundingTextAndSeparateAdjacentNumbers() {
        check("请打13812345678或139 1234 5678，谢谢", ["13812345678", "139 1234 5678"])
        check("13812345678 13912345678", ["13812345678", "13912345678"])
        check("1. +86 138-1234-5678 2. 138.1234.5678", ["+86 138-1234-5678", "138.1234.5678"])
        check("电话：+49 30 123456 139 1234 5678", ["+49 30 123456", "139 1234 5678"])
        check("+49 30 123456 010-12345678", ["+49 30 123456", "010-12345678"])
        check("+49 30 123456 400 123 4567", ["+49 30 123456", "400 123 4567"])
        check("+49 30 123456 13812345678", ["+49 30 123456", "13812345678"])
        check("1. +1 202 555 0136 2. +44 20 7946 0958", ["+1 202 555 0136", "+44 20 7946 0958"])
        check("+1 202-555-0136 139 1234 5678 10:20", ["+1 202-555-0136", "139 1234 5678"])
        check("1. 0571-1234567 2. +65 6123 4567 138-1234-5678", ["0571-1234567", "+65 6123 4567", "138-1234-5678"])
        check("座机(021) 1234 5678，另一个01012345678", ["(021) 1234 5678", "01012345678"])
        check("010-12345678、0571-1234567、400-123-4567、800 123 4567",
              ["010-12345678", "0571-1234567", "400-123-4567", "800 123 4567"])
        for phone in ["+8613812345678", "+1 202-555-0136", "+1 (202) 555-0136", "+44 20 7946 0958",
                      "+852 5123 4567", "+886 912 345 678", "0044 20 7946 0958", "0086 138 1234 5678"] {
            check("Call \(phone) tonight.", [phone])
        }
    }

    @Test func originalIndicesSurviveOCRSpacingWidthAndUnicode() {
        check("Telegram @ sample_demo", ["@ sample_demo"])
        check("我在 @ sample_demo 等你", ["@ sample_demo"])
        check("@sample _demo 10.20", ["@sample _demo"])
        check("0Q号：123456789 10.20", ["123456789"])
        check("0Q 123456789", [])
        check("登录验让码为563872请勿转发", ["563872"])
        check("验让码是563872，有效期5分钟", ["563872"])
        check("驗證碼：563872。", ["563872"])
        check("meet @ noon", [])
        check("👩🏽‍💻请拨＋８６　１３８‑１２３４－５６７８再聊", ["＋８６　１３８‑１２３４－５６７８"])
        check("📩请发到a.b+tag@my-domain.example.org谢谢！", ["a.b+tag@my-domain.example.org"])
        check("发到 alex @ example . org 或 123456789@qq.com。", ["alex @ example . org", "123456789@qq.com"])
        check("发给 alex @ my-domain . example . org 就行", ["alex @ my-domain . example . org"])
        check("收件人 a.b+tag@my-domain. example.org. Thanks!", ["a.b+tag@my-domain. example.org"])
        check("联系 alex@my-domain.example. org 就好", ["alex@my-domain.example. org"])
        check("Mail to a@test.co.uk. Please reply.", ["a@test.co.uk"])
        check("e\u{301} 邮箱：ａｌｅｘ＠ｅｘａｍｐｌｅ．ｏｒｇ。", ["ａｌｅｘ＠ｅｘａｍｐｌｅ．ｏｒｇ"])
        check("1. alex@example.org 2. test@example.com", ["alex@example.org", "test@example.com"])
        check("Please email. alex@example.org or call 13812345678.", ["alex@example.org", "13812345678"])
        check("Mail demo-user+tag@example.org. Thanks!", ["demo-user+tag@example.org"])
    }

    @Test func messengerIDsAndCodesNeedOnlyTheirValuesCovered() {
        check("QQ号：123456789 138 1234 5678", ["123456789", "138 1234 5678"])
        check("QQ: 123 456 789 010-12345678", ["123 456 789", "010-12345678"])
        check("QQ号: 123456789 2. 13812345678", ["123456789", "13812345678"])
        check("QQ号：123456789 微信号是sample_123 也可以找@sample_demo。",
              ["123456789", "sample_123", "@sample_demo"])
        check("微 信 号：sample_123，QQ：123 456 789 10:20", ["sample_123", "123 456 789"])
        check("WeChat ID: demo-user, QQ 23456789", ["demo-user", "23456789"])
        check("联系 t.me/sample_demo 或 https://t.me/other_name。", ["t.me/sample_demo", "https://t.me/other_name"])
        check("加 wxid_sample01 或 t.me/joinchat/demo_123。", ["wxid_sample01", "t.me/joinchat/demo_123"])
        check("验证码563872，登录验证码为1234，请勿泄露。", ["563872", "1234"])
        check("验证码为：AB12，OTP is 123456", ["AB12", "123456"])
        check("验证码是 ５６３８７２，OTP: 456789", ["５６３８７２", "456789"])
        check("验证码 123 456 有效期 5 分钟", ["123 456"])
        check("护照号：E12345678，请核对", ["E12345678"])
    }

    @Test func emailPunctuationWithinANameStaysInsideTheMask() {
        check("📮 'team.o'neil+demo@example.org', sample&demo@example.net。",
              ["team.o'neil+demo@example.org", "sample&demo@example.net"])
        check("请发给 ‘o’neil @ example . org’ 或 Ａ＆Ｂ＠ｅｘａｍｐｌｅ．ｏｒｇ！",
              ["o’neil @ example . org", "Ａ＆Ｂ＠ｅｘａｍｐｌｅ．ｏｒｇ"])
        check("From: <a'b&c@example.org> (d@example.org)", ["a'b&c@example.org", "d@example.org"])
        for separator in ["&", "＆", " &", " & ", "& ", "'"] {
            check("alice@example.org\(separator)bob@example.net", ["alice@example.org", "bob@example.net"])
        }
        check("alice@example.org&team.o’neil&demo@example.net", ["alice@example.org", "team.o’neil&demo@example.net"])
        check("'alice@example.org'&'bob@example.net'", ["alice@example.org", "bob@example.net"])
        check("O'Neil & team, meet @ noon.", [])
    }

    @Test func letterCodesRespectDelimitersAndStatusWords() {
        check("验证码：【ABCD】，10:20 之前有效。", ["ABCD"])
        check("【ＡＢＣＤ】是你的短信验证码，验证码为（abcd）", ["ＡＢＣＤ", "abcd"])
        check("【aBcD】是您的短信验证码，驗證碼為【ｔｅｓｔ】。", ["aBcD", "ｔｅｓｔ"])
        check("（abCd）為您的登入驗證碼，10:20", ["abCd"])
        check("🔑［QWER］ is your OTP. Verification code: (AZBY).", ["QWER", "AZBY"])
        check("ABCD是您的登录验证码。 WXYZ is your one-time code.", ["ABCD", "WXYZ"])
        check("OTP is [ZXCV] and 验证码：【A2CD】", ["ZXCV", "A2CD"])
        check("HERE IS YOUR OTP: 123456", ["123456"])
        check("THIS IS YOUR VERIFICATION CODE: 123456", ["123456"])
        check("HERE is your OTP: [AZBY].", ["AZBY"])
        check("THIS IS YOUR OTP.", [])
        check("[THIS] is your OTP. OTP: HERE", ["THIS", "HERE"])
        check("CODE IS YOUR OTP: 123456", ["123456"])
        check("ABCD is your OTP: do not share.", ["ABCD"])
        for token in ["[QWER]", "QWER"] {
            check("\(token) is your OTP: VALID FOR 5 MINUTES", ["QWER"])
            check("\(token) is your OTP: EXPIRES IN 1 MINUTE", ["QWER"])
            check("\(token) is your OTP: 2026-12-25", ["QWER"])
            check("\(token) is your OTP: 2026/12/25", ["QWER"])
        }
        check("[QWER] is your OTP: 563872", ["QWER", "563872"])
        check("OTP: VALID UNTIL 10:20. Your OTP: [VALID].", ["VALID"])
        check("验证码：[ ABCD ]，( 123456 ) is your OTP.", ["ABCD", "123456"])
        for text in ["OTP: expired.", "OTP is [sent]", "This is your verification code.",
                     "Time is your OTP.", "验证码已发送", "验证码：[ABCDEFghi]", "10:20 is your OTP."] {
            check(text, [])
        }
    }

    @Test func ocrBracketVariantsNeedACodeLabel() throws {
        check("验证码：［QWER」，请勿泄漏", ["QWER"])
        check("验证码：【QWER」，请勿泄漏", ["QWER"])
        check("驗證碼：「abCD」。『ＷＸＹＺ』是您的驗證碼。", ["abCD", "ＷＸＹＺ"])
        check("「123456」 is your OTP. OTP: 『345678』.", ["123456", "345678"])
        check("OTP: VALID UNTIL 10:20. Your OTP：［VALIDI・", ["VALIDI"])
        check("OTP: [AZBY.", ["AZBY"])
        // At the eight-letter limit a ninth character may be the other bracket.
        check("Your OTP： ［BROADWAYI.", ["BROADWAY"])
        check("Your OTP：［ZXCVZXCVI", ["ZXCVZXCV"])
        check("OTP:ISPECTRUM］", ["SPECTRUM"])
        check("OTP: LLETTERIS」.", ["LETTERIS"])
        check("CODE IS YOUR OTP: ISPECTRUM］", ["SPECTRUM"])
        check("OTP: [ABCDEFGI]. OTP: IJKLMNOP]", ["ABCDEFGI", "IJKLMNOP"])
        check("OTP: [ABCDEFGI.", ["ABCDEFGI"])
        check("OTP: [ABCDEFGHI.", ["ABCDEFGH"])
        check("ISPECTRUM］ IS your OTP.", ["SPECTRUM"])
        check("IBROADWAY］ Is your OTP.", ["BROADWAY"])
        check("LXCVZXCV］ is your OTP.", ["LXCVZXCV"])
        check("TQWER］ IS your OTP.", ["TQWER"])
        check("[ABCDEFGHI is your OTP.", ["ABCDEFGH"])
        check("[ABCDEFGI is your OTP.", ["ABCDEFGI"])
        check("OTP: [AZBY .", ["AZBY"])
        check("HERE] IS YOUR OTP: 123456", ["123456"])
        check("THIS] IS YOUR OTP.", [])
        check("TQWER］ IS your message.", [])
        check("Notice: ISPECTRUM］ is your OTP.", ["SPECTRUM"])
        check("提示： LLETTERIS」 is your OTP.", ["LETTERIS"])
        for text in ["[IMPORTANT] Is your OTP safe?", "[IABCDEFGH] is your OTP.",
                     "［ LABCDEFGH ］ is your OTP.", "【  ISPECTRUM】是你的验证码。",
                     "noticeISPECTRUM] is your OTP.", "A-LLANGELOP] is your OTP.",
                     "ORDER_LLETTERIS] is your OTP.", "ID5IBROADWAY] is your OTP."] {
            check(text, [])
        }
        // The same word appears in a status and a code. Mask the second occurrence only.
        let text = "OTP: VALID UNTIL 10:20. Your OTP: [VALID]."
        let expected = try #require(text.range(of: "VALID", options: .backwards))
        #expect(SensitiveText.ranges(in: text) == [expected])
        for text in ["OTP: [VALID UNTIL 10:20", "OTP: [expired.", "OTP: [EXPIRES IN 5 MINUTES",
                     "OTP: [2026-12-25", "OTP: [ABCDEFGHJ.", "OTP: [ABCDEFGHI].",
                     "OTP: [ABCDEFGHi.", "OTP: LBROADWAY", "OTP: ABROADWAY]", "OTP: [ABCD I.",
                     "Your status: [QWER.", "「TEST」"] {
            check(text, [])
        }
    }

    @Test func codesBeforeTheirLabelsAndSplitDigits() {
        check("🔑５６３８７２是您的登录验证码，五分钟内有效。", ["５６３８７２"])
        check("【563 872】为你的短信验证码，请勿透露", ["563 872"])
        check("123-456 is your verification code. Do not share.", ["123-456"])
        check("654321 is your veritication code.", ["654321"])
        check("OTP 10 20 10:20", ["10 20"])
        check("654321 is your OTP. Your one-time code is 12 34 56.", ["654321", "12 34 56"])
        check("验证码：【5 6 3 8 7 2】，OTP: 42 76 10:20", ["5 6 3 8 7 2", "42 76"])
        check("OTP: 5 6 3 8 7 2 5 min left, OTP: 1234-5678", ["5 6 3 8 7 2", "1234-5678"])
        check("订单号 123456 验证码 654321 10:20", ["654321"])
        for text in ["123 456", "123456 验证码已发送", "订单号 1234567890 是你的验证码吗",
                     "OTP 10:20", "验证码 2026-12-25", "OTP 2026/12/27", "hotpotp 123456"] {
            check(text, [])
        }
    }

    @Test func misreadMobileDigitsNeedAPhoneLabel() {
        check("📱手机号：＋８６ １３８－１２Ｏ４－５６７８，明早联系", ["＋８６ １３８－１２Ｏ４－５６７８"])
        check("联系电话为I38 1234 5678，邮箱alex@example.org", ["I38 1234 5678", "alex@example.org"])
        check("Phone: 138l2345678 or mobile number: 139 1234 567O", ["138l2345678", "139 1234 567O"])
        for text in ["138l2345678", "订单号：13812O45678", "手机订单号：13812O45678",
                     "手机：I3IIIIIIIII 12345678", "电话：I2812345678", "电话：13812O456789",
                     "telephonebook 13812O45678"] {
            check(text, [])
        }
    }

    @Test func explicitCredentialsKeepSymbolsAndAlphabeticCodes() {
        check("密码：aB[7]k9，请保密", ["aB[7]k9"])
        check("Token: demo|secret42. See you at 10:20", ["demo|secret42"])
        check(#"Password: {demo}\key<>7; OTP: ABCD"#, [#"{demo}\key<>7"#, "ABCD"])
        check("验证码：ABCD，请在 10:20 前输入", ["ABCD"])
        check("验证码是：ａｂｃｄ。", ["ａｂｃｄ"])
        check("OTP: expired. Verification code sent. 10:20", [])
        check("ABCD，验证码已发送。", [])
    }

    @Test func existingSecretsAndDocumentsRemainProtected() {
        check("IP 192.0.2.10:3000, Token: abcdef012345.", ["192.0.2.10", "abcdef012345"])
        check("密码：A!b#123请保密，API key = demo_123-456。", ["A!b#123", "demo_123-456"])
        check("密码是abc123，密码：P@ss!1234！", ["abc123", "P@ss!1234"])
        check("Authorization: Bearer abcdefgh.12345678", ["abcdefgh.12345678"])
        check("sk-demo0123456789 ghp_demo12345678 github_pat_12345678",
              ["sk-demo0123456789", "ghp_demo12345678", "github_pat_12345678"])
        check("密码：“P@ss!word”，secret key: demo-1234", ["P@ss!word", "demo-1234"])
        check("password: 'demo_123-456', 密码：A!b#123:demo", ["demo_123-456", "A!b#123:demo"])
        check("token: ‘test: value’，密码：\"it's a demo\"。", ["test: value", "it's a demo"])
        check("IP 192 . 168 . 1 . 10", ["192 . 168 . 1 . 10"])
        check("身份证: 110101 1990 01 01 001X", ["110101 1990 01 01 001X"])
        check("证件11010119900101001X，卡 4111 1111 1111 1111。", ["11010119900101001X", "4111 1111 1111 1111"])
        check("卡号：4111 1111 1111 1111 139 1234 5678 10:20", ["4111 1111 1111 1111", "139 1234 5678"])
        check("+852 5123 4567 4111 1111 1111 1111 10:20", ["+852 5123 4567", "4111 1111 1111 1111"])
        check("4111111111111111 10:20", ["4111111111111111"])
        check("卡号：6222020202020202020 请核实", ["6222020202020202020"])
    }

    @Test func ignoresOrdinaryNumbersLabelsAndConversation() {
        for text in ["", "ok", "明天上午见", "2026-12-25 下午 12:30", "token count 120", "验证码已发送",
                     "微信号是什么", "QQ音乐", "563872", "100000", "1234567890", "9876543210123456",
                     "订单号：4111 1111 1111 1111", "密码是什么", "密码：请不要发送给他人",
                     "订单号 13812345678", "订单号 4001234567", "Order ID: 4111111111111111",
                     "订单号：9876543210123456", "Order #4111111111111111", "1001381234567890", "999.999.123.20"] {
            check(text, [])
        }
    }
}
