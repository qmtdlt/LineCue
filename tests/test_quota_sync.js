// Run the extension scripts with synthetic pages and a virtual clock, without Chrome.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const test = require("node:test");
const vm = require("node:vm");

const script = name => fs.readFileSync(require.resolve("../quota/" + name + ".js"), "utf8");
const read = script("read"), sync = script("sync");
const parsers = {LineCueBalance: require("../quota/parse.js"), LineCueDetails: require("../quota/details.js")};
const sender = {id: "example", url: "chrome-extension://example/index.html"};
const overview = "https://platform.openai.com/settings/organization/billing/overview";
const billing = "https://aistudio.google.com/billing";

function reader(url, document) {
  let listen;
  const runtime = {
    id: sender.id, getURL: path => "chrome-extension://example/" + path,
    onMessage: {addListener(fn) { listen = fn; }},
  };
  vm.runInNewContext(read, {...parsers, chrome: {runtime}, location: new URL(url), document});
  return (source, from = sender, action = "readBalance") => {
    let response;
    listen({action, source}, from, data => { response = data; });
    return response;
  };
}

function dashboard(reply, prepay) {
  let now = 0, nextId = 0;
  const listeners = new Set(), closed = [];
  const tabs = {
    onActivated: {addListener: fn => listeners.add(fn), removeListener: fn => listeners.delete(fn)},
    async create({active}) { assert.equal(active, false); return {id: ++nextId}; },
    async get(id) { return {id, active: false}; },
    sendMessage(id, {source, action}, options) {
      if (action === "readPrepay") {
        assert.equal(source, "gemini");
        assert.equal(options, undefined);
        return Promise.resolve().then(prepay);
      }
      assert.equal(action, "readBalance");
      assert.equal(options.frameId, 0);
      return Promise.resolve().then(() => reply(source, () => listeners.forEach(fn => fn({tabId: id}))));
    },
    async remove(id) { closed.push(id); },
  };
  const env = {
    ...parsers, chrome: {tabs}, Date: {now: () => now},
    setTimeout(fn, delay) { now += delay; fn(); },
  };
  vm.runInNewContext(sync, env);
  return {...env.LineCueSync, closed, listeners};
}

test("only the dashboard can request the exact provider, page and action", () => {
  const doc = {get body() { assert.fail("unauthorized access to page text"); }};
  const request = reader(overview, doc);
  assert.equal(request("openai", {...sender, id: "unrelated"}), undefined);
  assert.equal(request("openai", {...sender, url: sender.url + "?other"}), undefined);
  assert.equal(request("openai", sender, "changeBalance"), undefined);
  assert.equal(request("grants"), undefined);
  for (const url of [overview + "-old", overview + "/details", overview.replace("https:", "http:")])
    assert.equal(reader(url, doc)("openai"), undefined);
  assert.equal(reader(billing + "/payments", doc)("gemini"), undefined);
});

test("matching grant rows explain a balance without increasing it", async () => {
  const {refresh, combine, pages, closed} = dashboard(source => pagesBySource[source](source));
  const pagesBySource = {
    openai: reader(pages.openai, {body: {innerText: "API credit balance\nUS$4.50"}}),
    grants: reader(pages.grants, {body: {innerText:
      "Credit Grants\nReceived State Balance Expires\n2026-10-25 Available $4.5 / $9 2029-01-01"}}),
  };
  const data = await refresh("openai");
  assert.equal(data.balance, "4.50");
  assert.equal(data.details[0].amount, "4.50");
  assert.equal(closed.length, 2);
  const summary = {balance: "4.51", eligible: "4.50"};
  assert.equal(combine("openai", summary, data.details).details.length, 0);
  assert.equal(combine("gemini", summary, data.details).details.length, 1);
  assert.equal(combine("gemini", {balance: "4.50", eligible: null}, data.details).details.length, 0);
});

test("a failed report leaves the other provider and the OpenAI overview usable", async () => {
  const page = reader(overview, {body: {innerText: "API credit balance\nUSD 0"}});
  const {refresh, closed, listeners} = dashboard(source => {
    if (source !== "openai") throw Error("content script unavailable");
    return page(source);
  });
  const [openai, gemini] = await Promise.all([refresh("openai"), refresh("gemini")]);
  assert.equal(openai.balance, "0.00");
  assert.equal(openai.details.length, 0);
  assert.equal(gemini, null);
  assert.equal(closed.length, 3);
  assert.equal(listeners.size, 0);
});

test("a user-activated tab stays open even after switching back", async () => {
  const {refresh, closed, listeners} = dashboard((source, activate) => {
    activate();
    return null;
  });
  assert.equal(await refresh("gemini"), null);
  assert.equal(closed.length, 0);
  assert.equal(listeners.size, 0);
});

