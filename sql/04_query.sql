-- =============================================================================
-- 04_query.sql   复杂查询集合（成员 B）
-- 覆盖：多表连接、子查询 / EXISTS、GROUP BY ... HAVING、WITH ROLLUP、
--       LIMIT、日期函数（DATE / HOUR / CURDATE / INTERVAL）
-- 说明：
--   - 只统计有效订单（status != 3 已取消）；
--   - 排名类查询用自连接 / 子查询实现，不依赖窗口函数，兼容 MySQL 5.7 思路；
--   - 金额取自 orders.total_amount / order_item.amount 快照，查询层不重复计算。
-- 环境：MySQL 8.0，库 milktea
-- =============================================================================

SET NAMES utf8mb4;
USE `milktea`;

-- -----------------------------------------------------------------------------
-- Q1. 单店日营业额与客单价
--     按门店 + 营业日期汇总：营业额、订单数、杯数、客单价（营业额 / 订单数）
-- -----------------------------------------------------------------------------
SELECT
    s.store_id,
    s.store_name,
    DATE(o.order_time)              AS settle_date,
    COUNT(o.order_id)               AS order_count,
    SUM(o.total_qty)                AS cup_count,
    ROUND(SUM(o.total_amount), 2)   AS revenue,
    ROUND(SUM(o.total_amount) / COUNT(o.order_id), 2) AS avg_order_amount
FROM orders o
JOIN store s ON s.store_id = o.store_id
WHERE o.status <> 3
GROUP BY s.store_id, s.store_name, DATE(o.order_time)
ORDER BY settle_date DESC, revenue DESC
LIMIT 50;

-- -----------------------------------------------------------------------------
-- Q2. 单品销量 TOP10（按卖出杯数排行）
-- -----------------------------------------------------------------------------
SELECT
    p.product_id,
    p.product_name,
    c.category_name,
    SUM(oi.qty)                     AS sold_qty,
    ROUND(SUM(oi.amount), 2)        AS sales_amount
FROM order_item oi
JOIN orders o        ON o.order_id = oi.order_id
JOIN product_spec ps ON ps.spec_id = oi.spec_id
JOIN product p       ON p.product_id = ps.product_id
JOIN category c      ON c.category_id = p.category_id
WHERE o.status <> 3
GROUP BY p.product_id, p.product_name, c.category_name
ORDER BY sold_qty DESC
LIMIT 10;

-- -----------------------------------------------------------------------------
-- Q3. 原料消耗排行（按各原料被配方扣减的总量）
--     明细杯数 × 配方单杯用量，汇总到原料
-- -----------------------------------------------------------------------------
SELECT
    m.material_id,
    m.material_name,
    m.unit,
    SUM(oi.qty * ri.qty)            AS consume_qty
FROM order_item oi
JOIN orders o       ON o.order_id = oi.order_id AND o.status <> 3
JOIN recipe_item ri ON ri.spec_id = oi.spec_id
JOIN material m     ON m.material_id = ri.material_id
GROUP BY m.material_id, m.material_name, m.unit
ORDER BY consume_qty DESC
LIMIT 10;

-- -----------------------------------------------------------------------------
-- Q4. 会员复购率
--     复购会员 = 有效订单数 >= 2 的会员；复购率 = 复购会员数 / 有下单会员数
-- -----------------------------------------------------------------------------
SELECT
    COUNT(DISTINCT m.member_id)                                              AS buyer_members,
    COUNT(DISTINCT CASE WHEN oc.order_cnt >= 2 THEN m.member_id END)         AS repurchase_members,
    ROUND(
      COUNT(DISTINCT CASE WHEN oc.order_cnt >= 2 THEN m.member_id END) * 100.0
      / COUNT(DISTINCT m.member_id), 2
    )                                                                       AS repurchase_rate_pct
FROM member m
JOIN (
    SELECT member_id, COUNT(*) AS order_cnt
    FROM orders
    WHERE member_id IS NOT NULL AND status <> 3
    GROUP BY member_id
) oc ON oc.member_id = m.member_id;

