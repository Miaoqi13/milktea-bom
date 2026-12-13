-- =============================================================================
-- 03_load.sql   数据库加载接口（成员 B）
-- 对应实验 4.1：CSV -> LOAD DATA INFILE 批量入库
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
-- 路径说明：
--   LOAD DATA INFILE 要求绝对路径。执行前把下面每条语句里的
--   'D:/Users/HP/Downloads/milktea-bom/data/sample/' 批量替换成本机
--   data/sample 目录的真实绝对路径（Windows 路径用正斜杠 '/'）。
--
-- 报错处理：
--   ERROR 1290 / secure-file-priv：文件不在 MySQL 允许目录里。
--   解决办法二选一：
--     ① 把 CSV 放到 SHOW VARIABLES LIKE 'secure_file_priv'; 显示的目录；
--     ② 改用本文件末尾注释的 LOAD DATA LOCAL INFILE 降级版本（走客户端上传，
--        不受服务端目录限制）。LOCAL 还需同时满足：
--        服务端 SET GLOBAL local_infile=ON（查看 SHOW VARIABLES LIKE 'local_infile'），
--        客户端用 mysql --local-infile=1 连接。
-- =============================================================================

SET NAMES utf8mb4;
USE `milktea`;

-- 按外键依赖顺序加载：父表先入，子表后入，避免 ERROR 1452。
-- 下面路径前缀按本机实际情况统一替换。

-- 1. 会员等级 member_level
LOAD DATA INFILE 'D:/Users/HP/Downloads/milktea-bom/data/sample/member_level.csv'
REPLACE INTO TABLE member_level
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(level_id, level_name, discount, upgrade_amount, remark);

-- 2. 商品品类 category
LOAD DATA INFILE 'D:/Users/HP/Downloads/milktea-bom/data/sample/category.csv'
REPLACE INTO TABLE category
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(category_name, sort_no, status);

-- 3. 原料类别 material_category
LOAD DATA INFILE 'D:/Users/HP/Downloads/milktea-bom/data/sample/material_category.csv'
REPLACE INTO TABLE material_category
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(mcat_name, sort_no);

-- 4. 供应商 supplier
LOAD DATA INFILE 'D:/Users/HP/Downloads/milktea-bom/data/sample/supplier.csv'
REPLACE INTO TABLE supplier
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(supplier_name, contact_person, phone, address, status);

-- 5. 门店 store
LOAD DATA INFILE 'D:/Users/HP/Downloads/milktea-bom/data/sample/store.csv'
REPLACE INTO TABLE store
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(store_code, store_name, city, address, phone, open_time, close_time, status);

-- 6. 员工 employee
LOAD DATA INFILE 'D:/Users/HP/Downloads/milktea-bom/data/sample/employee.csv'
REPLACE INTO TABLE employee
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(emp_no, store_id, emp_name, gender, phone, position, hire_date, status);

-- 7. 会员 member
LOAD DATA INFILE 'D:/Users/HP/Downloads/milktea-bom/data/sample/member.csv'
REPLACE INTO TABLE member
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(member_no, phone, nickname, gender, birthday, level_id, total_amount, points, register_time, status);

-- 8. 单品 product
LOAD DATA INFILE 'D:/Users/HP/Downloads/milktea-bom/data/sample/product.csv'
REPLACE INTO TABLE product
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(product_code, product_name, category_id, description, base_price, is_on_sale);

-- 9. 商品规格 product_spec
LOAD DATA INFILE 'D:/Users/HP/Downloads/milktea-bom/data/sample/product_spec.csv'
REPLACE INTO TABLE product_spec
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(product_id, spec_name, size_ml, price, status);

-- 10. 原料 material
LOAD DATA INFILE 'D:/Users/HP/Downloads/milktea-bom/data/sample/material.csv'
REPLACE INTO TABLE material
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(material_code, material_name, mcat_id, supplier_id, unit, unit_price, shelf_life_days, status);

-- 11. 配方明细 recipe_item
LOAD DATA INFILE 'D:/Users/HP/Downloads/milktea-bom/data/sample/recipe_item.csv'
REPLACE INTO TABLE recipe_item
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(spec_id, material_id, qty, remark);

-- 12. 采购单 purchase_order
LOAD DATA INFILE 'D:/Users/HP/Downloads/milktea-bom/data/sample/purchase_order.csv'
REPLACE INTO TABLE purchase_order
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(po_no, supplier_id, store_id, emp_id, order_date, total_amount, status, remark);

-- 13. 采购明细 purchase_item（amount 为生成列，不导入）
LOAD DATA INFILE 'D:/Users/HP/Downloads/milktea-bom/data/sample/purchase_item.csv'
REPLACE INTO TABLE purchase_item
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(po_id, material_id, qty, unit_price);

-- 14. 门店库存 store_stock
LOAD DATA INFILE 'D:/Users/HP/Downloads/milktea-bom/data/sample/store_stock.csv'
REPLACE INTO TABLE store_stock
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(store_id, material_id, qty, safety_qty);

-- 15. 订单 orders
LOAD DATA INFILE 'D:/Users/HP/Downloads/milktea-bom/data/sample/orders.csv'
REPLACE INTO TABLE orders
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(order_no, store_id, member_id, emp_id, order_time, order_type, total_qty,
 total_amount, discount_amount, pay_method, status, remark);

-- 16. 订单明细 order_item（amount 为生成列，不导入）
LOAD DATA INFILE 'D:/Users/HP/Downloads/milktea-bom/data/sample/order_item.csv'
REPLACE INTO TABLE order_item
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(order_id, spec_id, qty, unit_price, sweetness, ice, remark);

-- 17. 库存流水 stock_log
LOAD DATA INFILE 'D:/Users/HP/Downloads/milktea-bom/data/sample/stock_log.csv'
REPLACE INTO TABLE stock_log
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(store_id, material_id, change_type, change_qty, before_qty, after_qty,
 ref_type, ref_id, batch_no, emp_id, log_time);

-- 18. 日结报表 daily_settle（gross_profit 为生成列，不导入）
LOAD DATA INFILE 'D:/Users/HP/Downloads/milktea-bom/data/sample/daily_settle.csv'
REPLACE INTO TABLE daily_settle
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(store_id, settle_date, order_count, cup_count, revenue, material_cost);

-- -----------------------------------------------------------------------------
-- 降级版本：LOAD DATA LOCAL INFILE（secure-file-priv 报错时启用）
-- 把上面的 LOAD DATA INFILE 全部替换成下面这种写法即可：
--   ① 服务端不需要放开目录限制；
--   ② 客户端连接时需允许 LOCAL（mysql 命令行默认允许）；
--   ③ 同样保留 REPLACE、IGNORE 1 LINES 与字段分隔符设置。
--
-- 示例（以 store.csv 为例，其余表照搬）：
--
-- LOAD DATA LOCAL INFILE 'D:/Users/HP/Downloads/milktea-bom/data/sample/store.csv'
-- REPLACE INTO TABLE store
-- FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
-- LINES TERMINATED BY '\n'
-- IGNORE 1 LINES
-- (store_code, store_name, city, address, phone, open_time, close_time, status);
-- -----------------------------------------------------------------------------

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
UNION ALL SELECT 'daily_settle',    COUNT(*) FROM daily_settle;
