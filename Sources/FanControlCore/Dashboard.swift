// Single-file dashboard served by the daemon at /. No external dependencies.
enum Dashboard {
    static let html = #"""
<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>FanControl</title>
<style>
:root {
  --bg: #f6f6f4; --panel: #ffffff; --ink: #1d1d1b; --muted: #6b6b66; --line: #e4e3de; --grid: #ecebe6;
  --cpu: #d9480f; --gpu: #1971c2; --ssd: #2b8a3e; --battery: #9c36b5; --fan: #495057; --x1: #e67700; --x2: #0c8599;
  --on: #2b8a3e; --warn: #c92a2a;
}
@media (prefers-color-scheme: dark) {
  :root { --bg: #161615; --panel: #1f1f1d; --ink: #ecebe6; --muted: #9a9993; --line: #33322f; --grid: #2a2927;
    --cpu: #ff8a4c; --gpu: #5aa9f0; --ssd: #5fcf73; --battery: #d58ae8; --fan: #b8bdc2; --x1: #ffb84d; --x2: #4fd1e0; }
}
* { box-sizing: border-box; }
body { margin: 0; font: 14px/1.45 -apple-system, BlinkMacSystemFont, "PingFang SC", sans-serif; background: var(--bg); color: var(--ink); }
main { max-width: 1600px; margin: 0 auto; padding: 24px 20px 40px; }
header { display: flex; align-items: baseline; gap: 12px; flex-wrap: wrap; margin-bottom: 16px; }
h1 { font-size: 20px; margin: 0; font-weight: 650; }
.meta { color: var(--muted); font-size: 12px; }
.badge { font-size: 12px; padding: 1px 8px; border-radius: 99px; border: 1px solid var(--line); color: var(--muted); }
.badge.warn { color: var(--warn); border-color: var(--warn); }
.tiles { display: grid; grid-template-columns: repeat(auto-fit, minmax(150px, 1fr)); gap: 10px; margin-bottom: 14px; }
.tile { background: var(--panel); border: 1px solid var(--line); border-radius: 10px; padding: 10px 14px; }
.tile .k { color: var(--muted); font-size: 12px; display: flex; align-items: center; gap: 6px; }
.tile .v { font-size: 26px; font-weight: 600; font-variant-numeric: tabular-nums; }
.tile .v small { font-size: 13px; color: var(--muted); font-weight: 400; margin-left: 2px; }
.dot { width: 8px; height: 8px; border-radius: 2px; display: inline-block; }
.panel { background: var(--panel); border: 1px solid var(--line); border-radius: 10px; padding: 14px; margin-bottom: 14px; }
.bar { display: flex; justify-content: space-between; align-items: center; gap: 10px; flex-wrap: wrap; margin-bottom: 8px; }
.seg button { font: inherit; font-size: 12px; background: none; border: 1px solid var(--line); color: var(--muted); padding: 3px 10px; cursor: pointer; }
.seg button:first-child { border-radius: 6px 0 0 6px; } .seg button:last-child { border-radius: 0 6px 6px 0; }
.seg button + button { border-left: none; }
.seg button.on { background: var(--ink); color: var(--panel); border-color: var(--ink); }
.legend { display: flex; gap: 12px; flex-wrap: wrap; font-size: 12px; }
.legend label { display: flex; align-items: center; gap: 5px; cursor: pointer; color: var(--muted); user-select: none; }
.legend input { display: none; }
.legend label.off { opacity: .35; }
.chartwrap { position: relative; }
canvas { width: 100%; height: clamp(240px, calc(100vh - 330px), 900px); display: block; }
#tip { position: absolute; pointer-events: none; background: var(--panel); border: 1px solid var(--line); border-radius: 8px; padding: 6px 9px; font-size: 12px; display: none; box-shadow: 0 4px 14px rgba(0,0,0,.12); white-space: nowrap; font-variant-numeric: tabular-nums; }
table { width: 100%; border-collapse: collapse; font-size: 13px; }
th, td { text-align: left; padding: 7px 8px; border-bottom: 1px solid var(--line); vertical-align: top; }
th { color: var(--muted); font-weight: 500; font-size: 12px; }
td:nth-child(3) { white-space: nowrap; }
td code { font: 12px ui-monospace, SFMono-Regular, Menlo, monospace; }
.state { white-space: nowrap; font-size: 12px; padding: 1px 8px; border-radius: 99px; background: var(--grid); color: var(--muted); }
.state.on { background: var(--on); color: #fff; }
.err { color: var(--warn); font-size: 13px; margin: 6px 0 0; }
h2 { font-size: 14px; margin: 0 0 8px; font-weight: 600; }
details summary { cursor: pointer; color: var(--muted); font-size: 13px; }
.sensors { columns: 4 180px; font: 12px ui-monospace, Menlo, monospace; color: var(--muted); margin-top: 8px; }
</style>
</head>
<body>
<main>
  <header>
    <h1>FanControl</h1>
    <span class="meta" id="meta">连接中…</span>
    <span class="badge" id="mode" hidden></span>
  </header>
  <div class="tiles" id="tiles"></div>
  <div class="panel">
    <div class="bar">
      <div class="legend" id="legend"></div>
      <div class="seg" id="range">
        <button data-m="10">10 分钟</button><button data-m="60" class="on">1 小时</button><button data-m="360">6 小时</button><button data-m="1440">24 小时</button>
      </div>
    </div>
    <div class="chartwrap"><canvas id="c"></canvas><div id="tip"></div></div>
  </div>
  <div class="panel">
    <h2>规则</h2>
    <table><thead><tr><th>名称</th><th>条件</th><th>风扇</th><th>状态</th></tr></thead><tbody id="rules"></tbody></table>
    <p class="err" id="err" hidden></p>
  </div>
  <div class="panel">
    <details><summary>全部传感器（可在规则中直接引用其 id）</summary><div class="sensors" id="sensors"></div></details>
  </div>
</main>
<script>
const NAMES = { cpu: "CPU", cpu_avg: "CPU 平均", gpu: "GPU", gpu_avg: "GPU 平均", ssd: "SSD", battery: "电池", fan: "风扇" };
const DEFAULT_ON = new Set(["cpu", "gpu", "ssd", "battery", "fan"]);
const css = getComputedStyle(document.documentElement);
const color = k => css.getPropertyValue("--" + ({ cpu_avg: "cpu", gpu_avg: "gpu" }[k] || k)).trim() || css.getPropertyValue(k.length % 2 ? "--x1" : "--x2").trim();
let minutes = 60, interval = 10, data = [], status = null, hidden = new Set(["cpu_avg", "gpu_avg"]), hover = null;

const $ = id => document.getElementById(id);
const fmtT = t => new Date(t * 1000).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", second: minutes <= 10 ? "2-digit" : undefined, hour12: false });
const esc = s => String(s).replace(/[&<>"]/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]));

$("range").onclick = e => {
  const b = e.target.closest("button"); if (!b) return;
  minutes = +b.dataset.m;
  for (const x of $("range").children) x.classList.toggle("on", x === b);
  load();
};

function series() {
  const keys = new Set();
  for (const s of data) for (const k in s.temps) keys.add(k);
  const order = ["cpu", "cpu_avg", "gpu", "gpu_avg", "ssd", "battery"];
  const list = [...keys].sort((a, b) => (order.indexOf(a) + 1 || 99) - (order.indexOf(b) + 1 || 99) || a.localeCompare(b));
  if (data.some(s => s.fans.length)) list.push("fan");
  return list;
}

function legend(keys) {
  $("legend").innerHTML = keys.map(k => `<label class="${hidden.has(k) ? "off" : ""}" data-k="${esc(k)}"><span class="dot" style="background:${color(k)}"></span>${esc(NAMES[k] || k)}${k === "fan" ? " (rpm, 右轴)" : ""}</label>`).join("");
  for (const l of $("legend").children) l.onclick = () => { const k = l.dataset.k; hidden.has(k) ? hidden.delete(k) : hidden.add(k); draw(); };
}

function draw() {
  const cv = $("c"), dpr = devicePixelRatio || 1, W = cv.clientWidth, H = cv.clientHeight;
  cv.width = W * dpr; cv.height = H * dpr;
  const g = cv.getContext("2d"); g.scale(dpr, dpr); g.clearRect(0, 0, W, H);
  const keys = series(); legend(keys);
  const pad = { l: 40, r: 52, t: 10, b: 24 }, w = W - pad.l - pad.r, h = H - pad.t - pad.b;
  const now = Date.now() / 1000, t0 = now - minutes * 60;
  const X = t => pad.l + (t - t0) / (now - t0) * w;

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
  if (!hidden.has("fan") && keys.includes("fan")) {
    g.textAlign = "left";
    for (let v = 0; v <= fmax; v += fmax > 5000 ? 2000 : 1000) g.fillText(v, pad.l + w + 6, YF(v) + 4);
  }
  g.textAlign = "center";
  const tick = [60, 300, 600, 1800, 3600, 7200, 14400].find(s => (now - t0) / s <= 8) || 14400;
  for (let t = Math.ceil(t0 / tick) * tick; t <= now; t += tick) g.fillText(fmtT(t), X(t), H - 6);

  // Shade periods where any rule was active.
  g.fillStyle = css.getPropertyValue("--on").trim() + "1f";
  for (let i = 0; i < data.length; i++) if (data[i].active.length) {
    const a = X(data[i].t), b = i + 1 < data.length ? X(data[i + 1].t) : X(data[i].t + interval);
    g.fillRect(a, pad.t, Math.max(1, b - a), h);
  }

  const gap = interval * 3;
  const line = (k, get, yf, dash) => {
    g.strokeStyle = color(k); g.lineWidth = k === "fan" ? 1.25 : 1.75; g.setLineDash(dash || []); g.beginPath();
    let prev = null;
    for (const s of data) {
      const v = get(s); if (v == null) { prev = null; continue; }
      const x = X(s.t), y = yf(v);
      if (prev == null || s.t - prev > gap) g.moveTo(x, y); else g.lineTo(x, y);
      prev = s.t;
    }
    g.stroke(); g.setLineDash([]);
  };
  for (const k of tempKeys) line(k, s => s.temps[k], Y);
  if (keys.includes("fan") && !hidden.has("fan")) line("fan", s => s.fans.length ? Math.max(...s.fans) : null, YF, [4, 3]);

  if (hover != null && data.length) {
    const s = data.reduce((a, b) => Math.abs(X(b.t) - hover) < Math.abs(X(a.t) - hover) ? b : a);
    const x = X(s.t);
    g.strokeStyle = muted; g.lineWidth = 1; g.beginPath(); g.moveTo(x, pad.t); g.lineTo(x, pad.t + h); g.stroke();
    const rows = keys.filter(k => !hidden.has(k)).map(k => {
      const v = k === "fan" ? (s.fans.length ? s.fans.map(Math.round).join(" / ") + " rpm" : null) : s.temps[k] != null ? s.temps[k].toFixed(1) + "°C" : null;
      return v == null ? "" : `<div><span class="dot" style="background:${color(k)}"></span> ${esc(NAMES[k] || k)}: <b>${v}</b></div>`;
    }).join("");
    const tip = $("tip");
    tip.innerHTML = `<div style="color:var(--muted)">${new Date(s.t * 1000).toLocaleString()}</div>${rows}${s.active.length ? `<div style="color:var(--on)">规则: ${s.active.map(esc).join(", ")}</div>` : ""}`;
    tip.style.display = "block";
    tip.style.left = Math.min(x + 12, W - tip.offsetWidth - 4) + "px"; tip.style.top = pad.t + 4 + "px";
  } else $("tip").style.display = "none";
}

$("c").onmousemove = e => { hover = e.offsetX; draw(); };
$("c").onmouseleave = () => { hover = null; draw(); };
addEventListener("resize", draw);

function renderStatus() {
  const s = status; if (!s) return;
  $("meta").textContent = `每 ${s.interval}s 采样 · 更新于 ${new Date(s.time * 1000).toLocaleTimeString([], { hour12: false })}`;
  const mode = $("mode");
  mode.hidden = !s.dryRun && !s.lastError;
  mode.className = "badge" + (s.lastError ? " warn" : "");
  mode.textContent = s.lastError ? "写入失败" : "只读监控 (dry-run)";
  const tiles = ["cpu", "gpu", "ssd", "battery"].filter(k => s.temps[k] != null).map(k =>
    `<div class="tile"><div class="k"><span class="dot" style="background:${color(k)}"></span>${NAMES[k]}</div><div class="v">${s.temps[k].toFixed(1)}<small>°C</small></div></div>`);
  for (const f of s.fans) tiles.push(`<div class="tile"><div class="k"><span class="dot" style="background:${color("fan")}"></span>风扇 ${f.index} · ${f.mode === 1 ? "手动" : "自动"}</div><div class="v">${Math.round(f.actual)}<small>rpm</small></div></div>`);
  $("tiles").innerHTML = tiles.join("");
  $("rules").innerHTML = s.rules.length ? s.rules.map(r => `<tr><td>${esc(r.name)}</td><td><code>${esc(r.when)}</code></td><td>${esc(r.fan)}${r.fans ? " · 风扇 " + r.fans.join(",") : ""}</td><td><span class="state ${r.active ? "on" : ""}">${r.active ? "生效中" : "未触发"}</span></td></tr>`).join("")
    : `<tr><td colspan="4" style="color:var(--muted)">配置中没有规则，风扇由 macOS 自动控制。</td></tr>`;
  const errs = [s.configError && "配置错误: " + s.configError, s.lastError && "风扇写入失败: " + s.lastError, s.unknownSensors.length && "规则引用了不存在的传感器: " + s.unknownSensors.join(", ")].filter(Boolean);
  $("err").hidden = !errs.length; $("err").innerHTML = errs.map(esc).join("<br>");
  $("sensors").innerHTML = s.sensors.map(r => `<div>${esc(r.id)} ${r.value.toFixed(1)}</div>`).join("");
}

let timer;
async function load() {
  try {
    const [st, hist] = await Promise.all([fetch("/api/status").then(r => r.json()), fetch("/api/history?minutes=" + minutes).then(r => r.json())]);
    status = st; data = hist; interval = st.interval || 10;
    renderStatus(); draw();
  } catch (e) { $("meta").textContent = "无法连接 fanctl 守护进程"; }
  clearTimeout(timer); timer = setTimeout(load, interval * 1000);
}
load();
</script>
</body>
</html>
"""#
}
