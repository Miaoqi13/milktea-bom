-- =============================================================================
-- 03_load.sql   数据库加载接口（数据与查询）
-- 对应实验 4.1：CSV -> LOAD DATA LOCAL INFILE 批量入库
--
-- 约定：
-- 1. CSV 统一放在 data/sample/ 目录，第一行为表头（IGNORE 1 LINES 跳过）。
-- 2. 字段分隔符 ','，字符串用双引号包裹，换行 '\n'。
-- 3. 用 REPLACE 导入：重复主键时覆盖旧行，重复导入不报错。
--    注意：REPLACE 适用于空表/基线初始化导入；在已有数据的库上重复导入
--    父表（如 category、supplier）时，若子表已引用该行，可能报 ERROR 1451
--    外键约束失败，这是 RESTRICT 约束的预期行为，不是文件解析错误。
-- 4. 生成列（purchase_item.amount / order_item.amount / daily_settle.gross_profit）
--    由数据库自己计算，CSV 里不要出现这些列，否则报 ERROR 3105。
--
-- 样例口径：
--   orders / order_item / daily_settle 按前 300 张订单一致导出，三者可对账；
--   stock_log / store_stock 等其余表是独立演示数据，不与这 300 单逐笔对账。
--   需要完整经营数据时，用 scripts/seed.py 重新造数。
--
-- 路径与连接：
--   使用 LOAD DATA LOCAL INFILE，文件由客户端读取，路径写成相对仓库根目录的
--   data/sample/xxx.csv，不写死本机绝对路径，换到其他电脑直接可用。
--   执行前先进入仓库根目录，再用允许 LOCAL 的客户端连接：
--     mysql -u root -p --local-infile=1 milktea < sql/03_load.sql
--   服务端需开启 local_infile：SET GLOBAL local_infile=ON;
--   （查看 SHOW VARIABLES LIKE 'local_infile';）
--
-- 报错处理：
--   提示 LOCAL 命令不允许：服务端 local_infile 未开，或客户端连接没带
--   --local-infile=1，按上面的连接方式重连即可。
-- =============================================================================

SET NAMES utf8mb4;
USE `milktea`;

-- 按外键依赖顺序加载：父表先入，子表后入，避免 ERROR 1452。

-- 1. 会员等级 member_level
LOAD DATA LOCAL INFILE 'data/sample/member_level.csv'
REPLACE INTO TABLE member_level
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(level_id, level_name, discount, upgrade_amount, remark);

-- 2. 商品品类 category
LOAD DATA LOCAL INFILE 'data/sample/category.csv'
REPLACE INTO TABLE category
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(category_name, sort_no, status);

-- 3. 原料类别 material_category
LOAD DATA LOCAL INFILE 'data/sample/material_category.csv'
REPLACE INTO TABLE material_category
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(mcat_name, sort_no);

-- 4. 供应商 supplier
LOAD DATA LOCAL INFILE 'data/sample/supplier.csv'
REPLACE INTO TABLE supplier
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(supplier_name, contact_person, phone, address, status);

-- 5. 门店 store
LOAD DATA LOCAL INFILE 'data/sample/store.csv'
REPLACE INTO TABLE store
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(store_code, store_name, city, address, phone, open_time, close_time, status);

-- 6. 员工 employee
LOAD DATA LOCAL INFILE 'data/sample/employee.csv'
REPLACE INTO TABLE employee
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(emp_no, store_id, emp_name, gender, phone, position, hire_date, status);

-- 7. 会员 member
LOAD DATA LOCAL INFILE 'data/sample/member.csv'
REPLACE INTO TABLE member
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(member_no, phone, nickname, gender, birthday, level_id, total_amount, points,
 balance, pay_password_hash, register_time, status);

-- 8. 单品 product
LOAD DATA LOCAL INFILE 'data/sample/product.csv'
REPLACE INTO TABLE product
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(product_code, product_name, category_id, description, base_price, is_on_sale);

-- 9. 商品规格 product_spec
LOAD DATA LOCAL INFILE 'data/sample/product_spec.csv'
REPLACE INTO TABLE product_spec
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(product_id, spec_name, size_ml, price, status);

-- 10. 原料 material
LOAD DATA LOCAL INFILE 'data/sample/material.csv'
REPLACE INTO TABLE material
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(material_code, material_name, mcat_id, supplier_id, unit, unit_price, shelf_life_days, status);

-- 11. 配方明细 recipe_item
LOAD DATA LOCAL INFILE 'data/sample/recipe_item.csv'
REPLACE INTO TABLE recipe_item
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(spec_id, material_id, qty, remark);

-- 12. 采购单 purchase_order
LOAD DATA LOCAL INFILE 'data/sample/purchase_order.csv'
REPLACE INTO TABLE purchase_order
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(po_no, supplier_id, store_id, emp_id, order_date, total_amount, status, remark);

-- 13. 采购明细 purchase_item（amount 为生成列，不导入）
LOAD DATA LOCAL INFILE 'data/sample/purchase_item.csv'
REPLACE INTO TABLE purchase_item
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(po_id, material_id, qty, unit_price);

-- 14. 门店库存 store_stock
LOAD DATA LOCAL INFILE 'data/sample/store_stock.csv'
REPLACE INTO TABLE store_stock
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(store_id, material_id, qty, safety_qty);

-- 15. 订单 orders（member_id 可空，空串转 NULL）
LOAD DATA LOCAL INFILE 'data/sample/orders.csv'
REPLACE INTO TABLE orders
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(order_no, store_id, @member_id, emp_id, order_time, order_type, total_qty,
 total_amount, discount_amount, pay_method, status, remark)
SET member_id = NULLIF(@member_id, '');

-- 16. 订单明细 order_item（amount 为生成列，不导入）
LOAD DATA LOCAL INFILE 'data/sample/order_item.csv'
REPLACE INTO TABLE order_item
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(order_id, spec_id, qty, unit_price, sweetness, ice, remark);

-- 17. 库存流水 stock_log
LOAD DATA LOCAL INFILE 'data/sample/stock_log.csv'
REPLACE INTO TABLE stock_log
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(store_id, material_id, change_type, change_qty, before_qty, after_qty,
 ref_type, ref_id, batch_no, emp_id, log_time);

-- 18. 日结报表 daily_settle（gross_profit 为生成列，不导入）
LOAD DATA LOCAL INFILE 'data/sample/daily_settle.csv'
REPLACE INTO TABLE daily_settle
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(store_id, settle_date, order_count, cup_count, revenue, material_cost);

-- 加载后自检：行数与种子脚本对得上即视为加载成功
SELECT 'store'        AS table_name, COUNT(*) AS cnt FROM store
UNION ALL SELECT 'employee',       COUNT(*) FROM employee
UNION ALL SELECT 'member',         COUNT(*) FROM member
UNION ALL SELECT 'product',        COUNT(*) FROM product
UNION ALL SELECT 'product_spec',   COUNT(*) FROM product_spec
UNION ALL SELECT 'material',       COUNT(*) FROM material
UNION ALL SELECT 'orders',         COUNT(*) FROM orders
UNION ALL SELECT 'order_item',     COUNT(*) FROM order_item
UNION ALL SELECT 'stock_log',      COUNT(*) FROM stock_log
UNION ALL SELECT 'daily_settle',   COUNT(*) FROM daily_settle;
