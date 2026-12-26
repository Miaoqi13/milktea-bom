"""系统管理后端：备份/恢复 + 权限验收（供 /system 页面调用）。

备份恢复：
  - 使用 mysqldump 逻辑备份（表、视图、函数、过程、触发器、事件）
  - 恢复验证在临时库 milktea_restore_demo 中进行，完成后删除，不碰正式库
  - 真正恢复到 milktea 需前端二次确认

权限验收：
  - 用 mt_readonly / mt_cashier / mt_manager 三个账号实际登录，验证允许与拒绝
"""

from __future__ import annotations

import os
import re
import shutil
import subprocess
from datetime import datetime
from pathlib import Path

import pymysql

ROOT = Path(__file__).resolve().parent.parent
BACKUP_DIR = Path(os.environ.get("BACKUP_DIR", str(ROOT / "backup")))
TEMP_DB = "milktea_restore_demo"

ACCOUNT_DEFS = [
    {
        "user": "mt_readonly",
        "role": "只读分析账号",
        "scope": "仅 6 个报表视图 SELECT；基表、删除均无权",
        "env": "MT_READONLY_PASSWORD",
        "default": "Mt_Read_2026",
    },
    {
        "user": "mt_cashier",
        "role": "收银账号",
        "scope": "EXECUTE 下单/取消/删除过程；会员非敏感列 SELECT；查 phone 报 1143",
        "env": "MT_CASHIER_PASSWORD",
        "default": "Mt_Cash_2026",
    },
    {
        "user": "mt_manager",
        "role": "店长账号",
        "scope": "milktea.* 全部权限 + WITH GRANT OPTION",
        "env": "MT_MANAGER_PASSWORD",
        "default": "Mt_Man_2026",
    },
]

STAT_KEYS = [
    ("表", "tables"),
    ("视图", "views"),
    ("例程(函数+过程)", "routines"),
    ("触发器", "triggers"),
    ("事件", "events"),
    ("orders", "orders"),
    ("order_item", "order_item"),
    ("store_stock", "store_stock"),
    ("stock_log", "stock_log"),
    ("daily_settle", "daily_settle"),
]


def _db():
    return (
        os.environ.get("MILKTEA_DB_HOST", "127.0.0.1"),
        os.environ.get("MILKTEA_DB_PORT", "3306"),
        os.environ.get("MILKTEA_DB_NAME", "milktea"),
    )


def find_tool(name: str) -> str:
    exe = name + (".exe" if os.name == "nt" else "")
    candidates = []
    bin_env = os.environ.get("MILKTEA_MYSQL_BIN", "").strip()
    if bin_env:
        candidates.append(Path(bin_env) / exe)
    found = shutil.which(name)
    if found:
        candidates.append(Path(found))
    for ver in ("8.0", "8.4", "8.3"):
        candidates.append(Path(f"C:/Program Files/MySQL/MySQL Server {ver}/bin") / exe)
    candidates.append(Path("/usr/bin") / name)
    candidates.append(Path("/usr/local/mysql/bin") / name)
    for p in candidates:
        if p and p.exists():
            return str(p)
    raise RuntimeError(f"找不到 {name}，请设置 MILKTEA_MYSQL_BIN 指向 MySQL bin 目录")


def _env_for(password: str) -> dict:
    env = os.environ.copy()
    if password:
        env["MYSQL_PWD"] = password
    else:
        env.pop("MYSQL_PWD", None)
    return env


def _base_args(host: str, port: str, user: str) -> list[str]:
    return ["--protocol=TCP", f"--host={host}", f"--port={port}", f"--user={user}"]


def _try_login(host: str, port: str, user: str, password: str) -> bool:
    try:
        cmd = [find_tool("mysql"), *_base_args(host, port, user), "--batch", "--skip-column-names",
               "--execute", "SELECT 1"]
        p = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                           env=_env_for(password), timeout=10)
        return p.returncode == 0
    except Exception:  # noqa: BLE001
        return False


