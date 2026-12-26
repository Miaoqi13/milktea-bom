# -*- coding: utf-8 -*-
"""会员支付密码生成/哈希/演示口令表工具。

- 支付密码固定 8 个字符，且同时包含大写字母、小写字母、数字和特殊字符；
- 存储使用 Werkzeug scrypt 加盐哈希，每个密码独立随机盐；
- 明文仅供本地课堂演示写入 data/local/member_payment_passwords.csv（已被 .gitignore 忽略），
  不入库、不提交到仓库。
"""

from __future__ import annotations

import csv
import os
import random
import secrets
import string
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from werkzeug.security import generate_password_hash

DEMO_MEMBER_NO = "M00000000001"
DEMO_PAY_PASSWORD = "Mt@2026!"
DEMO_BALANCE = 100.00
BALANCE_MIN_CENTS = 5000
BALANCE_MAX_CENTS = 50000
SPECIALS = "!@#$%&*"
CLASSES = (string.ascii_uppercase, string.ascii_lowercase, string.digits, SPECIALS)
ALL_CHARS = "".join(CLASSES)
MAPPING_PATH = Path(__file__).resolve().parent.parent / "data" / "local" / "member_payment_passwords.csv"


def is_valid_password(password: str) -> bool:
    """8 个字符，且四类字符都要出现。"""
    return (
        isinstance(password, str)
        and len(password) == 8
        and all(any(ch in cls for ch in password) for cls in CLASSES)
    )


def generate_password(used: set[str]) -> str:
    """生成一个尚未使用过的 8 位复杂密码。"""
    while True:
        chars = [secrets.choice(cls) for cls in CLASSES]
        chars += [secrets.choice(ALL_CHARS) for _ in range(4)]
        secrets.SystemRandom().shuffle(chars)
        password = "".join(chars)
        if password not in used and is_valid_password(password):
            used.add(password)
            return password


def generate_passwords(count: int, reserved: set[str] | None = None) -> list[str]:
    used = set(reserved or ())
    return [generate_password(used) for _ in range(count)]


def generate_balances(count: int, seed: int = 42) -> list[float]:
    """生成互不相同的演示余额（元），会员 1 固定 100.00，其余为 50.00~500.00。

    使用独立随机源，不影响 seed.py 原有数据的随机序列；相同 seed 下结果可复现。
    """
    rng = random.Random(seed + 2027)
    used = {int(round(DEMO_BALANCE * 100))}
    values: list[float] = []
    for i in range(count):
        if i == 0:
            values.append(DEMO_BALANCE)
            continue
        while True:
            cents = rng.randint(BALANCE_MIN_CENTS, BALANCE_MAX_CENTS)
            if cents not in used:
                used.add(cents)
                values.append(cents / 100)
                break
    return values


def hash_passwords(passwords: list[str]) -> list[str]:
    """并行计算 scrypt 哈希；线程池只加速哈希，不改密码。"""
    workers = min(8, os.cpu_count() or 1)
    if workers <= 1:
        return [generate_password_hash(pw) for pw in passwords]
    with ThreadPoolExecutor(max_workers=workers) as pool:
        return list(pool.map(generate_password_hash, passwords))


def write_mapping(rows: list[dict], path: Path | None = None) -> Path:
    """写本地演示口令表；调用方保证 rows 含 member_no/phone/password/balance。"""
    path = Path(path or MAPPING_PATH)
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="utf-8", newline="") as fh:
        writer = csv.DictWriter(fh, fieldnames=["member_no", "phone", "password", "balance"])
        writer.writeheader()
        for row in rows:
            item = dict(row)
            item["balance"] = f"{float(item['balance']):.2f}"
            writer.writerow(item)
    return path
