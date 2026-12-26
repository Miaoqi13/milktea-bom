"""奶茶 BOM 门店系统 · 后端应用（成员 D）

覆盖交接文档里的 6 个接口（4.2 节表 10）与 4 个页面（4.3 节表 11）：

  POST /api/orders                      -> CALL sp_place_order
  POST /api/orders/<id>/cancel          -> CALL sp_cancel_order
  DELETE /api/orders/<id>               -> CALL sp_delete_order（仅已取消订单）
  GET  /api/orders                      -> orders + order_item
  GET  /api/stores/<id>/stock           -> store_stock + stock_warn + v_store_stock_warn
  GET  /api/stores/<id>/dashboard       -> v_daily_sales + v_hot_product + v_product_cost
  GET  /api/stores/<id>/restock         -> CALL sp_restock_suggest

页面：/ 收银台、/stock 库存看板、/dashboard 经营看板、/orders 订单列表。

启动（密码走环境变量，不写进代码）：
  export MILKTEA_DB_HOST=127.0.0.1 MILKTEA_DB_PORT=3306
  export MILKTEA_DB_USER=root MILKTEA_DB_PASSWORD=****** MILKTEA_DB_NAME=milktea
  python app/app.py
"""

from __future__ import annotations

import json
import os
import re
import sys
import traceback
from datetime import date, datetime, timedelta
from decimal import Decimal

# 兼容性修复：部分 Windows 机器上 Python 与 markupsafe 自带的 C 加速模块（_speedups）
# 对不上，渲染页面时会在模板转义处抛出
#   “<built-in function _escape_inner> returned NULL without setting an exception”
# 结果页面只剩一行 JSON（code 9001）。这里把转义内核换成纯 Python 实现，绕开该二进制模块。
# 必须在 import flask（内部 import jinja2 -> markupsafe）之前执行。
import markupsafe as _markupsafe

try:
    from markupsafe._native import _escape_inner as _pure_escape_inner

    _markupsafe._escape_inner = _pure_escape_inner
except Exception:  # pragma: no cover - 拿不到纯 Python 实现时保持原样
    pass

from flask import Flask, jsonify, render_template, request, session, redirect, url_for  # noqa: E402
from werkzeug.exceptions import HTTPException
from werkzeug.security import check_password_hash  # noqa: E402

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import db  # noqa: E402
import system_ops  # noqa: E402

APP_PORT = int(os.environ.get("APP_PORT", "5000"))
APP_HOST = os.environ.get("APP_HOST", "127.0.0.1")

app = Flask(__name__)
app.secret_key = os.environ.get("MILKTEA_SECRET_KEY", "milktea-bom-demo-secret")
app.json.ensure_ascii = False
app.json.sort_keys = False


def _json_default(value):
    """把 DATETIME / DATE / DECIMAL 序列化成前端好读的格式。"""
    if isinstance(value, datetime):
        return value.strftime("%Y-%m-%d %H:%M:%S")
    if isinstance(value, date):
        return value.isoformat()
    if isinstance(value, Decimal):
        return float(value)
    if isinstance(value, timedelta):
        return str(value)
    return str(value)


app.json.default = _json_default

ORDER_STATUS = {0: "待支付", 1: "制作中", 2: "已完成", 3: "已取消"}
ORDER_TYPE = {1: "堂食", 2: "外带", 3: "外卖"}
PAY_METHOD = {1: "微信", 2: "支付宝", 3: "现金", 4: "会员余额"}
# 会员支付密码策略：恰好 8 位，且同时含大写、小写、数字、特殊字符
PAY_PASSWORD_RE = re.compile(r"^(?=.*[a-z])(?=.*[A-Z])(?=.*\d)(?=.*[!@#$%&*]).{8}$")

# 三个演示账号对应三种角色，页面权限由登录账号决定（同时由数据库账号密码真实验证）
ROLE_DEFS = {
    "mt_readonly": {
        "label": "只读分析",
        "home": "/dashboard",
        "can_cashier": False,
        "can_dashboard": True,
        "can_system": False,
        "can_modify": False,
        "pages": ["stock", "dashboard", "orders"],
    },
    "mt_cashier": {
        "label": "收银员",
        "home": "/",
        "can_cashier": True,
        "can_dashboard": False,
        "can_system": False,
        "can_modify": True,
        "pages": ["cashier", "stock", "orders"],
    },
    "mt_manager": {
        "label": "店长",
        "home": "/",
        "can_cashier": True,
        "can_dashboard": True,
        "can_system": True,
        "can_modify": True,
        "pages": ["cashier", "stock", "dashboard", "orders", "system"],
    },
}


