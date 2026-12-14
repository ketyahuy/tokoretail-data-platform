// TokoRetail dashboard frontend — vanilla JS + Chart.js
// The API returns camelCase JSON (ASP.NET Core default), so we read
// data.revenue, r.product, etc.

const fmtMoney = (v) =>
  "US$ " + Number(v).toLocaleString("en-US", { maximumFractionDigits: 0 });
const fmtNum = (v) => Number(v).toLocaleString("en-US");

const MONTHS = ["Jan","Feb","Mar","Apr","May","Jun",
                "Jul","Aug","Sep","Oct","Nov","Dec"];

async function getJson(url) {
  const res = await fetch(url);
  if (!res.ok) throw new Error(`${url} -> HTTP ${res.status}`);
  return res.json();
}

// Remember the previous KPI numbers so a card only glows when its value
// actually changed. Together with the "Last updated" stamp, that glow is how
// you can tell at a glance *when* a value was updated.
let prevSummary = null;
let trendChart = null;
let autoRefreshTimer = null;

// Replay a short CSS "glow" animation on an element.
function flash(el) {
  el.classList.remove("changed");
  void el.offsetWidth; // force reflow so the animation can restart
  el.classList.add("changed");
}

// ---------- KPI cards ----------
async function loadSummary() {
  const s = await getJson("/api/sales/summary");
  const changed = prevSummary !== null &&
    (prevSummary.orders !== s.orders ||
     prevSummary.revenue !== s.revenue ||
     prevSummary.units !== s.units);

  document.getElementById("kpi-orders").textContent = fmtNum(s.orders);
  document.getElementById("kpi-revenue").textContent = fmtMoney(s.revenue);
  document.getElementById("kpi-units").textContent = fmtNum(s.units);

  if (changed) {
    flash(document.getElementById("kpi-orders"));
    flash(document.getElementById("kpi-revenue"));
    flash(document.getElementById("kpi-units"));
  }
  prevSummary = s;
}

// ---------- Trend chart ----------
async function loadMonthly() {
  const rows = await getJson("/api/sales/monthly");
  const labels = rows.map((r) => `${MONTHS[r.month - 1]} ${r.year}`);
  const values = rows.map((r) => Number(r.revenue));

  if (trendChart) {           // refresh: update in place, don't rebuild
    trendChart.data.labels = labels;
    trendChart.data.datasets[0].data = values;
    trendChart.update();
    return;
  }

  trendChart = new Chart(document.getElementById("trendChart"), {
    type: "line",
    data: {
      labels,
      datasets: [{
        label: "Revenue",
        data: values,
        borderColor: "#38bdf8",
        backgroundColor: "rgba(56, 189, 248, 0.15)",
        fill: true,
        tension: 0.3,
        pointRadius: 4,
      }],
    },
    options: {
      plugins: { legend: { display: false } },
      scales: {
        y: {
          ticks: {
            color: "#94a3b8",
            callback: (v) => fmtMoney(v),
          },
          grid: { color: "#273449" },
        },
        x: { ticks: { color: "#94a3b8" }, grid: { display: false } },
      },
    },
  });
}

// ---------- Top products table ----------
async function loadTop() {
  const rows = await getJson("/api/sales/top");
  const tbody = document.getElementById("top-products");
  tbody.innerHTML = rows
    .map(
      (r, i) => `
      <tr>
        <td>${i + 1}</td>
        <td>${r.product}</td>
        <td>${fmtMoney(r.revenue)}</td>
        <td>${fmtNum(r.units)}</td>
      </tr>`
    )
    .join("");
}

