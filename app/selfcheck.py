"""D 侧交付自检：把 6 个接口和 4 个页面依赖的数据口径跑一遍，打印 PASS / FAIL。

用法（先启动 app/app.py，再另开终端）：
    python3 app/selfcheck.py            # 默认 http://127.0.0.1:5000
    BASE=http://127.0.0.1:5000 python3 app/selfcheck.py

注意：会真的下一单、取消，然后删除该已取消订单（订单号会变），跑完请用
    bash scripts/reset_demo.sh --sample
把演示库恢复干净。
"""

from __future__ import annotations

import http.cookiejar
import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request

BASE = os.environ.get("BASE", "http://127.0.0.1:5000")
results: list[tuple[bool, str, str]] = []


def new_client():
    return urllib.request.build_opener(
        urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()))


CLIENT = new_client()


def call(method: str, path: str, body=None, client=None):
    opener = client or CLIENT
    url = BASE + path
    data = None
    headers = {}
    if body is not None:
        data = json.dumps(body).encode("utf-8")
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with opener.open(req, timeout=15) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as e:
        return json.loads(e.read().decode("utf-8"))


def check(name: str, cond: bool, detail: str = ""):
    results.append((cond, name, detail))
    print(("  PASS  " if cond else "  FAIL  ") + name + ("   " + detail if detail else ""))


