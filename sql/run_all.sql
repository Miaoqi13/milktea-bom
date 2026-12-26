-- =============================================================================
-- run_all.sql    一键初始化脚本（成员 D 独占维护）
--
-- 用法（必须在仓库根目录执行，SOURCE 与 LOAD DATA LOCAL 的相对路径都相对当前目录）：
--     mysql --local-infile=1 -u root -p < sql/run_all.sql
--
-- 执行顺序（顺序本身就是知识点，不要随意调换）：
--     00_init → 01_schema → patch/01_add_stock_warn → patch/02_add_member_balance_password → 02_seed（基础主数据）
--     → 05_view_index → 06_proc_function → 10_delete_order
--     → 【数据步骤】样例 CSV 灌入（必须在这里，见下方说明）
--     → 07_trigger → 08_event → 09_security（三个演示账号，必须有 CREATE USER 权限）
--
-- 为什么 07 必须在数据之后：
--     seed.py 和 03_load.sql 都是直接 INSERT 历史订单，不走 sp_place_order。
--     如果先建 trg_orderitem_check_stock / trg_orderitem_deduct，
--     历史订单会被"按当前库存检查并扣料"拦下来：轻则报 45000，重则把演示数据扣乱。
--
-- 两条数据路线：
--   A. 样例 CSV（本文件内置，自动执行）：300 单 / 926 条明细 / 234 行日结，
--      执行完就是一个能对账的演示库，适合课堂验收。
--   B. seed.py 造数（数据量更大、可复现）：
--      本文件跑到数据守卫会停住，按提示执行
--          python scripts/seed.py --sample
--          mysql ... < sql/07_trigger.sql
--          mysql ... < sql/08_event.sql
--      或者直接用一条命令：bash scripts/init_db.sh --sample
--
-- 安全守卫：
--     orders 为空时脚本主动 SIGNAL 中止，不会在空库上创建 07 的触发器。
--     这是为了防止"先建触发器、后灌历史订单"把数据扣乱。
-- =============================================================================

SET NAMES utf8mb4;

-- ---------------------------------------------------------------- 0. 建库建表
SOURCE sql/00_init.sql;

-- 0.1 清理旧对象：让 run_all 可以反复执行（06/07/08 只 CREATE 不 DROP，
--     不先清理会在第二次执行时报 ERROR 1304 procedure already exists）
USE milktea;

DROP EVENT     IF EXISTS ev_daily_settle;
DROP TRIGGER   IF EXISTS trg_orderitem_check_stock;
DROP TRIGGER   IF EXISTS trg_orderitem_deduct;
DROP TRIGGER   IF EXISTS trg_order_cancel_rollback;
DROP TRIGGER   IF EXISTS trg_stock_warn;
DROP PROCEDURE IF EXISTS sp_place_order;
DROP PROCEDURE IF EXISTS sp_cancel_order;
DROP PROCEDURE IF EXISTS sp_daily_settle;
DROP PROCEDURE IF EXISTS sp_member_upgrade;
DROP PROCEDURE IF EXISTS sp_restock_suggest;
DROP PROCEDURE IF EXISTS sp_delete_order;
DROP PROCEDURE IF EXISTS sp_run_all_guard;
DROP FUNCTION  IF EXISTS fn_product_cost;
DROP FUNCTION  IF EXISTS fn_stock_cups;
DROP VIEW      IF EXISTS v_product_cost;
DROP VIEW      IF EXISTS v_store_stock_warn;
DROP VIEW      IF EXISTS v_daily_sales;
DROP VIEW      IF EXISTS v_hot_product;
DROP VIEW      IF EXISTS v_member_consume;
DROP VIEW      IF EXISTS v_on_sale_product;
DROP VIEW      IF EXISTS v_category_sales;

SOURCE sql/01_schema.sql;
SOURCE sql/patch/01_add_stock_warn.sql;
SOURCE sql/patch/02_add_member_balance_password.sql;