def _login_accounts():
    return [
        {
            "user": "mt_readonly",
            "password": os.environ.get("MT_READONLY_PASSWORD", "Mt_Read_2026"),
            "role": "只读分析",
            "desc": "查看库存、经营看板和订单；不能收银、修改或管理",
        },
        {
            "user": "mt_cashier",
            "password": os.environ.get("MT_CASHIER_PASSWORD", "Mt_Cash_2026"),
            "role": "收银员",
            "desc": "收银下单、取消/删除订单；可以查看库存看板",
        },
        {
            "user": "mt_manager",
            "password": os.environ.get("MT_MANAGER_PASSWORD", "Mt_Man_2026"),
            "role": "店长",
            "desc": "全部页面权限，包含经营看板和系统管理（备份/恢复）",
        },
    ]


# ---------------------------------------------------------------------------
# 通用工具
# ---------------------------------------------------------------------------
class BadRequest(Exception):
    pass


def _int(value, field: str, default=None):
    if value is None or value == "":
        if default is not None:
            return default
        raise BadRequest(f"缺少参数：{field}")
    try:
        return int(value)
    except (TypeError, ValueError):
        raise BadRequest(f"参数 {field} 必须是整数")


def _opt_int(value):
    if value is None or value == "":
        return None
    try:
        return int(value)
    except (TypeError, ValueError):
        raise BadRequest("整数参数格式不正确")


def ok(data=None, **extra):
    payload = {"ok": True}
    if data is not None:
        payload["data"] = data
    payload.update(extra)
    return jsonify(payload)


def fail(msg: str, code: int = 9001, http_status: int = 200, **extra):
    payload = {"ok": False, "code": code, "msg": msg}
    payload.update(extra)
    return jsonify(payload), http_status


@app.errorhandler(BadRequest)
def _on_bad_request(err: BadRequest):
    return fail(str(err), code=1004, http_status=400)


@app.errorhandler(Exception)
def _on_unexpected(err: Exception):
    # 404 / 405 这类 HTTP 异常按原状态码返回，不当作 500
    if isinstance(err, HTTPException):
        return fail(err.description or "请求错误", code=9001, http_status=err.code)
    traceback.print_exc()
    return fail(f"服务端异常：{err}", code=9001, http_status=500)


# ---------------------------------------------------------------------------
# 登录与角色权限
# ---------------------------------------------------------------------------
PUBLIC_ENDPOINTS = {"page_login", "api_login", "favicon", "static"}

PERMISSION_BY_ENDPOINT = {
    "api_health": lambda r: True,
    "api_stores": lambda r: True,
    "api_employees": lambda r: True,
    "api_menu": lambda r: r["can_cashier"],
    "api_member_lookup": lambda r: r["can_cashier"],
    "api_place_order": lambda r: r["can_cashier"],
    "api_cancel_order": lambda r: r["can_cashier"],
    "api_delete_order": lambda r: r["can_cashier"],
    "api_orders": lambda r: True,
    "api_order_detail": lambda r: True,
    "api_stock": lambda r: True,
    "api_restock": lambda r: True,
    "api_dashboard": lambda r: r["can_dashboard"],
    "api_system_backups": lambda r: r["can_system"],
    "api_system_backup": lambda r: r["can_system"],
    "api_system_verify": lambda r: r["can_system"],
    "api_system_restore": lambda r: r["can_system"],
    "api_system_restore_latest": lambda r: r["can_system"],
    "api_system_security_check": lambda r: r["can_system"],
    "api_logout": lambda r: True,
    "api_me": lambda r: True,
    "page_cashier": lambda r: r["can_cashier"],
    "page_stock": lambda r: True,
    "page_dashboard": lambda r: r["can_dashboard"],
    "page_orders": lambda r: True,
    "page_system": lambda r: r["can_system"],
}


