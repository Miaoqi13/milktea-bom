# -*- coding: utf-8 -*-
"""
scripts/seed.py  奶茶 BOM 系统批量造数脚本（成员 B）

设计要点：
1. 随机种子固定为 42，保证全组在各自电脑上跑出一致的结果。
2. 插入顺序严格按外键依赖：
   门店 -> 员工 -> 会员等级 -> 会员 -> 品类 -> 单品 -> 规格 ->
   原料类别 -> 供应商 -> 原料 -> 配方明细 -> 采购单 -> 采购明细 ->
   门店库存 -> 订单 -> 订单明细 -> 库存流水 -> 日结报表
   顺序写错会报 ERROR 1452（外键约束失败）。
3. 订单时间集中在 12:00—14:00 与 18:00—21:00，否则高峰时段分析就是假数据。

用法：
    python scripts/seed.py --sample    # 小样本：约 1 万订单，先把流程跑通
    python scripts/seed.py             # 全量：8 万订单 / 25 万明细
    python scripts/seed.py --export-csv # 造数后导出样例 CSV 到 data/sample/（供 03 加载演示）

数据库连接参数读环境变量（不要把密码写死进代码）：
    MILKTEA_DB_HOST / MILKTEA_DB_PORT / MILKTEA_DB_USER / MILKTEA_DB_PASSWORD / MILKTEA_DB_NAME
"""

import argparse
import csv
import datetime
import getpass
import os
import random
import math as _math

import pymysql
from faker import Faker

from payment_passwords import (
    DEMO_PAY_PASSWORD,
    generate_balances,
    generate_passwords,
    hash_passwords,
    write_mapping,
)

# ---------------------------------------------------------------------------
# 基本配置
# ---------------------------------------------------------------------------
SEED = 42  # 固定随机种子，全组结果一致

DB_CONFIG = {
    "host": os.environ.get("MILKTEA_DB_HOST", "127.0.0.1"),
    "port": int(os.environ.get("MILKTEA_DB_PORT", "3306")),
    "user": os.environ.get("MILKTEA_DB_USER", "root"),
    "password": os.environ.get("MILKTEA_DB_PASSWORD", ""),
    "database": os.environ.get("MILKTEA_DB_NAME", "milktea"),
    "charset": "utf8mb4",
}

# 全量目标行数（与交接文档 4.1 节一致）
FULL_TARGETS = {
    "stores": 8,
    "employees": 40,
    "members": 5000,
    "categories": 5,
    "products": 30,
    "specs": 75,
    "suppliers": 8,
    "materials": 60,
    "orders": 80000,
}
# 小样本目标行数（先跑通再放大）
SAMPLE_TARGETS = {
    "stores": 8,
    "employees": 40,
    "members": 1000,
    "categories": 5,
    "products": 30,
    "specs": 75,
    "suppliers": 8,
    "materials": 60,
    "orders": 10000,
}

BATCH = 1000  # 每批插入行数

rng = random.Random(SEED)
faker = Faker("zh_CN")
Faker.seed(SEED)


# ---------------------------------------------------------------------------
# 基础词表
# ---------------------------------------------------------------------------
CITIES = ["武汉", "成都", "杭州", "南京", "深圳", "广州", "上海", "北京"]

CATEGORY_NAMES = ["奶茶", "果茶", "咖啡", "纯茶", "奶昔"]

SUPPLIER_NAMES = [
    "恒瑞乳业供应链", "茗茶堂茶叶批发", "鲜果多果蔬贸易", "小料工坊食品",
    "绿源包材厂", "南方乳品厂", "百果汇果业", "香醇奶油供应商",
]

# 单品：(名称, 品类, 中杯价(元), 抽样最大销量)
# 品名、标价、销量均取自美团公开抽样真实饮品（real_drinks.csv）；
# 销量用于计算热销权重，订单按权重抽取单品，热门款出现更多。
PRODUCTS = [
    # 奶茶
    ("珍珠奶茶",       "奶茶",  8.32, 2092773),
    ("书亦烧仙草",     "奶茶", 12.01,  811317),
    ("奶茶三兄弟",     "奶茶", 12.00,  407154),
    ("鲜芋奶茶",       "奶茶", 15.00,  319713),
    ("西米露奶茶",     "奶茶", 12.00,  218410),
    ("双拼鲜乳茶",     "奶茶", 11.00,   22921),
    ("血糯米奶茶",     "奶茶", 10.80,   44004),
    ("厚芋泥波波奶茶", "奶茶", 12.80,    8342),
    ("波霸奶茶",       "奶茶",  9.90,    7479),
    ("椰果奶茶",       "奶茶",  9.00,    1813),
    # 果茶
    ("芒果绿茶",       "果茶",  6.00,  747417),
    ("莓莓果茶",       "果茶", 18.90,  373756),
    ("奶霜莓莓果茶",   "果茶", 14.00,  282184),
    ("百香柠檬蜜摇摇冻", "果茶", 11.90,   77356),
    ("葡萄芋圆冻冻",   "果茶", 11.50,    8393),
    ("芝士草莓奶盖",   "果茶", 14.80,    9585),
    ("翡翠柠檬",       "果茶", 11.60,    2627),
    ("柠檬菠萝饮",     "果茶",  6.00,   37729),
    ("芒果普吉岛",     "果茶", 11.20,    1040),
    ("葡萄柚益菌多",   "果茶", 11.90,    5985),
    # 咖啡
    ("珍珠拿铁咖啡",   "咖啡", 11.90,  271489),
    ("拿铁咖啡",       "咖啡", 15.00,    2422),
    ("咖啡麦旋酷",     "咖啡",  5.00,   28413),
    ("伯爵红茶玛奇朵", "咖啡", 22.00,      19),
    ("焦糖红茶玛奇朵", "咖啡", 22.00,      13),
    # 纯茶
    ("四季春茶",       "纯茶",  3.00,   92233),
    ("岩盐芝士红茶",   "纯茶",  9.90,   57144),
    ("金色山脉宝藏茶", "纯茶", 25.00,    1123),
    # 奶昔 / 酸奶冰
    ("草莓啵啵酸奶",   "奶昔", 16.90,   56081),
    ("葡萄酸奶冰",     "奶昔", 14.90,   34316),
]

