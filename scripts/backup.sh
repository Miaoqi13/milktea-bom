#!/usr/bin/env bash
# =============================================================================
# scripts/backup.sh   数据库备份与恢复（成员 B，对应实验 4.2）
#
# 功能：
#   1. 全库 mysqldump 备份（含存储过程 / 触发器 / 事件）
#   2. 单表备份（默认 orders）
#   3. 从备份文件恢复
#   4. 演示场景：备份 -> 删除订单 -> 十秒内恢复 -> 核对行数
#
# 用法：
#   bash scripts/backup.sh full                 # 全库备份
#   bash scripts/backup.sh table orders         # 单表备份
#   bash scripts/backup.sh restore <备份文件>    # 从文件恢复
#   bash scripts/backup.sh demo                 # 备份-删除-恢复演示
#
# 连接参数读环境变量，密码通过 MYSQL_PWD 传入，不要写进脚本：
#   export MILKTEA_DB_HOST=127.0.0.1 MILKTEA_DB_PORT=3306 MILKTEA_DB_USER=root
#   export MYSQL_PWD=你的密码
# =============================================================================
set -euo pipefail

DB_HOST="${MILKTEA_DB_HOST:-127.0.0.1}"
DB_PORT="${MILKTEA_DB_PORT:-3306}"
DB_USER="${MILKTEA_DB_USER:-root}"
DB_NAME="${MILKTEA_DB_NAME:-milktea}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BACKUP_DIR="${BACKUP_DIR:-$SCRIPT_DIR/../backup}"
TS="$(date +%Y%m%d_%H%M%S)"
mkdir -p "$BACKUP_DIR"

# 通用连接参数：--single-transaction 保证 InnoDB 一致性快照，不锁表
COMMON=(--host="$DB_HOST" --port="$DB_PORT" --user="$DB_USER" --single-transaction
        --set-gtid-purged=OFF)

dump_full() {
    local out="$BACKUP_DIR/full_${DB_NAME}_${TS}.sql"
    mysqldump "${COMMON[@]}" --routines --triggers --events "$DB_NAME" > "$out"
    echo "[全库备份] $out"
}

dump_table() {
    local table="${1:?请指定表名}"
    local out="$BACKUP_DIR/${table}_${TS}.sql"
    mysqldump "${COMMON[@]}" "$DB_NAME" "$table" > "$out"
    echo "[单表备份] $out"
}

restore() {
    local file="${1:?请指定备份文件路径}"
    mysql --host="$DB_HOST" --port="$DB_PORT" --user="$DB_USER" "$DB_NAME" < "$file"
    echo "[恢复完成] $file"
}

case "${1:-full}" in
    full)
        dump_full
        ;;
    table)
        dump_table "${2:-orders}"
        ;;
    restore)
        restore "${2:-}"
        ;;
    demo)
        # 现场演示第四幕：先备份，再删订单，十秒内恢复并核对行数
        dump_full
        echo "[演示] 删除 order_item 与 orders ..."
        mysql --host="$DB_HOST" --port="$DB_PORT" --user="$DB_USER" "$DB_NAME" \
            -e "DELETE FROM order_item; DELETE FROM orders;"
        echo "[演示] 开始从备份恢复 ..."
        restore "$BACKUP_DIR/full_${DB_NAME}_${TS}.sql"
        mysql --host="$DB_HOST" --port="$DB_PORT" --user="$DB_USER" "$DB_NAME" -e \
            "SELECT (SELECT COUNT(*) FROM orders) AS orders_cnt,
                    (SELECT COUNT(*) FROM order_item) AS item_cnt;"
        echo "[演示] 恢复后行数与备份前一致即通过。"
        ;;
    *)
        echo "用法: $0 [full|table <表名>|restore <备份文件>|demo]"
        exit 1
        ;;
esac