@app.before_request
def _auth_guard():
    if request.endpoint in PUBLIC_ENDPOINTS or request.path.startswith("/static/"):
        return None
    if request.endpoint is None:
        return None
    role = ROLE_DEFS.get(session.get("user"))
    if not role:
        if request.path.startswith("/api/"):
            return fail("请先登录", code=401, http_status=401)
        return redirect(url_for("page_login"))
    checker = PERMISSION_BY_ENDPOINT.get(request.endpoint)
    allowed = checker(role) if checker else False
    if not allowed:
        if request.path.startswith("/api/"):
            return fail("当前账号无权执行该操作", code=403, http_status=403)
        return redirect(role["home"])
    return None


@app.context_processor
def _inject_session_info():
    user = session.get("user") or ""
    role = ROLE_DEFS.get(user) or {}
    info = {
        "user": user,
        "role": role.get("label", ""),
        "can_cashier": bool(role.get("can_cashier")),
        "can_dashboard": bool(role.get("can_dashboard")),
        "can_system": bool(role.get("can_system")),
        "can_modify": bool(role.get("can_modify")),
    }
    return {"session_info": info}


@app.get("/favicon.ico")
def favicon():
    return "", 204


# ---------------------------------------------------------------------------
# 登录 / 退出
# ---------------------------------------------------------------------------
@app.get("/login")
def page_login():
    user = session.get("user")
    if user in ROLE_DEFS:
        return redirect(ROLE_DEFS[user]["home"])
    return render_template("login.html", accounts=_login_accounts())


@app.post("/api/login")
def api_login():
    payload = request.get_json(silent=True) or {}
    username = (payload.get("username") or "").strip()
    password = payload.get("password") or ""
    if username not in ROLE_DEFS or not system_ops.authenticate(username, password):
        return fail("账号或密码错误", code=401)
    session.clear()
    session["user"] = username
    role = ROLE_DEFS[username]
    return ok({
        "user": username,
        "role": role["label"],
        "home": role["home"],
    }, msg="登录成功")


@app.post("/api/logout")
def api_logout():
    session.clear()
    return ok(msg="已退出登录")


@app.get("/api/me")
def api_me():
    user = session.get("user")
    role = ROLE_DEFS.get(user)
    if not role:
        return fail("请先登录", code=401, http_status=401)
    return ok({"user": user, "role": role["label"], "home": role["home"]})


# ---------------------------------------------------------------------------
# 基础数据（下拉框、菜单）
# ---------------------------------------------------------------------------
@app.get("/api/health")
def api_health():
    row = db.query_one(
        "SELECT (SELECT COUNT(*) FROM store) AS stores,"
        "       (SELECT COUNT(*) FROM orders) AS orders,"
        "       (SELECT COUNT(*) FROM information_schema.routines"
        "         WHERE routine_schema = DATABASE()) AS routines"
    )
    return ok(row)


@app.get("/api/stores")
def api_stores():
    rows = db.query_all(
        "SELECT store_id, store_code, store_name, city, status"
        "  FROM store ORDER BY store_id"
    )
    return ok(rows)


@app.get("/api/stores/<int:store_id>/employees")
def api_employees(store_id: int):
    rows = db.query_all(
        "SELECT emp_id, emp_no, emp_name, position"
        "  FROM employee WHERE store_id = %s AND status = 1"
        " ORDER BY FIELD(position, '店长', '副店长', '店员', '兼职'), emp_id",
        (store_id,),
    )
    return ok(rows)


@app.get("/api/stores/<int:store_id>/menu")
def api_menu(store_id: int):
    """菜单：必须过滤下架规格 product_spec.status = 0（交接文档 3.5 已知限制）。"""
    rows = db.query_all(
        "SELECT ps.spec_id, ps.product_id, ps.spec_name, ps.size_ml, ps.price,"
        "       p.product_name, p.base_price,"
        "       c.category_id, c.category_name,"
        "       vc.material_cost,"
        "       fn_stock_cups(%s, p.product_id) AS stock_cups"
        "  FROM product_spec ps"
        "  JOIN product p  ON p.product_id = ps.product_id"
        "  JOIN category c ON c.category_id = p.category_id"
        "  LEFT JOIN v_product_cost vc ON vc.spec_id = ps.spec_id"
        " WHERE ps.status = 1 AND p.is_on_sale = 1 AND c.status = 1"
        " ORDER BY c.sort_no, c.category_id, p.product_id, ps.size_ml",
        (store_id,),
    )
    return ok(rows)


