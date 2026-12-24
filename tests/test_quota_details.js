const assert = require("node:assert/strict");
const test = require("node:test");
const {parse, matches} = require("../quota/details.js");

const grants = "Credit Grants\nUSD\nUS$16.10 / US$100.00\nReceived\tState\tBalance\tExpires\n";
const credits = "GCP Credits\nclose\n$5\nCREDITS\nEligible (1)\nOther (2)\nName\n\t\nExpires at\n\t\nBalance\n";
const benefit = "Example benefit\nExpires: Feb 29, 2028\n$5.00\nof $9.00\navailable\n";

test("OpenAI reads only available grants with exact dollar amounts and expiry dates", () => {
  const page = grants +
    "May 03, 2026\tAvailable\tUS$1,050.20 / US$1,100.00\tMay 03, 2027\n" +
    "May 02, 2026\tInactive\tUS$6 / US$7\tMay 02, 2027\n" +
    "May 01, 2026\tAvailable\t$4.3 / $5\t-\n" +
    "Apr 30, 2026\tAvailable\tUSD 0.10 / 2 USD\tApril 30, 2027";
  const rows = parse("openai", page);
  assert.deepEqual(rows, [
    {amount: "1050.20", total: "1100.00", expires: "2027-05-03"},
    {amount: "0.10", total: "2.00", expires: "2027-04-30"},
  ]);
  assert.equal(matches(rows, "1050.30"), true);
});

test("OpenAI rejects unlabelled ratios, unavailable credits and invalid values", () => {
  const row = "2026-04-30 Available $2 / $5 2027-04-30";
  assert.deepEqual(parse("openai", row), []);
  for (const change of ["Not Available", "Inactive", "Expired"]) {
    assert.deepEqual(parse("openai", grants + row.replace("Available", change)), []);
  }
  for (const change of ["$0", "$6", "$1.123", "$1,2", "-$1", "CA$1", "2"]) {
    assert.deepEqual(parse("openai", grants + row.replace("$2", change)), []);
  }
  assert.deepEqual(parse("openai", grants + row.replace("2027-04-30", "2027-04-31")), []);
});

test("Gemini handles a folded or multiline eligible credits table without exporting names", () => {
  const page = credits + benefit + "View in Cloud Console\nopen_in_new\n" + benefit;
  for (const text of [page, page.replace(/\s+/g, " "), page.replace(/ /g, "\u00a0")]) {
    assert.deepEqual(parse("gemini", text), [{amount: "5.00", total: "9.00", expires: "2028-02-29"}]);
  }
  const rows = parse("gemini", credits.replace("Eligible (1)", "Eligible (2)") + benefit +
    "Another benefit Expires: 2029-08-01 US$ 3.2 of USD 12 available");
  assert.equal(matches(rows, "8.20"), true);
});

test("Gemini requires the expanded eligible table, valid expiry and all rows", () => {
  for (const text of [benefit, credits, credits + benefit.replace("2028", "2027"),
    credits + benefit.replace("available", "unavailable"), credits + benefit + benefit,
    credits.replace("Eligible (1)", "Eligible (0)") + benefit, credits.replace("Eligible", "Other") + benefit,
    credits + benefit.replace("$5", "A$5"), credits + benefit.replace("$9.00", "$4.00")]) {
    assert.deepEqual(parse("gemini", text), []);
  }
  assert.deepEqual(parse("gemini", null), []);
  assert.deepEqual(parse("unknown", credits + benefit), []);
});

test("balances must match to the cent without rounding or accepting empty lists", () => {
  const rows = [{amount: "0.10"}, {amount: "0.20"}];
  assert.equal(matches(rows, "0.30"), true);
  assert.equal(matches(rows, 0.3), true);
  for (const value of ["0.305", "0.31", "0.29", "", null, NaN]) assert.equal(matches(rows, value), false);
  assert.equal(matches([], "0.00"), false);
  assert.equal(matches([{}], "0.00"), false);
});
