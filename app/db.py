"""数据库访问层（成员 D）。

约定（对应 docs/接口契约.md 第 2、7 节）：
1. 连接参数全部来自环境变量，代码里不出现密码；
2. 所有 SQL 一律参数化，不做字符串拼接；
3. sp_place_order / sp_cancel_order 内部已 START TRANSACTION / COMMIT，
   这里用 autocommit=True，绝不再包一层事务；
4. 调用带 OUT 参数的过程时，用会话变量取 OUT 值，再单独 SELECT 回来，
   避免驱动对 OUT 参数的处理差异。
"""

from __future__ import annotations

import os
from contextlib import contextmanager

import pymysql
from pymysql.cursors import DictCursor


def db_config() -> dict:
    """从环境变量读取连接参数。"""
    return {
        "host": os.environ.get("MILKTEA_DB_HOST", "127.0.0.1"),
        "port": int(os.environ.get("MILKTEA_DB_PORT", "3306")),
        "user": os.environ.get("MILKTEA_DB_USER", "root"),
        "password": os.environ.get("MILKTEA_DB_PASSWORD", ""),
        "database": os.environ.get("MILKTEA_DB_NAME", "milktea"),
    }


def connect() -> "pymysql.connections.Connection":
    cfg = db_config()
    return pymysql.connect(
        host=cfg["host"],
        port=cfg["port"],
        user=cfg["user"],
        password=cfg["password"],
        database=cfg["database"],
        charset="utf8mb4",
        cursorclass=DictCursor,
        autocommit=True,
        connect_timeout=5,
        read_timeout=30,
        write_timeout=30,
    )


@contextmanager
def cursor():
    conn = connect()
    try:
        with conn.cursor() as cur:
            yield cur
    finally:
        conn.close()


def query_all(sql: str, args=None) -> list:
    with cursor() as cur:
        cur.execute(sql, args or ())
        return list(cur.fetchall())


def query_one(sql: str, args=None):
    with cursor() as cur:
        cur.execute(sql, args or ())
        return cur.fetchone()


def call_with_outs(call_sql: str, args, out_select_sql: str):
    """执行带 OUT 参数的过程：先 CALL，再在同一会话里 SELECT 会话变量。"""
    conn = connect()
    try:
        with conn.cursor() as cur:
            cur.execute(call_sql, args)
            while cur.nextset():
                pass
            cur.execute(out_select_sql)
            return cur.fetchone()
    finally:
        conn.close()


def call_resultset(call_sql: str, args=None) -> list:
    """执行只返回结果集的过程（如 sp_restock_suggest），取第一个有行的结果集。"""
    conn = connect()
    try:
        with conn.cursor() as cur:
            cur.execute(call_sql, args or ())
            while True:
                if cur.description is not None:
                    rows = list(cur.fetchall())
                    if rows:
                        return rows
                if not cur.nextset():
                    return []
    finally:
        conn.close()
