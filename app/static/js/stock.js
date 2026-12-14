/* 库存看板：v_store_stock_warn + stock_warn + sp_restock_suggest */
(function () {
  "use strict";

  const el = {
    store: document.getElementById("storeSelect"),
    summary: document.getElementById("stockSummary"),
    body: document.getElementById("stockBody"),
    restock: document.getElementById("restockBody"),
    dbHint: document.getElementById("dbHint"),
  };

  const STATUS_BADGE = { "缺货": "red", "预警": "orange", "正常": "green" };
  const WARN_BADGE = { 0: "orange", 1: "gray" };
  const WARN_TEXT = { 0: "未处理", 1: "已恢复" };
  const LEVEL_TEXT = { 1: "预警", 2: "缺货" };

  async function load(storeId) {
    el.body.innerHTML = '<tr><td colspan="7" class="muted">加载中…</td></tr>';
    el.restock.innerHTML = '<tr><td colspan="5" class="muted">加载中…</td></tr>';

    const res = await api("/api/stores/" + storeId + "/stock");
    if (!res.ok) {
      el.body.innerHTML = '<tr><td colspan="7" class="muted">加载失败：' + esc(res.msg) + "</td></tr>";
      return;
    }
    const rows = res.data.rows || [];
    const s = res.data.summary || {};

    el.summary.innerHTML =
      "共 " + (s.total || 0) + " 种原料　" +
      '<span class="badge red">缺货 ' + (s.out_of_stock || 0) + "</span>　" +
      '<span class="badge orange">预警 ' + (s.warning || 0) + "</span>　" +
      '<span class="badge green">正常 ' + (s.normal || 0) + "</span>";

    el.body.innerHTML = rows
      .map(function (r) {
        const low = r.stock_status !== "正常";
        const warn = r.warn_status;
        const warnText = warn == null
          ? "—"
          : WARN_TEXT[warn] + (warn === 0 ? "（" + LEVEL_TEXT[r.warn_level] + "）" : "");
        return (
          '<tr class="' + (low ? "low" : "") + '">' +
          "<td>" + esc(r.material_name) + "</td>" +
          '<td class="num">' + qty3(r.qty) + " " + esc(r.unit) + "</td>" +
          '<td class="num">' + qty3(r.safety_qty) + "</td>" +
          '<td class="num">' + (low ? qty3(r.gap_qty) : "—") + "</td>" +
          '<td><span class="badge ' + (STATUS_BADGE[r.stock_status] || "gray") + '">' +
          esc(r.stock_status) + "</span></td>" +
          "<td>" + (warn == null ? '<span class="muted">—</span>'
            : '<span class="badge ' + (WARN_BADGE[warn] || "gray") + '">' + warnText + "</span>") + "</td>" +
          '<td class="muted">' + (r.last_warn_at ? String(r.last_warn_at).slice(0, 19) : "—") + "</td>" +
          "</tr>"
        );
      })
      .join("");

    // 补货建议
    const r2 = await api("/api/stores/" + storeId + "/restock");
    if (!r2.ok) {
      el.restock.innerHTML = '<tr><td colspan="5" class="muted">' + esc(r2.msg || "加载失败") + "</td></tr>";
      return;
    }
    const rs = r2.data || [];
    if (!rs.length) {
      el.restock.innerHTML = '<tr><td colspan="5" class="muted">当前无需补货（没有 suggest_qty &gt; 0 的原料）</td></tr>';
      return;
    }
    el.restock.innerHTML = rs
      .map(function (r) {
        return (
          "<tr>" +
          "<td>" + esc(r.material_name) + "</td>" +
          '<td class="num">' + qty3(r.current_qty) + "</td>" +
          '<td class="num">' + qty3(r.safety_qty) + "</td>" +
          '<td class="num">' + qty3(r.avg_daily_usage) + "</td>" +
          '<td class="num"><b>' + qty3(r.suggest_qty) + "</b></td>" +
          "</tr>"
        );
      })
      .join("");
  }

  loadStores(el.store, load).then(async function () {
    const h = await api("/api/health");
    if (h && h.ok && h.data) {
      el.dbHint.textContent = "库存表 " + h.data.stores + " 店 · 订单 " + h.data.orders + " 单";
    }
  });
})();