-- ---------------------------------------------------------------- 1. 基础主数据
-- 注意：样例 CSV 路线不执行 02_seed.sql。
-- 02_seed 会先写入 5 条会员等级、8 家门店这类最小基线；随后 CSV 用 REPLACE
-- 覆盖同名唯一键时，MySQL 是"删旧行 + 插新行"，自增主键会被换掉（门店 1—8 变成 9—16），
-- 子表 employee.store_id 还指着旧 ID，于是报 ERROR 1452。
-- 所以 CSV 路线从空表开始整表加载；02_seed 属于 seed.py 路线（见 scripts/init_db.sh）。

SET FOREIGN_KEY_CHECKS = 0;
TRUNCATE TABLE daily_settle;
TRUNCATE TABLE stock_log;
TRUNCATE TABLE order_item;
TRUNCATE TABLE orders;
TRUNCATE TABLE store_stock;
TRUNCATE TABLE purchase_item;
TRUNCATE TABLE purchase_order;
TRUNCATE TABLE recipe_item;
TRUNCATE TABLE material;
TRUNCATE TABLE supplier;
TRUNCATE TABLE material_category;
TRUNCATE TABLE product_spec;
TRUNCATE TABLE product;
TRUNCATE TABLE category;
TRUNCATE TABLE member;
TRUNCATE TABLE member_level;
TRUNCATE TABLE employee;
TRUNCATE TABLE store;
TRUNCATE TABLE stock_warn;
SET FOREIGN_KEY_CHECKS = 1;

-- ---------------------------------------------------------------- 2. 视图与例程
SOURCE sql/05_view_index.sql;
SOURCE sql/06_proc_function.sql;
SOURCE sql/10_delete_order.sql;

-- ---------------------------------------------------------------- 3. 数据步骤
-- 与 03_load.sql 等价，只把 LOAD DATA INFILE 换成 LOAD DATA LOCAL INFILE，
-- 并把绝对路径换成仓库相对路径 data/sample/（需 mysql --local-infile=1）。
-- 若改用 seed.py 路线，本节会因文件不存在或跳过而失败，请直接看路线 B。

-- 样例 CSV 的 300 单是从全量 seed（5000 会员）里导出的，而 member.csv 只有 1000 行，
-- orders.member_id 会指向不存在的会员。这里先关外键检查导入，再按 member 表把越界
-- 会员修正为散客（NULL），最后恢复外键校验 —— 否则 ERROR 1452 会中断脚本。
SET FOREIGN_KEY_CHECKS = 0;

LOAD DATA LOCAL INFILE 'data/sample/member_level.csv' REPLACE INTO TABLE member_level
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' LINES TERMINATED BY '\n' IGNORE 1 LINES
  (level_id, level_name, discount, upgrade_amount, remark);

LOAD DATA LOCAL INFILE 'data/sample/category.csv' REPLACE INTO TABLE category
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' LINES TERMINATED BY '\n' IGNORE 1 LINES
  (category_name, sort_no, status);

LOAD DATA LOCAL INFILE 'data/sample/material_category.csv' REPLACE INTO TABLE material_category
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' LINES TERMINATED BY '\n' IGNORE 1 LINES
  (mcat_name, sort_no);

LOAD DATA LOCAL INFILE 'data/sample/supplier.csv' REPLACE INTO TABLE supplier
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' LINES TERMINATED BY '\n' IGNORE 1 LINES
  (supplier_name, contact_person, phone, address, status);

LOAD DATA LOCAL INFILE 'data/sample/store.csv' REPLACE INTO TABLE store
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' LINES TERMINATED BY '\n' IGNORE 1 LINES
  (store_code, store_name, city, address, phone, open_time, close_time, status);

LOAD DATA LOCAL INFILE 'data/sample/employee.csv' REPLACE INTO TABLE employee
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' LINES TERMINATED BY '\n' IGNORE 1 LINES
  (emp_no, store_id, emp_name, gender, phone, position, hire_date, status);

