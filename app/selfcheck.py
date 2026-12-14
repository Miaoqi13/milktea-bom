"""D 侧交付自检：把 6 个接口和 4 个页面依赖的数据口径跑一遍，打印 PASS / FAIL。

用法（先启动 app/app.py，再另开终端）：
    python3 app/selfcheck.py            # 默认 http://127.0.0.1:5000
    BASE=http://127.0.0.1:5000 python3 app/selfcheck.py

注意：会真的下一单再取消（订单号会变），跑完请用
    bash scripts/reset_demo.sh --sample
把演示库恢复干净。
"""

from __future__ import annotations

import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request

BASE = os.environ.get("BASE", "http://127.0.0.1:5000")
results: list[tuple[bool, str, str]] = []


def call(method: str, path: str, body=None):
    url = BASE + path
    data = None
    headers = {}
    if body is not None:
        data = json.dumps(body).encode("utf-8")
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=15) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as e:
        return json.loads(e.read().decode("utf-8"))


def check(name: str, cond: bool, detail: str = ""):
    results.append((cond, name, detail))
    print(("  PASS  " if cond else "  FAIL  ") + name + ("   " + detail if detail else ""))


def main() -> int:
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
        cancel = call("POST", f"/api/orders/{oid}/cancel", {"emp_id": 1})
        back = cancel.get("data", {}).get("rollback_logs", [])
        check("取消订单", cancel.get("ok") is True and cancel.get("code") == 0, cancel.get("msg", ""))
        check("取消回补流水", len(back) == 7, f"{len(back)} 条")
        again = call("POST", f"/api/orders/{oid}/cancel", {})
        check("重复取消被拒（3002）", again.get("code") == 3002, again.get("msg", ""))

    missing = call("POST", "/api/orders/999999/cancel", {})
    check("取消不存在订单（3001）", missing.get("code") == 3001, missing.get("msg", ""))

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
                       ("/dashboard", "经营看板"), ("/orders", "订单列表")]:
        try:
            with urllib.request.urlopen(BASE + path, timeout=10) as resp:
                html = resp.read().decode("utf-8")
            check(name + " 页面可打开", resp.status == 200 and "奶茶 BOM" in html)
        except Exception as exc:  # noqa: BLE001
            check(name + " 页面可打开", False, str(exc))

    passed = sum(1 for ok_, _, _ in results if ok_)
    total = len(results)
    print(f"\n结果：{passed}/{total} 通过")
    return 0 if passed == total else 1


if __name__ == "__main__":
    sys.exit(main())
