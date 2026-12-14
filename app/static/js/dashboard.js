/* 经营看板：v_daily_sales / v_hot_product / v_product_cost */
(function () {
  "use strict";

  const el = {
    store: document.getElementById("storeSelect"),
    date: document.getElementById("dateSelect"),
    kpi: document.getElementById("kpiGrid"),
    trend: document.getElementById("trend"),
    hot: document.getElementById("hot"),
    cost: document.getElementById("costBody"),
    dbHint: document.getElementById("dbHint"),
  };

  let storeId = null;
  let datesLoaded = false;

  async function load(id, date) {
    storeId = id;
    const qs = date ? "?date=" + encodeURIComponent(date) : "";
    const res = await api("/api/stores/" + id + "/dashboard" + qs);
    if (!res.ok) {
      el.kpi.innerHTML = '<div class="kpi"><div class="label">加载失败</div><div class="value" style="font-size:14px;">' + esc(res.msg) + "</div></div>";
      return;
    }
    const d = res.data;

    if (!datesLoaded) {
      el.date.innerHTML = (d.dates || [])
        .map(function (x) {
          return '<option value="' + x + '">' + x + "（" + dayOfWeek(x) + "）</option>";
        })
        .join("");
      if (d.date) el.date.value = d.date;
      el.date.addEventListener("change", function () { load(storeId, el.date.value); });
      datesLoaded = true;
    }

    renderKpi(d.kpi, d.date);
    renderTrend(d.trend || []);
    renderHot(d.hot || []);
    renderCost(d.cost || []);
  }

  function renderKpi(k, date) {
    if (!k) {
      el.kpi.innerHTML = '<div class="kpi"><div class="label">' + esc(date || "") +
        '</div><div class="value" style="font-size:14px;">该营业日还没有日结数据</div></div>';
      return;
    }
    el.kpi.innerHTML = [
      card("营业额", "¥" + money(k.revenue), true),
      card("订单数", k.order_count + " <small>单</small>"),
      card("杯数", k.cup_count + " <small>杯</small>"),
      card("客单价", "¥" + money(k.avg_ticket)),
      card("原料成本", "¥" + money(k.material_cost)),
      '<div class="kpi hl"><div class="label">毛利</div><div class="value">¥' +
        money(k.gross_profit) + '</div><div class="label">成本率 ' +
        k.cost_rate.toFixed(1) + "%</div></div>",
    ].join("");
  }

  function card(label, value, hl) {
    return '<div class="kpi' + (hl ? " hl" : "") + '"><div class="label">' + label +
      '</div><div class="value">' + value + "</div></div>";
  }

  function renderTrend(rows) {
    if (!rows.length) {
      el.trend.innerHTML = '<div class="muted">暂无日结数据</div>';
      return;
    }
    const max = Math.max.apply(null, rows.map(function (r) { return Number(r.revenue); })) || 1;
    el.trend.innerHTML = rows
      .map(function (r) {
        const h = Math.max(2, (Number(r.revenue) / max) * 128);
        return (
          '<div class="bar" title="' + r.settle_date + "  ¥" + money(r.revenue) + '">' +
          '<div class="val">' + money(r.revenue) + "</div>" +
          '<div class="fill" style="height:' + h + 'px;"></div>' +
          '<div class="cap">' + r.settle_date.slice(5) + "</div></div>"
        );
      })
      .join("");
  }

  function renderHot(rows) {
    if (!rows.length) {
      el.hot.innerHTML = '<li class="muted">暂无数据</li>';
      return;
    }
    el.hot.innerHTML = rows
      .map(function (r, i) {
        return (
          '<li><span class="no">' + (i + 1) + "</span>" +
          '<span class="t">' + esc(r.product_name) +
          '<div class="muted">' + esc(r.category_name) + " · 销售额 ¥" + money(r.sales_amount) + "</div></span>" +
          '<span class="v"><b>' + r.sold_qty + "</b> 杯</span></li>"
        );
      })
      .join("");
  }

  function renderCost(rows) {
    if (!rows.length) {
      el.cost.innerHTML = '<tr><td colspan="5" class="muted">暂无数据</td></tr>';
      return;
    }
    el.cost.innerHTML = rows
      .map(function (r) {
        return (
          "<tr><td>" + esc(r.product_name) + "</td>" +
          "<td>" + esc(r.spec_name) + "</td>" +
          '<td class="num">¥' + money(r.price) + "</td>" +
          '<td class="num">¥' + money(r.material_cost) + "</td>" +
          '<td class="num">' + (r.margin_rate == null ? "—" : Number(r.margin_rate).toFixed(2) + "%") + "</td></tr>"
        );
      })
      .join("");
  }

  loadStores(el.store, function (id) {
    load(id, null);
  }).then(async function () {
    const h = await api("/api/health");
    if (h && h.ok && h.data) {
      el.dbHint.textContent = "库存表 " + h.data.stores + " 店 · 订单 " + h.data.orders + " 单";
    }
  });
})();
