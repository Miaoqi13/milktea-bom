"""数据库备份与恢复（Windows / Linux 通用，答辩补充）。

对应实验 4.2：
  1. 全库 mysqldump 备份（表 + 视图 + 函数 + 存储过程 + 触发器 + 事件）
  2. 单表备份
  3. 从备份文件恢复
  4. 安全演示 demo：备份 → 恢复到一个临时库 → 逐项核对行数/对象数 → 删掉临时库
     （不碰正在使用的 milktea 演示库）

用法：
    python scripts/backup_restore.py backup                 # 全库备份
    python scripts/backup_restore.py table orders           # 单表备份
    python scripts/backup_restore.py restore <备份文件>      # 恢复到 MILKTEA_DB_NAME
    python scripts/backup_restore.py demo                   # 备份 + 临时库恢复验证

连接参数读环境变量（与 app/db.py 一致）：
    MILKTEA_DB_HOST=127.0.0.1  MILKTEA_DB_PORT=3306
    MILKTEA_DB_USER=root       MILKTEA_DB_PASSWORD=***
    MILKTEA_DB_NAME=milktea    MILKTEA_MYSQL_BIN=可选，MySQL bin 目录
密码只通过子进程环境变量 MYSQL_PWD 传递，不出现在命令行参数里。
"""

from __future__ import annotations

import argparse
import os
import re
import shutil
import subprocess
import sys
from datetime import datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BACKUP_DIR = Path(os.environ.get("BACKUP_DIR", str(ROOT / "backup")))

DB_HOST = os.environ.get("MILKTEA_DB_HOST", "127.0.0.1")
DB_PORT = os.environ.get("MILKTEA_DB_PORT", "3306")
DB_USER = os.environ.get("MILKTEA_DB_USER", "root")
DB_PASSWORD = os.environ.get("MILKTEA_DB_PASSWORD", "")
DB_NAME = os.environ.get("MILKTEA_DB_NAME", "milktea")

TEMP_DB = "milktea_restore_demo"


def find_tool(name: str) -> str:
    """优先 MILKTEA_MYSQL_BIN，其次 PATH，再找常见安装目录。"""
    exe = name + (".exe" if os.name == "nt" else "")
    bin_dir = os.environ.get("MILKTEA_MYSQL_BIN", "").strip()
    candidates = []
    if bin_dir:
        candidates.append(Path(bin_dir) / exe)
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
    raise SystemExit(f"找不到 {name}，请设置环境变量 MILKTEA_MYSQL_BIN 指向 MySQL 的 bin 目录")


def child_env() -> dict:
    env = os.environ.copy()
    if DB_PASSWORD:
        env["MYSQL_PWD"] = DB_PASSWORD
    else:
        env.pop("MYSQL_PWD", None)
    return env


def base_args() -> list[str]:
    return [
        "--protocol=TCP",
        f"--host={DB_HOST}",
        f"--port={DB_PORT}",
        f"--user={DB_USER}",
    ]


def run(cmd: list[str], *, stdin=None, stdout=None) -> None:
    proc = subprocess.run(
        cmd,
        stdin=stdin,
        stdout=stdout,
        stderr=subprocess.PIPE,
        env=child_env(),
    )
    if proc.returncode != 0:
        err = proc.stderr.decode("utf-8", errors="replace") if isinstance(proc.stderr, bytes) else proc.stderr
        raise SystemExit(f"命令失败（exit={proc.returncode}）：{' '.join(cmd[:2])} ...\n{err}")


def mysql_exec(sql: str, db: str | None = None, *, batch: bool = True) -> str:
    cmd = [find_tool("mysql"), *base_args(), "--default-character-set=utf8mb4"]
    if batch:
        cmd.append("--batch")
        cmd.append("--raw")
    if db:
        cmd.append(db)
    cmd.extend(["--execute", sql])
    proc = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=child_env())
    if proc.returncode != 0:
        err = proc.stderr.decode("utf-8", errors="replace")
        raise SystemExit(f"SQL 执行失败：{err}")
    return proc.stdout.decode("utf-8", errors="replace")


def do_backup(table: str | None = None) -> Path:
    BACKUP_DIR.mkdir(parents=True, exist_ok=True)
    ts = datetime.now().strftime("%Y%m%d_%H%M%S")
    if table:
        if not re.fullmatch(r"[A-Za-z0-9_]+", table):
            raise SystemExit("表名只能是字母、数字、下划线")
        out = BACKUP_DIR / f"{table}_{ts}.sql"
        cmd = [find_tool("mysqldump"), *base_args(), "--single-transaction",
               "--set-gtid-purged=OFF", "--default-character-set=utf8mb4", DB_NAME, table]
    else:
        out = BACKUP_DIR / f"full_{DB_NAME}_{ts}.sql"
        cmd = [find_tool("mysqldump"), *base_args(), "--single-transaction",
               "--set-gtid-purged=OFF", "--routines", "--triggers", "--events",
               "--default-character-set=utf8mb4", DB_NAME]
    with out.open("wb") as fh:
        run(cmd, stdout=fh)
    size = out.stat().st_size
    print(f"[备份完成] {out}  ({size / 1024:.1f} KB)")
    return out