test("only a unique read-only credit button in a hidden tab may be clicked, at most once", () => {
  let clicks = 0;
  const badge = {innerText: "$46 eligible GCP credits", click() { clicks++; }};
  const setup = {innerText: "Set up prepay", click() { assert.fail("setup clicked"); }};
  const doc = {
    body: {innerText: badge.innerText}, hidden: true,
    querySelector: () => null, querySelectorAll: () => [setup, badge],
  };
  for (const overrides of [{hidden: false}, {querySelectorAll: () => [badge, badge]},
    {querySelectorAll: () => [{...badge, form: {}}]}]) {
    reader(billing, {...doc, ...overrides})("gemini");
    assert.equal(clicks, 0);
  }
  const request = reader(billing, doc);
  assert.equal(request("gemini").summary.eligible, "46.00");
  assert.equal(request("gemini").summary.balance, null);
  assert.equal(clicks, 1);
});

test("the Gemini drawer header and credit amount can be outside the table", async () => {
  const doc = {
    body: {innerText: [
      "GCP Credits", "close", "$46", "CREDITS", "Eligible (1)", "Other (1)", "Name", "Expires at", "Balance",
      "Example", "Expires: Mar 1, 2028", "$46.00", "of $50.00", "available", "View in Cloud Console",
      "$46 eligible GCP credits", "Prepay is required for this billing account.",
    ].join("\n")},
    querySelector: selector => selector === 'table[aria-label="Eligible GCP Credits"]' ? {} : null,
    querySelectorAll: () => [],
  };
  const request = reader(billing + "?billing=example", doc);
  const {refresh} = dashboard(source => request(source));
  const data = await refresh("gemini");
  assert.equal(data.balance, null);
  assert.equal(data.prepayRequired, true);
  assert.equal(data.eligible, "46.00");
  assert.equal(data.details[0].expires, "2028-03-01");
});

const studio = new URL(billing).origin;
const payment = "https://payments.google.com/payments/u/1/embedded_landing_page?origin=" + encodeURIComponent(studio);

function embeddedReader(text, url = payment, ancestors = [studio]) {
  let listener;
  const runtime = {
    id: sender.id, getURL: path => "chrome-extension://example/" + path,
    onMessage: {addListener(fn) { listener = fn; }},
  };
  const location = Object.assign(new URL(url), {ancestorOrigins: ancestors});
  const label = {
    textContent: "Credit balance", getClientRects: () => [{}],
    parentElement: {innerText: "Credit balance", parentElement: {innerText: text}},
  };
  const document = {querySelectorAll: selector => selector === "span" ? [label] : []};
  vm.runInNewContext(script("prepay"), {...parsers, chrome: {runtime}, location, document, URLSearchParams});
  return (from = sender) => {
    let answer;
    listener?.({action: "readPrepay", source: "gemini"}, from, value => { answer = value; });
    return answer;
  };
}

test("the payment frame answers only inside AI Studio, only to our dashboard, and only with the labelled balance", () => {
  const text = "Credit balance\n$7.50\nView credit summary\nPrepay\n$40 added on May 1\nTransactions\n$55";
  const read = embeddedReader(text);
  assert.deepEqual({...read()}, {balance: "7.50"});
  assert.equal(read({...sender, url: studio}), undefined);
  for (const origins of [[], ["https://example.org"], [studio, studio]]) {
    assert.equal(embeddedReader(text, payment, origins)(), undefined);
  }
  assert.equal(embeddedReader(text, payment.replace("embedded_landing_page", "transactions"))(), undefined);
  assert.equal(embeddedReader(text, payment.replace("aistudio", "other"))(), undefined);
  assert.equal(embeddedReader("Credit balance\nTransactions\n$99")(), null);
  assert.equal(embeddedReader("Credit balance\n€8.00")(), null);
  assert.equal(embeddedReader("Credit balance\n$0.00")().balance, "0.00");
});

test("Gemini waits for a delayed prepay frame even when GCP gifts arrived first", async () => {
  const page = reader(billing, {
    body: {innerText: "$17 eligible GCP credits\nPaid 1\n$250 Billing Account Tier Cap"},
    querySelectorAll: selector => selector.startsWith("iframe") ? [{}] : [],
    querySelector: () => null,
  });
  const read = embeddedReader("Credit balance\n$4.25\nView credit summary");
  let attempts = 0;
  const {refresh} = dashboard(source => page(source), () => ++attempts < 12 ? null : read());
  const data = await refresh("gemini");
  assert.equal(data.balance, "4.25");
  assert.equal(data.eligible, "17.00");
  assert.equal(data.prepayRequired, false);
  const missing = await dashboard(source => page(source), () => null).refresh("gemini");
  assert.equal(missing.balance, null);
  assert.equal(missing.eligible, "17.00");
});
