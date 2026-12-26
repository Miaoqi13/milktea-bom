# -*- coding: utf-8 -*-
"""给已有库的全部会员重设 8 位复杂支付密码，并生成本地演示口令表。

用法（仓库根目录，MILKTEA_DB_* 环境变量同上）：
    python scripts/set_member_payment_passwords.py

说明：
- 会员 1 的密码固定为 Mt@2026!，其余会员随机生成且互不重复；
- 会员 1 余额固定 100.00，其余会员余额在 50.00~500.00 之间随机且互不相同；
- 数据库只保存 scrypt 哈希；明文口令写入 data/local/member_payment_passwords.csv，
  该文件被 .gitignore 忽略，不要提交到仓库。
"""

from __future__ import annotations

import os
import sys

import pymysql

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from payment_passwords import (  # noqa: E402
    DEMO_MEMBER_NO,
    DEMO_PAY_PASSWORD,
    generate_balances,
    generate_password,
    hash_passwords,
    write_mapping,
)

DB_CONFIG = {
    "host": os.environ.get("MILKTEA_DB_HOST", "127.0.0.1"),
    "port": int(os.environ.get("MILKTEA_DB_PORT", "3306")),
    "user": os.environ.get("MILKTEA_DB_USER", "root"),
    "password": os.environ.get("MILKTEA_DB_PASSWORD", ""),
    "database": os.environ.get("MILKTEA_DB_NAME", "milktea"),
    "charset": "utf8mb4",
    "cursorclass": pymysql.cursors.DictCursor,
}


def main() -> int:
    conn = pymysql.connect(**DB_CONFIG)
    try:
        with conn.cursor() as cur:
            try:
                cur.execute("SELECT member_id, member_no, phone FROM member ORDER BY member_id")
            except pymysql.MySQLError as exc:
                print("查询 member 失败，请先执行 patch/02_add_member_balance_password.sql:", exc, file=sys.stderr)
                return 1
            rows = list(cur.fetchall())
            if not rows:
                print("member 表为空，无法设置支付密码", file=sys.stderr)
                return 1

            used = {DEMO_PAY_PASSWORD}
            passwords: list[str] = []
            for row in rows:
                if row["member_no"] == DEMO_MEMBER_NO:
                    password = DEMO_PAY_PASSWORD
                else:
                    password = generate_password(used)
                passwords.append(password)
            hashes = hash_passwords(passwords)
            balances = generate_balances(len(rows))
            params = [
                (balances[i], hashes[i], row["member_id"])
                for i, row in enumerate(rows)
            ]
            with conn.cursor() as write_cur:
                write_cur.executemany(
                    "UPDATE member SET balance = %s, pay_password_hash = %s WHERE member_id = %s",
                    params,
                )
            conn.commit()
            mapping_path = write_mapping([
                {
                    "member_no": row["member_no"],
                    "phone": row["phone"],
                    "password": passwords[i],
                    "balance": balances[i],
                }
                for i, row in enumerate(rows)
            ])
    finally:
        conn.close()

    print(f"已设置 {len(rows)} 个会员的支付密码与不同余额（8 位复杂密码，Werkzeug scrypt 哈希）")
    print(f"本地演示口令表: {mapping_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
