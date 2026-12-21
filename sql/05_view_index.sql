-- =============================================================================
-- 05_view_index.sql   视图 + 索引对比实验（成员 B）
-- 对应实验 1.4 视图、实验 2.1 索引（选做加分项）
--
-- 包含：
--   1. 5 个业务视图：单品成本、库存预警、日销售、热销单品、会员消费
--   2. 1 个带 WITH CHECK OPTION 的可更新视图（在售单品）
--   3. 1 个含 GROUP BY 的不可更新视图（品类销量）
--   4. 索引前后耗时对比：orders(store_id, order_time) 复合索引
--
-- 说明：
--   - 视图即外模式，D 的经营看板只调视图，不在页面层做聚合计算；
--   - 索引实验在全量数据（order_item 约 25 万行）上做才看得出差异；
--   - 报告里需要附：SQL、EXPLAIN、耗时表、数据量说明，四件套齐全。
-- 环境：MySQL 8.0，库 milktea
-- =============================================================================

SET NAMES utf8mb4;
USE `milktea`;

-- =============================================================================
-- 一、业务视图
-- =============================================================================

-- 1. v_product_cost：单品 / 规格的 BOM 理论成本
--    理论成本 = 配方中各原料 单杯用量 × 原料单价 之和
CREATE OR REPLACE VIEW v_product_cost AS
SELECT
    ps.spec_id,
    p.product_id,
    p.product_name,
    ps.spec_name,
    ROUND(SUM(ri.qty * m.unit_price), 4) AS material_cost,
    ps.price
FROM product p
JOIN product_spec ps ON ps.product_id = p.product_id
JOIN recipe_item ri  ON ri.spec_id = ps.spec_id
JOIN material m      ON m.material_id = ri.material_id
GROUP BY ps.spec_id, p.product_id, p.product_name, ps.spec_name, ps.price;

-- 2. v_store_stock_warn：门店库存预警清单
CREATE OR REPLACE VIEW v_store_stock_warn AS
SELECT
    ss.store_id,
    s.store_name,
    ss.material_id,
    m.material_name,
    m.unit,
    ss.qty,
    ss.safety_qty,
    CAST(ss.safety_qty AS SIGNED) - CAST(ss.qty AS SIGNED) AS gap_qty,
    CASE
        WHEN ss.qty <= 0 THEN '缺货'
        WHEN ss.qty <= ss.safety_qty THEN '预警'
        ELSE '正常'
    END AS stock_status
FROM store_stock ss
JOIN store s    ON s.store_id = ss.store_id
JOIN material m  ON m.material_id = ss.material_id;

-- 3. v_daily_sales：门店日销售汇总（营业额、成本、毛利）
CREATE OR REPLACE VIEW v_daily_sales AS
SELECT
    d.store_id,
    s.store_name,
    d.settle_date,
    d.order_count,
    d.cup_count,
    d.revenue,
    d.material_cost,
    d.gross_profit
FROM daily_settle d
JOIN store s ON s.store_id = d.store_id;

-- 4. v_hot_product：热销单品排行（销量、销售额）
CREATE OR REPLACE VIEW v_hot_product AS
SELECT
    p.product_id,
    p.product_name,
    c.category_name,
    SUM(oi.qty)               AS sold_qty,
    ROUND(SUM(oi.amount), 2)  AS sales_amount
FROM product p
JOIN product_spec ps ON ps.product_id = p.product_id
JOIN category c      ON c.category_id = p.category_id
JOIN order_item oi   ON oi.spec_id = ps.spec_id
JOIN orders o        ON o.order_id = oi.order_id AND o.status <> 3
GROUP BY p.product_id, p.product_name, c.category_name;

-- 5. v_member_consume：会员累计消费与下单次数
CREATE OR REPLACE VIEW v_member_consume AS
SELECT
    m.member_id,
    m.member_no,
    m.nickname,
    l.level_name,
    m.level_id,
    m.total_amount,
    m.points,
    (SELECT COUNT(*)
     FROM orders o
     WHERE o.member_id = m.member_id AND o.status <> 3) AS order_count
FROM member m
JOIN member_level l ON l.level_id = m.level_id;

-- -----------------------------------------------------------------------------
-- 6. 带 WITH CHECK OPTION 的可更新视图：在售单品 v_on_sale_product
--    - 基表 product，过滤条件 is_on_sale = 1；
--    - WITH CHECK OPTION：通过视图把商品改成下架（is_on_sale = 0）会被拒绝，
--      保证视图里始终只出现在售商品；
--    - 该视图保留单行对应关系，属于可更新视图。
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_on_sale_product AS
SELECT
    product_id,
    product_code,
    product_name,
    category_id,
    base_price,
    is_on_sale
