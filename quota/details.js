// Optional detail tables. Never send credit names or the page text onward.
(() => {
  "use strict";

  const node = typeof module !== "undefined" && module.exports;
  const {dollars, isoDate} = node ? require("./parse.js") : globalThis.LineCueBalance;
  const date = String.raw`(?:[a-z]{3,9}\.? \d{1,2},? \d{4}|\d{4}-\d{2}-\d{2}|\d{4} *年 *\d{1,2} *月 *\d{1,2} *日)`;
  const money = String.raw`(?:(?:US *\$|USD|\$) *[\d,.]+|[\d,.]+ *(?:USD|美元))`;
  const grant = new RegExp(`(?:^| )(${date}) Available (${money}) */ *(${money}) (${date})(?= |$)`, "gi");
  const eligible = new RegExp(`(?:^| )GCP Credits (?:close )?(?:${money} credits? )?` +
    String.raw`Eligible *\( *(\d+) *\) (?:Other *\( *\d+ *\) )?Name Expires at Balance `, "gi");
  const credit = new RegExp(`(?:^| )Expires *: *(${date}) (${money}) of (${money}) available(?= |$)`, "gi");

  function cents(value) {
    if (typeof value !== "string" && typeof value !== "number") return null;
    const match = /^(\d+)(?:\.(\d{1,2}))?$/.exec(value);
    return match ? BigInt(match[1] + (match[2] || "").padEnd(2, "0")) : null;
  }

  function matches(rows, amount) {
    if (!Array.isArray(rows) || !rows.length) return false;
    let sum = 0n;
    for (const row of rows) {
      const value = cents(row?.amount);
      if (value === null) return false;
      sum += value;
    }
    return sum === cents(amount);
  }

  function parse(provider, input) {
    if (typeof input !== "string") return [];
    const text = input.normalize("NFKC").replace(/[\u200b\u200e\u200f]/g, "").replace(/\s+/g, " ").trim();
    const rows = [];
    function add(balance, original, expiry) {
      const amount = dollars(balance), total = dollars(original), expires = isoDate(expiry);
      if (amount && total && expires && cents(amount) > 0n && cents(amount) <= cents(total)) {
        rows.push({amount, total, expires});
      }
    }

    if (provider === "openai") {
      const table = text.split(/\bReceived State Balance Expires /i);
      if (table.length !== 2 || !/\bCredit Grants\b/i.test(table[0])) return [];
      for (const [, received, balance, original, expiry] of table[1].matchAll(grant)) {
        if (isoDate(received)) add(balance, original, expiry);
      }
    } else if (provider === "gemini") {
      const headers = Array.from(text.matchAll(eligible));
      if (headers.length !== 1) return [];
      const [header] = headers;
      const body = text.slice(header.index + header[0].length).split(/View in Cloud Console/i, 1)[0];
      for (const [, expiry, balance, original] of body.matchAll(credit)) add(balance, original, expiry);
      if (rows.length !== Number(header[1])) return [];
    }
    return rows;
  }

  if (node) module.exports = {parse, matches};
  else globalThis.LineCueDetails = {parse, matches};
})();