# 由真实销量取对数映射成热销权重（1~13 之间），避免头部爆款权重过大
def _popularity(sales):
    return round(1 + 9 * _math.log10(1 + sales) / _math.log10(1 + 2092773), 2)

# 原料：(类别, 名称, 单位, 单价下限, 单价上限)
# 配料与单杯用量参照公开奶茶配方（茶汤 150-300ml、奶基底 40-100、珍珠/小料 25-80g）。
MATERIAL_CATALOG = [
    # 茶底 / 咖啡液（ml）
    ("茶底", "阿萨姆红茶",   "ml", 0.002, 0.005),
    ("茶底", "锡兰红茶",     "ml", 0.002, 0.005),
    ("茶底", "乌龙茶汤",     "ml", 0.003, 0.008),
    ("茶底", "茉莉绿茶汤",   "ml", 0.003, 0.008),
    ("茶底", "普洱茶汤",     "ml", 0.003, 0.009),
    ("茶底", "白茶汤",       "ml", 0.003, 0.009),
    ("茶底", "凤凰单丛汤",   "ml", 0.004, 0.010),
    ("茶底", "鸭屎香茶汤",   "ml", 0.004, 0.010),
    ("茶底", "浓缩咖啡液",   "ml", 0.006, 0.012),
    ("茶底", "红茶汤",       "ml", 0.002, 0.005),
    # 乳制品（ml / g）
    ("乳制品", "全脂牛奶",   "ml", 0.006, 0.012),
    ("乳制品", "奶茶伴侣粉", "g",  0.008, 0.015),
    ("乳制品", "椰浆",       "ml", 0.008, 0.015),
    ("乳制品", "淡奶油",     "ml", 0.015, 0.025),
    ("乳制品", "芝士奶盖",   "g",  0.012, 0.020),
    ("乳制品", "燕麦奶",     "ml", 0.008, 0.014),
    ("乳制品", "豆奶",       "ml", 0.006, 0.011),
    ("乳制品", "炼乳",       "g",  0.010, 0.018),
    ("乳制品", "奶油顶",     "g",  0.014, 0.024),
    ("乳制品", "椰奶",       "ml", 0.008, 0.014),
    ("乳制品", "酸奶",       "g",  0.007, 0.013),
    ("乳制品", "奶基底",     "ml", 0.007, 0.013),
    # 水果（g / ml）
    ("水果", "葡萄果肉",     "g",  0.018, 0.035),
    ("水果", "柠檬片",       "g",  0.010, 0.020),
    ("水果", "百香果浆",     "g",  0.015, 0.030),
    ("水果", "芒果果粒",     "g",  0.020, 0.040),
    ("水果", "草莓果粒",     "g",  0.025, 0.045),
    ("水果", "蜜桃果肉",     "g",  0.018, 0.032),
    ("水果", "橙子果粒",     "g",  0.012, 0.025),
    ("水果", "青提果粒",     "g",  0.020, 0.038),
    ("水果", "黄皮果粒",     "g",  0.015, 0.028),
    ("水果", "蓝莓果粒",     "g",  0.025, 0.045),
    ("水果", "菠萝果粒",     "g",  0.012, 0.022),
    ("水果", "西瓜果粒",     "g",  0.010, 0.018),
    ("水果", "葡萄汁",       "ml", 0.008, 0.020),
    ("水果", "柠檬汁",       "ml", 0.006, 0.014),
    ("水果", "草莓果酱",     "g",  0.012, 0.024),
    ("水果", "杨梅果粒",     "g",  0.018, 0.034),
    ("水果", "雪梨果粒",     "g",  0.010, 0.020),
    # 小料 / 糖（g）
    ("小料", "黑珍珠",       "g",  0.005, 0.010),
    ("小料", "芋圆",         "g",  0.006, 0.012),
    ("小料", "椰果",         "g",  0.005, 0.010),
    ("小料", "布丁",         "g",  0.007, 0.013),
    ("小料", "红豆",         "g",  0.005, 0.010),
    ("小料", "仙草冻",       "g",  0.004, 0.009),
    ("小料", "脆啵啵",       "g",  0.006, 0.011),
    ("小料", "燕麦",         "g",  0.006, 0.012),
    ("小料", "西米",         "g",  0.004, 0.008),
    ("小料", "芋泥",         "g",  0.008, 0.015),
    ("小料", "奥利奥碎",     "g",  0.008, 0.014),
    ("小料", "葡萄干",       "g",  0.008, 0.015),
    ("小料", "果糖",         "g",  0.004, 0.008),
    # 包材（个 / 包）
    ("包材", "纸杯",         "个", 0.30, 0.60),
    ("包材", "杯盖",         "个", 0.10, 0.25),
    ("包材", "吸管",         "个", 0.05, 0.12),
    ("包材", "封口膜",       "个", 0.04, 0.10),
    ("包材", "手提袋",       "个", 0.20, 0.45),
    ("包材", "餐巾纸",       "包", 0.03, 0.08),
    ("包材", "搅拌棒",       "个", 0.02, 0.06),
    ("包材", "打包袋",       "个", 0.15, 0.35),
]