// ---------- Pipeline monitor (audit table ops.pipeline_runs) ----------
// Shows the last 5 pipeline runs — dashboard runs (POST /api/pipeline/run)
// and local runs (pipeline\run-pipeline.ps1) land in the same table.
const esc = (s) => String(s)
  .replace(/&/g, "&amp;").replace(/</g, "&lt;")
  .replace(/>/g, "&gt;").replace(/"/g, "&quot;");

// Show the stored UTC value as-is (SQL writes SYSUTCDATETIME(); the API
// sends it without a timezone marker, so we must not shift it).
const fmtUtc = (iso) => (iso ? iso.replace("T", " ").slice(0, 19) + " UTC" : "–");

const badge = (text, cls, title) =>
  `<span class="badge ${cls}"${title ? ` title="${esc(title)}"` : ""}>${text}</span>`;

async function loadPipelineStatus() {
  const data = await getJson("/api/pipeline/status");
  const tbody = document.getElementById("pipeline-runs");
  const hint = document.getElementById("pipeline-hint");

  if (!data.auditReady) {
    tbody.innerHTML = `<tr><td colspan="7" class="loading">Audit table not found</td></tr>`;
    hint.hidden = false;
    hint.textContent = "Run sql\\08-ops-audit.sql to enable the pipeline audit table.";
    return;
  }
  hint.hidden = true;

  if (data.runs.length === 0) {
    tbody.innerHTML = `<tr><td colspan="7" class="loading">No runs recorded yet</td></tr>`;
    return;
  }

  tbody.innerHTML = data.runs
    .map((r) => {
      const st = r.status === "SUCCESS" ? badge("SUCCESS", "ok")
               : r.status === "FAILED"  ? badge("FAILED", "err", r.errorMessage)
               :                          badge("RUNNING", "run");
      const env = badge(r.environment, r.environment === "UAT" ? "uat" : "dev");
      return `
      <tr>
        <td>#${r.runId}</td>
        <td>${env}</td>
        <td>${fmtUtc(r.startedAt)}</td>
        <td>${st}</td>
        <td>${r.rawOrders != null ? fmtNum(r.rawOrders) : "–"}</td>
        <td>${r.factRows != null ? fmtNum(r.factRows) : "–"}</td>
        <td>${r.martRevenue != null ? fmtMoney(r.martRevenue) : "–"}</td>
      </tr>`;
    })
    .join("");
}

// ---------- Refresh everything + stamp the time ----------
async function refreshAll() {
  const status = document.getElementById("api-status");
  try {
    await Promise.all([loadSummary(), loadMonthly(), loadTop(), loadPipelineStatus()]);
    document.getElementById("last-updated").textContent =
      new Date().toLocaleTimeString("en-US");
    status.textContent = "API connected";
    status.className = "ok";
  } catch (err) {
    status.textContent = "API error: " + err.message;
    status.className = "err";
    console.error(err);
  }
}

// ---------- Auto-refresh (the "input": tick the box, set the seconds) ----------
function setupAutoRefresh() {
  const box = document.getElementById("auto-refresh");
  const input = document.getElementById("refresh-interval");

  function apply() {
    if (autoRefreshTimer) { clearInterval(autoRefreshTimer); autoRefreshTimer = null; }
    if (!box.checked) return;                 // box unticked = off
    let secs = parseInt(input.value, 10);
    if (isNaN(secs)) secs = 10;
    secs = Math.min(300, Math.max(2, secs));  // clamp to 2..300 seconds
    input.value = secs;
    autoRefreshTimer = setInterval(refreshAll, secs * 1000);
  }

  box.addEventListener("change", apply);
  input.addEventListener("change", apply);
}

document.getElementById("refresh-btn").addEventListener("click", refreshAll);

// ---------- Source-system writes (OLTP) + real ELT pipeline ----------
// The dropdowns come from the mart dims (GET /api/catalog); the writes go to
// the OLTP source (POST /api/products/price, /api/orders); then we run the
// actual pipeline (POST /api/pipeline/run — same SQL as run-pipeline.ps1)
// and refresh the dashboard, so the whole flow updates for real.
let catalog = null;

async function postJson(url, body) {
  const res = await fetch(url, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
  const data = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(data.error || `${url} -> HTTP ${res.status}`);
  return data;
}

const writeStatus = (text, cls) => {
  const el = document.getElementById("write-status");
  el.textContent = text;
  el.className = "write-status " + (cls || "");
};

async function loadCatalog() {
  catalog = await getJson("/api/catalog");
  document.getElementById("wp-product").innerHTML = catalog.products
    .map((p) => `<option value="${p.id}" data-price="${p.unitPrice}">${p.name}</option>`)
    .join("");
  document.getElementById("no-product").innerHTML = catalog.products
    .map((p) => `<option value="${p.id}" data-price="${p.unitPrice}">${p.name}</option>`)
    .join("");
  document.getElementById("no-customer").innerHTML = catalog.customers
    .map((c) => `<option value="${c.id}">${c.name}</option>`)
    .join("");
  syncPriceInput();
}

// Pre-fill the price input with the selected product's current price.
function syncPriceInput() {
  const opt = document.getElementById("wp-product").selectedOptions[0];
  if (opt) document.getElementById("wp-price").value = Number(opt.dataset.price);
}
document.getElementById("wp-product").addEventListener("change", syncPriceInput);

// Run the real pipeline, then refresh every dashboard panel.
async function runPipelineAndRefresh(prefix) {
  writeStatus("ELT running: landing raw → stg → mart…", "running");
  const r = await postJson("/api/pipeline/run", {});
  await refreshAll(); // KPI cards glow if their numbers actually changed
  writeStatus(
    `✔ ${prefix} → pipeline done: raw ${r.rawOrders} orders · mart ${r.factRows} rows · ` +
      `revenue ${fmtMoney(r.martRevenue)} · dashboard updated`,
    "ok"
  );
}

async function updatePrice() {
  const btn = document.getElementById("wp-btn");
  btn.disabled = true;
  try {
    const sel = document.getElementById("wp-product");
    const name = sel.selectedOptions[0].text;
    const unitPrice = Number(document.getElementById("wp-price").value);
    if (isNaN(unitPrice) || unitPrice < 0) throw new Error("enter a valid price");
    await postJson("/api/products/price", {
      productId: Number(sel.value),
      unitPrice,
    });
    await runPipelineAndRefresh(`price ${name} → ${fmtMoney(unitPrice)}`);
  } catch (err) {
    writeStatus("✗ " + err.message, "err");
  } finally {
    btn.disabled = false;
  }
}

async function addOrder() {
  const btn = document.getElementById("no-btn");
  btn.disabled = true;
  try {
    const prodSel = document.getElementById("no-product");
    const name = prodSel.selectedOptions[0].text;
    const qty = parseInt(document.getElementById("no-qty").value, 10);
    if (isNaN(qty) || qty <= 0) throw new Error("qty must be > 0");
    const r = await postJson("/api/orders", {
      customerId: Number(document.getElementById("no-customer").value),
      productId: Number(prodSel.value),
      qty,
    });
    await runPipelineAndRefresh(`${r.message} (${qty} × ${name})`);
  } catch (err) {
    writeStatus("✗ " + err.message, "err");
  } finally {
    btn.disabled = false;
  }
}

document.getElementById("wp-btn").addEventListener("click", updatePrice);
document.getElementById("no-btn").addEventListener("click", addOrder);
document.getElementById("pipe-btn").addEventListener("click", async () => {
  const btn = document.getElementById("pipe-btn");
  btn.disabled = true;
  try {
    await runPipelineAndRefresh("manual pipeline run");
  } catch (err) {
    writeStatus("✗ " + err.message, "err");
  } finally {
    btn.disabled = false;
  }
});

// ---------- Boot ----------
setupAutoRefresh();
refreshAll();
loadCatalog().catch((err) => {
  writeStatus("✗ Could not load catalog: " + err.message, "err");
  console.error(err);
});