def admin_credentials() -> tuple[str, str]:
    """找可用于备份/临时库恢复的管理账号：显式环境变量 → root → 当前应用账号。"""
    host, port, _ = _db()
    app_user = os.environ.get("MILKTEA_DB_USER", "root")
    app_pwd = os.environ.get("MILKTEA_DB_PASSWORD", "")
    candidates: list[tuple[str, str]] = []
    if "MILKTEA_BACKUP_USER" in os.environ:
        candidates.append((os.environ["MILKTEA_BACKUP_USER"], os.environ.get("MILKTEA_BACKUP_PASSWORD", "")))
    if app_user != "root":
        candidates.append(("root", app_pwd))
        candidates.append(("root", ""))
    candidates.append((app_user, app_pwd))
    seen = set()
    for user, pwd in candidates:
        if (user, pwd) in seen:
            continue
        seen.add((user, pwd))
        if _try_login(host, port, user, pwd):
            return user, pwd
    raise RuntimeError("找不到有权限执行备份/恢复的 MySQL 账号（可设置 MILKTEA_BACKUP_USER / MILKTEA_BACKUP_PASSWORD）")


def _run_sql(sql: str, user: str, pwd: str, db: str | None = None, *, stdin=None) -> str:
    host, port, _ = _db()
    cmd = [find_tool("mysql"), *_base_args(host, port, user), "--default-character-set=utf8mb4"]
    if db:
        cmd.append(db)
    if sql:
        cmd.extend(["--batch", "--raw", "--execute", sql])
    p = subprocess.run(cmd, stdin=stdin, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                       env=_env_for(pwd), timeout=120)
    if p.returncode != 0:
        raise RuntimeError(p.stderr.decode("utf-8", errors="replace").strip() or "MySQL 执行失败")
    return p.stdout.decode("utf-8", errors="replace")


def _backup_path(name: str) -> Path:
    if not re.fullmatch(r"[A-Za-z0-9_.\-]+\.sql", name or ""):
        raise ValueError("备份文件名不合法")
    base = BACKUP_DIR.resolve()
    path = (BACKUP_DIR / name).resolve()
    if path.parent != base or not path.exists():
        raise ValueError("备份文件不存在")
    return path


def _file_info(path: Path) -> dict:
    st = path.stat()
    return {
        "file": path.name,
        "size_kb": round(st.st_size / 1024, 1),
        "modified_at": datetime.fromtimestamp(st.st_mtime).strftime("%Y-%m-%d %H:%M:%S"),
    }


def list_backups() -> list[dict]:
    if not BACKUP_DIR.exists():
        return []
    files = [p for p in BACKUP_DIR.glob("*.sql") if p.is_file()]
    files.sort(key=lambda p: p.stat().st_mtime, reverse=True)
    return [_file_info(p) for p in files]


def create_backup(table: str | None = None) -> dict:
    BACKUP_DIR.mkdir(parents=True, exist_ok=True)
    host, port, dbname = _db()
    user, pwd = admin_credentials()
    ts = datetime.now().strftime("%Y%m%d_%H%M%S")
    if table:
        if not re.fullmatch(r"[A-Za-z0-9_]+", table):
            raise ValueError("表名只能是字母、数字、下划线")
        out = BACKUP_DIR / f"{table}_{ts}.sql"
        cmd = [find_tool("mysqldump"), *_base_args(host, port, user), "--single-transaction",
               "--set-gtid-purged=OFF", "--default-character-set=utf8mb4", dbname, table]
    else:
        out = BACKUP_DIR / f"full_{dbname}_{ts}.sql"
        cmd = [find_tool("mysqldump"), *_base_args(host, port, user), "--single-transaction",
               "--set-gtid-purged=OFF", "--routines", "--triggers", "--events",
               "--default-character-set=utf8mb4", dbname]
    with out.open("wb") as fh:
        p = subprocess.run(cmd, stdout=fh, stderr=subprocess.PIPE, env=_env_for(pwd), timeout=120)
    if p.returncode != 0:
        try:
            out.unlink()
        except OSError:
            pass
        raise RuntimeError(p.stderr.decode("utf-8", errors="replace").strip() or "mysqldump 备份失败")
    info = _file_info(out)
    info.update({"ok": True, "type": "单表备份" if table else "全库备份"})
    return info