SWEETNESS = ["无糖", "三分", "五分", "七分", "正常"]
ICE = ["去冰", "少冰", "正常", "热"]

# 会员等级：(等级ID, 名称, 折扣, 升级门槛)
LEVELS = [
    (1, "普通会员", 1.00, 0),
    (2, "银卡", 0.95, 500),
    (3, "金卡", 0.90, 2000),
    (4, "铂金", 0.85, 5000),
    (5, "黑卡", 0.80, 10000),
]


# ---------------------------------------------------------------------------
# 小工具
# ---------------------------------------------------------------------------
def unique_phone(used):
    """生成不重复的 11 位手机号。"""
    while True:
        phone = "1" + rng.choice("35789") + "".join(rng.choice("0123456789") for _ in range(9))
        if phone not in used:
            used.add(phone)
            return phone


def _random_date(start, end):
    """在 start=(年,月,日) ~ end=(年,月,日) 之间随机取一天。"""
    s = datetime.date(*start)
    e = datetime.date(*end)
    delta = (e - s).days
    return s + datetime.timedelta(days=rng.randint(0, delta))


def _random_datetime(start, end):
    """在 start ~ end 之间随机取一个日期时间。"""
    day = _random_date(start, end)
    return datetime.datetime.combine(
        day, datetime.time(rng.randint(0, 23), rng.randint(0, 59), rng.randint(0, 59))
    )


def random_order_date():
    """在 2026-09-01 ~ 2026-12-10 之间随机取一天。"""
    return _random_date((2026, 9, 1), (2026, 12, 10))


def random_order_time():
    """下单时间：60% 落在午间/晚间高峰，其余营业时段随机。"""
    day = random_order_date()
    if rng.random() < 0.60:
        hour = rng.choice([12, 12, 13, 13, 14, 18, 19, 19, 20, 20, 21])
    else:
        hour = rng.randint(8, 21)
    minute = rng.randint(0, 59)
    second = rng.randint(0, 59)
    return datetime.datetime.combine(day, datetime.time(hour, minute, second))


def insert_many(cursor, sql, rows, label):
    """分批 executemany 插入，避免一次塞太多行。"""
    total = len(rows)
    for i in range(0, total, BATCH):
        chunk = rows[i:i + BATCH]
        cursor.executemany(sql, chunk)
    print(f"  {label}: {total} 行")


# 导出 CSV 时各表列顺序（与 03_load.sql 一一对应）；
# 第三项为抽样行数上限，None 表示整表导出。
# orders / order_item / daily_settle 不使用行数上限，统一按前 SAMPLE_ORDER_LIMIT 单导出，
# 保证样例库中订单、明细、日结三者口径一致；见 export_csv。
SAMPLE_ORDER_LIMIT = 300
CSV_TABLES = [
    ("member_level", ["level_id", "level_name", "discount", "upgrade_amount", "remark"], None),
    ("category", ["category_name", "sort_no", "status"], None),
    ("material_category", ["mcat_name", "sort_no"], None),
    ("supplier", ["supplier_name", "contact_person", "phone", "address", "status"], None),
    ("store", ["store_code", "store_name", "city", "address", "phone", "open_time", "close_time", "status"], None),
    ("employee", ["emp_no", "store_id", "emp_name", "gender", "phone", "position", "hire_date", "status"], None),
    ("member", ["member_no", "phone", "nickname", "gender", "birthday", "level_id",
                "total_amount", "points", "balance", "pay_password_hash",
                "register_time", "status"], None),
    ("product", ["product_code", "product_name", "category_id", "description", "base_price", "is_on_sale"], None),
    ("product_spec", ["product_id", "spec_name", "size_ml", "price", "status"], None),
    ("material", ["material_code", "material_name", "mcat_id", "supplier_id", "unit",
                  "unit_price", "shelf_life_days", "status"], None),
    ("recipe_item", ["spec_id", "material_id", "qty", "remark"], None),
    ("purchase_order", ["po_no", "supplier_id", "store_id", "emp_id", "order_date",
                        "total_amount", "status", "remark"], None),
    ("purchase_item", ["po_id", "material_id", "qty", "unit_price"], None),
    ("store_stock", ["store_id", "material_id", "qty", "safety_qty"], None),
    ("orders", ["order_no", "store_id", "member_id", "emp_id", "order_time", "order_type",
                "total_qty", "total_amount", "discount_amount", "pay_method", "status", "remark"], None),
    ("order_item", ["order_id", "spec_id", "qty", "unit_price", "sweetness", "ice", "remark"], None),
    ("stock_log", ["store_id", "material_id", "change_type", "change_qty", "before_qty",
                   "after_qty", "ref_type", "ref_id", "batch_no", "emp_id", "log_time"], 1000),
    ("daily_settle", ["store_id", "settle_date", "order_count", "cup_count", "revenue", "material_cost"], None),
]


