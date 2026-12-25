const bar = document.createElement("div");
bar.id = "waystation-test";
bar.style.cssText = "position:fixed;top:0;left:0;right:0;padding:12px;background:#0a7d32;color:#fff;font:16px system-ui;z-index:99999";
bar.textContent = "Content script works. Waiting for the background script…";
document.body.append(bar);
chrome.runtime.sendMessage("pong").then((reply) => { bar.textContent = `Extension works without Xcode (background + storage: ${reply})`; });
