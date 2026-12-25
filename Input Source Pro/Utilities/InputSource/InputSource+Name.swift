import Carbon
import Cocoa
import Combine
import CoreGraphics

private let nameMap = [
    // Korean
    "com.apple.inputmethod.Korean.2SetKorean": "한",
    "com.apple.inputmethod.Korean.3SetKorean": "한",
    "com.apple.inputmethod.Korean.390Sebulshik": "한",
    "com.apple.inputmethod.Korean.GongjinCheongRomaja": "한",
    "com.apple.inputmethod.Korean.HNCRomaja": "한",

    // Japanese
    "com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese": "あ",
    "com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese.Katakana": "ア",
    "com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese.HalfWidthKana": "ｱ",
    "com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese.FullWidthRoman": "Ａ",
    "com.apple.inputmethod.Kotoeri.RomajiTyping.Roman": "A",
    "com.apple.inputmethod.Kotoeri.KanaTyping.Japanese": "あ",
    "com.apple.inputmethod.Kotoeri.KanaTyping.Japanese.Katakana": "ア",
    "com.apple.inputmethod.Kotoeri.KanaTyping.Japanese.HalfWidthKana": "ｱ",
    "com.apple.inputmethod.Kotoeri.KanaTyping.Japanese.FullWidthRoman": "Ａ",
    "com.apple.inputmethod.Kotoeri.KanaTyping.Roman": "A",

    // ABC & English variants
    "com.apple.keylayout.Irish": "IE",
    "com.apple.keylayout.IrishExtended": "IE",
    "com.apple.keylayout.Dvorak-Right": "DV",
    "com.apple.keylayout.DVORAK-QWERTYCMD": "DV",
    "com.apple.keylayout.Dvorak-Left": "DV",
    "com.apple.keylayout.Dvorak": "DV",
    "com.apple.keylayout.Colemak": "CO",
    "com.apple.keylayout.British-PC": "GB",
    "com.apple.keylayout.British": "GB",
    "com.apple.keylayout.Australian": "AU",
    "com.apple.keylayout.NewZealand": "NZ",
    "com.apple.keylayout.ABC-India": "IN",
    "com.apple.keylayout.ABC-AZERTY": "A",
    "com.apple.keylayout.ABC-QWERTZ": "A",
    "com.apple.keylayout.USInternational-PC": "USPC",
    "com.apple.keylayout.US": "US",
    "com.apple.keylayout.USExtended": "A",
    "com.apple.keylayout.ABC-Extended": "A",
    "com.apple.keylayout.ABC": "A",
    "com.apple.keylayout.Canadian": "CA",
    "com.apple.keylayout.Canadian-CSA": "CA",

    // European
    "com.apple.keylayout.French": "FR",
    "com.apple.keylayout.French-numerical": "FR",
    "com.apple.keylayout.French-PC": "FR",
    "com.apple.keylayout.German": "DE",
    "com.apple.keylayout.Austrian": "AT",
    "com.apple.keylayout.SwissGerman": "CH",
    "com.apple.keylayout.SwissFrench": "CH",
    "com.apple.keylayout.Spanish": "ES",
    "com.apple.keylayout.Spanish-ISO": "ES",
    "com.apple.keylayout.Italian": "IT",
    "com.apple.keylayout.Italian-Pro": "IT",
    "com.apple.keylayout.Portuguese": "PT",
    "com.apple.keylayout.Brazilian-Pro": "BR",
    "com.apple.keylayout.Dutch": "NL",
    "com.apple.keylayout.Belgian": "BE",
    "com.apple.keylayout.Danish": "DK",
    "com.apple.keylayout.Norwegian": "NO",
    "com.apple.keylayout.Swedish-Pro": "SE",
    "com.apple.keylayout.Finnish": "FI",
    "com.apple.keylayout.Icelandic": "IS",
    "com.apple.keylayout.Faroese": "FO",
    "com.apple.keylayout.PolishPro": "PL",
    "com.apple.keylayout.Czech": "CZ",
    "com.apple.keylayout.Slovak": "SK",
    "com.apple.keylayout.Hungarian": "HU",
    "com.apple.keylayout.Romanian": "RO",
    "com.apple.keylayout.Croatian-PC": "HR",
    "com.apple.keylayout.Slovenian": "SI",
    "com.apple.keylayout.Estonian": "EE",
    "com.apple.keylayout.Latvian": "LV",
    "com.apple.keylayout.Lithuanian": "LT",
    "com.apple.keylayout.Albanian": "AL",
    "com.apple.keylayout.Maltese": "MT",
    "com.apple.keylayout.Welsh": "CY",
    "com.apple.keylayout.Turkish-QWERTY-PC": "TR",
    "com.apple.keylayout.Turkish-Standard": "TR",

    // Cyrillic & Greek
    "com.apple.keylayout.Russian": "RU",
    "com.apple.keylayout.RussianWin": "RU",
    "com.apple.keylayout.Russian-Phonetic": "RU",
    "com.apple.keylayout.Ukrainian": "UK",
    "com.apple.keylayout.Ukrainian-PC": "UK",
    "com.apple.keylayout.Bulgarian": "BG",
    "com.apple.keylayout.Bulgarian-Phonetic": "BG",
    "com.apple.keylayout.Byelorussian": "BY",
    "com.apple.keylayout.Serbian": "SR",
    "com.apple.keylayout.Serbian-Latin": "SR",
    "com.apple.keylayout.Kazakh": "KK",
    "com.apple.keylayout.Macedonian": "MK",
    "com.apple.keylayout.Greek": "Ω",

    // Middle Eastern, South & Southeast Asian
    "com.apple.keylayout.Arabic": "ع",
    "com.apple.keylayout.Arabic-QWERTY": "ع",
    "com.apple.keylayout.ArabicPC": "ع",
    "com.apple.keylayout.Arabic-AZERTY": "ع",
    "com.apple.keylayout.Arabic-NorthAfrica": "ع",
    "com.apple.keylayout.Persian": "فا",
    "com.apple.keylayout.Persian-QWERTY": "فا",
    "com.apple.keylayout.Persian-ISIRI2901": "فا",
    "com.apple.keylayout.Hebrew": "עב",
    "com.apple.keylayout.Hebrew-PC": "עב",
    "com.apple.keylayout.Hebrew-QWERTY": "עב",
    "com.apple.keylayout.Urdu": "ا",
    "com.apple.keylayout.Uyghur": "ئۇ",
    "com.apple.keylayout.Thai": "ก",
    "com.apple.keylayout.Devanagari": "अ",
    "com.apple.keylayout.Devanagari-QWERTY": "अ",
    "com.apple.inputmethod.VietnameseIM.VietnameseTelex": "VI",
    "com.apple.inputmethod.VietnameseIM.VietnameseVNI": "VI",
    "com.apple.inputmethod.VietnameseIM.VietnameseVIQR": "VI",
    "com.apple.inputmethod.VietnameseIM.VietnameseSimpleTelex": "VI",

    // Chinese (Traditional)
    "com.apple.inputmethod.TCIM.Cangjie": "倉",
    "com.apple.inputmethod.TCIM.Pinyin": "繁拼",
    "com.apple.inputmethod.TCIM.Shuangpin": "雙",
    "com.apple.inputmethod.TCIM.WBH": "畫",
    "com.apple.inputmethod.TCIM.Jianyi": "速",
    "com.apple.inputmethod.TCIM.Zhuyin": "注",
    "com.apple.inputmethod.TCIM.ZhuyinEten": "注",

    // Chinese (Cantonese)
    "com.apple.inputmethod.TYIM.Sucheng": "速",
    "com.apple.inputmethod.TYIM.Stroke": "畫",
    "com.apple.inputmethod.TYIM.Phonetic": "粤拼",
    "com.apple.inputmethod.TYIM.Cangjie": "倉",

    // Chinese (Simplified)
    "com.apple.inputmethod.SCIM.WBX": "五",
    "com.apple.inputmethod.SCIM.WBH": "画",
    "com.apple.inputmethod.SCIM.Shuangpin": "双",
    "com.apple.inputmethod.SCIM.ITABC": "拼",
]

