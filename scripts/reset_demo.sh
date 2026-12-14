#!/usr/bin/env bash
# =============================================================================
# scripts/reset_demo.sh   演示环境重置（成员 D）
#
# 用法（在仓库根目录）：
#   bash scripts/reset_demo.sh --sample   # 默认：回到 seed.py 小样本基线（1000 会员 / 10000 订单）
#   bash scripts/reset_demo.sh --full     # 回到 seed.py 全量基线
#   bash scripts/reset_demo.sh --csv      # 回到样例 CSV 基线（300 单，直接调 sql/reset_demo.sql）
#   bash scripts/reset_demo.sh --sample --shortage
#                                        # 额外把门店 1、珍珠奶茶中杯主料调到 3，用于第二幕缺料演示
#
# 为什么不能直接重跑 seed.py：
#   seed.py 用 INSERT 灌历史订单，07 的 trg_orderitem_check_stock 会按当前库存拦下来。
#   所以顺序必须是：先删 4 个触发器 → 灌数 → 重建 07/08。
#
# 重置的判定标准（交接文档 D-2）：
#   连续执行两次，订单数、明细数、库存合计、日结行数完全一致。
# =============================================================================
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

DB_HOST="${MILKTEA_DB_HOST:-127.0.0.1}"
DB_PORT="${MILKTEA_DB_PORT:-3306}"
DB_USER="${MILKTEA_DB_USER:-root}"
DB_NAME="${MILKTEA_DB_NAME:-milktea}"

MODE="--sample"
SHORTAGE=0
for arg in "$@"; do
  case "$arg" in
    --sample|--full|--csv) MODE="$arg" ;;
    --shortage) SHORTAGE=1 ;;
    *) echo "未知参数：$arg" >&2; exit 2 ;;
  esac
done

MYSQL=(mysql -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" --protocol=TCP --default-character-set=utf8mb4)
hr() { printf '\n──────── %s\n' "$1"; }

if [[ "$MODE" == "--csv" ]]; then
  hr "样例 CSV 基线：执行 sql/reset_demo.sql（内部复用 run_all.sql）"
  mysql -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" --protocol=TCP \
        --default-character-set=utf8mb4 --local-infile=1 < sql/reset_demo.sql
else
  hr "1. 删除 4 个触发器（否则重跑 seed 会被库存检查拦截）"
  "${MYSQL[@]}" "$DB_NAME" -e "
DROP TRIGGER IF EXISTS trg_orderitem_check_stock;
DROP TRIGGER IF EXISTS trg_orderitem_deduct;
DROP TRIGGER IF EXISTS trg_order_cancel_rollback;
DROP TRIGGER IF EXISTS trg_stock_warn;
DELETE FROM stock_warn;
SELECT COUNT(*) AS triggers_left FROM information_schema.triggers
 WHERE trigger_schema = DATABASE();"

  hr "2. 重跑 seed.py ${MODE}（seed 自己会清空 18 张业务表）"
  MILKTEA_DB_HOST="$DB_HOST" MILKTEA_DB_PORT="$DB_PORT" \
  MILKTEA_DB_USER="$DB_USER" MILKTEA_DB_NAME="$DB_NAME" \
    python3 scripts/seed.py "$MODE"

  hr "3. 重建触发器 07_trigger.sql"
  "${MYSQL[@]}" "$DB_NAME" < sql/07_trigger.sql

  hr "4. 重建事件 08_event.sql"
  "${MYSQL[@]}" "$DB_NAME" < sql/08_event.sql
fi

if [[ "$SHORTAGE" == "1" ]]; then
  hr "5. 缺料场景：门店 1 · 珍珠奶茶中杯主料 → 3"
  "${MYSQL[@]}" "$DB_NAME" -e "
UPDATE store_stock ss
  JOIN (SELECT material_id FROM recipe_item
         WHERE spec_id = 1 ORDER BY qty DESC LIMIT 1) r
    ON r.material_id = ss.material_id
   SET ss.qty = 3
 WHERE ss.store_id = 1;
SELECT m.material_name, ss.qty FROM store_stock ss
  JOIN material m ON m.material_id = ss.material_id
 WHERE ss.store_id = 1 ORDER BY ss.qty LIMIT 3;"
fi

hr "6. 基线快照（连续两次 reset 应完全一致）"
"${MYSQL[@]}" "$DB_NAME" -e "
SELECT 'orders' AS item, COUNT(*) AS cnt, COALESCE(SUM(total_amount),0) AS amount FROM orders
UNION ALL SELECT 'order_item', COUNT(*), 0 FROM order_item
UNION ALL SELECT 'stock_log', COUNT(*), 0 FROM stock_log
UNION ALL SELECT 'store_stock 合计', COUNT(*), ROUND(SUM(qty),3) FROM store_stock
UNION ALL SELECT 'daily_settle', COUNT(*), ROUND(SUM(revenue),2) FROM daily_settle;

SELECT '测试订单 10001' AS check_item, COUNT(*) AS cnt FROM orders WHERE order_id = 10001
UNION ALL SELECT '零值日结行', COUNT(*) FROM daily_settle WHERE revenue = 0
UNION ALL SELECT '触发器', COUNT(*) FROM information_schema.triggers WHERE trigger_schema = DATABASE()
UNION ALL SELECT '事件', COUNT(*) FROM information_schema.events WHERE event_schema = DATABASE();

SELECT fn_product_cost(1) AS fn_product_cost_1, fn_stock_cups(1,1) AS fn_stock_cups_1_1;
SELECT @@global.event_scheduler AS event_scheduler;"
