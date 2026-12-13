-- 一键初始化脚本（D 独占维护）
-- 用法: mysql -u root -p < sql/run_all.sql
SOURCE sql/00_init.sql;
SOURCE sql/01_schema.sql;
SOURCE sql/patch/01_add_stock_warn.sql;