private let simplifiedPinyinID = "com.apple.inputmethod.SCIM.ITABC"
private let traditionalPinyinID = "com.apple.inputmethod.TCIM.Pinyin"

extension InputSource {
    static func systemLabelName(
        id: String,
        inputModeID: String?,
        hasTraditionalPinyin: () -> Bool
    ) -> String? {
        if id == simplifiedPinyinID || inputModeID == simplifiedPinyinID {
            return hasTraditionalPinyin() ? "简拼" : "拼"
        }
        return nameMap[id] ?? inputModeID.flatMap { nameMap[$0] }
    }

    func getSystemLabelName() -> String? {
        Self.systemLabelName(id: id, inputModeID: inputModeID) {
            Self.sources.contains {
                $0.id == traditionalPinyinID || $0.inputModeID == traditionalPinyinID
            }
        }
    }
}

extension String {
    /// PingFang (CJK) has no native `.condensed` font width axis, so multi-character
    /// CJK labels (e.g. "简拼", "繁拼", "粤拼") use a horizontal scale transform to
    /// match macOS's condensed glyph style.
    var condensedHorizontalScale: CGFloat {
        guard count > 1 else { return 1.0 }
        let hasCJK = unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3400 ... 0x4DBF, 0x4E00 ... 0x9FFF, 0xF900 ... 0xFAFF:
                return true
            default:
                return false
            }
        }
        return hasCJK ? 0.80 : 1.0
    }
}
