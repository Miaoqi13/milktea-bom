-- =============================================================================
-- reset_demo.sql    演示环境重置（成员 D）
--
-- 用法（必须在仓库根目录执行）：
--     mysql --local-infile=1 -u root -p < sql/reset_demo.sql
--
-- 作用：把 milktea 库恢复到「演示前基线」，可以连续执行任意次：
--     19 张表 / 2 函数 / 5 过程 / 4 触发器 / 1 事件全部重建；
--     订单、明细、库存、日结回到 data/sample 的固定 300 单基线；
--     订单 10001 与 2026-12-12 的零值日结这类测试痕迹被清掉。
--
-- 方案说明：
--   本文件不依赖 mysqldump 快照，而是复用 run_all.sql 从仓库脚本重建，
--   所以「重置」和「初始化」永远是同一份基线，不会出现快照过期的问题。
--   如果你演示时用的是 seed.py 造的 1 万单数据（数据量更大），
--   请改用 bash scripts/reset_demo.sh --sample，它走的是
--   「删触发器 → 重跑 seed.py → 重建 07/08」这条路线。
--
-- 缺料场景（第二幕）默认不打开，需要时手工执行文件末尾那一段。
-- =============================================================================

SET NAMES utf8mb4;

-- ---------------------------------------------------------------- 1. 重建基线
SOURCE sql/run_all.sql;

-- ---------------------------------------------------------------- 2. 清测试痕迹
-- run_all 重建后本来就没有这些痕迹；保留这段是为了单独排查时也安全。
USE milktea;

DELETE FROM stock_log WHERE ref_type = 1 AND ref_id = 10001;
DELETE FROM order_item WHERE order_id = 10001;
DELETE FROM orders     WHERE order_id = 10001;
DELETE FROM daily_settle
 WHERE settle_date = '2026-12-12' AND revenue = 0 AND order_count = 0;

-- ---------------------------------------------------------------- 3. 基线断言
SELECT '残留订单 10001' AS check_item, COUNT(*) AS cnt, 0 AS expected
  FROM orders WHERE order_id = 10001
UNION ALL
SELECT '零值日结行（2026-12-12）', COUNT(*), 0
  FROM daily_settle WHERE settle_date = '2026-12-12' AND revenue = 0
UNION ALL
SELECT '表数量', COUNT(*), 19
  FROM information_schema.tables
 WHERE table_schema = 'milktea' AND table_type = 'BASE TABLE'
UNION ALL
SELECT '函数', COUNT(*), 2
  FROM information_schema.routines
 WHERE routine_schema = 'milktea' AND routine_type = 'FUNCTION'
UNION ALL
SELECT '过程', COUNT(*), 5
  FROM information_schema.routines
 WHERE routine_schema = 'milktea' AND routine_type = 'PROCEDURE'
UNION ALL
SELECT '触发器', COUNT(*), 4
  FROM information_schema.triggers WHERE trigger_schema = 'milktea'
UNION ALL
SELECT '事件', COUNT(*), 1
  FROM information_schema.events WHERE event_schema = 'milktea'
UNION ALL
SELECT '订单', COUNT(*), 300 FROM orders
UNION ALL
SELECT '订单明细', COUNT(*), 929 FROM order_item
UNION ALL
SELECT '日结', COUNT(*), 230 FROM daily_settle;

SELECT fn_product_cost(1) AS fn_product_cost_1,
       fn_stock_cups(1, 1) AS fn_stock_cups_1_1;

-- ---------------------------------------------------------------- 4. 缺料场景（手工）
-- 演示第二幕「数据库拒绝交易」时，把门店 1、珍珠奶茶中杯用的主料调到 3，
-- 再去收银台下同一款，就能看到中文错误「原料不足：… 需要 …，当前库存 3.000」。
-- 用完执行 reset_demo.sql 或 reset_demo.sh 恢复。
--
-- UPDATE store_stock ss
--   JOIN (SELECT material_id FROM recipe_item
--          WHERE spec_id = 1 ORDER BY qty DESC LIMIT 1) r
--     ON r.material_id = ss.material_id
--    SET ss.qty = 3
--  WHERE ss.store_id = 1;
-- SELECT material_id, qty FROM store_stock WHERE store_id = 1
--  ORDER BY qty LIMIT 5;
