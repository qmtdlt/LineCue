(() => {
  "use strict";

  const pages = {
    openai: "https://platform.openai.com/settings/organization/billing/overview",
    grants: "https://platform.openai.com/settings/organization/billing/credit-grants",
    gemini: "https://aistudio.google.com/billing",
  };

  async function readTab(tabId, source) {
    const data = await chrome.tabs.sendMessage(tabId,
      {action: "readBalance", source}, {frameId: 0}).catch(() => null);
    if (source === "gemini" && data?.embedded) {
      // Only the AI Studio payments frame answers this second message.
      const frame = await chrome.tabs.sendMessage(tabId,
        {action: "readPrepay", source}).catch(() => null);
      data.summary.balance = frame?.balance ?? null;
    }
    return data;
  }

  async function readPage(source) {
    const tab = await chrome.tabs.create({url: pages[source], active: false});
    let takenOver = false;
    const onActive = info => { if (info.tabId === tab.id) takenOver = true; };
    chrome.tabs.onActivated.addListener(onActive);
    try {
      let last, stableSince;
      const deadline = Date.now() + 18000;
      while (Date.now() < deadline) {
        if (takenOver || (await chrome.tabs.get(tab.id)).active) return null;
        // A new tab can finish navigation before the site populates its billing card.
        const data = await readTab(tab.id, source);
        if (data && JSON.stringify(data) === JSON.stringify(last)) {
          const waitingForBalance = source === "gemini" && data.summary.balance === null &&
            (data.embedded || !data.summary.prepayRequired);
          const waitingForDetails = source === "gemini" && data.summary.eligible && !data.rows.length;
          if (!waitingForBalance && Date.now() - stableSince >= (waitingForDetails ? 3200 : 1000)) return data;
        } else {
          last = data;
          stableSince = Date.now();
        }
        await new Promise(resolve => setTimeout(resolve, 450));
      }
      // A gift can arrive before the payment frame. Never substitute it for cash.
      if (!takenOver && source === "gemini" && last?.summary.eligible && last.summary.balance === null) return last;
      return null;
    } finally {
      const current = await chrome.tabs.get(tab.id).catch(() => null);
      chrome.tabs.onActivated.removeListener(onActive);
      if (current && !takenOver && !current.active) await chrome.tabs.remove(tab.id).catch(() => {});
    }
  }

  function combine(provider, summary, rows = []) {
    const expected = provider === "openai" ? summary.balance : summary.eligible;
    // Never add individual grants to the reported balance. A partial list or
    // a different organization's grants must not be presented as its breakdown.
    const details = LineCueDetails.matches(rows, expected) ? rows : [];
    return {...summary, details};
  }

  async function refresh(provider) {
    const [main, grants] = await Promise.all([
      readPage(provider),
      provider === "openai" ? readPage("grants").catch(() => null) : null,
    ]);
    if (!main) return null;
    return combine(provider, main.summary, grants?.rows ?? main.rows);
  }

  globalThis.LineCueSync = {pages, combine, refresh};
})();
