import Foundation

/// Adds a small script to a staged extension that stands in for Chrome APIs Safari lacks,
/// so one missing API does not stop the whole background script or page from starting.
enum SafariShim {
    nonisolated static let fileName = "waystation-shim.js"
    nonisolated static let workerFileName = "waystation-worker.js"

    /// Edits the staged copy in place. Safe to run again on the same folder (conversion retry).
    /// The manifest is written last, so a failure midway leaves an extension that still works as before.
    nonisolated static func install(in directory: URL) throws {
        let root = directory.resolvingSymlinksInPath()
        let manifestURL = root.appendingPathComponent("manifest.json")
        guard isInside(manifestURL, root: root),
              var manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any] else {
            throw WaystationError.invalidManifest(reason: "manifest.json is not valid JSON.")
        }

        let shimURL = root.appendingPathComponent(fileName)
        guard isInside(shimURL, root: root) else {
            throw WaystationError.invalidManifest(reason: "\(fileName) points outside the extension.")
        }
        try source.write(to: shimURL, atomically: true, encoding: .utf8)

        for case let url as URL in FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) ?? .init()
        where ["html", "htm"].contains(url.pathExtension.lowercased()) && isInside(url, root: root) {
            guard let html = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let patched = patchedHTML(html)
            if patched != html { try patched.write(to: url, atomically: true, encoding: .utf8) }
        }

        guard var background = manifest["background"] as? [String: Any] else { return }

        if let scripts = background["scripts"] as? [String], !scripts.contains(fileName) {
            background["scripts"] = [fileName] + scripts
        }

        if let worker = background["service_worker"] as? String {
            let workerURL = root.appendingPathComponent(worker).standardizedFileURL
            // Same folder as the original, because importScripts() resolves relative to the worker's own URL.
            let wrapperURL = workerURL.deletingLastPathComponent().appendingPathComponent(workerFileName)
            if workerURL.lastPathComponent != workerFileName,
               FileManager.default.fileExists(atPath: workerURL.path),
               isInside(workerURL, root: root), isInside(wrapperURL, root: root) {
                let isModule = background["type"] as? String == "module"
                try workerWrapper(for: workerURL.lastPathComponent, isModule: isModule)
                    .write(to: wrapperURL, atomically: true, encoding: .utf8)
                background["service_worker"] = String(wrapperURL.path.dropFirst(root.path.count + 1))
            }
        }

        manifest["background"] = background
        try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            .write(to: manifestURL, options: .atomic)
    }

    /// The package is untrusted: "../" paths and symlinks must never make us write outside the staged copy.
    private nonisolated static func isInside(_ url: URL, root: URL) -> Bool {
        url.standardizedFileURL.resolvingSymlinksInPath().path.hasPrefix(root.path + "/")
    }

    /// Loads the shim before the page's own scripts. Pages without scripts are left alone.
    nonisolated static func patchedHTML(_ html: String) -> String {
        guard !html.contains(fileName), html.range(of: "<script", options: .caseInsensitive) != nil else { return html }
        let tag = "<script src=\"/\(fileName)\"></script>"
        for pattern in [#"<head\b[^>]*>"#, #"<html\b[^>]*>"#, #"<!doctype[^>]*>"#] {
            if let match = html.range(of: pattern, options: [.regularExpression, .caseInsensitive]) {
                return html.replacingCharacters(in: match, with: html[match] + tag)
            }
        }
        return tag + html
    }

    private nonisolated static func workerWrapper(for worker: String, isModule: Bool) throws -> String {
        // The name goes into a URL inside a JS string literal.
        let name = worker.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-_."))) ?? worker
        return isModule
            ? "import \"/\(fileName)\";\nimport \"./\(name)\";\n"
            : "importScripts(\"/\(fileName)\", \"./\(name)\");\n"
    }

    /// Only fills in what is missing, and only for permissions the extension declares:
    /// in Chrome an undeclared API is undefined too, and extensions check for that.
    nonisolated static let source = #"""
    // Added by Waystation: stand-ins for Chrome APIs that Safari does not have.
    (() => {
        const api = globalThis.browser ?? globalThis.chrome;
        if (!api?.runtime?.getManifest) return;
        const manifest = api.runtime.getManifest();

        const unavailable = (name) => () => {
            const error = new Error(`${name} is not available in Safari`);
            error.stack = error.message; // Some extensions show the stack to the user.
            throw error;
        };
        const none = () => [];

        // First line only, without stack frames such as "run@webkit-extension://…", at most 150 characters.
        const readable = (part) => String(part ?? '').trim().split('\n')[0]
            .replace(/\s*((global|module|eval) code|\S*)@?[\w-]+-extension:\/\/.*/, '');
        const shorten = (text) => (text.length > 150 ? `${text.slice(0, 149).replace(/\s+\S*$/, '')}…` : text);

        // Safari has no extension notifications, so the text goes in the toolbar button's tooltip,
        // with a short-lived "!" unless the extension already shows a badge of its own.
        const showOnButton = async (text) => {
            console.warn('Notification not shown by Safari:', text);
            const button = api.action ?? api.browserAction;
            if (!button || !text) return;
            try {
                await button.setTitle({ title: text });
                if (await button.getBadgeText({})) return;
                await button.setBadgeText({ text: '!' });
                setTimeout(async () => {
                    if (await button.getBadgeText({}) === '!') button.setBadgeText({ text: '' });
                }, 10000);
            } catch (error) {
                console.warn('Waystation could not use the toolbar button:', error);
            }
        };

        // What a stand-in answers. Anything not listed answers undefined.
        const answers = {
            'bookmarks.get': none, 'bookmarks.getChildren': none, 'bookmarks.getRecent': none,
            'bookmarks.getSubTree': none, 'bookmarks.getTree': none, 'bookmarks.search': none,
            'desktopCapture.chooseDesktopMedia': unavailable('desktopCapture'),
            'downloads.download': ({ url, filename }) => {
                if (globalThis.document && /^(blob|data):/.test(url)) {
                    const link = document.createElement('a');
                    link.href = url;
                    link.download = filename?.split('/').pop() ?? '';
                    link.click();
                    return 1;
                }
                return api.tabs.create({ url, active: false }).then(() => 1);
            },
            'downloads.search': none,
            // Safari cannot list installed fonts. These CSS families always work.
            'fontSettings.getFontList': () => ['serif', 'sans-serif', 'monospace', 'cursive', 'fantasy', 'system-ui']
                .map((name) => ({ fontId: name, displayName: name })),
            'history.getVisits': none, 'history.search': none,
            'identity.getAuthToken': unavailable('identity.getAuthToken'),
            'identity.launchWebAuthFlow': unavailable('identity.launchWebAuthFlow'),
            'idle.queryState': () => 'active',
            'management.getAll': none,
            'notifications.clear': () => false,
            'notifications.create': async (...args) => {
                const { title, message } = args.find((arg) => arg && typeof arg === 'object') ?? {};
                await showOnButton(shorten([title, message].map(readable).filter(Boolean).join(': ')));
                return typeof args[0] === 'string' ? args[0] : '';
            },
            'notifications.getAll': () => ({}),
            'notifications.getPermissionLevel': () => 'denied',
            'offscreen.createDocument': unavailable('offscreen'),
            'offscreen.hasDocument': () => false,
            'sessions.getDevices': none, 'sessions.getRecentlyClosed': none,
            'sidePanel.open': () => {
                return api.tabs.create({ url: api.runtime.getURL(manifest.side_panel.default_path) }).then(() => {});
            },
            'storage.managed.get': () => ({}),
            'tabCapture.getMediaStreamId': unavailable('tabCapture'),
            'tabGroups.query': none,
            'topSites.get': none,
            'tts.getVoices': none,
            // Failing keeps script managers from reporting a script as installed when it will never run.
            'userScripts.execute': unavailable('userScripts'),
            'userScripts.getScripts': none,
            'userScripts.register': unavailable('userScripts'),
            'userScripts.update': unavailable('userScripts'),
        };

        const stub = (path) => new Proxy(function () {}, {
            get(target, key) {
                // No "then", or awaiting a stand-in would hang.
                if (key in target || typeof key !== 'string' || key === 'then') return target[key];
                const isEnum = /(^|\.)[A-Z]\w*$/.test(path); // chrome.idle.IdleState.ACTIVE
                // chrome.sessions.MAX_SESSION_RESULTS || 25: a missing number must stay missing.
                if (!isEnum && /^[A-Z][A-Z0-9_]+$/.test(key)) return undefined;
                return (target[key] = isEnum ? key.toLowerCase() : stub(`${path}.${key}`));
            },
            apply(target, self, args) {
                if (/\.(add|remove|has)Listeners?$/.test(path)) return false;
                const callback = args.at(-1);
                const result = new Promise((resolve) => resolve(answers[path]?.(...args)));
                if (typeof callback !== 'function') return result;
                result.then((value) => callback(value), () => callback());
            },
            construct: () => ({}),
        });

        // Safari may recreate a namespace object nobody holds, which would drop what we add to it.
        const kept = [];
        Object.defineProperty(globalThis, Symbol.for('waystation.shim'), { value: kept });

        // modifyHeaders -> { MODIFY_HEADERS: 'modifyHeaders' }
        const constants = (...values) => Object.fromEntries(
            values.map((value) => [value.replace(/([a-z])([A-Z])/g, '$1_$2').toUpperCase(), value]));
        const enums = {
            'declarativeNetRequest.DomainType': constants('firstParty', 'thirdParty'),
            'declarativeNetRequest.HeaderOperation': constants('append', 'set', 'remove'),
            'declarativeNetRequest.RequestMethod': constants(
                'connect', 'delete', 'get', 'head', 'options', 'patch', 'post', 'put', 'other'),
            'declarativeNetRequest.ResourceType': constants(
                'main_frame', 'sub_frame', 'stylesheet', 'script', 'image', 'font', 'object',
                'xmlhttprequest', 'ping', 'csp_report', 'media', 'websocket', 'other'),
            'declarativeNetRequest.RuleActionType': constants(
                'block', 'redirect', 'allow', 'upgradeScheme', 'modifyHeaders', 'allowAllRequests'),
            'offscreen.Reason': constants(
                'TESTING', 'AUDIO_PLAYBACK', 'IFRAME_SCRIPTING', 'DOM_SCRAPING', 'BLOBS', 'DOM_PARSER', 'USER_MEDIA',
                'DISPLAY_MEDIA', 'WEB_RTC', 'CLIPBOARD', 'LOCAL_STORAGE', 'WORKERS', 'BATTERY_STATUS', 'MATCH_MEDIA', 'GEOLOCATION'),
            'webRequest.OnBeforeRequestOptions': constants('blocking', 'requestBody', 'extraHeaders'),
            'webRequest.OnBeforeSendHeadersOptions': constants('requestHeaders', 'blocking', 'extraHeaders'),
            'webRequest.OnHeadersReceivedOptions': constants('blocking', 'responseHeaders', 'extraHeaders'),
        };

        const fill = (owner, key, path) => {
            try {
                if (owner && owner[key] === undefined) {
                    Object.defineProperty(owner, key, { value: enums[path] ?? stub(path), configurable: true, writable: true });
                    kept.push(owner);
                }
            } catch (error) {
                console.warn(`Waystation could not stand in for ${path}:`, error);
            }
        };

        // Safari throws on permission names it does not know; Chrome extensions expect "not granted".
        const answerUnknownPermissions = (permissions) => {
            if (!permissions || kept.includes(permissions)) return;
            for (const name of ['contains', 'request', 'remove']) {
                const original = permissions[name];
                if (typeof original !== 'function') continue;
                const ask = async (details) => {
                    try {
                        return await original.call(permissions, details);
                    } catch (error) {
                        if (/is not a valid permission/.test(error?.message)) return false;
                        throw error;
                    }
                };
                const value = (details, callback) => {
                    const result = ask(details);
                    if (typeof callback !== 'function') return result;
                    result.then((granted) => callback(granted), () => callback(false));
                };
                try {
                    Object.defineProperty(permissions, name, { value, configurable: true, writable: true });
                } catch (error) {
                    console.warn(`Waystation could not adjust permissions.${name}:`, error);
                }
            }
            kept.push(permissions);
        };

        // Gaps inside namespaces Safari does have. runtime.getContexts and action.getUserSettings are left out:
        // extensions check for them, and an empty answer hides their own "browser not supported" handling.
        const partial = {
            action: ['onUserSettingsChanged', 'setBadgeTextColor'],
            cookies: ['onChanged'],
            runtime: ['onSuspend', 'onSuspendCanceled', 'onUpdateAvailable', 'requestUpdateCheck', 'setUninstallURL'],
            storage: ['managed'],
            tabs: ['group', 'onZoomChange', 'ungroup'],
            webNavigation: ['onCreatedNavigationTarget', 'onHistoryStateUpdated', 'onReferenceFragmentUpdated', 'onTabReplaced'],
            windows: ['onBoundsChanged'],
        };

        globalThis.requestIdleCallback ??= (callback) =>
            setTimeout(() => callback({ didTimeout: false, timeRemaining: () => 50 }), 1);
        globalThis.cancelIdleCallback ??= (id) => clearTimeout(id);

        const declared = (manifest.permissions ?? [])
            .filter((name) => typeof name === 'string' && /^[a-z][\w.]*$/i.test(name))
            .map((name) => name.split('.')[0])
            // A fake proxy would look connected while traffic still goes out directly.
            .filter((name) => name !== 'proxy')
            // Without a default page sidePanel.open() has nothing to show, and the extension's own fallback is better.
            .filter((name) => name !== 'sidePanel' || manifest.side_panel?.default_path);
        if (manifest.omnibox) declared.push('omnibox');

        for (const root of new Set([globalThis.browser, globalThis.chrome])) {
            if (!root) continue;
            for (const name of new Set(declared)) fill(root, name, name);
            for (const [name, keys] of Object.entries(partial)) {
                for (const key of keys) fill(root[name], key, `${name}.${key}`);
            }
            for (const path of Object.keys(enums)) {
                const [name, key] = path.split('.');
                fill(root[name], key, path);
            }
            answerUnknownPermissions(root.permissions);
        }
    })();
    """#
}