@app.get("/api/members/lookup")
def api_member_lookup():
    keyword = (request.args.get("keyword") or "").strip()
    if not keyword:
        raise BadRequest("请输入手机号或会员卡号")
    row = db.query_one(
        "SELECT m.member_id, m.member_no, m.phone, m.nickname, m.level_id,"
        "       m.total_amount, m.points, m.balance,"
        "       m.pay_password_hash IS NOT NULL AS has_pay_password,"
        "       m.status, l.level_name, l.discount"
        "  FROM member m JOIN member_level l ON l.level_id = m.level_id"
        " WHERE m.phone = %s OR m.member_no = %s",
        (keyword, keyword),
    )
    if not row:
        return fail("会员不存在，请核对手机号或卡号", code=1002)
    if row["status"] != 1:
        return fail("该会员已冻结，不能用会员价下单", code=1002)
    return ok(row)


# ---------------------------------------------------------------------------
# 下单 / 取消
# ---------------------------------------------------------------------------
def _order_detail(order_id: int) -> dict:
    order = db.query_one(
        "SELECT o.order_id, o.order_no, o.store_id, s.store_name, o.member_id,"
        "       m.nickname, o.emp_id, e.emp_name, o.order_time, o.order_type,"
        "       o.total_qty, o.total_amount, o.discount_amount, o.pay_method, o.status"
        "  FROM orders o"
        "  JOIN store s ON s.store_id = o.store_id"
        "  LEFT JOIN member m ON m.member_id = o.member_id"
        "  LEFT JOIN employee e ON e.emp_id = o.emp_id"
        " WHERE o.order_id = %s",
        (order_id,),
    )
    if not order:
        return {}
    order["status_text"] = ORDER_STATUS.get(order["status"], str(order["status"]))
    order["order_type_text"] = ORDER_TYPE.get(order["order_type"], "")
    order["pay_method_text"] = PAY_METHOD.get(order["pay_method"], "")
    order["items"] = db.query_all(
        "SELECT oi.item_id, oi.spec_id, p.product_name, ps.spec_name,"
        "       oi.qty, oi.unit_price, oi.amount, oi.sweetness, oi.ice"
        "  FROM order_item oi"
        "  JOIN product_spec ps ON ps.spec_id = oi.spec_id"
        "  JOIN product p ON p.product_id = ps.product_id"
        " WHERE oi.order_id = %s ORDER BY oi.item_id",
        (order_id,),
    )
    return order


def _stock_logs_of_order(order_id: int, change_type: int = 2) -> list:
    return db.query_all(
        "SELECT sl.log_id, sl.material_id, mm.material_name, mm.unit,"
        "       sl.change_qty, sl.before_qty, sl.after_qty"
        "  FROM stock_log sl JOIN material mm ON mm.material_id = sl.material_id"
        " WHERE sl.ref_type = 1 AND sl.ref_id = %s AND sl.change_type = %s"
        " ORDER BY sl.log_id",
        (order_id, change_type),
    )