def export_csv(cursor):
    """把当前库按 03_load.sql 的列顺序导出到 data/sample/，供 LOAD DATA 演示。

    样例只导出前 SAMPLE_ORDER_LIMIT 张订单及其全部明细，并按同一批订单重算日结，
    避免出现“订单 1000 行、明细 1000 行、日结全量”三者对不上的情况。
    """
    base = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "data", "sample")
    os.makedirs(base, exist_ok=True)
    for table, cols, cap in CSV_TABLES:
        col_sql = ", ".join(f"`{c}`" for c in cols)
        if table == "orders":
            sql = (f"SELECT {col_sql} FROM `orders` "
                   f"WHERE `order_id` <= {SAMPLE_ORDER_LIMIT} ORDER BY `order_id`")
        elif table == "order_item":
            sql = (f"SELECT {col_sql} FROM `order_item` "
                   f"WHERE `order_id` <= {SAMPLE_ORDER_LIMIT} ORDER BY `order_id`, `item_id`")
        elif table == "daily_settle":
            sql = f"""
                SELECT s.store_id, s.settle_date, s.order_count, s.cup_count, s.revenue,
                       ROUND(c.material_cost, 2) AS material_cost
                  FROM (
                        SELECT o.store_id, DATE(o.order_time) AS settle_date,
                               COUNT(*) AS order_count,
                               SUM(o.total_qty) AS cup_count,
                               ROUND(SUM(o.total_amount), 2) AS revenue
                          FROM orders o
                         WHERE o.order_id <= {SAMPLE_ORDER_LIMIT}
                           AND o.status <> 3
                         GROUP BY o.store_id, DATE(o.order_time)
                       ) s
                  JOIN (
                        SELECT o.store_id, DATE(o.order_time) AS settle_date,
                               SUM(oi.qty * ri.qty * m.unit_price) AS material_cost
                          FROM orders o
                          JOIN order_item oi ON oi.order_id = o.order_id
                          JOIN recipe_item ri ON ri.spec_id = oi.spec_id
                          JOIN material m ON m.material_id = ri.material_id
                         WHERE o.order_id <= {SAMPLE_ORDER_LIMIT}
                           AND o.status <> 3
                         GROUP BY o.store_id, DATE(o.order_time)
                       ) c ON c.store_id = s.store_id AND c.settle_date = s.settle_date
                 ORDER BY s.store_id, s.settle_date
            """
        else:
            sql = f"SELECT {col_sql} FROM `{table}`"
            if cap:
                sql += f" LIMIT {cap}"
        cursor.execute(sql)
        rows = cursor.fetchall()
        path = os.path.join(base, f"{table}.csv")
        with open(path, "w", encoding="utf-8-sig", newline="") as f:
            w = csv.writer(f)
            w.writerow(cols)
            for r in rows:
                w.writerow(["" if v is None else v for v in r])
        print(f"  导出 {table}.csv: {len(rows)} 行")