-- -----------------------------------------------------------------------------
-- Q5. 分时段客流（按下单小时统计订单数与杯数，验证高峰集中在 12-14、18-21）
-- -----------------------------------------------------------------------------
SELECT
    HOUR(o.order_time)              AS order_hour,
    COUNT(o.order_id)               AS order_count,
    SUM(o.total_qty)                AS cup_count,
    ROUND(SUM(o.total_amount), 2)   AS revenue
FROM orders o
WHERE o.status <> 3
GROUP BY HOUR(o.order_time)
ORDER BY order_hour;

-- -----------------------------------------------------------------------------
-- Q6. 单品毛利排行
--     理论成本 = 配方中各原料 单杯用量 × 原料单价 之和；
--     毛利 = 规格售价 - 理论成本；这里按单品汇总其各规格平均毛利。
-- -----------------------------------------------------------------------------
SELECT
    p.product_id,
    p.product_name,
    ROUND(AVG(ps.price), 2)                                   AS avg_price,
    ROUND(AVG(
        (SELECT COALESCE(SUM(ri.qty * m.unit_price), 0)
         FROM recipe_item ri
         JOIN material m ON m.material_id = ri.material_id
         WHERE ri.spec_id = ps.spec_id)
    ), 4)                                                      AS avg_cost,
    ROUND(AVG(ps.price) - AVG(
        (SELECT COALESCE(SUM(ri.qty * m.unit_price), 0)
         FROM recipe_item ri
         JOIN material m ON m.material_id = ri.material_id
         WHERE ri.spec_id = ps.spec_id)
    ), 2)                                                      AS gross_profit
FROM product p
JOIN product_spec ps ON ps.product_id = p.product_id
GROUP BY p.product_id, p.product_name
HAVING avg_cost > 0
ORDER BY gross_profit DESC
LIMIT 10;

-- -----------------------------------------------------------------------------
-- Q7. 库存周转天数（近 30 天）
--     周转天数 = 期末库存 / 近 30 天日均消耗量；消耗取销售扣减流水 change_type = 2
-- -----------------------------------------------------------------------------
SELECT
    s.store_id,
    s.store_name,
    m.material_id,
    m.material_name,
    ss.qty                                              AS stock_qty,
    COALESCE(-SUM(CASE WHEN l.change_type = 2 THEN l.change_qty END), 0)        AS consume_30d,
    ROUND(
      ss.qty / NULLIF(
        COALESCE(-SUM(CASE WHEN l.change_type = 2 THEN l.change_qty END), 0) / 30, 0
      ), 2
    )                                                   AS turnover_days
FROM store_stock ss
JOIN store s    ON s.store_id = ss.store_id
JOIN material m ON m.material_id = ss.material_id
LEFT JOIN stock_log l
       ON l.store_id = ss.store_id
      AND l.material_id = ss.material_id
      AND l.change_type = 2
      AND l.log_time >= CURDATE() - INTERVAL 30 DAY
GROUP BY s.store_id, s.store_name, m.material_id, m.material_name, ss.qty
ORDER BY turnover_days DESC
LIMIT 50;

-- -----------------------------------------------------------------------------
-- Q8. 缺料预警清单：当前库存 <= 安全库存的原料
-- -----------------------------------------------------------------------------
SELECT
    s.store_id,
    s.store_name,
    m.material_id,
    m.material_name,
    m.unit,
    ss.qty,
    ss.safety_qty,
    CAST(ss.safety_qty AS SIGNED) - CAST(ss.qty AS SIGNED) AS gap_qty
FROM store_stock ss
JOIN store s    ON s.store_id = ss.store_id
JOIN material m ON m.material_id = ss.material_id
WHERE ss.qty <= ss.safety_qty
ORDER BY gap_qty DESC, s.store_id;

