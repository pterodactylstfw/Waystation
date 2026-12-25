chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
  chrome.storage.local.set({ ping: message }).then(() => chrome.storage.local.get("ping")).then((v) => sendResponse(v.ping));
  return true;
});
