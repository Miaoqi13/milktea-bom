/* 收银台：菜单 + 购物车 + 下单（调 sp_place_order，失败时原样弹出中文原因） */
(function () {
  "use strict";

  const SWEETNESS = ["无糖", "三分", "五分", "七分", "正常"];
  const ICE = ["去冰", "少冰", "正常", "热"];
  const PAY_PASSWORD_RE = /^(?=.*[a-z])(?=.*[A-Z])(?=.*\d)(?=.*[!@#$%&*]).{8}$/;

  const el = {
    store: document.getElementById("storeSelect"),
    emp: document.getElementById("empSelect"),
    memberInput: document.getElementById("memberInput"),
    memberBtn: document.getElementById("memberBtn"),
    memberClear: document.getElementById("memberClear"),
    memberInfo: document.getElementById("memberInfo"),
    orderType: document.getElementById("orderType"),
    payMethod: document.getElementById("payMethod"),
    payPasswordField: document.getElementById("payPasswordField"),
    payPassword: document.getElementById("payPassword"),
    menu: document.getElementById("menu"),
    cartList: document.getElementById("cartList"),
    cartTotal: document.getElementById("cartTotal"),
    cartSummary: document.getElementById("cartSummary"),
    placeOrder: document.getElementById("placeOrder"),
    result: document.getElementById("orderResult"),
    clearCart: document.getElementById("clearCart"),
    dbHint: document.getElementById("dbHint"),
  };

  let storeId = null;
  let member = null;
  let cart = [];

  // -------------------------------------------------------------- 门店/菜单
  async function initStore() {
    await loadStores(el.store, async function (id) {
      storeId = id;
      localStorage.setItem("milktea.storeId", id);
      cart = [];
      renderCart();
      await Promise.all([loadEmployees(id), loadMenu(id)]);
    });
  }

  async function loadEmployees(id) {
    const res = await api("/api/stores/" + id + "/employees");
    const rows = (res && res.data) || [];
    el.emp.innerHTML = rows
      .map(function (e) {
        return '<option value="' + e.emp_id + '">' + esc(e.emp_name) + "（" + esc(e.position) + "）</option>";
      })
      .join("");
  }

  async function loadMenu(id) {
    el.menu.innerHTML = '<div class="muted">加载中…</div>';
    const res = await api("/api/stores/" + id + "/menu");
    if (!res || !res.ok) {
      el.menu.innerHTML = '<div class="muted">菜单加载失败：' + esc((res && res.msg) || "") + "</div>";
      return;
    }
    const rows = res.data || [];
    const cats = [];
    const index = {};
    rows.forEach(function (r) {
      if (!index[r.category_id]) {
        index[r.category_id] = { name: r.category_name, products: {} };
        cats.push(index[r.category_id]);
      }
      const cat = index[r.category_id];
      if (!cat.products[r.product_id]) {
        cat.products[r.product_id] = { name: r.product_name, specs: [] };
      }
      cat.products[r.product_id].specs.push(r);
    });

    el.menu.innerHTML = cats
      .map(function (cat) {
        const cards = Object.keys(cat.products)
          .map(function (pid) {
            const p = cat.products[pid];
            const specs = p.specs
              .map(function (s) {
                const cups = Number(s.stock_cups || 0);
                return (
                  '<button class="spec-btn ' + (cups <= 0 ? "out" : "") + '"' +
                  ' data-spec="' + s.spec_id + '" data-product="' + esc(p.name) + '"' +
                  ' data-specname="' + esc(s.spec_name) + '" data-price="' + s.price + '">' +
                  "<b>" + esc(s.spec_name) + " ¥" + money(s.price) + "</b>" +
                  "<span>可做 " + cups + " 杯</span></button>"
                );
              })
              .join("");
            const cheapest = Math.min.apply(null, p.specs.map(function (s) { return Number(s.price); }));
            const cost = p.specs[0].material_cost;
            return (
              '<div class="product">' +
              '<div class="name">' + esc(p.name) + "</div>" +
              '<div class="meta">起售 ¥' + money(cheapest) +
              (cost != null ? " · 中杯原料成本 ¥" + money(cost) : "") + "</div>" +
              '<div class="spec-row">' + specs + "</div></div>"
            );
          })
          .join("");
        return '<div class="menu-cat"><h4>' + esc(cat.name) + "</h4>" +
          '<div class="product-grid">' + cards + "</div></div>";
      })
      .join("");

    el.menu.querySelectorAll(".spec-btn").forEach(function (btn) {
      btn.addEventListener("click", function () {
        addToCart(btn.dataset);
      });
    });
  }

  // -------------------------------------------------------------- 购物车
  function addToCart(d) {
    const specId = Number(d.spec);
    const hit = cart.find(function (c) { return c.spec_id === specId; });
    if (hit) {
      hit.qty += 1;
    } else {
      cart.push({
        spec_id: specId,
        product_name: d.product,
        spec_name: d.specname,
        price: Number(d.price),
        qty: 1,
        sweetness: "正常",
        ice: "正常",
      });
    }
    renderCart();
  }

  function renderCart() {
    if (!cart.length) {
      el.cartList.innerHTML = '<div class="cart-empty">还没有选择饮品</div>';
    } else {
      el.cartList.innerHTML = cart
        .map(function (c, i) {
          return (
            '<div class="cart-item">' +
            '<div class="row1"><span>' + esc(c.product_name) + " · " + esc(c.spec_name) + "</span>" +
            "<span>¥" + money(c.price * c.qty) + "</span></div>" +
            '<div class="row2">' +
            '<select data-i="' + i + '" data-k="sweetness">' +
            SWEETNESS.map(function (s) {
              return '<option' + (s === c.sweetness ? " selected" : "") + ">" + s + "</option>";
            }).join("") + "</select>" +
            '<select data-i="' + i + '" data-k="ice">' +
            ICE.map(function (s) {
              return '<option' + (s === c.ice ? " selected" : "") + ">" + s + "</option>";
            }).join("") + "</select>" +
            '<div class="stepper">' +
            '<button data-i="' + i + '" data-act="minus">−</button>' +
            "<span>" + c.qty + "</span>" +
            '<button data-i="' + i + '" data-act="plus">+</button>' +
            "</div></div></div>"
          );
        })
        .join("");
    }

    const total = cart.reduce(function (s, c) { return s + c.price * c.qty; }, 0);
    const cups = cart.reduce(function (s, c) { return s + c.qty; }, 0);
    el.cartTotal.textContent = money(total);
    el.cartSummary.textContent = cups ? "（" + cups + " 杯）" : "";

    el.cartList.querySelectorAll("select").forEach(function (s) {
      s.addEventListener("change", function () {
        const item = cart[Number(s.dataset.i)];
        if (item) item[s.dataset.k] = s.value;
      });
    });
    el.cartList.querySelectorAll("button").forEach(function (b) {
      b.addEventListener("click", function () {
        const i = Number(b.dataset.i);
        if (b.dataset.act === "plus") cart[i].qty += 1;
        if (b.dataset.act === "minus") {
          cart[i].qty -= 1;
          if (cart[i].qty <= 0) cart.splice(i, 1);
        }
        renderCart();
      });
    });
  }

  // -------------------------------------------------------------- 会员
  async function lookupMember() {
    const kw = el.memberInput.value.trim();
    if (!kw) {
      member = null;
      el.memberInfo.textContent = "当前为散客，不享受会员折扣";
      return;
    }
    const res = await api("/api/members/lookup?keyword=" + encodeURIComponent(kw));
    if (!res.ok) {
      member = null;
      el.memberInfo.textContent = "当前为散客，不享受会员折扣";
      toast(res.msg);
      return;
    }
    member = res.data;
    el.payPassword.value = "";
    el.memberInfo.innerHTML =
      "<b>" + esc(member.nickname || member.member_no) + "</b> · " +
      esc(member.level_name) + " · 折扣 " + Number(member.discount).toFixed(2) +
      " · 累计消费 ¥" + money(member.total_amount) +
      " · 余额 ¥" + money(member.balance) +
      (Number(member.has_pay_password) ? "" : "（未设置支付密码）");
  }

  // 只有选择“会员余额”时才显示支付密码框；切换支付方式时清空已输入内容
  function syncPayPasswordField() {
    const isBalance = el.payMethod.value === "4";
    el.payPasswordField.style.display = isBalance ? "" : "none";
    if (!isBalance) {
      el.payPassword.value = "";
    }
  }

  // -------------------------------------------------------------- 下单
  function showError(msg, code) {
    el.result.className = "result err";
    el.result.innerHTML =
      '<div><b>下单失败' + (code ? "（错误码 " + code + "）" : "") + "</b></div>" +
      '<div style="margin-top:4px;">' + esc(msg) + "</div>";
  }

  function showSuccess(res) {
    const o = res.data.order;
    const logs = res.data.stock_logs || [];
    el.result.className = "result ok";
    el.result.innerHTML =
      '<div><b>下单成功</b>　订单号 ' + esc(o.order_no) + "（ID " + o.order_id + "）</div>" +
      '<div style="margin-top:4px;">应收 ¥' + money(o.total_amount) +
      "　优惠 ¥" + money(o.discount_amount) +
      "　共 " + o.total_qty + " 杯　状态：" + esc(o.status_text) + "</div>" +
      (logs.length
        ? '<div style="margin-top:6px;">本次扣减 ' + logs.length + " 种原料：</div><ul>" +
          logs.map(function (l) {
            return "<li>" + esc(l.material_name) + "　" + qty3(l.before_qty) + " → " +
              qty3(l.after_qty) + " " + esc(l.unit) + "（" + qty3(l.change_qty) + "）</li>";
          }).join("") + "</ul>"
        : "");
  }

  async function placeOrder() {
    if (!cart.length) {
      toast("购物车为空，请先选择饮品");
      return;
    }

    const payMethod = Number(el.payMethod.value);
    let payPassword = "";
    if (payMethod === 4) {
      if (!member) {
        toast("会员余额支付请先选择会员");
        return;
      }
      payPassword = el.payPassword.value.trim();
      if (!PAY_PASSWORD_RE.test(payPassword)) {
        toast("支付密码须为 8 位，且包含大小写字母、数字和特殊字符");
        el.payPassword.focus();
        return;
      }
    }

    el.placeOrder.disabled = true;
    el.result.className = "";
    el.result.innerHTML = "";
    try {
      const res = await api("/api/orders", {
        method: "POST",
        body: {
          store_id: Number(storeId),
          member_id: member ? member.member_id : null,
          emp_id: el.emp.value ? Number(el.emp.value) : null,
          order_type: Number(el.orderType.value),
          pay_method: payMethod,
          pay_password: payMethod === 4 ? payPassword : null,
          items: cart.map(function (c) {
            return {
              spec_id: c.spec_id,
              qty: c.qty,
              sweetness: c.sweetness,
              ice: c.ice,
            };
          }),
        },
      });

      if (!res.ok) {
        // 关键演示点：把数据库返回的中文原因原样展示（如“原料不足：燕麦奶 需要 40…”）
        showError(res.msg, res.code);
        if (res.code === 4001 || res.code === 4002) {
          el.payPassword.value = "";
        }
        return;
      }
      showSuccess(res);
      el.payPassword.value = "";
      cart = [];
      renderCart();
      await loadMenu(storeId);
      if (member) {
        await lookupMember();
      }
    } catch (e) {
      showError(e.message, 9001);
    } finally {
      el.placeOrder.disabled = false;
    }
  }

  // -------------------------------------------------------------- 绑定
  el.memberBtn.addEventListener("click", lookupMember);
  el.memberInput.addEventListener("keydown", function (e) {
    if (e.key === "Enter") lookupMember();
  });
  el.memberClear.addEventListener("click", function () {
    el.memberInput.value = "";
    member = null;
    el.memberInfo.textContent = "当前为散客，不享受会员折扣";
    el.payPassword.value = "";
  });
  el.payMethod.addEventListener("change", syncPayPasswordField);
  syncPayPasswordField();
  el.placeOrder.addEventListener("click", placeOrder);
  el.clearCart.addEventListener("click", function () {
    cart = [];
    renderCart();
    el.result.className = "";
    el.result.innerHTML = "";
  });

  initStore().then(async function () {
    const h = await api("/api/health");
    if (h && h.ok && h.data) {
      el.dbHint.textContent = "库存表 " + h.data.stores + " 店 · 订单 " + h.data.orders + " 单";
    }
  });
})();