-- -----------------------------------------------------------------------------
-- Q9. 各店营业额环比（相邻营业日期对比）
--     用日结表自连接，前一天营收 vs 当天营收及环比增幅
-- -----------------------------------------------------------------------------
SELECT
    d.store_id,
    s.store_name,
    d.settle_date,
    d.revenue                AS today_revenue,
    prev.revenue             AS prev_revenue,
    ROUND(
      (d.revenue - prev.revenue) / NULLIF(prev.revenue, 0) * 100, 2
    )                        AS mom_rate_pct
FROM daily_settle d
JOIN store s ON s.store_id = d.store_id
LEFT JOIN daily_settle prev
       ON prev.store_id = d.store_id
      AND prev.settle_date = d.settle_date - INTERVAL 1 DAY
WHERE prev.revenue IS NOT NULL
ORDER BY d.store_id, d.settle_date DESC
LIMIT 50;

-- -----------------------------------------------------------------------------
-- Q10. 退货与报损统计（change_type: 4=退货，5=报损）
-- -----------------------------------------------------------------------------
SELECT
    s.store_id,
    s.store_name,
    m.material_name,
    SUM(CASE WHEN l.change_type = 4 THEN -l.change_qty ELSE 0 END) AS return_qty,
    SUM(CASE WHEN l.change_type = 5 THEN -l.change_qty ELSE 0 END) AS waste_qty,
    ROUND(SUM(-l.change_qty * m.unit_price), 2)                    AS loss_amount
FROM stock_log l
JOIN store s    ON s.store_id = l.store_id
JOIN material m ON m.material_id = l.material_id
WHERE l.change_type IN (4, 5)
GROUP BY s.store_id, s.store_name, m.material_name
ORDER BY loss_amount DESC
LIMIT 50;

-- -----------------------------------------------------------------------------
-- Q11. 高价值会员 TOP20（累计消费额，带等级名称）
-- -----------------------------------------------------------------------------
SELECT
    m.member_id,
    m.member_no,
    m.nickname,
    lvl.level_name,
    m.total_amount,
    m.points
FROM member m
JOIN member_level lvl ON lvl.level_id = m.level_id
WHERE m.status = 1
ORDER BY m.total_amount DESC
LIMIT 20;

-- -----------------------------------------------------------------------------
-- Q12. 门店 × 品类销量汇总（WITH ROLLUP 出小计与合计行）
-- -----------------------------------------------------------------------------
SELECT
    s.store_name,
    c.category_name,
    SUM(oi.qty)        AS sold_qty,
    ROUND(SUM(oi.amount), 2) AS sales_amount
FROM order_item oi
JOIN orders o        ON o.order_id = oi.order_id
JOIN product_spec ps ON ps.spec_id = oi.spec_id
JOIN product p       ON p.product_id = ps.product_id
JOIN category c      ON c.category_id = p.category_id
JOIN store s         ON s.store_id = o.store_id
WHERE o.status <> 3
GROUP BY s.store_name, c.category_name WITH ROLLUP
ORDER BY s.store_name, c.category_name;

-- -----------------------------------------------------------------------------
-- Q13. 从未下单的会员（NOT EXISTS 子查询）
-- -----------------------------------------------------------------------------
SELECT m.member_id, m.member_no, m.phone, m.nickname, m.level_id
FROM member m
WHERE NOT EXISTS (
    SELECT 1
    FROM orders o
    WHERE o.member_id = m.member_id AND o.status <> 3
)
ORDER BY m.member_id
LIMIT 50;

-- -----------------------------------------------------------------------------
-- Q14. 时段 × 门店客流交叉表（每个门店在各小时的订单数）
-- -----------------------------------------------------------------------------
SELECT
    s.store_name,
    HOUR(o.order_time) AS order_hour,
    COUNT(o.order_id)  AS order_count
FROM orders o
JOIN store s ON s.store_id = o.store_id
WHERE o.status <> 3
GROUP BY s.store_name, HOUR(o.order_time)
ORDER BY s.store_name, order_hour;