def _db_stats(dbname: str, user: str, pwd: str) -> dict:
    sql = (
        "SELECT "
        "(SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='%s' AND table_type='BASE TABLE'), "
        "(SELECT COUNT(*) FROM information_schema.views WHERE table_schema='%s'), "
        "(SELECT COUNT(*) FROM information_schema.routines WHERE routine_schema='%s'), "
        "(SELECT COUNT(*) FROM information_schema.triggers WHERE trigger_schema='%s'), "
        "(SELECT COUNT(*) FROM information_schema.events WHERE event_schema='%s'), "
        "(SELECT COUNT(*) FROM `%s`.orders), "
        "(SELECT COUNT(*) FROM `%s`.order_item), "
        "(SELECT COUNT(*) FROM `%s`.store_stock), "
        "(SELECT COUNT(*) FROM `%s`.stock_log), "
        "(SELECT COUNT(*) FROM `%s`.daily_settle);"
    ) % ((dbname,) * 5 + (dbname,) * 5)
    out = _run_sql(sql, user, pwd, db=dbname).strip().splitlines()
    if len(out) < 2:
        raise RuntimeError(f"读取 {dbname} 统计失败")
    vals = [int(v) for v in out[-1].split("\t")]
    return {key: val for (_, key), val in zip(STAT_KEYS, vals)}


def verify_backup(name: str) -> dict:
    """把备份恢复到临时库，逐项对账后删除临时库（安全，不动正式库）。"""
    path = _backup_path(name)
    host, port, dbname = _db()
    user, pwd = admin_credentials()
    src = _db_stats(dbname, user, pwd)
    _run_sql(f"DROP DATABASE IF EXISTS `{TEMP_DB}`; CREATE DATABASE `{TEMP_DB}` "
             f"DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;", user, pwd)
    try:
        with path.open("rb") as fh:
            _run_sql("", user, pwd, db=TEMP_DB, stdin=fh)
        dst = _db_stats(TEMP_DB, user, pwd)
    finally:
        try:
            _run_sql(f"DROP DATABASE IF EXISTS `{TEMP_DB}`;", user, pwd)
        except Exception:  # noqa: BLE001
            pass
    items = []
    all_ok = True
    for label, key in STAT_KEYS:
        ok = src[key] == dst[key]
        all_ok = all_ok and ok
        items.append({"label": label, "source": src[key], "restored": dst[key], "pass": ok})
    info = _file_info(path)
    return {
        "ok": all_ok,
        "file": info["file"],
        "size_kb": info["size_kb"],
        "items": items,
        "summary": f"临时库 {TEMP_DB} 恢复对账完成并已清理，未改动正式库 {dbname}",
        "checked_at": datetime.now().strftime("%Y-%m-%d %H:%M:%S"),
    }


def restore_backup(name: str) -> dict:
    """把备份恢复到正式库 milktea（危险操作，前端需二次确认）。"""
    path = _backup_path(name)
    host, port, dbname = _db()
    user, pwd = admin_credentials()
    with path.open("rb") as fh:
        _run_sql("", user, pwd, db=dbname, stdin=fh)
    # 恢复时 mysqldump 会 DROP/CREATE 过程，过程级 EXECUTE 授权会随之失效；
    # 这里重新执行 09_security.sql 重建三个演示账号与授权，保证恢复后权限验收仍通过。
    security_sql = ROOT / "sql" / "09_security.sql"
    if security_sql.exists():
        with security_sql.open("rb") as fh:
            _run_sql("", user, pwd, stdin=fh)
    stats = _db_stats(dbname, user, pwd)
    info = _file_info(path)
    return {
        "ok": True,
        "file": info["file"],
        "message": f"已用备份恢复到正式库 {dbname}",
        "orders": stats["orders"],
        "restored_at": datetime.now().strftime("%Y-%m-%d %H:%M:%S"),
    }


# ---------------------------------------------------------------------------
# 权限控制验收
# ---------------------------------------------------------------------------
def _pw(acc: dict) -> str:
    return os.environ.get(acc["env"], acc["default"])


def _connect_account(acc: dict):
    host, port, dbname = _db()
    return pymysql.connect(
        host=host, port=int(port), user=acc["user"], password=_pw(acc),
        database=dbname, charset="utf8mb4", autocommit=True, connect_timeout=5,
    )


def authenticate(username: str, password: str) -> bool:
    """用真实 MySQL 账号验证登录：能连上 milktea 库即账号密码正确。"""
    if username not in {a["user"] for a in ACCOUNT_DEFS}:
        return False
    host, port, dbname = _db()
    try:
        conn = pymysql.connect(
            host=host, port=int(port), user=username, password=password,
            database=dbname, charset="utf8mb4", connect_timeout=5,
        )
        conn.close()
        return True
    except pymysql.MySQLError:
        return False


