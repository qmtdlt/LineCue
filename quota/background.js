function openDashboard() {
  chrome.tabs.create({url: chrome.runtime.getURL("index.html")});
}

chrome.action.onClicked.addListener(openDashboard);
chrome.runtime.onInstalled.addListener(({reason}) => {
  if (reason === "install") openDashboard();
});
