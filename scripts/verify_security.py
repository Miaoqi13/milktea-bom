"""权限控制验收脚本（答辩补充）。

前提：已用 root 执行 `sql/09_security.sql`，存在三个演示账号：
  mt_readonly / mt_cashier / mt_manager

用三个账号分别连库，验证“该允许的能过、该拒绝的被 MySQL 拦住”：
  mt_readonly  只能查视图，查基表 orders → ERROR 1142
  mt_cashier   能看会员非敏感列；查 phone → ERROR 1143；能 EXECUTE sp_delete_order；
               直接 DELETE orders → ERROR 1142（只能走存储过程）
  mt_manager   有库级全部权限 + WITH GRANT OPTION

用法（先启动 MySQL；默认端口 3306，演示实例 3307 时设环境变量）：
    MILKTEA_DB_PORT=3307 python scripts/verify_security.py
"""

from __future__ import annotations

import os
import sys

import pymysql

HOST = os.environ.get("MILKTEA_DB_HOST", "127.0.0.1")
PORT = int(os.environ.get("MILKTEA_DB_PORT", "3306"))
DB = os.environ.get("MILKTEA_DB_NAME", "milktea")

ACCOUNTS = {
    "mt_readonly": os.environ.get("MT_READONLY_PASSWORD", "Mt_Read_2026"),
    "mt_cashier": os.environ.get("MT_CASHIER_PASSWORD", "Mt_Cash_2026"),
    "mt_manager": os.environ.get("MT_MANAGER_PASSWORD", "Mt_Man_2026"),
}

results: list[tuple[bool, str, str]] = []


def check(name: str, cond: bool, detail: str = "") -> None:
    results.append((cond, name, detail))
    print(("  PASS  " if cond else "  FAIL  ") + name + ("   " + detail if detail else ""))


def connect(user: str):
    return pymysql.connect(
        host=HOST, port=PORT, user=user, password=ACCOUNTS[user],
        database=DB, charset="utf8mb4", autocommit=True, connect_timeout=5,
    )


def expect_error(fn, expected_errno: int):
    try:
        fn()
    except pymysql.MySQLError as e:
        errno = e.args[0] if e.args else None
        return errno == expected_errno, f"error {errno}: {e.args[1] if len(e.args) > 1 else e}"
    return False, "预期报错，但执行成功了"


def main() -> int:
    print(f"目标：{HOST}:{PORT}/{DB}\n")

    try:
        ro = connect("mt_readonly")
        cash = connect("mt_cashier")
        mgr = connect("mt_manager")
    except Exception as exc:  # noqa: BLE001
        print(f"账号连接失败：{exc}")
        print("请先用 root 执行 sql/09_security.sql 创建三个演示账号。")
        return 1

    print("== 1. mt_readonly 只读分析账号 ==")
    with ro.cursor() as cur:
        cur.execute("SELECT COUNT(*) FROM milktea.v_daily_sales")
        cnt = cur.fetchone()[0]
        check("允许查询报表视图 v_daily_sales", cnt is not None, f"{cnt} 行")

        ok, detail = expect_error(lambda: _exec(ro, "SELECT COUNT(*) FROM milktea.orders"), 1142)
        check("拒绝直接查基表 orders（1142）", ok, detail)

        ok, detail = expect_error(
            lambda: _exec(ro, "DELETE FROM milktea.orders WHERE order_id = 999999"), 1142)
        check("拒绝删除 orders（1142）", ok, detail)
    ro.close()

    print("\n== 2. mt_cashier 收银账号 ==")
    with cash.cursor() as cur:
        cur.execute("SELECT member_no, nickname FROM milktea.member LIMIT 1")
        row = cur.fetchone()
        check("允许查询会员非敏感列", row is not None, str(row))

        ok, detail = expect_error(
            lambda: _exec(cash, "SELECT phone FROM milktea.member LIMIT 1"), 1143)
        check("拒绝查询会员手机号 phone（1143 列级权限）", ok, detail)

        cur.execute("CALL milktea.sp_delete_order(999999, @d_code, @d_msg)")
        while cur.nextset():
            pass
        cur.execute("SELECT @d_code AS code, @d_msg AS msg")
        out = cur.fetchone()
        check("允许 EXECUTE sp_delete_order（走过程，无直接 DELETE 权限）",
              out is not None and int(out[0]) == 3001, f"code={out[0] if out else '?'} {out[1] if out else ''}")

        ok, detail = expect_error(
            lambda: _exec(cash, "DELETE FROM milktea.orders WHERE order_id = 999999"), 1142)
        check("拒绝直接 DELETE orders（1142）", ok, detail)
    cash.close()

    print("\n== 3. mt_manager 店长账号 ==")
    with mgr.cursor() as cur:
        cur.execute("SELECT COUNT(*) FROM milktea.orders")
        cnt = cur.fetchone()[0]
        check("允许查询 orders", cnt is not None, f"{cnt} 单")
        cur.execute("SHOW GRANTS")
        grants = "\n".join(r[0] for r in cur.fetchall())
        check("拥有 milktea.* 全部权限 + WITH GRANT OPTION",
              "ALL PRIVILEGES ON `milktea`.*" in grants and "WITH GRANT OPTION" in grants)
    mgr.close()

    passed = sum(1 for ok, _, _ in results if ok)
    total = len(results)
    print(f"\n结果：{passed}/{total} 通过")
    return 0 if passed == total else 1


def _exec(conn, sql: str):
    with conn.cursor() as cur:
        cur.execute(sql)


if __name__ == "__main__":
    sys.exit(main())