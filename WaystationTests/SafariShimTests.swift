import JavaScriptCore
import XCTest
@testable import Waystation

@MainActor
final class SafariShimTests: XCTestCase {
    private func manifest(in dir: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: dir.appendingPathComponent("manifest.json"))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func text(_ path: String, in dir: URL) throws -> String {
        try String(contentsOf: dir.appendingPathComponent(path), encoding: .utf8)
    }

    func testWrapsClassicWorkerNextToOriginalAndIsIdempotent() throws {
        let dir = try makeTempDir(self)
        try writeFiles([
            "manifest.json": #"{"name": "A", "version": "1", "key": "abc/d", "background": {"service_worker": "/js/bg.js"}}"#,
            "js/bg.js": "original",
        ], in: dir)
        try SafariShim.install(in: dir)
        try SafariShim.install(in: dir)

        let result = try manifest(in: dir)
        XCTAssertEqual((result["background"] as? [String: Any])?["service_worker"] as? String, "js/waystation-worker.js")
        XCTAssertEqual(result["key"] as? String, "abc/d")
        XCTAssertEqual(try text("js/waystation-worker.js", in: dir), "importScripts(\"/waystation-shim.js\", \"./bg.js\");\n")
        XCTAssertEqual(try text("js/bg.js", in: dir), "original")
    }

    func testModuleWorkerAndBackgroundScripts() throws {
        let dir = try makeTempDir(self)
        try writeFiles([
            "manifest.json": #"{"background": {"service_worker": "bg.js", "type": "module", "scripts": ["a.js"]}}"#,
            "bg.js": "",
        ], in: dir)
        try SafariShim.install(in: dir)
        try SafariShim.install(in: dir)
        XCTAssertEqual(try text("waystation-worker.js", in: dir), "import \"/waystation-shim.js\";\nimport \"./bg.js\";\n")
        XCTAssertEqual((try manifest(in: dir)["background"] as? [String: Any])?["scripts"] as? [String], ["waystation-shim.js", "a.js"])
    }

    func testNeverWritesOutsideTheExtension() throws {
        let parent = try makeTempDir(self)
        try writeFiles([
            "ext/manifest.json": #"{"background": {"service_worker": "../bg.js"}}"#,
            "bg.js": "",
            "outside.html": "<head></head><script></script>",
        ], in: parent)
        let dir = parent.appendingPathComponent("ext")
        try FileManager.default.createSymbolicLink(
            at: dir.appendingPathComponent("link.html"), withDestinationURL: parent.appendingPathComponent("outside.html"))
        try SafariShim.install(in: dir)
        XCTAssertFalse(FileManager.default.fileExists(atPath: parent.appendingPathComponent("waystation-worker.js").path))
        XCTAssertEqual(try text("outside.html", in: parent), "<head></head><script></script>")
    }

    func testHTMLGetsShimBeforeOtherScripts() {
        let tag = "<script src=\"/waystation-shim.js\"></script>"
        XCTAssertEqual(SafariShim.patchedHTML("<!DOCTYPE html><head><script src=a></script>"),
                       "<!DOCTYPE html><head>\(tag)<script src=a></script>")
        XCTAssertEqual(SafariShim.patchedHTML("<!doctype html><header></header><script src=a></script>"),
                       "<!doctype html>\(tag)<header></header><script src=a></script>")
        XCTAssertEqual(SafariShim.patchedHTML("<head></head><p>No scripts</p>"), "<head></head><p>No scripts</p>")
        let once = SafariShim.patchedHTML("<script src=a></script>")
        XCTAssertEqual(SafariShim.patchedHTML(once), once)
    }

    func testStandInsFillOnlyDeclaredGaps() throws {
        let context = try XCTUnwrap(JSContext())
        context.exceptionHandler = { _, error in XCTFail("JavaScript error: \(error?.toString() ?? "?")") }
        context.evaluateScript("""
        var log = [];
        var console = { warn() {} };
        var chrome = {
            runtime: { getManifest: () => ({ permissions: ['notifications', 'idle', 'identity', 'declarativeContent', 'privacy', 'proxy', 'sidePanel', 'sessions', 'userScripts', 'storage', 'fontSettings', 'https://a.b/*'] }) },
            storage: { real: true },
            webNavigation: { onCompleted: 'real' },
            declarativeNetRequest: {},
            webRequest: {},
            action: { setTitle: async ({ title }) => log.push(title), getBadgeText: async () => '7', setBadgeText: () => log.push('must not run') },
            permissions: { contains({ permissions: [name] }) {
                if (name === 'downloads') throw new Error("'downloads' is not a valid permission.");
                if (name === 'broken') throw new Error('other');
                return Promise.resolve(true);
            } },
        };
        """)
        context.evaluateScript(SafariShim.source)
        context.evaluateScript("""
        chrome.notifications.onClicked.addListener(() => log.push('must not run'));
        chrome.webNavigation.onHistoryStateUpdated.addListener(() => log.push('must not run'));
        chrome.privacy.network.webRTCIPHandlingPolicy.set({ value: 'x' });
        new chrome.declarativeContent.PageStateMatcher({});
        chrome.idle.queryState(60, (state) => log.push(state === chrome.idle.IdleState.ACTIVE));
        chrome.notifications.create('n1', { title: 'Hi', message: 'there setup@webkit-extension://53ba/a.js:1:2\\nrun@x' }).then((id) => log.push(id));
        chrome.identity.getAuthToken({}).catch((error) => log.push(error.message));
        chrome.permissions.contains({ permissions: ['downloads'] }).then((v) => log.push('downloads ' + v));
        chrome.permissions.contains({ permissions: ['tabs'] }, (v) => log.push('tabs ' + v));
        chrome.permissions.contains({ permissions: ['broken'] }).catch((error) => log.push(error.message));
        chrome.userScripts.register([{}]).catch((error) => log.push(error.stack));
        chrome.notifications.create({ title: 'word '.repeat(40) });
        chrome.notifications.create({ title: 'x'.repeat(500) }).then(() => log.push('long ' + log.find((t) => /^x+…$/.test(t)).length));
        const dnr = chrome.declarativeNetRequest;
        log.push([dnr.ResourceType.MAIN_FRAME, dnr.RuleActionType.MODIFY_HEADERS, chrome.webRequest.OnBeforeSendHeadersOptions.EXTRA_HEADERS].join());
        chrome.fontSettings.getFontList((list) => log.push(list.map((font) => font.fontId).join()));
        (async () => { await chrome.notifications; log.push('awaited'); })();
        """)
        let log = Set(context.evaluateScript("log.map(String)")?.toArray() as? [String] ?? [])
        XCTAssertEqual(log, ["true", "n1", "identity.getAuthToken is not available in Safari", "awaited",
                             "downloads false", "tabs true", "other", "main_frame,modifyHeaders,extraHeaders", "Hi: there",
                             "serif,sans-serif,monospace,cursive,fantasy,system-ui",
                             "userScripts is not available in Safari", "long 150", String(repeating: "x", count: 149) + "…",
                             String(repeating: "word ", count: 28) + "word…"])
        XCTAssertTrue(context.evaluateScript("chrome.bookmarks === undefined && chrome.proxy === undefined && chrome.sidePanel === undefined && chrome.runtime.getContexts === undefined && chrome.action.getUserSettings === undefined && (chrome.sessions.MAX_SESSION_RESULTS || 25) === 25 && chrome.storage.real && chrome.webNavigation.onCompleted === 'real'").toBool())
    }
}