FROM product
WHERE is_on_sale = 1
WITH CHECK OPTION;

-- -----------------------------------------------------------------------------
-- 7. 含 GROUP BY 的不可更新视图：品类销量 v_category_sales
--    - 含聚合函数与 GROUP BY，视图不保留到基表行的一一对应，属于不可更新视图；
--    - 用来对照实验 1.4 的视图可更新性判据。
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_category_sales AS
SELECT
    c.category_id,
    c.category_name,
    SUM(oi.qty)                AS sold_qty,
    ROUND(SUM(oi.amount), 2)   AS sales_amount
FROM category c
JOIN product p       ON p.category_id = c.category_id
JOIN product_spec ps ON ps.product_id = p.product_id
JOIN order_item oi   ON oi.spec_id = ps.spec_id
JOIN orders o        ON o.order_id = oi.order_id AND o.status <> 3
GROUP BY c.category_id, c.category_name;

-- =============================================================================
-- 二、索引对比实验（在全量数据上执行）
-- 测试查询：指定门店 + 下单时间段，关联订单明细。
-- 复合索引：orders(store_id, order_time)，对应 idx_order_store_time。
-- =============================================================================

-- 测试查询（报告中固定用这一条，保证前后可比）
-- SELECT o.order_id, o.order_time, oi.spec_id, oi.qty
-- FROM orders o
-- JOIN order_item oi ON oi.order_id = o.order_id
-- WHERE o.store_id = 1 AND o.order_time >= '2026-12-01';

-- 步骤 0：查看当前已有索引
SHOW INDEX FROM orders;
SHOW INDEX FROM order_item;

-- 步骤 1：先看「有索引」时的执行计划与耗时
EXPLAIN
SELECT o.order_id, o.order_time, oi.spec_id, oi.qty
FROM orders o
JOIN order_item oi ON oi.order_id = o.order_id
WHERE o.store_id = 1 AND o.order_time >= '2026-12-01';

SET @start := NOW(6);
SELECT o.order_id, o.order_time, oi.spec_id, oi.qty
FROM orders o
JOIN order_item oi ON oi.order_id = o.order_id
WHERE o.store_id = 1 AND o.order_time >= '2026-12-01';
SELECT TIMESTAMPDIFF(MICROSECOND, @start, NOW(6)) AS cost_us_with_index;

-- 步骤 2：去掉复合索引，模拟「无复合索引」场景
-- 注意：orders.store_id 上有外键约束，MySQL 要求引用列必须有索引，
-- 因此先补一个 store_id 单列索引满足外键要求，再删掉 (store_id, order_time) 复合索引。
ALTER TABLE orders ADD INDEX idx_order_store (store_id);
ALTER TABLE orders DROP INDEX idx_order_store_time;

EXPLAIN
SELECT o.order_id, o.order_time, oi.spec_id, oi.qty
FROM orders o
JOIN order_item oi ON oi.order_id = o.order_id
WHERE o.store_id = 1 AND o.order_time >= '2026-12-01';

SET @start := NOW(6);
SELECT o.order_id, o.order_time, oi.spec_id, oi.qty
FROM orders o
JOIN order_item oi ON oi.order_id = o.order_id
WHERE o.store_id = 1 AND o.order_time >= '2026-12-01';
SELECT TIMESTAMPDIFF(MICROSECOND, @start, NOW(6)) AS cost_us_without_index;

-- 步骤 3：重建复合索引，恢复环境；删除临时单列索引
ALTER TABLE orders
    ADD INDEX idx_order_store_time (store_id, order_time);
ALTER TABLE orders DROP INDEX idx_order_store;

-- 步骤 4：明细侧复合索引（spec_id, order_id），加速按商品汇总销量；已存在则跳过
SET @idx_exists := (SELECT COUNT(*) FROM information_schema.statistics
    WHERE table_schema = 'milktea' AND table_name = 'order_item'
      AND index_name = 'idx_item_spec_order');
SET @ddl := IF(@idx_exists = 0,
    'ALTER TABLE order_item ADD INDEX idx_item_spec_order (spec_id, order_id)',
    'SELECT 1');
PREPARE stmt FROM @ddl;
EXECUTE stmt;
DEALLOCATE PREPARE stmt;

-- 步骤 5：再次确认索引已生效
SHOW INDEX FROM orders;
SHOW INDEX FROM order_item;

-- 对比结论（写进报告）：
--   - 无索引时 orders 按 store_id 过滤走全表扫描（type=ALL，rows 接近全表）；
--   - 有复合索引后 type=ref/range，rows 明显下降，耗时大幅缩短；
--   - 把两次 EXPLAIN 的 type、key、rows 与 cost_us 填入对比表。
