// Only AI Studio's directly embedded Google Payments summary may answer.
// No transaction table, payment method, account ID or iframe URL is returned.
(() => {
  const studio = "https://aistudio.google.com";
  if (location.origin !== "https://payments.google.com" ||
      !/^\/payments\/u\/\d+\/embedded_landing_page$/.test(location.pathname) ||
      location.ancestorOrigins.length !== 1 || location.ancestorOrigins[0] !== studio ||
      new URLSearchParams(location.search).get("origin") !== studio) return;

  chrome.runtime.onMessage.addListener((request, sender, respond) => {
    if (sender.id !== chrome.runtime.id || sender.url !== chrome.runtime.getURL("index.html") ||
        request.action !== "readPrepay" || request.source !== "gemini") return;

    const labels = [...document.querySelectorAll("span")].filter(el =>
      /^(Credit balance|预付费?余额|信用额度余额)$/i.test(el.textContent.trim()) && el.getClientRects().length);
    if (labels.length === 1) {
      let block = labels[0].parentElement;
      for (let depth = 0; block && depth < 5; depth++, block = block.parentElement) {
        const lines = block.innerText.trim().split(/\n+/);
        if (lines.length < 2) continue;
        if (lines[0].trim() !== labels[0].textContent.trim()) break;
        const balance = LineCueBalance.dollars(lines[1]);
        respond(balance === null ? null : {balance});
        return;
      }
    }
    respond(null);
  });
})();
