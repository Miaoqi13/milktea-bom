#!/usr/bin/env bash
# =============================================================================
# scripts/init_db.sh   一条命令初始化（成员 D）
#
# 用法（在仓库根目录）：
#   bash scripts/init_db.sh --sample     # seed.py 小样本：1000 会员 / 10000 订单（推荐演示）
#   bash scripts/init_db.sh --full       # seed.py 全量：5000 会员 / 80000 订单
#   bash scripts/init_db.sh --csv        # 仓库样例 CSV：300 单，等价于 sql/run_all.sql
#
# 连接参数全部读环境变量，密码不写进脚本：
#   export MILKTEA_DB_HOST=127.0.0.1 MILKTEA_DB_PORT=3306
#   export MILKTEA_DB_USER=root MILKTEA_DB_PASSWORD='***'
#   export MILKTEA_DB_NAME=milktea            # 可选
#   export MYSQL_PWD='***'                    # 也可用 mysql 客户端自己的变量
#
# 关键顺序（不要改）：
#   结构 → 视图/例程 → 【灌数】 → 触发器 07 → 事件 08
#   07 必须在历史订单之后建，否则 seed 的直接 INSERT 会被库存检查拦截。
# =============================================================================
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

DB_HOST="${MILKTEA_DB_HOST:-127.0.0.1}"
DB_PORT="${MILKTEA_DB_PORT:-3306}"
DB_USER="${MILKTEA_DB_USER:-root}"
DB_NAME="${MILKTEA_DB_NAME:-milktea}"

MODE="--sample"
case "${1:-}" in
  --sample|--full|--csv) MODE="$1" ;;
  "" ) MODE="--sample" ;;
  *) echo "未知参数：$1（可选 --sample / --full / --csv）" >&2; exit 2 ;;
esac

MYSQL=(mysql -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" --protocol=TCP --default-character-set=utf8mb4)

hr() { printf '\n──────── %s\n' "$1"; }

hr "0. 检查连接"
"${MYSQL[@]}" -e "SELECT VERSION() AS mysql_version;" >/dev/null
echo "连接正常：$DB_USER@$DB_HOST:$DB_PORT"

if [[ "$MODE" == "--csv" ]]; then
  hr "样例 CSV 路线：执行 sql/run_all.sql（需 --local-infile）"
  mysql -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" --protocol=TCP \
        --default-character-set=utf8mb4 --local-infile=1 < sql/run_all.sql
else
  hr "1. 建库 00_init.sql"
  "${MYSQL[@]}" < sql/00_init.sql

  hr "2. 建表 01_schema.sql"
  "${MYSQL[@]}" "$DB_NAME" < sql/01_schema.sql

  hr "3. 扩展表与会员支付补丁 patch/01_add_stock_warn.sql + patch/02_add_member_balance_password.sql"
  "${MYSQL[@]}" "$DB_NAME" < sql/patch/01_add_stock_warn.sql
  "${MYSQL[@]}" "$DB_NAME" < sql/patch/02_add_member_balance_password.sql

  hr "4. 基础主数据 02_seed.sql"
  "${MYSQL[@]}" "$DB_NAME" < sql/02_seed.sql

  hr "5. 视图与索引 05_view_index.sql"
  "${MYSQL[@]}" "$DB_NAME" < sql/05_view_index.sql

  hr "6. 函数与过程 06_proc_function.sql"
  "${MYSQL[@]}" "$DB_NAME" < sql/06_proc_function.sql

  hr "7. 造数 seed.py ${MODE}"
  MILKTEA_DB_HOST="$DB_HOST" MILKTEA_DB_PORT="$DB_PORT" \
  MILKTEA_DB_USER="$DB_USER" MILKTEA_DB_NAME="$DB_NAME" \
    python3 scripts/seed.py "$MODE"

  hr "8. 触发器 07_trigger.sql（必须在灌数之后）"
  "${MYSQL[@]}" "$DB_NAME" < sql/07_trigger.sql

  hr "9. 事件 08_event.sql"
  "${MYSQL[@]}" "$DB_NAME" < sql/08_event.sql
fi

hr "10. 验收自检"
"${MYSQL[@]}" "$DB_NAME" -e "
SELECT '表数量' AS item, COUNT(*) AS value, 19 AS expected
  FROM information_schema.tables
 WHERE table_schema = DATABASE() AND table_type = 'BASE TABLE'
UNION ALL SELECT '函数', COUNT(*), 2 FROM information_schema.routines
 WHERE routine_schema = DATABASE() AND routine_type = 'FUNCTION'
UNION ALL SELECT '过程', COUNT(*), 5 FROM information_schema.routines
 WHERE routine_schema = DATABASE() AND routine_type = 'PROCEDURE'
UNION ALL SELECT '触发器', COUNT(*), 4 FROM information_schema.triggers
 WHERE trigger_schema = DATABASE()
UNION ALL SELECT '事件', COUNT(*), 1 FROM information_schema.events
 WHERE event_schema = DATABASE()
UNION ALL SELECT '订单', COUNT(*), 0 FROM orders
UNION ALL SELECT '订单明细', COUNT(*), 0 FROM order_item;

SELECT fn_product_cost(1) AS fn_product_cost_1, fn_stock_cups(1,1) AS fn_stock_cups_1_1;
SELECT @@global.event_scheduler AS event_scheduler;
"

cat <<EOF

初始化完成。下一步：
  1. 事件调度器若为 OFF，用 DBA 账号执行一次：SET GLOBAL event_scheduler = ON;
  2. 启动应用（连接参数同样走环境变量）：
       MILKTEA_DB_HOST=$DB_HOST MILKTEA_DB_PORT=$DB_PORT \\
       MILKTEA_DB_USER=$DB_USER MILKTEA_DB_NAME=$DB_NAME \\
       python3 app/app.py
     浏览器打开 http://127.0.0.1:5000
EOF