def do_restore(path: Path, target_db: str | None = None) -> None:
    if not path.exists():
        raise SystemExit(f"备份文件不存在：{path}")
    db = target_db or DB_NAME
    if not re.fullmatch(r"[A-Za-z0-9_]+", db):
        raise SystemExit("库名只能是字母、数字、下划线")
    with path.open("rb") as fh:
        run(
            [find_tool("mysql"), *base_args(), "--default-character-set=utf8mb4", db],
            stdin=fh,
        )
    print(f"[恢复完成] {path} -> {DB_HOST}:{DB_PORT}/{db}")


def stats(db: str) -> dict:
    sql = (
        "SELECT "
        "(SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='%s' AND table_type='BASE TABLE'), "
        "(SELECT COUNT(*) FROM information_schema.views WHERE table_schema='%s'), "
        "(SELECT COUNT(*) FROM information_schema.routines WHERE routine_schema='%s'), "
        "(SELECT COUNT(*) FROM information_schema.triggers WHERE trigger_schema='%s'), "
        "(SELECT COUNT(*) FROM information_schema.events WHERE event_schema='%s'), "
        "(SELECT COUNT(*) FROM orders), "
        "(SELECT COUNT(*) FROM order_item), "
        "(SELECT COUNT(*) FROM store_stock), "
        "(SELECT COUNT(*) FROM stock_log), "
        "(SELECT COUNT(*) FROM daily_settle);"
    ) % ((db,) * 5)
    out = mysql_exec(sql, db=db).strip().splitlines()
    if len(out) < 2:
        raise SystemExit(f"读取 {db} 统计失败：{out}")
    vals = out[-1].split("\t")
    keys = ["表", "视图", "例程(函数+过程)", "触发器", "事件",
            "orders", "order_item", "store_stock", "stock_log", "daily_settle"]
    return dict(zip(keys, (int(v) for v in vals)))


def do_demo() -> int:
    """备份 -> 恢复到临时库 -> 与源库逐项对账 -> 删除临时库。"""
    print("== 1. 全库备份 ==")
    backup = do_backup()
    src = stats(DB_NAME)

    print("\n== 2. 建临时库并恢复备份 ==")
    mysql_exec(f"DROP DATABASE IF EXISTS `{TEMP_DB}`; CREATE DATABASE `{TEMP_DB}` "
               f"DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;")
    try:
        do_restore(backup, target_db=TEMP_DB)
        dst = stats(TEMP_DB)
    finally:
        mysql_exec(f"DROP DATABASE IF EXISTS `{TEMP_DB}`;")

    print("\n== 3. 源库 vs 恢复库 对账 ==")
    print(f"{'项目':<16}{'源库':>10}{'恢复库':>10}  结果")
    all_ok = True
    for key in src:
        ok = src[key] == dst[key]
        all_ok = all_ok and ok
        print(f"{key:<16}{src[key]:>10}{dst[key]:>10}  {'PASS' if ok else 'FAIL'}")
    print("\n结果：" + ("PASS，备份文件可恢复且数据/对象一致" if all_ok else "FAIL"))
    print("（临时库 milktea_restore_demo 已清理，未改动正在使用的 milktea）")
    return 0 if all_ok else 1


def main() -> int:
    parser = argparse.ArgumentParser(description="奶茶 BOM 数据库备份与恢复")
    sub = parser.add_subparsers(dest="cmd", required=True)
    sub.add_parser("backup", help="全库备份（含函数/过程/触发器/事件）")
    p_table = sub.add_parser("table", help="单表备份")
    p_table.add_argument("table_name", help="表名，如 orders")
    p_restore = sub.add_parser("restore", help="从备份文件恢复")
    p_restore.add_argument("file", help="备份文件路径")
    p_restore.add_argument("--db", dest="target_db", default=None, help="目标库，默认 MILKTEA_DB_NAME")
    sub.add_parser("demo", help="备份 + 临时库恢复验证（不动正式库）")
    args = parser.parse_args()

    print(f"目标：{DB_HOST}:{DB_PORT}/{DB_NAME}  用户：{DB_USER}")
    if args.cmd == "backup":
        do_backup()
        return 0
    if args.cmd == "table":
        do_backup(table=args.table_name)
        return 0
    if args.cmd == "restore":
        do_restore(Path(args.file), target_db=args.target_db)
        return 0
    if args.cmd == "demo":
        return do_demo()
    return 1


if __name__ == "__main__":
    sys.exit(main())