LOAD DATA LOCAL INFILE 'data/sample/member.csv' REPLACE INTO TABLE member
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' LINES TERMINATED BY '\n' IGNORE 1 LINES
  (member_no, phone, nickname, gender, birthday, level_id, total_amount, points,
   balance, pay_password_hash, register_time, status);

LOAD DATA LOCAL INFILE 'data/sample/product.csv' REPLACE INTO TABLE product
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' LINES TERMINATED BY '\n' IGNORE 1 LINES
  (product_code, product_name, category_id, description, base_price, is_on_sale);

LOAD DATA LOCAL INFILE 'data/sample/product_spec.csv' REPLACE INTO TABLE product_spec
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' LINES TERMINATED BY '\n' IGNORE 1 LINES
  (product_id, spec_name, size_ml, price, status);

LOAD DATA LOCAL INFILE 'data/sample/material.csv' REPLACE INTO TABLE material
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' LINES TERMINATED BY '\n' IGNORE 1 LINES
  (material_code, material_name, mcat_id, supplier_id, unit, unit_price, shelf_life_days, status);

LOAD DATA LOCAL INFILE 'data/sample/recipe_item.csv' REPLACE INTO TABLE recipe_item
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' LINES TERMINATED BY '\n' IGNORE 1 LINES
  (spec_id, material_id, qty, remark);

LOAD DATA LOCAL INFILE 'data/sample/purchase_order.csv' REPLACE INTO TABLE purchase_order
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' LINES TERMINATED BY '\n' IGNORE 1 LINES
  (po_no, supplier_id, store_id, emp_id, order_date, total_amount, status, remark);

LOAD DATA LOCAL INFILE 'data/sample/purchase_item.csv' REPLACE INTO TABLE purchase_item
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' LINES TERMINATED BY '\n' IGNORE 1 LINES
  (po_id, material_id, qty, unit_price);

LOAD DATA LOCAL INFILE 'data/sample/store_stock.csv' REPLACE INTO TABLE store_stock
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' LINES TERMINATED BY '\n' IGNORE 1 LINES
  (store_id, material_id, qty, safety_qty);

-- orders.csv 的散客单把 member_id 写成空串（不是 \N）。严格模式下空串塞进 INT
-- 会报 ERROR 1366，所以这一列先读进会话变量，再用 NULLIF 转成 NULL，其余列原样回填。
-- 写法与 03_load.sql 保持一致（B 侧已确认口径：CSV 保持空串，加载时转 NULL）。
LOAD DATA LOCAL INFILE 'data/sample/orders.csv' REPLACE INTO TABLE orders
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' LINES TERMINATED BY '\n' IGNORE 1 LINES
  (@order_no, @store_id, @member_id, @emp_id, @order_time, @order_type, @total_qty,
   @total_amount, @discount_amount, @pay_method, @status, @remark)
  SET order_no        = @order_no,
      store_id        = @store_id,
      member_id       = NULLIF(@member_id, ''),
      emp_id          = NULLIF(@emp_id, ''),
      order_time      = @order_time,
      order_type      = @order_type,
      total_qty       = @total_qty,
      total_amount    = @total_amount,
      discount_amount = @discount_amount,
      pay_method      = @pay_method,
      status          = @status,
      remark          = NULLIF(@remark, '');

LOAD DATA LOCAL INFILE 'data/sample/order_item.csv' REPLACE INTO TABLE order_item
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' LINES TERMINATED BY '\n' IGNORE 1 LINES
  (order_id, spec_id, qty, unit_price, sweetness, ice, remark);

LOAD DATA LOCAL INFILE 'data/sample/stock_log.csv' REPLACE INTO TABLE stock_log
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' LINES TERMINATED BY '\n' IGNORE 1 LINES
  (store_id, material_id, change_type, change_qty, before_qty, after_qty,
   ref_type, ref_id, batch_no, emp_id, log_time);

