// Shared by the local page and the browser content script. Keep all page text
// here and return only explicitly labelled dollar amounts and expiry dates.
(() => {
  "use strict";

  const number = String.raw`(?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d{1,2})?`;
  const prefix = /(?:US *\$|USD|\$)/.source;
  const usd = new RegExp(`^(?:(?:-? *${prefix}|${prefix} *-) *${number}|-? *${number} *(?:USD|美元))$`, "i");

  function normalize(value) {
    return value.normalize("NFKC").replace(/−/g, "-").replace(/[\u200b\u200e\u200f]/g, "");
  }

  function dollars(value) {
    if (typeof value !== "string") return null;
    const compact = normalize(value).trim().replace(/\s+/g, " ");
    if (!usd.test(compact)) return null;
    const [whole, fraction = ""] = compact.replace(/[^\d.]/g, "").split(".");
    const amount = whole.replace(/^0+(?=\d)/, "") + "." + fraction.padEnd(2, "0");
    return compact.includes("-") && amount !== "0.00" ? "-" + amount : amount;
  }

  // Multiple accounts or conflicting copies of the same field are ambiguous.
  function unique(values) {
    return values.length && values.every(v => v === values[0]) ? values[0] : null;
  }

  const openai = /(?:API\s+)?(?:prepaid\s+(?:credits?\s+)?|credits?\s+)balance|(?:API\s*)?(?:预付费?|赠金|信用额度|积分|额度)余额|API\s*(?:余额|剩余额度)/;
  const gemini = /credit\s+balance|available\s+(?:credits|balance)|prepa(?:y|id)\s+(?:credits?\s+)?balance|可用(?:额度|余额|信用额度)|预付费?余额|信用额度余额/;
  const gcp = /eligible\s+GCP\s+credits|(?:符合条件|可用|适用)的?\s*GCP\s*(?:赠金|抵扣金|赠送额度|额度|积分)/;
  const prepay = /^(?:prepay(?:\s+billing)?\s+is\s+required\s+for\s+this\s+(?:billing\s+)?account|[此该](?:结算|账单)?(?:账号|帐号|账户)(?:需要|必须)(?:设置|使用|启用)?预付费?(?:结算)?|必须为[此该](?:结算|账单)?(?:账号|帐号|账户)设置预付费?)[.。]?$/im;

  function field(text, label, reversed = false) {
    const pattern = new RegExp(`^(?:${label.source})(?:\\s*:\\s*|\\s+)(.+)$`, "gim");
    const values = Array.from(text.matchAll(pattern), m => dollars(m[1]));
    if (reversed) {
      // AI Studio also renders "$X eligible GCP credits". Do not pick up
      // an unrelated cost or balance on the preceding line.
      const before = new RegExp(`^(.+?) *(?:${label.source})$`, "gim");
      for (const match of text.matchAll(before)) values.push(dollars(match[1]));
    }
    return unique(values);
  }

  const months = "January February March April May June July August September October November December".split(" ");
  function isoDate(raw) {
    if (typeof raw !== "string") return null;
    const value = normalize(raw).trim().replace(/\s+/g, " ");
    let year, month, day;
    const digits = /^(\d{4}) *年 *(\d{1,2}) *月 *(\d{1,2}) *日$/.exec(value)
      || /^(\d{4})-(\d{2})-(\d{2})$/.exec(value);
    if (digits) {
      [year, month, day] = digits.slice(1).map(Number);
    } else {
      const named = /^([a-z]+)\.? (\d{1,2}),? (\d{4})$/i.exec(value);
      if (!named) return null;
      const name = named[1].toLowerCase();
      month = months.findIndex(m => [m.toLowerCase(), m.slice(0, 3).toLowerCase()].includes(name)) + 1;
      year = Number(named[3]);
      day = Number(named[2]);
    }
    const date = new Date(Date.UTC(year, month - 1, day));
    if (date.getUTCFullYear() !== year || date.getUTCMonth() + 1 !== month || date.getUTCDate() !== day) return null;
    return date.toISOString().slice(0, 10);
  }

  function nextExpiry(text) {
    const expiry = /^(?:下一笔到期额度|next credits? (?:expiration|expiry|to expire))\s*:?\s*(.{1,40}?)\s*,?\s*(?:到期日期为|(?:expir(?:es|ing)\s+)?on\s+)\s*([^。\n]{1,32}?[\d日])(?=。|\.(?: |$)|$)/gim;
    const rows = Array.from(text.matchAll(expiry));
    if (rows.length !== 1) return null;
    const amount = dollars(rows[0][1]);
    const expires = isoDate(rows[0][2]);
    return amount && expires ? {amount, expires} : null;
  }

  function parse(provider, input) {
    if (typeof input !== "string" || !["openai", "gemini"].includes(provider)) return null;
    // Clipboard copies may join the plan, the balance, and its expiry on
    // one line. Split only known headings to preserve amount boundaries.
    const text = normalize(input)
      .split(/[\r\n]+/).map(line => line.trim().replace(/\s+/g, " ")).filter(Boolean).join("\n")
      .replace(/^(free trial|免费试用|预付费|prepaid) (?=API)/gim, "$1\n")
      .replace(/ (?=下一笔到期额度|next credits? (?:expiration|expiry|to expire))/gi, "\n");
    const isOpenAI = provider === "openai";
    const balance = field(text, isOpenAI ? openai : gemini);
    const next = isOpenAI ? nextExpiry(text) : null;
    const eligible = isOpenAI ? null : field(text, gcp, true);
    const prepayRequired = !isOpenAI && prepay.test(text);
    if (!balance && !next && !eligible && !prepayRequired) return null;
    return {balance, next, eligible, prepayRequired};
  }

  const api = {parse, dollars, isoDate};
  if (typeof module !== "undefined" && module.exports) module.exports = api;
  else globalThis.LineCueBalance = api;
})();