# ---------------------------------------------------------------------------
# 造数主流程
# ---------------------------------------------------------------------------
def main():
    parser = argparse.ArgumentParser(description="奶茶 BOM 系统批量造数")
    parser.add_argument("--sample", action="store_true", help="小样本模式（约 1 万订单）")
    parser.add_argument("--export-csv", action="store_true", help="造数后导出样例 CSV 到 data/sample/")
    args = parser.parse_args()

    targets = SAMPLE_TARGETS if args.sample else FULL_TARGETS

    if not DB_CONFIG["password"]:
        DB_CONFIG["password"] = getpass.getpass("MySQL root 密码：")

    conn = pymysql.connect(**DB_CONFIG)
    cursor = conn.cursor()
    print(f"连接数据库 {DB_CONFIG['host']}:{DB_CONFIG['port']}/{DB_CONFIG['database']}，"
          f"{'小样本' if args.sample else '全量'}模式\n")

    # 业务表先清空（外键检查临时关闭），保证重复执行结果一致
    cursor.execute("SET FOREIGN_KEY_CHECKS = 0")
    truncate_tables = [
        "daily_settle", "stock_log", "order_item", "orders", "store_stock",
        "purchase_item", "purchase_order", "recipe_item", "material",
        "supplier", "material_category", "product_spec", "product", "category",
        "member", "member_level", "employee", "store",
    ]
    for table in truncate_tables:
        cursor.execute(f"TRUNCATE TABLE `{table}`")
    cursor.execute("SET FOREIGN_KEY_CHECKS = 1")

    try:
        # 1. 门店 store -----------------------------------------------------
        stores = []
        used_store_phones = set()
        for i in range(targets["stores"]):
            stores.append((
                f"S{i+1:03d}",
                f"{CITIES[i % len(CITIES)]}{faker.street_name()}店",
                CITIES[i % len(CITIES)],
                faker.address().split("\n")[0],
                unique_phone(used_store_phones),
                datetime.time(8, 0),
                datetime.time(22, 0),
                1,
            ))
        insert_many(
            cursor,
            "INSERT INTO store (store_code, store_name, city, address, phone, "
            "open_time, close_time, status) VALUES (%s,%s,%s,%s,%s,%s,%s,%s)",
            stores, "store 门店")
        store_ids = [i + 1 for i in range(len(stores))]

        # 2. 员工 employee --------------------------------------------------
        used_phones = set()
        positions = ["店长", "副店长", "店员", "店员", "兼职"]
        emp_rows = []
        for sid in store_ids:
            for j, position in enumerate(positions):
                emp_no = f"E2026{len(emp_rows)+1:04d}"
                emp_rows.append((
                    emp_no, sid, faker.name(),
                    rng.choice(["M", "F"]),
                    unique_phone(used_phones),
                    position,
                    _random_date((2018, 1, 1), (2025, 12, 31)),
                    1,
                ))
        insert_many(
            cursor,
            "INSERT INTO employee (emp_no, store_id, emp_name, gender, phone, "
            "position, hire_date, status) VALUES (%s,%s,%s,%s,%s,%s,%s,%s)",
            emp_rows, "employee 员工")
        # 每个门店对应的员工 ID 列表
        emp_by_store = {sid: [] for sid in store_ids}
        for idx, row in enumerate(emp_rows, start=1):
            emp_by_store[row[1]].append(idx)

        # 3. 会员等级 member_level ------------------------------------------
        level_rows = [(lid, lname, discount, upgrade, f"{lname}等级")
                      for lid, lname, discount, upgrade in LEVELS]
        insert_many(
            cursor,
            "INSERT INTO member_level (level_id, level_name, discount, upgrade_amount, remark) "
            "VALUES (%s,%s,%s,%s,%s)",
            level_rows, "member_level 会员等级")

        # 4. 会员 member -----------------------------------------------------
        used_member_phones = set()
        members = []
        level_weights = [1] * 40 + [2] * 25 + [3] * 18 + [4] * 12 + [5] * 5
        # 各等级对应的累计消费区间（元），保证消费额达到该等级升级门槛
        level_bands = {1: (0, 500), 2: (500, 2000), 3: (2000, 5000),
                       4: (5000, 10000), 5: (10000, 15000)}
        # 每个会员独立 8 位复杂支付密码；会员 1 使用固定演示密码，其余随机且互不重复。
        member_passwords = [DEMO_PAY_PASSWORD] + generate_passwords(
            targets["members"] - 1, {DEMO_PAY_PASSWORD}
        )
        member_hashes = hash_passwords(member_passwords)
        member_balances = generate_balances(targets["members"])
        print(
            f"  member 支付密码: {len(member_passwords)} 个已生成并完成 scrypt 哈希；"
            "余额各不相同"
        )
        for i in range(targets["members"]):
            level_id = rng.choice(level_weights)
            lo, hi = level_bands[level_id]
            total_amount = round(rng.uniform(lo, hi), 2)
            members.append((
                f"M{i+1:011d}",
                unique_phone(used_member_phones),
                faker.name() if rng.random() < 0.7 else None,
                rng.choice(["M", "F", "U"]),
                _random_date((1990, 1, 1), (2008, 12, 31)),
                level_id,
                total_amount,
                int(total_amount * 10),
                member_balances[i],
                member_hashes[i],
                _random_datetime((2020, 1, 1), (2026, 12, 10)),
                1,
            ))
        insert_many(
            cursor,
            "INSERT INTO member (member_no, phone, nickname, gender, birthday, level_id, "
            "total_amount, points, balance, pay_password_hash, register_time, status) "
            "VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s)",
            members, "member 会员")
        # 演示口令表只写本地、不进 git；数据库里只保存 scrypt 哈希。
        mapping_path = write_mapping([
            {
                "member_no": row[0],
                "phone": row[1],
                "password": member_passwords[i],
                "balance": row[8],
            }
            for i, row in enumerate(members)
        ])
        print(f"  支付口令表（仅本地演示用）: {mapping_path}")
        member_ids = [i + 1 for i in range(len(members))]

        # 5. 商品品类 category ----------------------------------------------
        category_rows = [(name, idx + 1, 1) for idx, name in enumerate(CATEGORY_NAMES)]
        insert_many(
            cursor,
            "INSERT INTO category (category_name, sort_no, status) VALUES (%s,%s,%s)",
            category_rows, "category 品类")
        category_ids = [i + 1 for i in range(len(category_rows))]

        # 6. 单品 product ----------------------------------------------------
        cat_id_by_name = {name: i + 1 for i, name in enumerate(CATEGORY_NAMES)}
        product_rows = []
        product_cat_by_id = {}
        product_weight = {}
        for i, (pname, pcat, price, sales) in enumerate(PRODUCTS[:targets["products"]]):
            pid = i + 1
            base_price = round(price, 2)
            product_rows.append((
                f"P{pid:03d}", pname, cat_id_by_name[pcat],
                faker.sentence(nb_words=6), base_price, 1,
            ))
            product_cat_by_id[pid] = pcat
            product_weight[pid] = _popularity(sales)
        insert_many(
            cursor,
            "INSERT INTO product (product_code, product_name, category_id, description, "
            "base_price, is_on_sale) VALUES (%s,%s,%s,%s,%s,%s)",
            product_rows, "product 单品")
        product_ids = [i + 1 for i in range(len(product_rows))]

        # 7. 商品规格 product_spec ------------------------------------------
        spec_defs = [("中杯", 500, 0), ("大杯", 660, 3), ("超大杯", 700, 5)]
        spec_rows = []
        spec_price_by_id = {}
        spec_product_by_id = {}
        product_specs = {pid: [] for pid in product_ids}
        pid = 1
        for pidx, prod in enumerate(product_ids):
            # 前 1/3 的单品做三个杯型，其余两个杯型
            choices = spec_defs if pidx < 15 else spec_defs[:2]
            for sname, ml, add in choices:
                base = product_rows[pidx][4]
                price = round(base + add, 2)
                spec_rows.append((prod, sname, ml, price, 1))
                spec_price_by_id[pid] = price
                spec_product_by_id[pid] = prod
                product_specs[prod].append(pid)
                pid += 1
        insert_many(
            cursor,
            "INSERT INTO product_spec (product_id, spec_name, size_ml, price, status) "
            "VALUES (%s,%s,%s,%s,%s)",
            spec_rows, "product_spec 规格")
        spec_ids = list(range(1, len(spec_rows) + 1))

        # 8. 原料类别 material_category --------------------------------------
        mcat_names = ["乳制品", "茶底", "水果", "小料", "包材"]
        mcat_rows = [(name, idx + 1) for idx, name in enumerate(mcat_names)]
        insert_many(
            cursor,
            "INSERT INTO material_category (mcat_name, sort_no) VALUES (%s,%s)",
            mcat_rows, "material_category 原料类别")
        mcat_id_by_name = {name: idx + 1 for idx, name in enumerate(mcat_names)}

        # 9. 供应商 supplier -------------------------------------------------
        used_supplier_phones = set()
        supplier_rows = [
            (name, faker.name(), unique_phone(used_supplier_phones),
             faker.address().split("\n")[0], 1)
            for name in SUPPLIER_NAMES
        ]
        insert_many(
            cursor,
            "INSERT INTO supplier (supplier_name, contact_person, phone, address, status) "
            "VALUES (%s,%s,%s,%s,%s)",
            supplier_rows, "supplier 供应商")
        supplier_ids = [i + 1 for i in range(len(supplier_rows))]

        # 10. 原料 material --------------------------------------------------
        material_rows = []
        material_price = {}
        material_unit = {}
        material_cat = {}
        material_name = {}
        catalog = MATERIAL_CATALOG[:]
        # 目录不足 60 种时，按类别补齐带序号的原料名
        while len(catalog) < targets["materials"]:
            cat = mcat_names[len(catalog) % len(mcat_names)]
            catalog.append((cat, f"{cat}补充原料{len(catalog)+1}", "g", 0.005, 0.030))
        for i, (cat, mname, unit, lo, hi) in enumerate(catalog[:targets["materials"]]):
            price = round(rng.uniform(lo, hi), 4)
            mid = i + 1
            material_rows.append((
                f"M{mid:03d}", mname, mcat_id_by_name[cat],
                rng.choice(supplier_ids), unit, price,
                rng.choice([30, 60, 90, 180, 365]), 1,
            ))
            material_price[mid] = price
            material_unit[mid] = unit
            material_cat[mid] = cat
            material_name[mid] = mname
        insert_many(
            cursor,
            "INSERT INTO material (material_code, material_name, mcat_id, supplier_id, "
            "unit, unit_price, shelf_life_days, status) VALUES (%s,%s,%s,%s,%s,%s,%s,%s)",
            material_rows, "material 原料")
        material_ids = [i + 1 for i in range(len(material_rows))]

        # 按类别整理原料池，配方按品类匹配真实用料
        pool = {c: [m for m in material_ids if material_cat[m] == c] for c in mcat_names}
        coffee_mid = next((m for m in material_ids if material_name[m] == "浓缩咖啡液"), None)
        sugar_mid = next((m for m in material_ids if material_name[m] == "果糖"), None)
        tea_pool = [m for m in pool["茶底"] if m != coffee_mid]
        pack_base = [m for m in pool["包材"] if material_name[m] in ("纸杯", "杯盖", "吸管")]
        # 奶基底优先用鲜奶/燕麦奶/椰奶/豆奶，排除酸奶、炼乳、奶盖、奶油顶等不搭的料
        dairy_milk = [m for m in pool["乳制品"] if material_name[m] in
                      ("全脂牛奶", "奶茶伴侣粉", "椰浆", "燕麦奶", "豆奶", "椰奶", "奶基底")]

        def _recipe_qty(mid):
            cat = material_cat[mid]
            unit = material_unit[mid]
            if cat == "包材":
                return 1
            if material_name[mid] == "果糖":
                return rng.randint(15, 35)
            if cat == "茶底":  # 茶汤 / 咖啡液
                return rng.randint(150, 280)
            if cat == "乳制品":
                return rng.randint(40, 100) if unit == "ml" else rng.randint(20, 50)
            if cat == "水果":
                return rng.randint(30, 60) if unit == "ml" else rng.randint(30, 80)
            return rng.randint(25, 80)  # 小料

        # 11. 配方明细 recipe_item -------------------------------------------
        recipe_by_spec = {sid: [] for sid in spec_ids}
        recipe_rows = []
        for sid in spec_ids:
            prod = spec_product_by_id[sid]
            pcat = product_cat_by_id[prod]
            chosen = []  # (mid, 说明)

            def add(mids):
                for m in mids:
                    if m and m not in chosen:
                        chosen.append(m)

            if pcat == "奶茶":
                add(rng.sample(tea_pool, 1))
                add(rng.sample(dairy_milk, 1))
                add(rng.sample(pool["小料"], 1))
                add([sugar_mid])
            elif pcat == "果茶":
                add(rng.sample(tea_pool, 1))
                add(rng.sample(pool["水果"], 1))
                add([sugar_mid])
            elif pcat == "咖啡":
                add([coffee_mid])
                add(rng.sample(dairy_milk, 1))
            elif pcat == "纯茶":
                add(rng.sample(tea_pool, 1))
            else:  # 奶昔
                add(rng.sample(dairy_milk, 1))
                add(rng.sample(pool["水果"] + pool["小料"], 1))
            add(pack_base)

            for mid in chosen:
                qty = _recipe_qty(mid)
                recipe_rows.append((sid, mid, qty, None))
                recipe_by_spec[sid].append((mid, qty))
        insert_many(
            cursor,
            "INSERT INTO recipe_item (spec_id, material_id, qty, remark) VALUES (%s,%s,%s,%s)",
            recipe_rows, "recipe_item 配方明细")

        # 12. 采购单 purchase_order + 13. 采购明细 purchase_item ---------------
        po_rows = []
        po_item_rows = []
        po_seq = 1
        for sid in store_ids:
            for _ in range(30):
                po_date = _random_datetime((2026, 9, 1), (2026, 12, 9))
                supplier_id = rng.choice(supplier_ids)
                emp_id = rng.choice(emp_by_store[sid])
                status = 1 if rng.random() < 0.9 else 0
                po_rows.append((
                    f"PO{po_date.strftime('%Y%m%d')}{po_seq:03d}",
                    supplier_id, sid, emp_id, po_date, 0.00, status, None,
                ))
                po_id = po_seq
                item_mats = rng.sample(material_ids, rng.randint(5, 8))
                total = 0.0
                for mid in item_mats:
                    qty = rng.randint(50, 500)
                    unit_price = material_price[mid]
                    total += qty * unit_price
                    po_item_rows.append((po_id, mid, qty, unit_price))
                po_rows[po_id - 1] = (
                    po_rows[po_id - 1][0], supplier_id, sid, emp_id, po_date,
                    round(total, 2), status, None)
                po_seq += 1
        insert_many(
            cursor,
            "INSERT INTO purchase_order (po_no, supplier_id, store_id, emp_id, order_date, "
            "total_amount, status, remark) VALUES (%s,%s,%s,%s,%s,%s,%s,%s)",
            po_rows, "purchase_order 采购单")
        insert_many(
            cursor,
            "INSERT INTO purchase_item (po_id, material_id, qty, unit_price) VALUES (%s,%s,%s,%s)",
            po_item_rows, "purchase_item 采购明细")

        # 14. 门店库存 store_stock -------------------------------------------
        stock_rows = []
        stock_qty = {}  # (store_id, material_id) -> 当前库存
        for sid in store_ids:
            for mid in material_ids:
                qty = rng.randint(200, 3000)
                safety = rng.randint(50, 200)
                stock_rows.append((sid, mid, qty, safety))
                stock_qty[(sid, mid)] = qty
        insert_many(
            cursor,
            "INSERT INTO store_stock (store_id, material_id, qty, safety_qty) VALUES (%s,%s,%s,%s)",
            stock_rows, "store_stock 门店库存")

        # 15. 订单 orders + 16. 订单明细 order_item ---------------------------
        order_rows = []
        item_rows = []
        log_rows = []  # 销售扣减流水，与明细一一对应
        order_seq = 1
        order_daily = {}  # (store_id, date) -> 汇总

        for _ in range(targets["orders"]):
            sid = rng.choice(store_ids)
            order_time = random_order_time()
            # 30% 下单人是会员，其余为散客
            member_id = rng.choice(member_ids) if rng.random() < 0.30 else None
            emp_id = rng.choice(emp_by_store[sid])

            item_count = rng.choices([1, 2, 3, 4], weights=[5, 14, 44, 37])[0]
            order_amount = 0.0
            total_qty = 0
            order_items = []
            for _k in range(item_count):
                # 按真实销量权重选单品，再选该单品的杯型
                prod_pick = rng.choices(
                    product_ids, weights=[product_weight[p] for p in product_ids])[0]
                spec_id = rng.choice(product_specs[prod_pick])
                qty = rng.randint(1, 3)
                unit_price = spec_price_by_id[spec_id]
                order_items.append((spec_id, qty, unit_price))
                order_amount += qty * unit_price
                total_qty += qty

            # 会员按等级折扣，散客不优惠
            discount_amount = 0.00
            if member_id is not None:
                level_id = members[member_id - 1][5]
                discount = dict((lid, d) for lid, _, d, _ in LEVELS)[level_id]
                discount_amount = round(order_amount * (1 - discount), 2)
            total_amount = round(order_amount - discount_amount, 2)

            order_type = rng.choices([1, 2, 3], weights=[40, 35, 25])[0]
            pay_method = rng.choices([1, 2, 3, 4], weights=[35, 30, 20, 15])[0]
            status = rng.choices([0, 1, 2, 3], weights=[5, 5, 85, 5])[0]

            order_no = order_time.strftime("%Y%m%d%H%M%S") + f"{order_seq:03d}"
            order_rows.append((
                order_no, sid, member_id, emp_id, order_time, order_type,
                total_qty, total_amount, discount_amount, pay_method, status, None,
            ))

            # 订单明细 + 对应扣减流水
            for spec_id, qty, unit_price in order_items:
                item_rows.append((
                    order_seq, spec_id, qty, unit_price,
                    rng.choice(SWEETNESS), rng.choice(ICE), None,
                ))
                # 取消订单不扣减库存；成交订单才记配方第一种原料的扣减留痕
                # （基线数据，新订单的逐原料扣减由 C 的触发器完成）
                # 触发器测试请用 sp_place_order 新建订单，不要取消 seed 订单：
                # seed 只扣了 recipe[0]，取消历史订单会凭空回补库存。
                if status != 3:
                    recipe = recipe_by_spec[spec_id]
                    if recipe:
                        mid, recipe_qty = recipe[0]
                        deduction = recipe_qty * qty
                        before = stock_qty[(sid, mid)]
                        after = max(0, before - deduction)
                        stock_qty[(sid, mid)] = after
                        log_rows.append((
                            sid, mid, 2, -deduction, before, after,
                            1, order_seq, None, emp_id, order_time,
                        ))

            # 日结汇总只统计成交订单，取消单不计入销量与营收
            if status != 3:
                day = order_time.date()
                key = (sid, day)
                agg = order_daily.setdefault(key, {"count": 0, "cups": 0, "revenue": 0.0, "cost": 0.0})
                agg["count"] += 1
                agg["cups"] += total_qty
                agg["revenue"] += total_amount
                for spec_id, qty, _ in order_items:
                    for mid, recipe_qty in recipe_by_spec[spec_id]:
                        agg["cost"] += recipe_qty * qty * material_price[mid]

            order_seq += 1

        insert_many(
            cursor,
            "INSERT INTO orders (order_no, store_id, member_id, emp_id, order_time, order_type, "
            "total_qty, total_amount, discount_amount, pay_method, status, remark) "
            "VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s)",
            order_rows, "orders 订单")
        insert_many(
            cursor,
            "INSERT INTO order_item (order_id, spec_id, qty, unit_price, sweetness, ice, remark) "
            "VALUES (%s,%s,%s,%s,%s,%s,%s)",
            item_rows, "order_item 订单明细")

        # 17. 库存流水：采购入库 + 销售扣减 -----------------------------------
        inbound_log_rows = []
        # 采购入库流水（按采购单门店）
        for idx, po in enumerate(po_rows, start=1):
            _, _, sid, emp_id, po_date, _, _, _ = po
            for pi in po_item_rows:
                if pi[0] == idx:
                    mid, qty = pi[1], pi[2]
                    before = stock_qty[(sid, mid)]
                    after = before + qty
                    stock_qty[(sid, mid)] = after
                    inbound_log_rows.append((
                        sid, mid, 1, qty, before, after,
                        2, idx, f"B{po_date.strftime('%Y%m%d')}", emp_id, po_date,
                    ))
        # 退货(4) / 报损(5) 流水：少量原料在营业期内退回或报损
        waste_log_rows = []
        for sid in store_ids:
            for _ in range(40):
                mid = rng.choice(material_ids)
                qty = rng.randint(10, 60)
                before = stock_qty[(sid, mid)]
                after = max(0, before - qty)
                stock_qty[(sid, mid)] = after
                ctype = rng.choice([4, 5])
                waste_log_rows.append((
                    sid, mid, ctype, -qty, before, after,
                    None, None, f"W{sid:03d}{len(waste_log_rows)+1:04d}",
                    rng.choice(emp_by_store[sid]),
                    _random_datetime((2026, 9, 1), (2026, 12, 9)),
                ))
        all_log_rows = inbound_log_rows + log_rows + waste_log_rows
        insert_many(
            cursor,
            "INSERT INTO stock_log (store_id, material_id, change_type, change_qty, before_qty, "
            "after_qty, ref_type, ref_id, batch_no, emp_id, log_time) "
            "VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s)",
            all_log_rows, "stock_log 库存流水")

        # 18. 日结报表 daily_settle -------------------------------------------
        settle_rows = []
        for (sid, day), agg in order_daily.items():
            revenue = round(agg["revenue"], 2)
            material_cost = round(agg["cost"], 2)
            settle_rows.append((sid, day, agg["count"], agg["cups"], revenue, material_cost))
        insert_many(
            cursor,
            "INSERT INTO daily_settle (store_id, settle_date, order_count, cup_count, revenue, "
            "material_cost) VALUES (%s,%s,%s,%s,%s,%s)",
            settle_rows, "daily_settle 日结报表")

        conn.commit()
        print("\n造数完成。")

        # 自检行数
        checks = {
            "store": targets["stores"],
            "employee": targets["employees"],
            "member": targets["members"],
            "product": targets["products"],
            "product_spec": len(spec_rows),
            "material": targets["materials"],
            "orders": targets["orders"],
            "order_item": len(item_rows),
            "stock_log": len(all_log_rows),
            "daily_settle": len(settle_rows),
        }
        print("\n行数自检：")
        for table, expect in checks.items():
            cursor.execute(f"SELECT COUNT(*) FROM `{table}`")
            actual = cursor.fetchone()[0]
            flag = "OK" if actual == expect else "不一致"
            print(f"  {table:<16} 期望 {expect:<7} 实际 {actual:<7} [{flag}]")

        if args.export_csv:
            print("\n导出样例 CSV：")
            export_csv(cursor)

    except Exception:
        conn.rollback()
        raise
    finally:
        cursor.close()
        conn.close()


if __name__ == "__main__":
    main()