def _expect_error(fn, expected_errno: int):
    try:
        fn()
    except pymysql.MySQLError as e:
        errno = e.args[0] if e.args else None
        msg = e.args[1] if len(e.args) > 1 else str(e)
        return errno == expected_errno, f"ERROR {errno}：{msg}"
    return False, "预期被拒绝，但执行成功了"


def _exec(conn, sql: str):
    with conn.cursor() as cur:
        cur.execute(sql)


def security_check() -> dict:
    results: list[dict] = []
    account_status = {}

    def add(name: str, passed: bool, detail: str = ""):
        results.append({"name": name, "pass": bool(passed), "detail": detail})

    conns = {}
    for acc in ACCOUNT_DEFS:
        try:
            conns[acc["user"]] = _connect_account(acc)
            account_status[acc["user"]] = "connected"
        except Exception as exc:  # noqa: BLE001
            account_status[acc["user"]] = "failed"
            add(f"{acc['user']} 登录", False, str(exc))

    ro = conns.get("mt_readonly")
    if ro:
        with ro.cursor() as cur:
            cur.execute("SELECT COUNT(*) FROM milktea.v_daily_sales")
            cnt = cur.fetchone()[0]
            add("mt_readonly 允许查报表视图 v_daily_sales", cnt is not None, f"{cnt} 行")
        ok, detail = _expect_error(lambda: _exec(ro, "SELECT COUNT(*) FROM milktea.orders"), 1142)
        add("mt_readonly 拒绝查基表 orders（1142）", ok, detail)
        ok, detail = _expect_error(
            lambda: _exec(ro, "DELETE FROM milktea.orders WHERE order_id = 999999"), 1142)
        add("mt_readonly 拒绝删除 orders（1142）", ok, detail)
        ro.close()

    cash = conns.get("mt_cashier")
    if cash:
        with cash.cursor() as cur:
            cur.execute("SELECT member_no, nickname FROM milktea.member LIMIT 1")
            row = cur.fetchone()
            add("mt_cashier 允许查会员非敏感列", row is not None, str(row))
        ok, detail = _expect_error(
            lambda: _exec(cash, "SELECT phone FROM milktea.member LIMIT 1"), 1143)
        add("mt_cashier 拒绝查会员手机号 phone（1143 列级权限）", ok, detail)
        with cash.cursor() as cur:
            cur.execute("CALL milktea.sp_delete_order(999999, @d_code, @d_msg)")
            while cur.nextset():
                pass
            cur.execute("SELECT @d_code AS code, @d_msg AS msg")
            out = cur.fetchone()
            add("mt_cashier 允许 EXECUTE sp_delete_order（只能走过程）",
                out is not None and int(out[0]) == 3001,
                f"code={out[0] if out else '?'} {out[1] if out else ''}")
        ok, detail = _expect_error(
            lambda: _exec(cash, "DELETE FROM milktea.orders WHERE order_id = 999999"), 1142)
        add("mt_cashier 拒绝直接 DELETE orders（1142）", ok, detail)
        cash.close()

    mgr = conns.get("mt_manager")
    if mgr:
        with mgr.cursor() as cur:
            cur.execute("SELECT COUNT(*) FROM milktea.orders")
            cnt = cur.fetchone()[0]
            add("mt_manager 允许查 orders", cnt is not None, f"{cnt} 单")
            cur.execute("SHOW GRANTS")
            grants = "\n".join(r[0] for r in cur.fetchall())
            add("mt_manager 拥有库级全部权限 + WITH GRANT OPTION",
                "ALL PRIVILEGES ON `milktea`.*" in grants and "WITH GRANT OPTION" in grants)
        mgr.close()

    passed = sum(1 for r in results if r["pass"])
    total = len(results)
    accounts = [
        {"user": a["user"], "role": a["role"], "scope": a["scope"],
         "connected": account_status.get(a["user"]) == "connected"}
        for a in ACCOUNT_DEFS
    ]
    return {
        "ok": passed == total and total > 0,
        "passed": passed,
        "total": total,
        "results": results,
        "accounts": accounts,
        "checked_at": datetime.now().strftime("%Y-%m-%d %H:%M:%S"),
    }