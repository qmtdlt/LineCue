(() => {
  "use strict";
  const $ = selector => document.querySelector(selector);
  const providers = {openai: "OpenAI", gemini: "Gemini"};
  const extension = location.protocol === "chrome-extension:";
  const cache = {};
  const pending = new Set(), failures = new Set();
  const key = id => "linecue.balance.v1." + id;
  let masked = false;

  function load() {
    try {
      masked = localStorage.getItem(key("masked")) === "true";
      for (const id of Object.keys(providers)) {
        const record = JSON.parse(localStorage.getItem(key(id)));
        if (record && Array.isArray(record.details)) cache[id] = record;
      }
    } catch {
      $("#status").textContent = "无法读取浏览器记录，请重新更新余额。";
    }
  }

  function save(id, record) {
    try {
      localStorage.setItem(key(id), JSON.stringify(record));
    } catch {
      $("#status").textContent = "浏览器禁止存储，本次更新只在当前页面有效。";
    }
  }

  function update(id, result, manual = false) {
    if (result) {
      failures.delete(id);
      cache[id] = {...result, at: Date.now(), manual};
      save(id, cache[id]);
    } else {
      failures.add(id);
    }
  }

  function money(value) {
    if (masked) return "$••••";
    return new Intl.NumberFormat("en-US", {style: "currency", currency: "USD"}).format(value);
  }

  function dateText(date) {
    const [year, month, day] = date.split("-").map(Number);
    return year + "年" + month + "月" + day + "日";
  }

  function daysUntil(expires) {
    const now = new Date();
    const today = Date.UTC(now.getFullYear(), now.getMonth(), now.getDate());
    return (Date.parse(expires) - today) / 86400000;
  }

  function describe(id, data) {
    if (!data) return extension ? "等待从官方账单读取" : "从官方账单导入余额和到期信息";
    if (id === "gemini") {
      const grant = data.eligible === null ? "" : "GCP 赠金 " + money(data.eligible);
      if (data.prepayRequired && data.balance !== null) return (grant && grant + " · ") + "请在官方账单核对预付状态";
      if (data.prepayRequired || (data.balance !== null && Number(data.balance) <= 0))
        return grant ? grant + " · 需有预付余额才能抵扣" : "当前没有可用的预付余额";
      if (data.balance === null) return grant + " · 未计入预付余额";
      return grant ? "另有 " + money(data.eligible) + " GCP 赠金" : "来自 Google AI Studio 的预付余额";
    }
    const next = data.next ?? [...data.details].sort((a, b) => a.expires.localeCompare(b.expires))[0];
    if (!next) return "含已计入余额的赠送额度";
    if (daysUntil(next.expires) < 0) return "已过上次记录的到期日，请重新更新。";
    return money(next.amount) + " 将于 " + dateText(next.expires) + "到期";
  }

  function renderCard(id) {
    const data = cache[id], card = $("#" + id);
    const value = data?.balance;
    const text = (selector, value) => { card.querySelector(selector).textContent = value; };
    card.replaceChildren($("#card").content.cloneNode(true));
    card.querySelector(".logo").src = "assets/" + id + ".svg";
    text("h2 span", providers[id]);
    const bill = card.querySelector(".bill");
    bill.href = LineCueSync.pages[id];
    bill.setAttribute("aria-label", providers[id] + " 官方账单");
    const label = id === "openai" ? "API 可用余额" : "API 预付余额";
    text(".label span", failures.has(id) && data ? label + " · 上次记录" : label);
    const badge = card.querySelector("strong");
    if (value != null && (data.prepayRequired || Number(value) <= 0)) {
      badge.hidden = false;
      badge.textContent = data.prepayRequired ? "待核对" : "余额不足";
    }
    const amount = card.querySelector(".value");
    if (value == null) {
      amount.classList.add("empty");
      amount.textContent = pending.has(id) ? "读取中…" : data?.prepayRequired ? "未开通预付" : data ? "未读到预付余额" : "暂无数据";
    } else {
      const currency = document.createElement("small");
      currency.textContent = Number(value) < 0 && !masked ? "−$" : "$";
      amount.append(currency, money(value).split("$")[1]);
    }
    text(".caption", describe(id, data));
    const stamp = card.querySelector(".stamp");
    const time = data && new Date(data.at).toLocaleString("zh-CN", {
      year: "numeric", month: "numeric", day: "numeric", hour: "2-digit", minute: "2-digit", hour12: false,
    });
    stamp.classList.toggle("warn", failures.has(id));
    if (pending.has(id)) stamp.textContent = "正在核对官方账单…";
    else if (failures.has(id)) stamp.textContent = "更新失败 · " + (data ? "上次记录 " + time : "请在官方账单确认登录");
    else if (data) stamp.textContent = (data.manual ? "手动导入" : "更新于") + " " + time;
    else stamp.hidden = true;
  }

  function renderDetails() {
    const list = $("#rows");
    list.replaceChildren();
    const rows = Object.entries(cache).flatMap(([id, data]) =>
      data.details.map(row => ({...row, id}))).sort((a, b) => a.expires.localeCompare(b.expires));
    $("#breakdown").hidden = !rows.length;
    for (const {id, amount, total, expires} of rows) {
      const row = $("#row").content.firstElementChild.cloneNode(true);
      const days = daysUntil(expires);
      row.dataset.provider = id;
      row.querySelector("img").src = "assets/" + id + ".svg";
      row.querySelector(".name span").textContent = id === "gemini" ? "Gemini · GCP 赠金" : "OpenAI";
      row.querySelector("b").textContent = money(amount);
      row.querySelector(".numbers span").textContent = "/ " + money(total);
      const bar = row.querySelector("progress");
      if (masked) bar.remove();
      else {
        bar.max = Number(total);
        bar.value = Number(amount);
        bar.setAttribute("aria-label", providers[id] + " 额度剩余比例");
      }
      const date = row.querySelector("time");
      date.dateTime = expires;
      date.textContent = dateText(expires);
      row.querySelector(".expiry").classList.toggle("soon", days <= 7);
      row.querySelector(".expiry span").textContent = days < 0 ? "已过到期日" : days ? days + " 天后到期" : "今天到期";
      list.append(row);
    }
  }

  function render() {
    for (const id of Object.keys(providers)) renderCard(id);
    renderDetails();
    $("#privacy img").src = "assets/" + (masked ? "eye" : "eye-off") + ".svg";
    $("#privacy span").textContent = masked ? "显示金额" : "隐藏金额";
    $("#refresh").disabled = $("#import").disabled = !!pending.size;
    $("#refresh span").textContent = extension ? (pending.size ? "刷新中…" : "刷新余额") : "导入余额";
    $("#refresh img").src = "assets/" + (extension ? "refresh" : "clipboard-text") + ".svg";
    $("#import").hidden = !extension;
  }

  function refresh() {
    if (pending.size) return;
    $("#status").textContent = "";
    for (const id of Object.keys(providers)) {
      pending.add(id);
      failures.delete(id);
      LineCueSync.refresh(id).then(result => update(id, result), () => update(id, null))
        .finally(() => {
          pending.delete(id);
          render();
          if (!pending.size && failures.size)
            $("#status").textContent = "请用同一浏览器登录对应的官方账单，再刷新。也可从账单手动导入。";
        });
    }
    render();
  }

  const dialog = $("dialog"), input = $("textarea");
  let selected;
  function select(id) {
    selected = id;
    input.value = "";
    input.placeholder = id === "openai" ? "API credit balance 和下方金额" : "Credit balance 和下方金额，另可粘贴 eligible GCP credits 赠金";
    $("#source").href = LineCueSync.pages[id];
    $("#hint").textContent = "";
    for (const button of dialog.querySelectorAll("[data-provider]"))
      button.setAttribute("aria-pressed", button.dataset.provider === id);
  }
  function openImport() {
    select(failures.values().next().value ?? (cache.openai && !cache.gemini ? "gemini" : "openai"));
    dialog.showModal();
    input.focus();
  }
  for (const button of dialog.querySelectorAll("[data-provider]"))
    button.onclick = () => select(button.dataset.provider);
  $("#save").onclick = () => {
    const data = LineCueBalance.parse(selected, input.value);
    if (!data || (data.balance === null && data.eligible === null)) {
      $("#hint").textContent = "未识别到明确的美元余额，请检查平台、字段名和金额。";
      return;
    }
    const rows = LineCueDetails.parse(selected, input.value);
    $("#status").textContent = "";
    update(selected, LineCueSync.combine(selected, data, rows), true);
    dialog.close();
    render();
  };
  dialog.onclose = () => { input.value = ""; };
  $("#close").onclick = () => dialog.close();
  $("#import").onclick = openImport;
  $("#refresh").onclick = extension ? refresh : openImport;
  $("#privacy").onclick = () => {
    masked = !masked;
    save("masked", masked);
    render();
  };
  window.addEventListener("storage", () => { load(); render(); });
  load();
  render();
  if (extension) refresh();
})();
