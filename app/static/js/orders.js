/* 订单列表：筛选、明细、取消（调 sp_cancel_order，回补由触发器完成） */
(function () {
  "use strict";

  const el = {
    store: document.getElementById("storeSelect"),
    date: document.getElementById("dateInput"),
    status: document.getElementById("statusSelect"),
    emp: document.getElementById("empSelect"),
    reload: document.getElementById("reload"),
    hint: document.getElementById("listHint"),
    body: document.getElementById("orderBody"),
    panel: document.getElementById("detailPanel"),
    detailTitle: document.getElementById("detailTitle"),
    detailBody: document.getElementById("detailBody"),
    closeDetail: document.getElementById("closeDetail"),
    dbHint: document.getElementById("dbHint"),
  };

  const STATUS_BADGE = { 0: "gray", 1: "blue", 2: "green", 3: "red" };
  const CAN_MODIFY = !!(window.MILKTEA_SESSION && window.MILKTEA_SESSION.can_modify);
  const empField = document.getElementById("empField");
  if (!CAN_MODIFY && empField) empField.style.display = "none";
  let storeId = null;

  async function loadEmployees(id) {
    const res = await api("/api/stores/" + id + "/employees");
    const rows = (res && res.data) || [];
    el.emp.innerHTML = '<option value="">不校验员工</option>' + rows
      .map(function (e) {
        return '<option value="' + e.emp_id + '">' + esc(e.emp_name) + "（" + esc(e.position) + "）</option>";
      })
      .join("");
  }

  async function loadList() {
    const params = new URLSearchParams();
    if (storeId) params.set("store_id", storeId);
    if (el.date.value) params.set("date", el.date.value);
    if (el.status.value !== "all") params.set("status", el.status.value);
    params.set("limit", "200");

    el.body.innerHTML = '<tr><td colspan="10" class="muted">加载中…</td></tr>';
    const res = await api("/api/orders?" + params.toString());
    if (!res.ok) {
      el.body.innerHTML = '<tr><td colspan="10" class="muted">加载失败：' + esc(res.msg) + "</td></tr>";
      return;
    }
    const rows = res.data || [];
    el.hint.textContent = "共 " + rows.length + " 条（最多显示 200 条）";
    if (!rows.length) {
      el.body.innerHTML = '<tr><td colspan="10" class="muted">没有符合条件的订单</td></tr>';
      return;
    }
    el.body.innerHTML = rows
      .map(function (o) {
        const canCancel = CAN_MODIFY && (o.status === 0 || o.status === 1);
        const canDelete = CAN_MODIFY && o.status === 3;
        const ops = '<button class="ghost small" data-act="detail" data-id="' + o.order_id + '">明细</button>' +
          (CAN_MODIFY
            ? '<button class="small ' + (canCancel ? "danger" : "") + '" data-act="cancel" data-id="' +
              o.order_id + '" ' + (canCancel ? "" : "disabled") + ">取消</button>" +
              '<button class="ghost small" data-act="delete" data-id="' +
              o.order_id + '" ' + (canDelete ? "" : "disabled") + ">删除</button>"
            : '<span class="muted">只读</span>');
        return (
          "<tr>" +
          "<td>" + esc(o.order_no) + "</td>" +
          '<td class="muted">' + String(o.order_time).slice(0, 19) + "</td>" +
          "<td>" + esc(o.nickname || "散客") + "</td>" +
          '<td class="num">' + o.total_qty + "</td>" +
          '<td class="num">¥' + money(o.total_amount) + "</td>" +
          '<td class="num">¥' + money(o.discount_amount) + "</td>" +
          "<td>" + esc(o.order_type_text) + "</td>" +
          "<td>" + esc(o.pay_method_text) + "</td>" +
          '<td><span class="badge ' + (STATUS_BADGE[o.status] || "gray") + '">' +
          esc(o.status_text) + "</span></td>" +
          '<td style="display:flex;gap:6px;">' + ops + "</td></tr>"
        );
      })
      .join("");

    el.body.querySelectorAll("button").forEach(function (b) {
      b.addEventListener("click", function () {
        if (b.dataset.act === "detail") showDetail(Number(b.dataset.id));
        else if (b.dataset.act === "delete") deleteOrder(Number(b.dataset.id));
        else cancelOrder(Number(b.dataset.id));
      });
    });
  }

  async function showDetail(orderId) {
    const res = await api("/api/orders/" + orderId);
    if (!res.ok) {
      toast(res.msg);
      return;
    }
    const o = res.data;
    el.panel.style.display = "";
    el.detailTitle.textContent = "订单 " + o.order_no + "　" + o.status_text;
    const items = o.items
      .map(function (it) {
        return (
          "<tr><td>" + esc(it.product_name) + "</td><td>" + esc(it.spec_name) + "</td>" +
          '<td class="num">' + it.qty + "</td>" +
          '<td class="num">¥' + money(it.unit_price) + "</td>" +
          '<td class="num">¥' + money(it.amount) + "</td>" +
          "<td>" + esc(it.sweetness) + " / " + esc(it.ice) + "</td></tr>"
        );
      })
      .join("");
    const logs = (o.stock_logs || [])
      .map(function (l) {
        return "<li>" + esc(l.material_name) + "　" + qty3(l.before_qty) + " → " + qty3(l.after_qty) +
          " " + esc(l.unit) + "（" + qty3(l.change_qty) + "）</li>";
      })
      .join("");
    const back = (o.rollback_logs || [])
      .map(function (l) {
        return "<li>" + esc(l.material_name) + "　+" + qty3(l.change_qty) + " → " + qty3(l.after_qty) + "</li>";
      })
      .join("");

    el.detailBody.innerHTML =
      '<div class="detail-box" style="margin-bottom:12px;">' +
      "会员：" + esc(o.nickname || "散客") + "　收银：" + esc(o.emp_name || "—") +
      "　实收 ¥" + money(o.total_amount) + "　优惠 ¥" + money(o.discount_amount) +
      "　杯数 " + o.total_qty +
      "</div>" +
      "<table><thead><tr><th>单品</th><th>规格</th><th class='num'>杯数</th>" +
      "<th class='num'>单价</th><th class='num'>小计</th><th>甜度 / 冰量</th></tr></thead>" +
      "<tbody>" + items + "</tbody></table>" +
      (logs ? '<div class="detail-box" style="margin-top:12px;"><h4>销售扣减流水（change_type=2）</h4><ul>' + logs + "</ul></div>" : "") +
      (back ? '<div class="detail-box" style="margin-top:12px;"><h4>取消回补流水（change_type=4）</h4><ul>' + back + "</ul></div>" : "");
  }

  async function cancelOrder(orderId) {
    if (!window.confirm("确认取消订单 " + orderId + "？取消后库存由触发器回补，状态改为已取消。")) return;
    const res = await api("/api/orders/" + orderId + "/cancel", {
      method: "POST",
      body: { emp_id: el.emp.value ? Number(el.emp.value) : null },
    });
    if (!res.ok) {
      toast("取消失败：" + res.msg);
      return;
    }
    toast("已取消，回补 " + (res.data.rollback_logs || []).length + " 条库存流水");
    await loadList();
    showDetail(orderId);
  }

  async function deleteOrder(orderId) {
    if (!window.confirm("确认永久删除已取消订单 " + orderId + "？\n订单明细会随外键级联删除，库存流水保留作审计。")) return;
    const res = await api("/api/orders/" + orderId, { method: "DELETE" });
    if (!res.ok) {
      toast("删除失败：" + res.msg);
      return;
    }
    toast(res.msg || "订单已删除");
    el.panel.style.display = "none";
    await loadList();
  }

  el.reload.addEventListener("click", loadList);
  el.status.addEventListener("change", loadList);
  el.date.addEventListener("change", loadList);
  el.closeDetail.addEventListener("click", function () {
    el.panel.style.display = "none";
  });

  loadStores(el.store, async function (id) {
    storeId = id;
    await loadEmployees(id);
    await loadList();
  }).then(async function () {
    const h = await api("/api/health");
    if (h && h.ok && h.data) {
      el.dbHint.textContent = "库存表 " + h.data.stores + " 店 · 订单 " + h.data.orders + " 单";
    }
  });
})();
