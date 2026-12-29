import Foundation

/// Popular extensions that convert and start but cannot do their main job in Safari.
/// The manifest alone cannot tell: uBlock Origin Lite also asks for `userScripts`, and only uses it for extras.
nonisolated enum KnownLimitations {
    // shortcut: tested by hand in WebKit on macOS 27.3, retest when Safari or these extensions change.
    private static let reasons = [
        "jinjaccalgkegednnccohejagnlnfdag": // Violentmonkey
            "Userscripts will not run. The extension may still say \"Script installed\", but Safari has no way for it to run them.",
        "clngdbkpkpeebahjckkjfobafhncgmne": // Stylus
            "Its popup stays empty in Safari, so you can't manage styles from it.",
        "oeopbcgkkoapgobdbedcemjljbihmemj": // Checker Plus for Gmail
            "Its popup only asks you to update your browser, and updating Safari does not help.",
        "fcoeoabgfenejglbffodgkkbkcdhcgfn": // Claude
            "It reports \"Browser not supported\". It needs Chrome's side panel and debugger, which Safari does not have.",
        "pfnededegaaopdmhkdmcofjmoldfiped": // ZeroOmega
            "It cannot switch proxies. Safari does not let extensions change proxy settings, so your traffic would not go through a proxy.",
        "nngceckbapebfimnlniiiahkandclblb": // Bitwarden
            "Its popup never opens. In Safari it needs Bitwarden's own Mac app, which this version cannot reach.",
    ]

    static func reason(for chromeExtensionID: String?) -> String? {
        chromeExtensionID.flatMap { reasons[$0] }
    }
}
