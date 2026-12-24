// Synthetic visible text only. No account, browser or network is required.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const test = require("node:test");
const vm = require("node:vm");
const {parse} = require("../quota/parse.js");

const result = fields => ({balance: null, next: null, eligible: null, prepayRequired: false, ...fields});

test("OpenAI overview keeps the actual balance distinct from the expiring grant", () => {
  const page = [
    "Overview", "Free trial", "API credit balance", "US$81.95", "",
    "下一笔到期额度：US$4.15，到期日期为 2029年1月31日。 查看已发放额度",
    "Gift card funds", "$204.00", "Monthly usage", "$39.62", "Auto recharge", "$85",
  ].join("\n");
  assert.deepEqual(parse("openai", page), result({
    balance: "81.95", next: {amount: "4.15", expires: "2029-01-31"},
  }));
  assert.equal(parse("gemini", page), null);
});

test("prepaid and localized dollar fields tolerate whitespace and preserve cents", () => {
  for (const [body, balance] of [
    ["\r\n\t Prepaid credit balance:\r\n\r\n  USD\u00a01,330.5  ", "1330.50"],
    ["API\tcredit   balance\t−US$ 2.30", "-2.30"],
    ["预付费余额：$-3", "-3.00"],
    ["API 余额\n0 美元", "0.00"],
    ["Credit balance: USD 0", "0.00"],
    ["API 额度余额\nUS$8.62\nAPI credit balance: 8.62 USD", "8.62"],
  ]) assert.deepEqual(parse("openai", body), result({balance}), body);
});

test("expiry requires an explicit label, an amount and a valid calendar date", () => {
  assert.deepEqual(parse("openai", "Next credit expiration: $2,600.35 on Feb 29, 2028. View credit grants"),
    result({next: {amount: "2600.35", expires: "2028-02-29"}}));
  assert.deepEqual(parse("openai", "Next credits to expire: $9.00, expiring on September 3, 2029."),
    result({next: {amount: "9.00", expires: "2029-09-03"}}));
  for (const date of ["Feb 29, 2027", "2031-04-31", "2028年13月1日", "01/02/2029", "soon"]) {
    assert.deepEqual(parse("openai", "API credit balance\n$22\nNext credit expiry: $2 on " + date),
      result({balance: "22.00"}));
  }
});

test("GCP eligibility never implies a spendable Gemini balance", () => {
  const credits = "$94 eligible GCP credits";
  assert.deepEqual(parse("gemini", credits), result({eligible: "94.00"}));
  const page = [
    credits, "Unknown Tier", "0 Projects", "Prepay billing is required for this account",
    "Prepay is required for this billing account.", "Set up prepay", "This Month", "Cost", "$232.55",
    "Outstanding balance", "$16.25",
  ].join("\n");
  assert.deepEqual(parse("gemini", page), result({eligible: "94.00", prepayRequired: true}));
  assert.deepEqual(parse("gemini", "此结算账号需要预付费。"), result({prepayRequired: true}));
  assert.equal(parse("openai", page), null);
});

test("Gemini reports available and eligible credits independently", () => {
  for (const page of [
    "Available credits\n$8.00\n$51 eligible GCP credits",
    "Available credits: US$8\nEligible GCP credits\n$51.00",
    "可用额度：8.00 美元\nUS$51 符合条件的 GCP 赠金",
  ]) assert.deepEqual(parse("gemini", page), result({balance: "8.00", eligible: "51.00"}));
  assert.deepEqual(parse("gemini", "Available credits: USD 0"), result({balance: "0.00"}));
  assert.deepEqual(parse("gemini", "Prepay balance: -$5.99"), result({balance: "-5.99"}));
});

test("unrelated amounts, conflicting balances and uncertain currencies fail closed", () => {
  for (const provider of ["openai", "gemini"]) {
    const label = provider === "openai" ? "API credit balance" : "Available credits";
    for (const text of [
      null, "", "Credit grants\n$5 / $20\nMonthly cost\n$21\nBalance\n$92",
      "Gift card funds\n$97\nAuto recharge\n$60\nAmount due\n$33",
      "Outstanding balance\n$17.57\nThis Month\n$4.20\nPrepay is not required for this billing account",
      "余额\n$83\n欠款\n$2\n月费\n$3\n自动充值\n$5",
      label + "\n$11\n" + label + "\n$10",
      ...["€18", "C$2", "AU$3", "40 CNY", "$4 CAD", "$4/$15", "$1.133", "12.00",
        "$15,00", "$1 .2", "USD 2 5", "$--41", "$8 and $21", "USD NaN"].map(v => label + "\n" + v),
    ]) assert.equal(parse(provider, text), null, text);
  }
  assert.equal(parse("unsupported", "API credit balance\n$4"), null);
});

test("classic scripts expose the same parser and never return arbitrary page text", () => {
  const context = vm.createContext({});
  vm.runInContext(fs.readFileSync(require.resolve("../quota/parse.js"), "utf8"), context);
  const parsed = context.LineCueBalance.parse("openai", "private text\nAPI credit balance\n$16\nprivate text");
  assert.deepEqual(JSON.parse(JSON.stringify(parsed)), result({balance: "16.00"}));
});

test("clipboard and detail parsers share the same normalized amounts and dates", () => {
  const {dollars, isoDate} = require("../quota/parse.js");
  assert.equal(dollars(" \u2212US$\u202f1,550.10 "), "-1550.10");
  assert.equal(dollars(null), null);
  assert.equal(dollars("CAD 95"), null);
  assert.equal(isoDate("  Mar. 1,\u00a02030 "), "2030-03-01");
  assert.equal(isoDate("2028年 2 月 29 日"), "2028-02-29");
  assert.equal(isoDate("2029-02-29"), null);
  assert.equal(isoDate(undefined), null);
  const flat = "Free trial  API credit balance\t$32.0 Next credit expiry: $5 on Mar. 1, 2030. View grants";
  assert.deepEqual(parse("openai", flat), result({balance: "32.00", next: {amount: "5.00", expires: "2030-03-01"}}));
});

test("Gemini Credit balance is different from grants, last purchase, transactions and tier cap", () => {
  const page = [
    "$28 eligible GCP credits", "Paid 1", "$250 Billing Account Tier Cap",
    "Credit balance", "$3.28", "View credit summary", "Prepay", "$41 added on Feb 21",
    "Transactions", "$52.00",
  ].join("\n");
  assert.deepEqual(parse("gemini", page), result({balance: "3.28", eligible: "28.00"}));
  assert.equal(parse("gemini", page.replace("Credit balance", "Transactions")).balance, null);
  assert.equal(parse("gemini", "可用赠金\n$30.00"), null);
});