@app.post("/api/orders")
def api_place_order():
    payload = request.get_json(silent=True) or {}
    store_id = _int(payload.get("store_id"), "store_id")
    member_id = _opt_int(payload.get("member_id"))
    emp_id = _opt_int(payload.get("emp_id"))
    order_type = _int(payload.get("order_type"), "order_type", default=1)
    pay_method = _int(payload.get("pay_method"), "pay_method", default=1)

    items = payload.get("items")
    if not isinstance(items, list) or not items:
        raise BadRequest("购物车不能为空")
    for it in items:
        if not isinstance(it, dict) or "spec_id" not in it or "qty" not in it:
            raise BadRequest("明细格式不正确，需要 spec_id 与 qty")

    # 会员余额支付：支付密码只在服务端校验，数据库里只有加盐哈希。
    # 4001=密码错误/未设置；4002=余额不足（由 sp_place_order 判断并返回）
    if pay_method == 4:
        if not member_id:
            return fail("会员余额支付必须先选择会员", code=4002)
        pay_password = str(payload.get("pay_password") or "").strip()
        if not PAY_PASSWORD_RE.fullmatch(pay_password):
            return fail("支付密码须为 8 位，且包含大小写字母、数字和特殊字符", code=4001)
        pwd_row = db.query_one(
            "SELECT pay_password_hash FROM member WHERE member_id = %s",
            (member_id,),
        )
        if not pwd_row or not pwd_row["pay_password_hash"]:
            return fail("该会员未设置支付密码", code=4001)
        if not check_password_hash(pwd_row["pay_password_hash"], pay_password):
            return fail("支付密码错误", code=4001)

    items_json = json.dumps(items, ensure_ascii=False)

    row = db.call_with_outs(
        "CALL sp_place_order(%s, %s, %s, %s, %s, %s, @o_id, @o_code, @o_msg)",
        (store_id, member_id, emp_id, order_type, pay_method, items_json),
        "SELECT @o_id AS order_id, @o_code AS code, @o_msg AS msg",
    )
    code = int(row["code"] if row else 9001)
    msg = (row or {}).get("msg") or "未知错误"
    order_id = int((row or {}).get("order_id") or 0)

    if code != 0:
        # 失败时 p_order_id 不可用；msg 原样回传中文原因（2001 原料不足等）
        retryable = code in (2002,)
        return fail(msg, code=code, order_id=0, retryable=retryable)

    return ok(
        {
            "order": _order_detail(order_id),
            "stock_logs": _stock_logs_of_order(order_id, 2),
        },
        code=0,
        msg=msg,
        order_id=order_id,
    )


@app.post("/api/orders/<int:order_id>/cancel")
def api_cancel_order(order_id: int):
    payload = request.get_json(silent=True) or {}
    emp_id = _opt_int(payload.get("emp_id"))

    row = db.call_with_outs(
        "CALL sp_cancel_order(%s, %s, @c_code, @c_msg)",
        (order_id, emp_id),
        "SELECT @c_code AS code, @c_msg AS msg",
    )
    code = (row or {}).get("code")
    code = int(code) if code is not None else 9001
    msg = (row or {}).get("msg") or "未知错误"
    if code != 0:
        return fail(msg, code=code, order_id=order_id)

    # 库存回补只由触发器完成，这里只做回查，不自己加库存
    return ok(
        {
            "order": _order_detail(order_id),
            "rollback_logs": _stock_logs_of_order(order_id, 4),
        },
        code=0,
        msg=msg,
    )


@app.delete("/api/orders/<int:order_id>")
def api_delete_order(order_id: int):
    """永久删除已取消订单（CALL sp_delete_order；order_item 由外键级联删除）。"""
    row = db.call_with_outs(
        "CALL sp_delete_order(%s, @d_code, @d_msg)",
        (order_id,),
        "SELECT @d_code AS code, @d_msg AS msg",
    )
    code = row.get("code") if row else 9001
    code = int(code) if code is not None else 9001
    msg = (row or {}).get("msg") or "删除失败"
    if code != 0:
        return fail(msg, code=code, order_id=order_id)
    return ok({"order_id": order_id, "deleted": True}, code=0, msg=msg)


