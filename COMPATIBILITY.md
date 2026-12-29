# Extension compatibility

Extensions we have tested for Waystation. If yours is not here, we have not tested it. An extension can install without errors and still not work.

"Safari" in the Tested in column means the real browser. "WebKit" means a small test program that loads the extension into the engine Safari uses, with permissions already granted. Safari itself can behave differently.

## Works

| Extension | Version | Tested in | What we checked |
|---|---|---|---|
| [Dark Reader](https://chromewebstore.google.com/detail/eimadpbcbfnmbkopoojfekhnkhdbieeh) | 4.9.138 | Safari | The popup opens and turns dark mode on for a Wikipedia page. Needs Waystation 1.3.1. |
| [uBlock Origin Lite](https://chromewebstore.google.com/detail/ddkjiahejlhfcafbddmgiahcphecmpfh) | 2026.1228.1533 | WebKit | Blocks Google ad and analytics scripts, and the popup opens. Right after the first start, a page can still load ads for a few seconds. |
| [SponsorBlock](https://chromewebstore.google.com/detail/mnjggcdmjocbbbhaepdhchncahnbgone) | 6.1.6 | WebKit | Skips a sponsor segment in a YouTube video. Submitting segments not tested. |
| [Vimium](https://chromewebstore.google.com/detail/dbepggeogbaibhgnhhndojpepiihcmeb) | 2.4.2 | WebKit | `f` shows the link hints and picking one follows the link. Bookmark and history search not tested. |
| [GoFullPage](https://chromewebstore.google.com/detail/fdpohaocaechififmbbbbbknoalclacl) | 8.13 | WebKit | Captures a whole long page. Saving the file not tested. |

Vimium and GoFullPage need Waystation 1.3.0 or later. If you installed them with an older version, reinstall them.

## Not sure

| Extension | Version | Tested in | What we saw |
|---|---|---|---|
| [Return YouTube Dislike](https://chromewebstore.google.com/detail/gebbhagfogifgggkldgodflihgfeippi) | 4.1.7 | WebKit | Starts, but the count is unreliable. It showed up in the first test, then in none of 12 page loads. YouTube blocks one of its scripts. |
| [React Developer Tools](https://chromewebstore.google.com/detail/fmkadmapgofadopljbjfkapdkoienihi) | 8.0.1 | WebKit | Starts without errors. The Components panel in Web Inspector not tested. |
| [Screenity](https://chromewebstore.google.com/detail/kbbdabhdfibnancpjfhlkhafgdilcnji) | 4.8.2 | WebKit | The panel opens. Recording not tested. |

## Does not work

Waystation warns you before installing these from the Store tab. For Bitwarden, the warning comes in the version after 1.3.1.

| Extension | Version | Tested in | What goes wrong |
|---|---|---|---|
| [Violentmonkey](https://chromewebstore.google.com/detail/jinjaccalgkegednnccohejagnlnfdag) | 2.50.0 | WebKit | Says "Script installed", but the scripts never run. |
| [Stylus](https://chromewebstore.google.com/detail/clngdbkpkpeebahjckkjfobafhncgmne) | 2.4.18 | WebKit | The popup is blank. |
| [Checker Plus for Gmail](https://chromewebstore.google.com/detail/oeopbcgkkoapgobdbedcemjljbihmemj) | 36.8 | WebKit | The popup only asks you to update your browser. |
| [Bitwarden](https://chromewebstore.google.com/detail/nngceckbapebfimnlniiiahkandclblb) | 2026.11.3 | WebKit | The popup never opens. It sees Safari, keeps calling Bitwarden's own Mac app and hangs. |
| [ZeroOmega](https://chromewebstore.google.com/detail/pfnededegaaopdmhkdmcofjmoldfiped) | 3.5.2 | WebKit | Safari does not let extensions change the proxy, so your traffic does not go through it. |
| [Claude](https://chromewebstore.google.com/detail/fcoeoabgfenejglbffodgkkbkcdhcgfn) | 1.0.122 | WebKit | Says "Browser not supported". |

All tests ran on macOS 27.3:

- December 23, 2026: most WebKit tests, with the code that became Waystation 1.3.0.
- December 26, 2026: Dark Reader, with Waystation 1.3.1.
- December 29, 2026: uBlock Origin Lite, SponsorBlock and Bitwarden, with the code on `main` after 1.3.1.

The WebKit tests load the extension's files directly, so they do not cover how Waystation packages and signs them. That changed after 1.3.1. Newer versions of an extension may also behave differently.

## Add a result

Tried one in Safari? [Open an issue](https://github.com/pterodactylstfw/Waystation/issues/new) with the extension's name and version, your macOS and Waystation versions, and what worked or didn't.