LOAD DATA LOCAL INFILE 'data/sample/daily_settle.csv' REPLACE INTO TABLE daily_settle
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' LINES TERMINATED BY '\n' IGNORE 1 LINES
  (store_id, settle_date, order_count, cup_count, revenue, material_cost);

SET FOREIGN_KEY_CHECKS = 1;

-- 兜底：万一 CSV 再次导出成越界会员 / 越界员工，这里把外键拉回成立。
-- 现口径下 member.csv 已是全量 5000 行（覆盖 orders 引用的最大 member_id 4981），
-- 正常情况下这三条一行都改不到。
UPDATE orders o
  LEFT JOIN member m ON m.member_id = o.member_id
   SET o.member_id = NULL
 WHERE o.member_id IS NOT NULL AND m.member_id IS NULL;

UPDATE orders o
  LEFT JOIN employee e ON e.emp_id = o.emp_id
   SET o.emp_id = NULL
 WHERE o.emp_id IS NOT NULL AND e.emp_id IS NULL;

DELETE oi FROM order_item oi
  LEFT JOIN orders o ON o.order_id = oi.order_id
 WHERE o.order_id IS NULL;

-- ---------------------------------------------------------------- 4. 数据守卫
DROP PROCEDURE IF EXISTS sp_run_all_guard;

DELIMITER $$
CREATE PROCEDURE sp_run_all_guard()
BEGIN
    DECLARE v_orders INT UNSIGNED DEFAULT 0;
    SELECT COUNT(*) INTO v_orders FROM orders;
    IF v_orders = 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'run_all 停在 07 之前：orders 仍为空。请先 python scripts/seed.py --sample，再单独执行 sql/07_trigger.sql 与 sql/08_event.sql（或改用 bash scripts/init_db.sh --sample）';
    END IF;
END$$
DELIMITER ;

CALL sp_run_all_guard();
DROP PROCEDURE sp_run_all_guard;

-- ---------------------------------------------------------------- 5. 规则与调度
SOURCE sql/07_trigger.sql;
SOURCE sql/08_event.sql;

-- 三个演示账号（mt_readonly / mt_cashier / mt_manager）：CREATE USER + GRANT，
-- 必须用有 CREATE USER 权限的账号（root）跑；脚本自己会先 DROP USER IF EXISTS，
-- 可反复执行。只用 mtapp 跑本文件时会在这一步报 1044，属于预期，不影响前面所有对象。
SOURCE sql/09_security.sql;

-- 事件调度器需要全局开关，普通账号无权限时由 DBA 执行一次：
--   SET GLOBAL event_scheduler = ON;
SELECT @@global.event_scheduler AS event_scheduler;

-- ---------------------------------------------------------------- 6. 自检
SELECT COUNT(*) AS table_count
  FROM information_schema.tables
 WHERE table_schema = 'milktea' AND table_type = 'BASE TABLE';

SELECT routine_type, COUNT(*) AS cnt
  FROM information_schema.routines
 WHERE routine_schema = 'milktea'
 GROUP BY routine_type;

SELECT COUNT(*) AS trigger_count
  FROM information_schema.triggers
 WHERE trigger_schema = 'milktea';

SELECT event_name, status, interval_value, interval_field
  FROM information_schema.events
 WHERE event_schema = 'milktea';

SELECT fn_product_cost(1) AS fn_product_cost_1,
       fn_stock_cups(1, 1) AS fn_stock_cups_1_1;

SELECT 'orders'      AS table_name, COUNT(*) AS cnt FROM orders
UNION ALL SELECT 'order_item',   COUNT(*) FROM order_item
UNION ALL SELECT 'stock_log',    COUNT(*) FROM stock_log
UNION ALL SELECT 'daily_settle', COUNT(*) FROM daily_settle;

-- 09_security 的产物：三个演示账号应各 1 行（共 3）
SELECT COUNT(*) AS security_account_count
  FROM mysql.user
 WHERE user IN ('mt_readonly', 'mt_cashier', 'mt_manager');