# ---------------------------------------------------------------------------
# 订单查询
# ---------------------------------------------------------------------------
@app.get("/api/orders")
def api_orders():
    store_id = _opt_int(request.args.get("store_id"))
    date = (request.args.get("date") or "").strip()
    status = request.args.get("status")
    status = None if status in (None, "", "all") else _int(status, "status")
    limit = min(_int(request.args.get("limit"), "limit", default=100), 500)

    sql = [
        "SELECT o.order_id, o.order_no, o.order_time, o.store_id, s.store_name,",
        "       o.member_id, m.nickname, o.emp_id, e.emp_name,",
        "       o.order_type, o.pay_method, o.total_qty, o.total_amount,",
        "       o.discount_amount, o.status,",
        "       (SELECT COUNT(*) FROM order_item oi WHERE oi.order_id = o.order_id) AS item_count",
        "  FROM orders o",
        "  JOIN store s ON s.store_id = o.store_id",
        "  LEFT JOIN member m ON m.member_id = o.member_id",
        "  LEFT JOIN employee e ON e.emp_id = o.emp_id",
        " WHERE 1 = 1",
    ]
    args: list = []
    if store_id:
        sql.append(" AND o.store_id = %s")
        args.append(store_id)
    if date:
        sql.append(" AND o.order_time >= %s AND o.order_time < DATE_ADD(%s, INTERVAL 1 DAY)")
        args.extend([date, date])
    if status is not None:
        sql.append(" AND o.status = %s")
        args.append(status)
    sql.append(" ORDER BY o.order_time DESC, o.order_id DESC LIMIT %s")
    args.append(limit)

    rows = db.query_all("".join(sql), tuple(args))
    for r in rows:
        r["status_text"] = ORDER_STATUS.get(r["status"], str(r["status"]))
        r["order_type_text"] = ORDER_TYPE.get(r["order_type"], "")
        r["pay_method_text"] = PAY_METHOD.get(r["pay_method"], "")
    return ok(rows)


@app.get("/api/orders/<int:order_id>")
def api_order_detail(order_id: int):
    order = _order_detail(order_id)
    if not order:
        return fail("订单不存在", code=3001)
    order["stock_logs"] = _stock_logs_of_order(order_id, 2)
    order["rollback_logs"] = _stock_logs_of_order(order_id, 4)
    return ok(order)


# ---------------------------------------------------------------------------
# 库存看板
# ---------------------------------------------------------------------------
@app.get("/api/stores/<int:store_id>/stock")
def api_stock(store_id: int):
    rows = db.query_all(
        "SELECT v.material_id, v.material_name, v.unit, v.qty, v.safety_qty,"
        "       v.gap_qty, v.stock_status,"
        "       w.status AS warn_status, w.warn_level, w.first_warn_at,"
        "       w.last_warn_at, w.resolved_at"
        "  FROM v_store_stock_warn v"
        "  LEFT JOIN stock_warn w"
        "    ON w.store_id = v.store_id AND w.material_id = v.material_id"
        " WHERE v.store_id = %s"
        " ORDER BY FIELD(v.stock_status, '缺货', '预警', '正常'), v.gap_qty DESC, v.material_id",
        (store_id,),
    )
    summary = db.query_one(
        "SELECT COUNT(*) AS total,"
        "       SUM(CASE WHEN stock_status = '缺货' THEN 1 ELSE 0 END) AS out_of_stock,"
        "       SUM(CASE WHEN stock_status = '预警' THEN 1 ELSE 0 END) AS warning,"
        "       SUM(CASE WHEN stock_status = '正常' THEN 1 ELSE 0 END) AS normal"
        "  FROM v_store_stock_warn WHERE store_id = %s",
        (store_id,),
    )
    return ok({"rows": rows, "summary": summary})


@app.get("/api/stores/<int:store_id>/restock")
def api_restock(store_id: int):
    rows = db.call_resultset("CALL sp_restock_suggest()")
    rows = [r for r in rows if r["store_id"] == store_id and float(r["suggest_qty"]) > 0]
    return ok(rows)


