/* 公共脚本：请求封装、门店下拉、提示条 */
(function () {
  "use strict";

  window.api = async function (url, options) {
    const opt = Object.assign({ headers: {} }, options || {});
    if (opt.body && typeof opt.body !== "string") {
      opt.headers["Content-Type"] = "application/json";
      opt.body = JSON.stringify(opt.body);
    }
    const resp = await fetch(url, opt);
    if (resp.status === 401) {
      window.location.href = "/login";
      return { ok: false, code: 401, msg: "请先登录" };
    }
    let data;
    try {
      data = await resp.json();
    } catch (e) {
      throw new Error("服务端返回异常（HTTP " + resp.status + "）");
    }
    return data;
  };

  window.money = function (v) {
    const n = Number(v || 0);
    return n.toFixed(2);
  };

  window.qty3 = function (v) {
    const n = Number(v || 0);
    return Number.isInteger(n) ? String(n) : n.toFixed(3);
  };

  window.esc = function (s) {
    return String(s == null ? "" : s).replace(/[&<>"']/g, function (c) {
      return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c];
    });
  };

  let toastTimer = null;
  window.toast = function (msg) {
    const el = document.getElementById("toast");
    if (!el) return;
    el.textContent = msg;
    el.classList.add("show");
    clearTimeout(toastTimer);
    toastTimer = setTimeout(function () { el.classList.remove("show"); }, 2600);
  };

  // 门店下拉：所有页面共用
  window.loadStores = async function (selectEl, onChange) {
    const res = await api("/api/stores");
    const rows = (res && res.data) || [];
    selectEl.innerHTML = rows
      .map(function (s) {
        return '<option value="' + s.store_id + '">' + esc(s.store_name) +
          (s.status ? "" : "（停业）") + "</option>";
      })
      .join("");
    const saved = localStorage.getItem("milktea.storeId");
    if (saved && rows.some(function (r) { return String(r.store_id) === saved; })) {
      selectEl.value = saved;
    }
    if (onChange) onChange(selectEl.value);
    selectEl.addEventListener("change", function () {
      localStorage.setItem("milktea.storeId", selectEl.value);
      if (onChange) onChange(selectEl.value);
    });
    return rows;
  };

  window.dayOfWeek = function (iso) {
    const w = ["日", "一", "二", "三", "四", "五", "六"];
    const d = new Date(iso + "T00:00:00");
    return "周" + w[d.getDay()];
  };

  const logoutBtn = document.getElementById("logoutBtn");
  if (logoutBtn) {
    logoutBtn.addEventListener("click", async function () {
      try {
        await fetch("/api/logout", { method: "POST" });
      } finally {
        window.location.href = "/login";
      }
    });
  }
})();
