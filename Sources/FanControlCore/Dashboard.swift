// Single-file dashboard served by the daemon at /. No external dependencies.
// Tabs: chart (#chart) and rules editor (#rules). Languages: zh / en (?lang=, saved choice, or browser).
// Layout fills exactly one screen: the page never scrolls; only the rule list scrolls if it overflows.
enum Dashboard {
    static let html = #"""
<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>FanControl</title>
<style>
:root {
  --bg: #f6f6f4; --panel: #ffffff; --ink: #1d1d1b; --muted: #6b6b66; --line: #e4e3de; --grid: #ecebe6; --soft: #f1f0ec;
  --cpu: #ff1f1f; --cpu_avg: #ff8a00; --gpu: #219eff; --gpu_avg: #5cd9ff; --ssd: #00c853; --battery: #aa00ff; --fan: #ff0090;
  --on: #2b8a3e; --warn: #c92a2a; --accent: #0a6cff;
}
@media (prefers-color-scheme: dark) {
  :root { --bg: #161615; --panel: #1f1f1d; --ink: #ecebe6; --muted: #9a9993; --line: #33322f; --grid: #2a2927; --soft: #262624;
    --cpu: #ff3b3b; --cpu_avg: #ffa000; --gpu: #2f7bff; --gpu_avg: #1ad1ff; --ssd: #00e676; --battery: #c46bff; --fan: #ff2ea6; --accent: #3d8bff; }
}
* { box-sizing: border-box; }
html, body { height: 100%; }
body { margin: 0; overflow: hidden; font: 13px/1.4 -apple-system, BlinkMacSystemFont, "PingFang SC", sans-serif; background: var(--bg); color: var(--ink); }
main { height: 100vh; display: flex; flex-direction: column; padding: 10px 14px; gap: 8px; }
header { display: flex; align-items: center; gap: 10px; flex: none; }
h1 { font-size: 16px; margin: 0; font-weight: 650; }
.meta { color: var(--muted); font-size: 12px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.spacer { flex: 1; }
.badge { font-size: 11px; padding: 0 7px; border-radius: 99px; border: 1px solid var(--line); color: var(--muted); white-space: nowrap; }
.badge.warn { color: var(--warn); border-color: var(--warn); }
nav.tabs { display: flex; gap: 2px; background: var(--soft); border-radius: 8px; padding: 2px; flex: none; }
nav.tabs a { padding: 3px 14px; border-radius: 6px; color: var(--muted); text-decoration: none; }
nav.tabs a.on { background: var(--panel); color: var(--ink); box-shadow: 0 1px 2px rgba(0,0,0,.08); }
select, input, button, textarea { font: inherit; color: var(--ink); }
select, input[type=number], input[type=text] { background: var(--panel); border: 1px solid var(--line); border-radius: 6px; padding: 2px 5px; }
input[type=number] { width: 64px; font-variant-numeric: tabular-nums; }
button { background: var(--panel); border: 1px solid var(--line); border-radius: 6px; padding: 3px 10px; cursor: pointer; white-space: nowrap; }
button:hover { border-color: var(--muted); }
button.primary { background: var(--accent); border-color: var(--accent); color: #fff; }
button.primary:disabled { opacity: .45; cursor: default; }
button.link { border: none; background: none; color: var(--accent); padding: 1px 4px; }
button.icon { border: none; background: none; color: var(--muted); padding: 1px 5px; line-height: 1; }
button.icon:hover { color: var(--warn); }
section { flex: 1; min-height: 0; display: flex; flex-direction: column; gap: 8px; }
.tiles { display: flex; gap: 8px; flex: none; }
.tile { flex: 1; min-width: 0; background: var(--panel); border: 1px solid var(--line); border-radius: 8px; padding: 5px 12px; display: flex; align-items: baseline; justify-content: space-between; gap: 8px; }
.tile .k { color: var(--muted); font-size: 12px; display: flex; align-items: center; gap: 6px; white-space: nowrap; }
.tile .v { font-size: 20px; font-weight: 600; font-variant-numeric: tabular-nums; white-space: nowrap; }
.tile .v small { font-size: 12px; color: var(--muted); font-weight: 400; margin-left: 2px; }
.dot { width: 8px; height: 8px; border-radius: 2px; display: inline-block; flex: none; }
.panel { background: var(--panel); border: 1px solid var(--line); border-radius: 8px; padding: 10px 12px; }
.grow { flex: 1; min-height: 0; display: flex; flex-direction: column; }
.bar { display: flex; justify-content: space-between; align-items: center; gap: 8px; flex-wrap: wrap; margin-bottom: 6px; flex: none; }
.seg { display: flex; }
.seg button { font-size: 12px; border-radius: 0; color: var(--muted); padding: 2px 9px; }
.seg button:first-child { border-radius: 6px 0 0 6px; } .seg button:last-child { border-radius: 0 6px 6px 0; }
.seg button + button { border-left: none; }
.seg button.on { background: var(--ink); color: var(--panel); border-color: var(--ink); }
.series { display: flex; gap: 5px; flex-wrap: wrap; align-items: center; font-size: 12px; }
.chip { display: inline-flex; align-items: center; gap: 5px; border: 1px solid var(--line); border-radius: 99px; padding: 1px 8px; cursor: pointer; user-select: none; color: var(--muted); }
.chip.on { color: var(--ink); border-color: var(--muted); }
.chip:not(.on) .dot { opacity: .3; }
.chip .x { margin-left: 2px; color: var(--muted); }
.chip .x:hover { color: var(--warn); }
#addSensor { max-width: 210px; font-size: 12px; }
.chartwrap { position: relative; flex: 1; min-height: 120px; }
canvas { position: absolute; inset: 0; width: 100%; height: 100%; display: block; }
#tip { position: absolute; pointer-events: none; background: var(--panel); border: 1px solid var(--line); border-radius: 8px; padding: 6px 9px; font-size: 12px; display: none; box-shadow: 0 4px 14px rgba(0,0,0,.12); white-space: nowrap; font-variant-numeric: tabular-nums; z-index: 2; }
.err { color: var(--warn); font-size: 12px; }
.ok { color: var(--on); font-size: 12px; }
h2 { font-size: 13px; margin: 0; font-weight: 600; white-space: nowrap; }
.settings { display: flex; align-items: center; gap: 16px; flex-wrap: wrap; flex: none; }
.settings label { display: inline-flex; align-items: center; gap: 5px; color: var(--muted); white-space: nowrap; }
#rules { flex: 1; min-height: 0; overflow: auto; display: grid; grid-template-columns: repeat(auto-fill, minmax(min(100%, 440px), 1fr)); gap: 8px; align-content: start; }
.rule { border: 1px solid var(--line); border-radius: 8px; padding: 8px 10px; }
.rule.off { opacity: .55; }
.rule-head { display: flex; align-items: center; gap: 8px; margin-bottom: 4px; }
.rule-head input[type=text] { font-weight: 600; flex: 1; min-width: 0; }
.state { white-space: nowrap; font-size: 11px; padding: 0 7px; border-radius: 99px; background: var(--grid); color: var(--muted); }
.state.on { background: var(--on); color: #fff; }
.group { border-left: 3px solid var(--line); padding: 1px 0 1px 8px; margin: 2px 0; }
.group.any { border-left-color: var(--accent); }
.group.all { border-left-color: var(--battery); }
.group-head { display: flex; align-items: center; gap: 4px; color: var(--muted); }
.leaf { display: flex; align-items: center; gap: 4px; padding: 1px 0; white-space: nowrap; }
.leaf select.sensor { flex: 1 1 auto; min-width: 90px; max-width: 190px; }
.leaf input[type=number] { width: 50px; }
.leaf .now { color: var(--muted); font-size: 11px; min-width: 58px; font-variant-numeric: tabular-nums; }
.fanrow { display: flex; align-items: center; gap: 6px; flex-wrap: wrap; margin-top: 4px; padding-top: 4px; border-top: 1px dashed var(--line); }
.hint { color: var(--muted); font-size: 12px; }
.savebar { display: flex; gap: 8px; align-items: center; flex: none; min-width: 0; }
.savebar #saveMsg { min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
textarea#json { flex: 1; min-height: 0; width: 100%; resize: none; font: 12px ui-monospace, Menlo, monospace; background: var(--panel); border: 1px solid var(--line); border-radius: 8px; padding: 10px; }
[hidden] { display: none !important; }
/* on/off switch for rules */
input.switch { appearance: none; -webkit-appearance: none; width: 34px; height: 20px; border-radius: 10px; flex: none;
  background: #c9c9ce; position: relative; cursor: pointer; transition: background .15s; margin: 0; }
input.switch::after { content: ""; position: absolute; top: 2px; left: 2px; width: 16px; height: 16px; border-radius: 50%;
  background: #fff; box-shadow: 0 1px 2px rgba(0,0,0,.3); transition: left .15s; }
input.switch:checked { background: #34c759; }
input.switch:checked::after { left: 16px; }
@media (prefers-color-scheme: dark) { input.switch { background: #48484a; } input.switch:checked { background: #30d158; } }
</style>
</head>
<body>
<main>
  <header>
    <h1>FanControl</h1>
    <nav class="tabs"><a href="#chart" data-tab="chart" data-i18n="tabChart"></a><a href="#rules" data-tab="rules" data-i18n="tabRules"></a></nav>
    <span class="meta" id="meta"></span>
    <span class="badge" id="mode" hidden></span>
    <span class="spacer"></span>
    <select id="lang" aria-label="Language"><option value="zh">中文</option><option value="en">English</option></select>
  </header>

  <section id="tab-chart">
    <div class="tiles" id="tiles"></div>
    <div class="panel grow">
      <div class="bar">
        <div class="series" id="series"></div>
        <div class="series">
          <button class="link" id="showAll" data-i18n="showAll"></button>
          <button class="link" id="showNone" data-i18n="showNone"></button>
          <select id="addSensor"></select>
          <div class="seg" id="range">
            <button data-m="10"></button><button data-m="60" class="on"></button><button data-m="360"></button><button data-m="1440"></button>
          </div>
        </div>
      </div>
      <div class="chartwrap" id="chartwrap"><canvas id="c"></canvas><div id="tip"></div></div>
    </div>
  </section>

  <section id="tab-rules" hidden>
    <div class="panel settings">
      <h2 data-i18n="general"></h2>
      <label><span data-i18n="interval"></span> <input type="number" min="1" step="1" id="s-interval"> <span data-i18n="sec"></span></label>
      <label><span data-i18n="historyHours"></span> <input type="number" min="1" step="1" id="s-history"> <span data-i18n="hours"></span></label>
      <label><span data-i18n="idle"></span>
        <select id="s-idle-mode"><option value="auto" data-i18n="idleAuto"></option><option value="percent">%</option><option value="rpm">rpm</option></select>
        <input type="number" id="s-idle-value" min="0">
      </label>
      <span class="hint" data-i18n="idleHint"></span>
    </div>
    <div class="panel grow">
      <div class="bar"><h2 data-i18n="rules"></h2><span class="hint" data-i18n="rulesHint" style="flex:1"></span><button id="addRule">＋ <span data-i18n="addRule"></span></button></div>
      <div id="rules"></div>
      <textarea id="json" spellcheck="false" hidden></textarea>
    </div>
    <div class="savebar">
      <button class="primary" id="save" data-i18n="save"></button>
      <button id="revert" data-i18n="revert"></button>
      <button class="link" id="toggleJson" data-i18n="editJson" style="display:none"></button>
      <button id="applyJson" data-i18n="applyJson" hidden></button>
      <span id="saveMsg"></span>
      <span class="spacer"></span>
      <span class="hint" id="cfgPath" style="display:none"></span>
    </div>
  </section>
</main>
<script>
"use strict";
const I18N = {
  zh: {
    tabChart: "图表", tabRules: "规则", connecting: "连接中…", every: s => `每 ${s}s 采样`, updated: x => `更新于 ${x}`,
    noDaemon: "无法连接 fanctl 后台服务", dryRun: "只读监控 (dry-run)", writeFail: "写入失败",
    r10: "10 分钟", r60: "1 小时", r360: "6 小时", r1440: "24 小时", showAll: "全部显示", showNone: "全部隐藏",
    addSensor: "＋ 添加传感器…", rpmAxis: "右轴 rpm", fan: "风扇", manual: "手动", auto: "自动",
    rulesActive: "规则", cpu: "CPU", cpu_avg: "CPU 平均", gpu: "GPU", gpu_avg: "GPU 平均", ssd: "SSD", battery: "电池",
    general: "常规", interval: "采样间隔", sec: "秒", historyHours: "曲线保留", hours: "小时", idle: "无规则生效时",
    idleAuto: "交给 macOS 自动控制", idleHint: "多条规则同时生效取最高转速。",
    rules: "规则", rulesHint: "超过“开始”温度生效，降到“恢复”温度以下才停止。⌥ 点击图例只看该项。",
    addRule: "添加规则", newRule: n => `规则 ${n}`, enabled: "启用", del: "删除", wouldTrigger: "当前会触发", idleNow: "当前不触发",
    anyOf: "任一满足（或）", allOf: "全部满足（与）", addCond: "＋ 条件", addGroup: "＋ 条件组",
    when: "当", above: "超过", until: "恢复到", now: v => `当前 ${v}`, missing: "读不到",
    fanTo: "风扇转到", allFans: "全部风扇", fanN: i => `风扇 ${i}`, approx: r => `≈ ${r} rpm`,
    save: "保存并应用", revert: "还原", editJson: "编辑 JSON", hideJson: "返回表单", applyJson: "应用 JSON",
    saved: "已保存，已生效", unsaved: "有未保存的修改", invalid: "配置无效：", readOnly: "配置文件只读，无法保存",
    unknown: s => `读不到的传感器（条件视为不成立）：${s}`, confirmDel: n => `删除规则“${n}”？`,
    groups: "分组", smc: "SMC 传感器", hid: "HID 传感器", noRules: "还没有规则，风扇由 macOS 自动控制。",
  },
  en: {
    tabChart: "Chart", tabRules: "Rules", connecting: "Connecting…", every: s => `Sampling every ${s}s`, updated: x => `updated ${x}`,
    noDaemon: "Cannot reach the fanctl service", dryRun: "Monitor only (dry-run)", writeFail: "Write failed",
    r10: "10 min", r60: "1 hour", r360: "6 hours", r1440: "24 hours", showAll: "Show all", showNone: "Hide all",
    addSensor: "＋ Add sensor…", rpmAxis: "rpm, right axis", fan: "Fan", manual: "manual", auto: "auto",
    rulesActive: "Rules", cpu: "CPU", cpu_avg: "CPU avg", gpu: "GPU", gpu_avg: "GPU avg", ssd: "SSD", battery: "Battery",
    general: "General", interval: "Sample every", sec: "s", historyHours: "Keep chart for", hours: "h", idle: "When no rule is active",
    idleAuto: "Let macOS control the fan", idleHint: "If several rules are active the highest speed wins.",
    rules: "Rules", rulesHint: "A rule turns on above its start temperature and stays on until it drops to the resume temperature. ⌥-click a legend item to show only it.",
    addRule: "Add rule", newRule: n => `Rule ${n}`, enabled: "Enabled", del: "Delete", wouldTrigger: "Would trigger now", idleNow: "Not triggered",
    anyOf: "Any of (OR)", allOf: "All of (AND)", addCond: "＋ Condition", addGroup: "＋ Group",
    when: "When", above: "above", until: "until below", now: v => `now ${v}`, missing: "no reading",
    fanTo: "Set fan to", allFans: "All fans", fanN: i => `Fan ${i}`, approx: r => `≈ ${r} rpm`,
    save: "Save & apply", revert: "Revert", editJson: "Edit JSON", hideJson: "Back to form", applyJson: "Apply JSON",
    saved: "Saved and applied", unsaved: "Unsaved changes", invalid: "Invalid config: ", readOnly: "Config file is read-only; cannot save",
    unknown: s => `Sensors without a reading (conditions count as false): ${s}`, confirmDel: n => `Delete rule "${n}"?`,
    groups: "Groups", smc: "SMC sensors", hid: "HID sensors", noRules: "No rules yet; macOS controls the fan.",
  },
};
const params = new URLSearchParams(location.search);
let lang = params.get("lang") || localStorage.getItem("fc.lang") || (navigator.language.startsWith("zh") ? "zh" : "en");
if (!I18N[lang]) lang = "en";
const PAGE_VERSION = "__FC_VERSION__";
const embedded = params.has("lang"); // inside the app: the app menu owns the language
const t = (k, ...a) => { const v = I18N[lang][k] ?? I18N.en[k] ?? k; return typeof v === "function" ? v(...a) : v; };
const $ = id => document.getElementById(id);
const esc = s => String(s).replace(/[&<>"]/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]));
const css = getComputedStyle(document.documentElement);
const PALETTE = ["#ff6d00", "#00e5ff", "#ff00c8", "#6a00ff", "#64dd17", "#ffd600", "#0091ff", "#ff1744"];
const GROUP_ORDER = ["cpu", "cpu_avg", "gpu", "gpu_avg", "ssd", "battery"];
const locale = () => lang === "zh" ? "zh-CN" : "en-GB";
const label = k => GROUP_ORDER.includes(k) ? t(k) : k === "fan" ? t("fan") : k;
function color(k) {
  if (["cpu", "cpu_avg", "gpu", "gpu_avg", "ssd", "battery", "fan"].includes(k)) return css.getPropertyValue("--" + k).trim();
  let h = 0; for (const ch of k) h = (h * 31 + ch.charCodeAt(0)) >>> 0;
  return PALETTE[h % PALETTE.length];
}

function applyI18n() {
  document.documentElement.lang = lang === "zh" ? "zh-CN" : "en";
  for (const el of document.querySelectorAll("[data-i18n]")) el.textContent = t(el.dataset.i18n);
  for (const b of $("range").children) b.textContent = t("r" + b.dataset.m);
  $("lang").value = lang;
  $("toggleJson").textContent = t($("json").hidden ? "editJson" : "hideJson");
}
$("lang").onchange = () => { lang = $("lang").value; localStorage.setItem("fc.lang", lang); applyI18n(); renderStatus(); fillSensorPicker(); draw(); renderRules(); };

// ---------- tabs ----------
function route() {
  const tab = location.hash === "#rules" ? "rules" : "chart";
  for (const a of document.querySelectorAll("nav.tabs a")) a.classList.toggle("on", a.dataset.tab === tab);
  $("tab-chart").hidden = tab !== "chart";
  $("tab-rules").hidden = tab !== "rules";
  if (tab === "rules" && !cfg) loadConfig(); else draw();
}
addEventListener("hashchange", route);

// ---------- chart ----------
let minutes = 60, interval = 10, data = [], status = null, hover = null;
let hidden = new Set(JSON.parse(localStorage.getItem("fc.hidden") || '["cpu_avg","gpu_avg"]'));
const saveHidden = () => localStorage.setItem("fc.hidden", JSON.stringify([...hidden]));
const fmtT = ts => new Date(ts * 1000).toLocaleTimeString(locale(), { hour: "2-digit", minute: "2-digit", second: minutes <= 10 ? "2-digit" : undefined, hour12: false });

$("range").onclick = e => {
  const b = e.target.closest("button"); if (!b) return;
  minutes = +b.dataset.m;
  for (const x of $("range").children) x.classList.toggle("on", x === b);
  load();
};

function seriesKeys() {
  const keys = new Set();
  for (const s of data) for (const k in s.temps) keys.add(k);
  if (status) for (const k in status.temps) keys.add(k);
  const list = [...keys].sort((a, b) => (GROUP_ORDER.indexOf(a) + 1 || 99) - (GROUP_ORDER.indexOf(b) + 1 || 99) || a.localeCompare(b));
  if (data.some(s => s.fans.length) || status?.fans?.length) list.push("fan");
  return list;
}

function renderSeries(keys) {
  const extra = new Set(cfg?.config?.chartSensors || status?.chartSensors || []);
  $("series").innerHTML = keys.map(k => `<span class="chip ${hidden.has(k) ? "" : "on"}" data-k="${esc(k)}" title="${esc(k)}"><span class="dot" style="background:${color(k)}"></span>${esc(label(k))}${k === "fan" ? ` <span class="hint">${t("rpmAxis")}</span>` : ""}${extra.has(k) ? `<span class="x" data-rm="${esc(k)}">×</span>` : ""}</span>`).join("");
}
$("series").onclick = async e => {
  const rm = e.target.closest("[data-rm]");
  if (rm) { e.stopPropagation(); if (!cfg) await loadConfig(); setChartSensors((cfg.config.chartSensors || []).filter(x => x !== rm.dataset.rm)); return; }
  const c = e.target.closest(".chip"); if (!c) return;
  const k = c.dataset.k;
  if (e.altKey) hidden = new Set(seriesKeys().filter(x => x !== k)); // ⌥-click: show only this one
  else hidden.has(k) ? hidden.delete(k) : hidden.add(k);
  saveHidden(); draw();
};
$("showAll").onclick = () => { hidden.clear(); saveHidden(); draw(); };
$("showNone").onclick = () => { hidden = new Set(seriesKeys()); saveHidden(); draw(); };

function fillSensorPicker() {
  const have = new Set(seriesKeys());
  const sensors = (status?.sensors || []).filter(s => !have.has(s.id));
  $("addSensor").innerHTML = `<option value="">${esc(t("addSensor"))}</option>` + sensors.map(s => `<option value="${esc(s.id)}">${esc(s.id)} · ${s.value.toFixed(1)}°</option>`).join("");
}
$("addSensor").onchange = async () => {
  const id = $("addSensor").value; if (!id) return;
  hidden.delete(id); saveHidden();
  if (!cfg) await loadConfig();
  await setChartSensors([...(cfg.config.chartSensors || []), id]);
};
async function setChartSensors(list) {
  const next = JSON.parse(JSON.stringify(cfg.config));
  next.chartSensors = [...new Set(list)];
  const r = await postConfig(next, false);
  if (r.ok) { await loadConfig(dirty); await load(); fillSensorPicker(); } else alert(t("invalid") + (r.error || ""));
}

function draw() {
  if ($("tab-chart").hidden) return;
  const cv = $("c"), dpr = devicePixelRatio || 1, W = cv.clientWidth, H = cv.clientHeight;
  if (!W || !H) return;
  cv.width = W * dpr; cv.height = H * dpr;
  const g = cv.getContext("2d"); g.scale(dpr, dpr); g.clearRect(0, 0, W, H);
  const keys = seriesKeys(); renderSeries(keys);
  const pad = { l: 38, r: 46, t: 8, b: 20 }, w = W - pad.l - pad.r, h = H - pad.t - pad.b;
  const now = Date.now() / 1000, t0 = now - minutes * 60;
  const X = ts => pad.l + (ts - t0) / (now - t0) * w;
  const showFan = keys.includes("fan") && !hidden.has("fan");

  const tempKeys = keys.filter(k => k !== "fan" && !hidden.has(k));
  let lo = Infinity, hi = -Infinity;
  for (const s of data) for (const k of tempKeys) { const v = s.temps[k]; if (v != null) { lo = Math.min(lo, v); hi = Math.max(hi, v); } }
  if (!isFinite(lo)) { lo = 30; hi = 80; }
  lo = Math.floor((lo - 3) / 10) * 10; hi = Math.ceil((hi + 3) / 10) * 10;
  const Y = v => pad.t + h - (v - lo) / (hi - lo) * h;
  let fmax = 1000;
  for (const s of data) for (const f of s.fans) fmax = Math.max(fmax, f);
  if (status) for (const f of status.fans) fmax = Math.max(fmax, f.max);
  fmax = Math.ceil(fmax / 1000) * 1000;
  const YF = v => pad.t + h - v / fmax * h;

  g.font = "11px -apple-system, sans-serif"; g.lineWidth = 1;
  const grid = css.getPropertyValue("--grid").trim(), muted = css.getPropertyValue("--muted").trim();
  g.fillStyle = muted; g.strokeStyle = grid;
  const step = (hi - lo) > 60 ? 20 : 10;
  for (let v = lo; v <= hi; v += step) {
    g.beginPath(); g.moveTo(pad.l, Y(v)); g.lineTo(pad.l + w, Y(v)); g.stroke();
    g.textAlign = "right"; g.fillText(v + "°", pad.l - 6, Y(v) + 4);
  }
  if (showFan) { g.textAlign = "left"; for (let v = 0; v <= fmax; v += fmax > 5000 ? 2000 : 1000) g.fillText(v, pad.l + w + 6, YF(v) + 4); }
  g.textAlign = "center";
  const tick = [60, 300, 600, 1800, 3600, 7200, 14400].find(s => (now - t0) / s <= Math.max(4, w / 110)) || 14400;
  for (let x = Math.ceil(t0 / tick) * tick; x <= now; x += tick) g.fillText(fmtT(x), X(x), H - 5);

  g.fillStyle = css.getPropertyValue("--on").trim() + "1f";
  for (let i = 0; i < data.length; i++) if (data[i].active.length) {
    const a = X(data[i].t), b = i + 1 < data.length ? X(data[i + 1].t) : X(data[i].t + interval);
    g.fillRect(a, pad.t, Math.max(1, b - a), h);
  }

  const gap = interval * 3;
  // Each temperature line gets a soft same-colour gradient underneath so the colours read strongly.
  const line = (k, get, yf, dash, fill) => {
    const c = color(k);
    const segs = [];
    let cur = null, prev = null;
    for (const s of data) {
      const v = get(s); if (v == null) { prev = null; cur = null; continue; }
      if (cur == null || s.t - prev > gap) { cur = []; segs.push(cur); }
      cur.push([X(s.t), yf(v)]);
      prev = s.t;
    }
    if (fill) {
      const grad = g.createLinearGradient(0, pad.t, 0, pad.t + h);
      grad.addColorStop(0, c + "38"); grad.addColorStop(1, c + "00");
      g.fillStyle = grad;
      for (const seg of segs) {
        if (seg.length < 2) continue;
        g.beginPath(); g.moveTo(seg[0][0], pad.t + h);
        for (const [x, y] of seg) g.lineTo(x, y);
        g.lineTo(seg[seg.length - 1][0], pad.t + h); g.closePath(); g.fill();
      }
    }
    g.strokeStyle = c; g.lineWidth = k === "fan" ? 2 : 2.75; g.lineJoin = "round"; g.lineCap = "round"; g.setLineDash(dash || []);
    g.beginPath();
    for (const seg of segs) seg.forEach(([x, y], i) => i ? g.lineTo(x, y) : g.moveTo(x, y));
    g.stroke(); g.setLineDash([]);
  };
  for (const k of tempKeys) line(k, s => s.temps[k], Y, null, tempKeys.length <= 6);
  if (showFan) line("fan", s => s.fans.length ? Math.max(...s.fans) : null, YF, [4, 3]);

  const tip = $("tip");
  if (hover != null && data.length) {
    const s = data.reduce((a, b) => Math.abs(X(b.t) - hover) < Math.abs(X(a.t) - hover) ? b : a);
    const x = X(s.t);
    g.strokeStyle = muted; g.lineWidth = 1; g.beginPath(); g.moveTo(x, pad.t); g.lineTo(x, pad.t + h); g.stroke();
    const rows = keys.filter(k => !hidden.has(k)).map(k => {
      const v = k === "fan" ? (s.fans.length ? s.fans.map(Math.round).join(" / ") + " rpm" : null) : s.temps[k] != null ? s.temps[k].toFixed(1) + "°C" : null;
      return v == null ? "" : `<div><span class="dot" style="background:${color(k)}"></span> ${esc(label(k))}: <b>${v}</b></div>`;
    }).join("");
    tip.innerHTML = `<div style="color:var(--muted)">${new Date(s.t * 1000).toLocaleString(locale(), { hour12: false })}</div>${rows}${s.active.length ? `<div style="color:var(--on)">${t("rulesActive")}: ${s.active.map(esc).join(", ")}</div>` : ""}`;
    tip.style.display = "block";
    tip.style.left = Math.max(0, Math.min(x + 12, W - tip.offsetWidth - 4)) + "px"; tip.style.top = pad.t + 4 + "px";
  } else tip.style.display = "none";
}
$("c").onmousemove = e => { hover = e.offsetX; draw(); };
$("c").onmouseleave = () => { hover = null; draw(); };
new ResizeObserver(() => draw()).observe($("chartwrap"));

function renderStatus() {
  const s = status;
  if (!s) { $("meta").textContent = t("connecting"); return; }
  $("meta").textContent = `${t("every", s.interval)} · ${t("updated", new Date(s.time * 1000).toLocaleTimeString(locale(), { hour12: false }))}`;
  const mode = $("mode");
  mode.hidden = !s.dryRun && !s.lastError;
  mode.className = "badge" + (s.lastError ? " warn" : "");
  mode.textContent = s.lastError ? t("writeFail") : t("dryRun");
  mode.title = s.lastError || "";
  const tiles = ["cpu", "gpu", "ssd", "battery"].filter(k => s.temps[k] != null).map(k =>
    `<div class="tile"><div class="k"><span class="dot" style="background:${color(k)}"></span>${t(k)}</div><div class="v">${s.temps[k].toFixed(1)}<small>°C</small></div></div>`);
  for (const f of s.fans) tiles.push(`<div class="tile"><div class="k"><span class="dot" style="background:${color("fan")}"></span>${t("fanN", f.index)} · ${f.mode === 1 ? t("manual") : t("auto")}</div><div class="v">${Math.round(f.actual)}<small>rpm</small></div></div>`);
  if (s.active?.length) tiles.push(`<div class="tile"><div class="k">${t("rulesActive")}</div><div class="v" style="font-size:13px;color:var(--on)">${s.active.map(esc).join(", ")}</div></div>`);
  $("tiles").innerHTML = tiles.join("");
}

let timer;
async function load() {
  try {
    const [st, hist] = await Promise.all([fetch("/api/status").then(r => r.json()), fetch("/api/history?minutes=" + minutes).then(r => r.json())]);
    const first = !status;
    // The service was upgraded underneath us: load the matching page.
    if (st.version && st.version !== PAGE_VERSION && !dirty) { location.reload(); return; }
    status = st; data = hist; interval = st.interval || 10;
    renderStatus(); draw();
    if (first) fillSensorPicker();
    if (cfg && !dirty) refreshRuleStates();
    for (const n of document.querySelectorAll(".leaf")) {
      const sel = n.querySelector("select.sensor"); if (sel) n.querySelector(".now").textContent = currentValue(sel.value);
    }
  } catch (e) { $("meta").textContent = t("noDaemon"); }
  clearTimeout(timer); timer = setTimeout(load, interval * 1000);
}

// ---------- rules editor ----------
let cfg = null, model = null, dirty = false, validateTimer = null, lastCheck = null;

async function loadConfig(keepModel) {
  cfg = await fetch("/api/config").then(r => r.json());
  if (!keepModel || !model) { model = toModel(cfg.config); dirty = false; }
  $("cfgPath").textContent = cfg.path;
  $("cfgPath").title = cfg.path;
  renderSettings(); renderRules(); validate();
}

async function postConfig(config, dryRun) {
  const r = await fetch("/api/config" + (dryRun ? "?dryRun=1" : ""), {
    method: "POST", headers: { "Content-Type": "application/json", "X-FanControl-Request": "1" }, body: JSON.stringify(config),
  });
  try { return await r.json(); } catch { return { ok: false, error: `HTTP ${r.status}` }; }
}

// Editor model: conditions are trees of {op:"any"|"all", children:[...]} groups and {sensor, above, until} leaves.
function toNode(c) {
  if (c.any) return { op: "any", children: c.any.map(toNode) };
  if (c.all) return { op: "all", children: c.all.map(toNode) };
  return { sensor: c.sensor, above: c.above, until: c.until ?? c.above };
}
function fromNode(n) {
  if (n.op) return { [n.op]: n.children.map(fromNode) };
  return { sensor: n.sensor, above: +n.above, until: +n.until };
}
function toModel(c) {
  return {
    interval: c.interval ?? 10, historyHours: c.historyHours ?? 24,
    idle: c.idle && c.idle !== "auto" ? c.idle : "auto",
    web: c.web, chartSensors: c.chartSensors || [], fixed: c.fixed,
    rules: (c.rules || []).map(r => {
      const root = toNode(r.when);
      return { name: r.name, enabled: r.enabled !== false, when: root.op ? root : { op: "any", children: [root] },
               fan: r.fan, fans: r.fans || null };
    }),
  };
}
function fromModel(m) {
  const out = { interval: +m.interval, historyHours: +m.historyHours, idle: m.idle, web: m.web };
  if (m.chartSensors?.length) out.chartSensors = m.chartSensors;
  if (m.fixed) out.fixed = m.fixed;   // fixed-speed mode is edited in the app
  out.rules = m.rules.map(r => {
    // A one-condition group is saved as the bare condition.
    const when = r.when.children.length === 1 && !r.when.children[0].op ? fromNode(r.when.children[0]) : fromNode(r.when);
    const o = { name: r.name.trim(), enabled: r.enabled, when, fan: r.fan };
    if (r.fans) o.fans = r.fans;
    return o;
  });
  return out;
}

function sensorOptions(selected) {
  const sensors = cfg?.sensors || [];
  const ids = new Set(sensors.map(s => s.id));
  const opt = (id, text) => `<option value="${esc(id)}" ${id === selected ? "selected" : ""}>${esc(text)}</option>`;
  const groups = cfg?.groups || GROUP_ORDER;
  let html = `<optgroup label="${esc(t("groups"))}">` + groups.map(g => opt(g, `${t(g)} (${g})`)).join("") + "</optgroup>";
  const smc = sensors.filter(s => s.id.startsWith("smc:")), hid = sensors.filter(s => s.id.startsWith("hid:"));
  if (hid.length) html += `<optgroup label="${esc(t("hid"))}">` + hid.map(s => opt(s.id, `${s.id} · ${s.value.toFixed(1)}°`)).join("") + "</optgroup>";
  if (smc.length) html += `<optgroup label="${esc(t("smc"))}">` + smc.map(s => opt(s.id, `${s.id} · ${s.value.toFixed(1)}°`)).join("") + "</optgroup>";
  if (selected && !groups.includes(selected) && !ids.has(selected)) html += opt(selected, `${selected} (${t("missing")})`);
  return html;
}

function currentValue(id) {
  const v = status?.temps?.[id] ?? (status?.sensors || []).find(s => s.id === id)?.value;
  return v == null ? t("missing") : t("now", v.toFixed(1) + "°");
}

function renderNode(n, path, depth) {
  if (!n.op) {
    return `<div class="leaf" data-path="${path}">
      <select class="sensor" data-f="sensor">${sensorOptions(n.sensor)}</select>
      <span class="now">${esc(currentValue(n.sensor))}</span>
      ${esc(t("above"))} <input type="number" step="1" data-f="above" value="${esc(n.above)}">°
      ${esc(t("until"))} <input type="number" step="1" data-f="until" value="${esc(n.until)}">°
      <button class="icon" data-act="delNode" title="${esc(t("del"))}">✕</button></div>`;
  }
  return `<div class="group ${n.op}" data-path="${path}">
    <div class="group-head">
      ${depth === 0 ? esc(t("when")) : ""}
      <select data-f="op"><option value="any" ${n.op === "any" ? "selected" : ""}>${esc(t("anyOf"))}</option><option value="all" ${n.op === "all" ? "selected" : ""}>${esc(t("allOf"))}</option></select>
      <button class="link" data-act="addLeaf">${esc(t("addCond"))}</button>
      ${depth < 3 ? `<button class="link" data-act="addGroup">${esc(t("addGroup"))}</button>` : ""}
      ${depth > 0 ? `<button class="icon" data-act="delNode" title="${esc(t("del"))}">✕</button>` : ""}
    </div>
    ${n.children.map((c, i) => renderNode(c, `${path}.${i}`, depth + 1)).join("")}
  </div>`;
}

function fanControls(r, i) {
  const mode = "percent" in r.fan ? "percent" : "rpm";
  const val = r.fan[mode];
  const fans = cfg?.fans || [];
  const f0 = fans[0];
  const approx = mode === "percent" && f0 ? t("approx", Math.round(f0.min + (f0.max - f0.min) * val / 100)) : "";
  let pick = "";
  if (fans.length > 1) {
    pick = `<label><input type="checkbox" data-f="allFans" ${r.fans ? "" : "checked"}> ${esc(t("allFans"))}</label>` +
      (r.fans ? fans.map(f => `<label><input type="checkbox" data-fan="${f.index}" ${r.fans.includes(f.index) ? "checked" : ""}> ${esc(t("fanN", f.index))}</label>`).join("") : "");
  }
  return `<div class="fanrow" data-path="${i}">${esc(t("fanTo"))}
    <input type="number" min="0" step="${mode === "percent" ? 5 : 100}" data-f="fanValue" value="${esc(val)}">
    <select data-f="fanMode"><option value="percent" ${mode === "percent" ? "selected" : ""}>%</option><option value="rpm" ${mode === "rpm" ? "selected" : ""}>rpm</option></select>
    <span class="hint">${esc(approx)}</span> ${pick}</div>`;
}

function renderRules() {
  if (!model) return;
  const el = $("rules");
  if (!model.rules.length) { el.innerHTML = `<p class="hint">${esc(t("noRules"))}</p>`; return; }
  el.innerHTML = model.rules.map((r, i) => `<div class="rule ${r.enabled ? "" : "off"}">
    <div class="rule-head" data-path="${i}">
      <input type="checkbox" class="switch" role="switch" data-f="enabled" ${r.enabled ? "checked" : ""} title="${esc(t("enabled"))}">
      <input type="text" data-f="name" value="${esc(r.name)}">
      <span class="state" data-state="${esc(r.name)}"></span>
      <button class="icon" data-act="delRule" title="${esc(t("del"))}">✕</button>
    </div>
    ${renderNode(r.when, `${i}.w`, 0)}
    ${fanControls(r, i)}
  </div>`).join("");
  refreshRuleStates();
}

function renderSettings() {
  if (!model) return;
  $("s-interval").value = model.interval;
  $("s-history").value = model.historyHours;
  const mode = model.idle === "auto" ? "auto" : ("percent" in model.idle ? "percent" : "rpm");
  $("s-idle-mode").value = mode;
  $("s-idle-value").hidden = mode === "auto";
  if (mode !== "auto") $("s-idle-value").value = model.idle[mode];
}

// path "3.w.0.1" -> node in rule 3; "3" -> rule 3
function nodeAt(path) {
  const parts = path.split(".");
  const rule = model.rules[+parts[0]];
  if (parts.length === 1) return { rule };
  let node = rule.when, parent = null, idx = -1;
  for (const p of parts.slice(2)) { parent = node; idx = +p; node = node.children[idx]; }
  return { rule, node, parent, idx };
}

function changed() {
  dirty = true;
  $("saveMsg").className = "hint"; $("saveMsg").textContent = t("unsaved");
  clearTimeout(validateTimer); validateTimer = setTimeout(validate, 400);
}

$("rules").addEventListener("input", e => {
  const el = e.target, host = el.closest("[data-path]"); if (!host) return;
  const { rule, node } = nodeAt(host.dataset.path);
  const f = el.dataset.f;
  if (f === "name") rule.name = el.value;
  else if (f === "enabled") { rule.enabled = el.checked; el.closest(".rule").classList.toggle("off", !el.checked); }
  else if (f === "sensor") { node.sensor = el.value; host.querySelector(".now").textContent = currentValue(el.value); }
  else if (f === "above") { node.above = el.value; if (+node.until > +el.value) { node.until = el.value; host.querySelector('[data-f="until"]').value = el.value; } }
  else if (f === "until") node.until = el.value;
  else if (f === "op") { node.op = el.value; host.className = "group " + el.value; }
  else if (f === "fanValue") { const m = "percent" in rule.fan ? "percent" : "rpm"; rule.fan = { [m]: +el.value }; renderFanRow(host, rule); }
  else if (f === "fanMode") {
    const f0 = cfg.fans[0], old = rule.fan.percent ?? rule.fan.rpm;
    if (el.value === "percent") rule.fan = { percent: f0 ? Math.min(100, Math.max(0, Math.round((old - f0.min) / (f0.max - f0.min) * 20) * 5)) : 50 };
    else rule.fan = { rpm: f0 ? Math.round((f0.min + (f0.max - f0.min) * old / 100) / 100) * 100 : 2000 };
    renderFanRow(host, rule);
  }
  else if (f === "allFans") { rule.fans = el.checked ? null : cfg.fans.map(x => x.index); renderFanRow(host, rule); }
  else if (el.dataset.fan != null) {
    const i = +el.dataset.fan;
    rule.fans = el.checked ? [...new Set([...(rule.fans || []), i])].sort() : (rule.fans || []).filter(x => x !== i);
  }
  changed();
});
function renderFanRow(host, rule) {
  const i = +host.dataset.path;
  const focused = document.activeElement?.dataset?.f;
  const tmp = document.createElement("div"); tmp.innerHTML = fanControls(rule, i);
  host.replaceWith(tmp.firstElementChild);
  if (focused) $("rules").querySelector(`.fanrow[data-path="${i}"] [data-f="${focused}"]`)?.focus();
}

$("rules").addEventListener("click", e => {
  const b = e.target.closest("[data-act]"); if (!b) return;
  const host = b.closest("[data-path]");
  const { rule, node, parent, idx } = nodeAt(host.dataset.path);
  const leaf = () => ({ sensor: "cpu", above: 85, until: 70 });
  switch (b.dataset.act) {
    case "addLeaf": node.children.push(leaf()); break;
    case "addGroup": node.children.push({ op: node.op === "any" ? "all" : "any", children: [leaf()] }); break;
    case "delNode": parent.children.splice(idx, 1); if (!rule.when.children.length) rule.when.children.push(leaf()); break;
    case "delRule": if (!confirm(t("confirmDel", rule.name))) return; model.rules.splice(+host.dataset.path, 1); break;
  }
  renderRules(); changed();
});

$("addRule").onclick = () => {
  let n = model.rules.length + 1;
  while (model.rules.some(r => r.name === t("newRule", n))) n++;
  model.rules.push({ name: t("newRule", n), enabled: true, when: { op: "any", children: [{ sensor: "cpu", above: 85, until: 70 }] }, fan: { percent: 50 }, fans: null });
  renderRules(); changed();
  $("rules").lastElementChild?.scrollIntoView({ behavior: "smooth", block: "nearest" });
};

$("s-interval").oninput = e => { model.interval = +e.target.value; changed(); };
$("s-history").oninput = e => { model.historyHours = +e.target.value; changed(); };
$("s-idle-mode").onchange = e => {
  const m = e.target.value;
  model.idle = m === "auto" ? "auto" : { [m]: m === "percent" ? 30 : 1500 };
  renderSettings(); changed();
};
$("s-idle-value").oninput = e => { const m = $("s-idle-mode").value; model.idle = { [m]: +e.target.value }; changed(); };

async function validate() {
  if (!model) return;
  const r = await postConfig(fromModel(model), true);
  lastCheck = r;
  const msg = $("saveMsg");
  if (!r.ok) { msg.className = "err"; msg.textContent = t("invalid") + (r.error || ""); $("save").disabled = true; }
  else {
    $("save").disabled = !cfg.writable || !dirty;
    if (!cfg.writable) { msg.className = "err"; msg.textContent = t("readOnly"); }
    else if (r.unknownSensors?.length) { msg.className = "err"; msg.textContent = t("unknown", r.unknownSensors.join(", ")); }
    else if (dirty) { msg.className = "hint"; msg.textContent = t("unsaved"); }
  }
  msg.title = msg.textContent;
  refreshRuleStates();
}

function refreshRuleStates() {
  const active = new Set(dirty ? (lastCheck?.wouldTrigger || []) : (status?.active || []));
  for (const el of document.querySelectorAll("[data-state]")) {
    const on = active.has(el.dataset.state);
    el.classList.toggle("on", on);
    el.textContent = on ? t("wouldTrigger") : t("idleNow");
  }
}

$("save").onclick = async () => {
  const r = await postConfig(fromModel(model), false);
  const msg = $("saveMsg");
  if (r.ok) { dirty = false; await loadConfig(); msg.className = "ok"; msg.textContent = t("saved"); $("save").disabled = true; load(); }
  else { msg.className = "err"; msg.textContent = t("invalid") + (r.error || ""); }
};
$("revert").onclick = () => { model = toModel(cfg.config); dirty = false; renderSettings(); renderRules(); $("saveMsg").textContent = ""; showJson(false); validate(); };
function showJson(on) {
  $("json").hidden = !on; $("rules").hidden = on; $("applyJson").hidden = !on; $("addRule").hidden = on;
  if (on) $("json").value = JSON.stringify(fromModel(model), null, 2);
  $("toggleJson").textContent = t(on ? "hideJson" : "editJson");
}
$("toggleJson").onclick = () => showJson($("json").hidden);
$("applyJson").onclick = () => {
  try { model = toModel(JSON.parse($("json").value)); renderSettings(); renderRules(); showJson(false); changed(); }
  catch (e) { $("saveMsg").className = "err"; $("saveMsg").textContent = t("invalid") + e.message; }
};
addEventListener("beforeunload", e => { if (dirty) { e.preventDefault(); e.returnValue = ""; } });

applyI18n();
if (embedded) $("lang").hidden = true;
route();
load();
</script>
</body>
</html>
"""#
}