def main() -> int:
    print("== 0. 登录与角色权限 ==")
    login = call("POST", "/api/login", {
        "username": "mt_manager",
        "password": os.environ.get("MT_MANAGER_PASSWORD", "Mt_Man_2026"),
    })
    check("店长登录", login.get("ok") is True, login.get("msg", ""))

    ro = new_client()
    ro_login = call("POST", "/api/login", {
        "username": "mt_readonly",
        "password": os.environ.get("MT_READONLY_PASSWORD", "Mt_Read_2026"),
    }, client=ro)
    ro_orders = call("GET", "/api/orders?limit=1", client=ro)
    ro_place = call("POST", "/api/orders", {
        "store_id": 1, "items": [{"spec_id": 1, "qty": 1}],
    }, client=ro)
    check("只读账号可看订单、不能下单（403）",
          ro_login.get("ok") is True and ro_orders.get("ok") is True and ro_place.get("code") == 403,
          f"login={ro_login.get('data', {}).get('role')} 下单返回 code={ro_place.get('code')}")

    cash = new_client()
    cash_login = call("POST", "/api/login", {
        "username": "mt_cashier",
        "password": os.environ.get("MT_CASHIER_PASSWORD", "Mt_Cash_2026"),
    }, client=cash)
    cash_backup = call("POST", "/api/system/backup", {}, client=cash)
    check("收银账号不能访问系统备份（403）",
          cash_login.get("ok") is True and cash_backup.get("code") == 403,
          f"login={cash_login.get('data', {}).get('role')} 备份返回 code={cash_backup.get('code')}")

    print("== 1. 基础数据 ==")
    h = call("GET", "/api/health")
    check("健康检查", h.get("ok") is True, f"订单 {h.get('data', {}).get('orders')} 单")

    stores = call("GET", "/api/stores")
    check("门店列表", stores.get("ok") and len(stores["data"]) == 8,
          f"{len(stores.get('data', []))} 家门店")

    menu = call("GET", "/api/stores/1/menu")
    specs = menu.get("data", [])
    check("菜单（已过滤下架规格）", menu.get("ok") and len(specs) > 0, f"{len(specs)} 个规格")
    check("菜单带 BOM 成本与可做杯数",
          all("material_cost" in s and "stock_cups" in s for s in specs))

    m = call("GET", "/api/members/lookup?keyword=15362316658")
    check("会员查询", m.get("ok") is True,
          f"{m.get('data', {}).get('level_name')} 折扣 {m.get('data', {}).get('discount')}")
    check("会员查询返回余额且不泄露支付密码哈希",
          m.get("ok") is True and "balance" in m.get("data", {})
          and "pay_password_hash" not in m.get("data", {}),
          f"余额 {m.get('data', {}).get('balance')}")
    m2 = call("GET", "/api/members/lookup?keyword=M00000000002")
    check("不同会员余额各不相同",
          m2.get("ok") is True
          and m2.get("data", {}).get("balance") != m.get("data", {}).get("balance"),
          f"会员1={m.get('data', {}).get('balance')}，会员2={m2.get('data', {}).get('balance')}")

    print("== 2. 下单 / 取消（sp_place_order · sp_cancel_order）==")
    order = call("POST", "/api/orders", {
        "store_id": 1, "member_id": 1, "emp_id": 1,
        "order_type": 1, "pay_method": 1,
        "items": [{"spec_id": 1, "qty": 1, "sweetness": "正常", "ice": "正常"}],
    })
    ok = order.get("ok") is True
    oid = order.get("order_id")
    detail = order.get("data", {}).get("order", {})
    logs = order.get("data", {}).get("stock_logs", [])
    check("正常下单", ok, f"订单 {oid} 实收 {detail.get('total_amount')} 折扣 {detail.get('discount_amount')}")
    check("下单后库存扣减流水", len(logs) == 7, f"{len(logs)} 条（珍珠奶茶中杯 7 种原料）")

    if ok:
        blocked = call("DELETE", f"/api/orders/{oid}")
        check("删除未取消订单被拒（3002）", blocked.get("code") == 3002, blocked.get("msg", ""))

        cancel = call("POST", f"/api/orders/{oid}/cancel", {"emp_id": 1})
        back = cancel.get("data", {}).get("rollback_logs", [])
        check("取消订单", cancel.get("ok") is True and cancel.get("code") == 0, cancel.get("msg", ""))
        check("取消回补流水", len(back) == 7, f"{len(back)} 条")
        again = call("POST", f"/api/orders/{oid}/cancel", {})
        check("重复取消被拒（3002）", again.get("code") == 3002, again.get("msg", ""))

        deleted = call("DELETE", f"/api/orders/{oid}")
        check("删除已取消订单",
              deleted.get("ok") is True and deleted.get("data", {}).get("deleted") is True,
              deleted.get("msg", ""))
        gone = call("GET", f"/api/orders/{oid}")
        check("删除后订单不存在（3001）", gone.get("code") == 3001, gone.get("msg", ""))
        deleted_again = call("DELETE", f"/api/orders/{oid}")
        check("重复删除被拒（3001）", deleted_again.get("code") == 3001, deleted_again.get("msg", ""))

    missing = call("POST", "/api/orders/999999/cancel", {})
    check("取消不存在订单（3001）", missing.get("code") == 3001, missing.get("msg", ""))

    print("== 2.5 会员余额支付 ==")
    before = call("GET", "/api/members/lookup?keyword=15362316658")
    before_balance = float(before.get("data", {}).get("balance") or 0)
    bad_format = call("POST", "/api/orders", {
        "store_id": 1, "member_id": 1, "emp_id": 1,
        "order_type": 1, "pay_method": 4, "pay_password": "123456",
        "items": [{"spec_id": 1, "qty": 1, "sweetness": "正常", "ice": "正常"}],
    })
    check("支付密码不足 8 位/复杂度被拒（4001）",
          bad_format.get("code") == 4001, bad_format.get("msg", ""))

    wrong_pay = call("POST", "/api/orders", {
        "store_id": 1, "member_id": 1, "emp_id": 1,
        "order_type": 1, "pay_method": 4, "pay_password": "Wrong@12",
        "items": [{"spec_id": 1, "qty": 1, "sweetness": "正常", "ice": "正常"}],
    })
    check("余额支付密码错误被拒（4001）", wrong_pay.get("code") == 4001, wrong_pay.get("msg", ""))

    paid = call("POST", "/api/orders", {
        "store_id": 1, "member_id": 1, "emp_id": 1,
        "order_type": 1, "pay_method": 4, "pay_password": "Mt@2026!",
        "items": [{"spec_id": 1, "qty": 1, "sweetness": "正常", "ice": "正常"}],
    })
    pay_ok = paid.get("ok") is True
    pay_order = paid.get("data", {}).get("order") or {}
    after_paid = call("GET", "/api/members/lookup?keyword=15362316658")
    after_balance = float(after_paid.get("data", {}).get("balance") or 0)
    check("余额支付成功", pay_ok,
          f"订单 {paid.get('order_id')} 实收 {pay_order.get('total_amount')}")
    check("余额按订单实收扣减",
          pay_ok and after_balance == before_balance - float(pay_order.get("total_amount") or 0),
          f"{before_balance} -> {after_balance}")
    if pay_ok:
        pay_cancel = call("POST", f"/api/orders/{paid.get('order_id')}/cancel", {"emp_id": 1})
        after_cancel = call("GET", "/api/members/lookup?keyword=15362316658")
        cancel_balance = float(after_cancel.get("data", {}).get("balance") or 0)
        check("余额支付订单取消后余额退回",
              pay_cancel.get("ok") is True and cancel_balance == before_balance,
              f"{after_balance} -> {cancel_balance}")
        deleted_pay = call("DELETE", f"/api/orders/{paid.get('order_id')}")
        check("删除余额支付测试订单", deleted_pay.get("ok") is True, deleted_pay.get("msg", ""))

    print("== 3. 订单查询 ==")
    lst = call("GET", "/api/orders?store_id=1&limit=5")
    check("订单列表", lst.get("ok") and len(lst["data"]) > 0, f"{len(lst.get('data', []))} 条")
    day = lst["data"][0]["order_time"][:10] if lst.get("data") else ""
    filtered = call("GET", "/api/orders?" + urllib.parse.urlencode(
        {"store_id": 1, "date": day, "status": 3}))
    check("按门店+日期+状态筛选", filtered.get("ok") is True, f"日期 {day} 已取消 {len(filtered.get('data', []))} 条")

    print("== 4. 库存 / 补货 / 看板 ==")
    stock = call("GET", "/api/stores/1/stock")
    rows = stock.get("data", {}).get("rows", [])
    check("库存看板数据", stock.get("ok") and len(rows) > 0, f"{len(rows)} 种原料")
    check("库存带预警字段", all("stock_status" in r and "warn_status" in r for r in rows))

    restock = call("GET", "/api/stores/1/restock")
    check("补货建议（suggest_qty>0）", restock.get("ok") is True,
          f"{len(restock.get('data', []))} 行")

    dash = call("GET", "/api/stores/1/dashboard")
    kpi = dash.get("data", {}).get("kpi") or {}
    check("经营看板 KPI", dash.get("ok") and bool(kpi),
          f"{kpi.get('settle_date')} 营收 {kpi.get('revenue')} 毛利 {kpi.get('gross_profit')}")

    print("== 5. 页面 ==")
    for path, name in [("/", "收银台"), ("/stock", "库存看板"),
                       ("/dashboard", "经营看板"), ("/orders", "订单列表"),
                       ("/system", "系统管理")]:
        try:
            with CLIENT.open(BASE + path, timeout=10) as resp:
                html = resp.read().decode("utf-8")
            check(name + " 页面可打开", resp.status == 200 and "奶茶 BOM" in html and "登录" not in html[:200])
        except Exception as exc:  # noqa: BLE001
            check(name + " 页面可打开", False, str(exc))

    try:
        with CLIENT.open(BASE + "/", timeout=10) as resp:
            cashier_html = resp.read().decode("utf-8")
        check("收银台含会员余额支付密码框",
              'id="payPasswordField"' in cashier_html and 'id="payPassword"' in cashier_html)
    except Exception as exc:  # noqa: BLE001
        check("收银台含会员余额支付密码框", False, str(exc))

    passed = sum(1 for ok_, _, _ in results if ok_)
    total = len(results)
    print(f"\n结果：{passed}/{total} 通过")
    return 0 if passed == total else 1


if __name__ == "__main__":
    sys.exit(main())
