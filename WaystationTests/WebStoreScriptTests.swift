import WebKit
import XCTest
@testable import Waystation

@MainActor
final class WebStoreScriptTests: XCTestCase {
    private let id = String(repeating: "a", count: 32)

    /// Loads a detail page with the store's button order and returns the button labels after the script ran.
    private func labels(install: String, installedIDs: [String] = []) async throws -> [String] {
        let config = WKWebViewConfiguration()
        config.userContentController.addUserScript(WKUserScript(
            source: "window.__waystationInstalled = {ids: \(installedIDs)};" + WebStoreScript.scriptSource,
            injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let web = WKWebView(frame: .zero, configuration: config)
        web.loadHTMLString("""
            <header><button>Entdecken</button></header>
            <h1>Dark Reader</h1><button></button><button disabled>\(install)</button><button>Teilen</button>
            """, baseURL: URL(string: "https://chromewebstore.google.com/detail/dark-reader/\(id)"))
        let read = "[...document.querySelectorAll('button')].map(b => b.textContent.trim() + (b.disabled ? ' (off)' : ''))"
        for _ in 0..<50 {
            try await Task.sleep(for: .milliseconds(100))
            let found = try await web.evaluateJavaScript(read) as? [String] ?? []
            if found.count == 4, found[2] != "\(install) (off)" { return found }
        }
        XCTFail("the install button was never replaced")
        return []
    }

    func testReplacesTheInstallButtonInAnyLanguage() async throws {
        for label in ["Add to Chrome", "Hinzufügen", "Установить"] {
            let found = try await labels(install: label)
            XCTAssertEqual(found, ["Entdecken", "", "Add to Safari", "Teilen"])
        }
    }

    func testInstalledIsMatchedByIDNotByName() async throws {
        let same = try await labels(install: "Hinzufügen", installedIDs: [id])
        XCTAssertEqual(same[2], "✓ Installed")
        let other = try await labels(install: "Hinzufügen", installedIDs: ["darkreader"])
        XCTAssertEqual(other[2], "Add to Safari")
    }
}