# ---------------------------------------------------------------------------
# 经营看板
# ---------------------------------------------------------------------------
@app.get("/api/stores/<int:store_id>/dashboard")
def api_dashboard(store_id: int):
    dates = [
        r["settle_date"].isoformat()
        for r in db.query_all(
            "SELECT settle_date FROM v_daily_sales WHERE store_id = %s"
            " ORDER BY settle_date DESC LIMIT 60",
            (store_id,),
        )
    ]
    date = (request.args.get("date") or "").strip() or (dates[0] if dates else None)
    if not date:
        return ok({"dates": [], "kpi": None, "trend": [], "hot": [], "cost": []})

    kpi = db.query_one(
        "SELECT store_id, store_name, settle_date, order_count, cup_count,"
        "       revenue, material_cost, gross_profit"
        "  FROM v_daily_sales WHERE store_id = %s AND settle_date = %s",
        (store_id, date),
    )
    if kpi:
        kpi["settle_date"] = kpi["settle_date"].isoformat()
        oc = kpi["order_count"] or 0
        rev = float(kpi["revenue"] or 0)
        cost = float(kpi["material_cost"] or 0)
        kpi["avg_ticket"] = round(rev / oc, 2) if oc else 0.0
        kpi["cost_rate"] = round(cost / rev * 100, 2) if rev else 0.0

    trend = db.query_all(
        "SELECT settle_date, order_count, cup_count, revenue, gross_profit"
        "  FROM v_daily_sales WHERE store_id = %s"
        " ORDER BY settle_date DESC LIMIT 7",
        (store_id,),
    )
    for t in trend:
        t["settle_date"] = t["settle_date"].isoformat()
    trend.reverse()

    hot = db.query_all(
        "SELECT product_id, product_name, category_name, sold_qty, sales_amount"
        "  FROM v_hot_product ORDER BY sold_qty DESC, sales_amount DESC LIMIT 5"
    )
    cost_rows = db.query_all(
        "SELECT product_name, spec_name, material_cost, price,"
        "       ROUND((price - material_cost) / NULLIF(price, 0) * 100, 2) AS margin_rate"
        "  FROM v_product_cost ORDER BY material_cost DESC LIMIT 8"
    )
    return ok(
        {
            "dates": dates,
            "date": date,
            "kpi": kpi,
            "trend": trend,
            "hot": hot,
            "cost": cost_rows,
        }
    )


# ---------------------------------------------------------------------------
# 系统管理：备份恢复 / 权限控制
# ---------------------------------------------------------------------------
@app.get("/api/system/backups")
def api_system_backups():
    return ok({"backups": system_ops.list_backups(), "backup_dir": str(system_ops.BACKUP_DIR)})


@app.post("/api/system/backup")
def api_system_backup():
    payload = request.get_json(silent=True) or {}
    table = (payload.get("table") or "").strip() or None
    try:
        info = system_ops.create_backup(table=table)
    except Exception as exc:  # noqa: BLE001
        return fail(f"备份失败：{exc}", code=9001)
    return ok(info, msg=f"备份完成：{info['file']}（{info['size_kb']} KB）")


@app.post("/api/system/verify")
def api_system_verify():
    payload = request.get_json(silent=True) or {}
    name = (payload.get("file") or "").strip()
    if not name:
        raise BadRequest("缺少备份文件名")
    try:
        result = system_ops.verify_backup(name)
    except Exception as exc:  # noqa: BLE001
        return fail(f"恢复验证失败：{exc}", code=9001)
    return ok(result)


@app.post("/api/system/restore")
def api_system_restore():
    payload = request.get_json(silent=True) or {}
    name = (payload.get("file") or "").strip()
    if not name:
        raise BadRequest("缺少备份文件名")
    try:
        result = system_ops.restore_backup(name)
    except Exception as exc:  # noqa: BLE001
        return fail(f"恢复失败：{exc}", code=9001)
    return ok(result, msg=result.get("message", "恢复完成"))


@app.post("/api/system/restore-latest")
def api_system_restore_latest():
    try:
        backups = system_ops.list_backups()
        if not backups:
            return fail("还没有备份，请先点击“立即备份”", code=4001)
        result = system_ops.restore_backup(backups[0]["file"])
    except Exception as exc:  # noqa: BLE001
        return fail(f"恢复失败：{exc}", code=9001)
    return ok(result, msg="恢复成功")


@app.get("/api/system/security-check")
def api_system_security_check():
    try:
        result = system_ops.security_check()
    except Exception as exc:  # noqa: BLE001
        return fail(f"权限验收失败：{exc}", code=9001)
    return ok(result)


# ---------------------------------------------------------------------------
# 页面
# ---------------------------------------------------------------------------
@app.get("/")
def page_cashier():
    return render_template("cashier.html", page="cashier")


@app.get("/stock")
def page_stock():
    return render_template("stock.html", page="stock")


@app.get("/dashboard")
def page_dashboard():
    return render_template("dashboard.html", page="dashboard")


@app.get("/orders")
def page_orders():
    return render_template("orders.html", page="orders")


@app.get("/system")
def page_system():
    return render_template("system.html", page="system")


if __name__ == "__main__":
    print(f"奶茶 BOM 门店系统已启动：http://{APP_HOST}:{APP_PORT}")
    app.run(host=APP_HOST, port=APP_PORT, debug=False)
