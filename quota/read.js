// Isolated content script. Do nothing until our own dashboard requests a read.
(() => {
  const pages = {
    "https://platform.openai.com/settings/organization/billing/overview": "openai",
    "https://platform.openai.com/settings/organization/billing/credit-grants": "grants",
    "https://aistudio.google.com/billing": "gemini",
  };
  let openedPanel = false;

  chrome.runtime.onMessage.addListener((request, sender, respond) => {
    const source = pages[location.origin + location.pathname.replace(/\/$/, "")];
    if (!source || sender.id !== chrome.runtime.id ||
        sender.url !== chrome.runtime.getURL("index.html") ||
        request.action !== "readBalance" || request.source !== source) return;

    if (source === "grants") {
      const rows = LineCueDetails.parse("openai", document.body.innerText);
      respond(rows.length ? {rows} : null);
      return;
    }

    const text = document.body.innerText;
    const embedded = source === "gemini" &&
      document.querySelectorAll('iframe[src^="https://payments.google.com/payments/u/"][src*="/embedded_landing_page"]').length === 1;
    const summary = LineCueBalance.parse(source, text) ?? (embedded
      ? {balance: null, eligible: null, prepayRequired: false, next: null} : null);
    if (!summary || (!embedded && summary.balance === null && summary.eligible === null && !summary.prepayRequired)) {
      respond(null);
      return;
    }
    let rows = [];
    if (source === "gemini" && summary.eligible !== null) {
      // The list is in a read-only drawer. Only expand the exact credit summary
      // in the temporary background tab, never a payment or setup control.
      const table = document.querySelector('table[aria-label="Eligible GCP Credits"]');
      if (table) {
        // The heading and number of eligible credits are outside the table.
        rows = LineCueDetails.parse("gemini", text);
      } else if (!openedPanel && document.hidden && !document.querySelector('[role="dialog"],dialog[open]')) {
        const badges = [...document.querySelectorAll("button")].filter(button =>
          /^\s*(?:US)?\$[\d,.]+\s+eligible GCP credits\s*$/i.test(button.innerText));
        if (badges.length === 1 && !badges[0].form) {
          openedPanel = true;
          badges[0].click();
        }
      }
    }
    respond({summary, rows, embedded});
  });
})();
