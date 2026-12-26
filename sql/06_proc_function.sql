-- ============================================================
-- 06_proc_function.sql
-- 成员 C：函数与存储过程定义
-- 口径：单品成本与可做杯数均按“中杯”规格（该单品 size_ml 最小的规格）计算
-- ============================================================

USE milktea;

DROP FUNCTION IF EXISTS fn_product_cost;

DELIMITER $$

CREATE FUNCTION fn_product_cost(p_product_id INT UNSIGNED)
RETURNS DECIMAL(10,4)
NOT DETERMINISTIC
READS SQL DATA
COMMENT '按中杯（最小容量规格）BOM 计算单品原料成本；无规格/无配方返回 NULL'
BEGIN
    DECLARE v_spec_id INT UNSIGNED DEFAULT NULL;
    DECLARE v_cost DECIMAL(10,4) DEFAULT NULL;

    -- 1. 中杯口径：取该单品 size_ml 最小的规格；同容量时取 spec_id 较小者
    SET v_spec_id = (
        SELECT ps.spec_id
        FROM product_spec ps
        WHERE ps.product_id = p_product_id
        ORDER BY ps.size_ml ASC, ps.spec_id ASC
        LIMIT 1
    );

    IF v_spec_id IS NULL THEN
        RETURN NULL;
    END IF;

    -- 2. 按该规格的配方逐项累加：用量 × 原料单价
    SET v_cost = (
        SELECT ROUND(SUM(ri.qty * m.unit_price), 4)
        FROM recipe_item ri
        JOIN material m ON m.material_id = ri.material_id
        WHERE ri.spec_id = v_spec_id
    );

    -- 3. 无配方时 SUM 为 NULL，按契约返回 NULL
    RETURN v_cost;
END$$

DELIMITER ;

DROP FUNCTION IF EXISTS fn_stock_cups;

DELIMITER $$

CREATE FUNCTION fn_stock_cups(p_store_id INT UNSIGNED, p_product_id INT UNSIGNED)
RETURNS INT
NOT DETERMINISTIC
READS SQL DATA
COMMENT '按中杯（最小容量规格）BOM 估算门店可做杯数；无配方/缺库存返回 0'
BEGIN
    DECLARE v_spec_id INT UNSIGNED DEFAULT NULL;
    DECLARE v_cups INT DEFAULT 0;

    -- 与 fn_product_cost 保持同一口径：取该单品 size_ml 最小的规格
    SET v_spec_id = (
        SELECT ps.spec_id
        FROM product_spec ps
        WHERE ps.product_id = p_product_id
        ORDER BY ps.size_ml ASC, ps.spec_id ASC
        LIMIT 1
    );

    IF v_spec_id IS NULL THEN
        RETURN 0;
    END IF;

    -- 每种原料分别算“当前库存能做几杯”，取最小值；
    -- LEFT JOIN 保证缺某原料库存时按 0 杯处理，而不是把该原料漏掉。
    SET v_cups = (
        SELECT COALESCE(MIN(FLOOR(COALESCE(st.qty, 0) / ri.qty)), 0)
        FROM recipe_item ri
        LEFT JOIN store_stock st
               ON st.store_id = p_store_id
              AND st.material_id = ri.material_id
        WHERE ri.spec_id = v_spec_id
    );

    RETURN v_cups;
END$$

DELIMITER ;

DROP PROCEDURE IF EXISTS sp_place_order;

DELIMITER $$

CREATE PROCEDURE sp_place_order(
    IN p_store_id INT UNSIGNED,
    IN p_member_id INT UNSIGNED,
    IN p_emp_id INT UNSIGNED,
    IN p_order_type TINYINT,
    IN p_pay_method TINYINT,
    IN p_items JSON,
    OUT p_order_id BIGINT UNSIGNED,
    OUT p_code INT,
    OUT p_msg VARCHAR(255)
)
proc: BEGIN
    DECLARE v_discount DECIMAL(3,2) DEFAULT 1.00;
    DECLARE v_bad_count INT DEFAULT 0;
    DECLARE v_short_msg VARCHAR(255) DEFAULT NULL;
    DECLARE v_sqlstate CHAR(5) DEFAULT '';
    DECLARE v_errno INT DEFAULT 0;
    DECLARE v_errmsg VARCHAR(255) DEFAULT '';
    DECLARE v_pay_amount DECIMAL(12,2) DEFAULT 0.00;
    DECLARE v_balance DECIMAL(12,2) DEFAULT 0.00;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1
            v_sqlstate = RETURNED_SQLSTATE,
            v_errno = MYSQL_ERRNO,
            v_errmsg = MESSAGE_TEXT;

        ROLLBACK;

        IF v_sqlstate = '45000' THEN
            SET p_code = 2001;
            SET p_msg = LEFT(v_errmsg, 255);
        ELSEIF v_errno = 3819 THEN
            SET p_code = 2002;
            SET p_msg = '库存数据冲突，请重试';
        ELSEIF v_errno IN (1205, 1213) THEN
            SET p_code = 2002;
            SET p_msg = '库存并发冲突，请重试';
        ELSE
            SET p_code = 9001;
            SET p_msg = LEFT(CONCAT('下单失败：', v_errmsg), 255);
        END IF;
    END;

    SET p_order_id = 0;
    SET p_code = 0;
    SET p_msg = '';

    -- 1. 门店必须存在且营业
    IF p_store_id IS NULL OR NOT EXISTS (
        SELECT 1 FROM store WHERE store_id = p_store_id AND status = 1
    ) THEN
        SET p_code = 1001;
        SET p_msg = '门店无效或已停业';
        LEAVE proc;
    END IF;

    -- 2. 员工可空；不为空时必须属于本店且在职
    IF p_emp_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM employee
        WHERE emp_id = p_emp_id
          AND store_id = p_store_id
          AND status = 1
    ) THEN
        SET p_code = 1001;
        SET p_msg = '员工无效或不属于该门店';
        LEAVE proc;
    END IF;

    -- 3. 会员可空；不为空时必须正常，并取等级折扣
    IF p_member_id IS NOT NULL THEN
        IF NOT EXISTS (
            SELECT 1 FROM member
            WHERE member_id = p_member_id AND status = 1
        ) THEN
            SET p_code = 1002;
            SET p_msg = '会员不存在或已冻结';
            LEAVE proc;
        END IF;

        SET v_discount = (
            SELECT ml.discount
            FROM member m
            JOIN member_level ml ON ml.level_id = m.level_id
            WHERE m.member_id = p_member_id
        );
        SET v_discount = COALESCE(v_discount, 1.00);
    END IF;

    -- 4. 订单类型与支付方式
    IF p_order_type IS NULL OR p_order_type NOT IN (1, 2, 3)
       OR p_pay_method IS NULL OR p_pay_method NOT IN (1, 2, 3, 4) THEN
        SET p_code = 1004;
        SET p_msg = '订单类型或支付方式非法';
        LEAVE proc;
    END IF;

    -- 5. JSON 基本格式
    IF p_items IS NULL OR JSON_VALID(p_items) = 0 THEN
        SET p_code = 1004;
        SET p_msg = '购物车 JSON 非法';
        LEAVE proc;
    END IF;

    IF JSON_TYPE(p_items) <> 'ARRAY' OR JSON_LENGTH(p_items) = 0 THEN
        SET p_code = 1004;
        SET p_msg = '购物车不能为空，且必须是 JSON 数组';
        LEAVE proc;
    END IF;

    -- 6. 明细字段校验
    SELECT COUNT(*) INTO v_bad_count
    FROM JSON_TABLE(p_items, '$[*]' COLUMNS (
        spec_id INT PATH '$.spec_id',
        qty INT PATH '$.qty',
        sweetness VARCHAR(20) PATH '$.sweetness',
        ice VARCHAR(20) PATH '$.ice'
    )) jt
    WHERE jt.spec_id IS NULL
       OR jt.qty IS NULL
       OR jt.qty <= 0
       OR jt.qty > 65535
       OR COALESCE(jt.sweetness, '正常') NOT IN ('无糖', '三分', '五分', '七分', '正常')
       OR COALESCE(jt.ice, '正常') NOT IN ('去冰', '少冰', '正常', '热');

    IF v_bad_count > 0 THEN
        SET p_code = 1004;
        SET p_msg = '明细字段非法：spec_id/qty/甜度/冰量';
        LEAVE proc;
    END IF;

    -- 7. 规格、上架状态、配方是否存在
    SELECT COUNT(*) INTO v_bad_count
    FROM JSON_TABLE(p_items, '$[*]' COLUMNS (
        spec_id INT PATH '$.spec_id'
    )) jt
    LEFT JOIN product_spec ps ON ps.spec_id = jt.spec_id
    LEFT JOIN product p ON p.product_id = ps.product_id
    WHERE ps.spec_id IS NULL
       OR ps.status = 0
       OR p.is_on_sale = 0
       OR NOT EXISTS (
           SELECT 1 FROM recipe_item ri WHERE ri.spec_id = jt.spec_id
       );

    IF v_bad_count > 0 THEN
        SET p_code = 1003;
        SET p_msg = '规格无效、已下架或没有配方';
        LEAVE proc;
    END IF;

    -- 8. 预检总需求：同一原料被多行共用时先汇总，避免逐行检查漏判
    SET v_short_msg = (
        SELECT CONCAT(
            '原料不足：', m.material_name,
            ' 需要 ', d.need, '，当前库存 ', COALESCE(st.qty, 0)
        )
        FROM (
            SELECT ri.material_id, SUM(ri.qty * jt.qty) AS need
            FROM JSON_TABLE(p_items, '$[*]' COLUMNS (
                spec_id INT PATH '$.spec_id',
                qty INT PATH '$.qty'
            )) jt
            JOIN recipe_item ri ON ri.spec_id = jt.spec_id
            GROUP BY ri.material_id
        ) d
        JOIN material m ON m.material_id = d.material_id
        LEFT JOIN store_stock st
               ON st.store_id = p_store_id
              AND st.material_id = d.material_id
        WHERE COALESCE(st.qty, 0) < d.need
        LIMIT 1
    );

    IF v_short_msg IS NOT NULL THEN
        SET p_code = 2001;
        SET p_msg = LEFT(v_short_msg, 255);
        LEAVE proc;
    END IF;

    -- 9. 写订单与明细；检查/扣料由 order_item 上的触发器完成
    START TRANSACTION;

    INSERT INTO orders
        (order_no, store_id, member_id, emp_id, order_time,
         order_type, total_qty, total_amount, discount_amount,
         pay_method, status)
    VALUES
        (CONCAT('TMP', UPPER(SUBSTRING(REPLACE(UUID(), '-', ''), 1, 20))),
         p_store_id, p_member_id, p_emp_id, NOW(),
         p_order_type, 0, 0.00, 0.00, p_pay_method, 1);

    SET p_order_id = LAST_INSERT_ID();

    -- 订单号用订单主键生成，保证唯一且与 seed 的数字格式一致
    UPDATE orders
    SET order_no = CONCAT(DATE_FORMAT(NOW(), '%Y%m%d%H%i%s'),
                          LPAD(p_order_id, 6, '0'))
    WHERE order_id = p_order_id;

    INSERT INTO order_item
        (order_id, spec_id, qty, unit_price, sweetness, ice)
    SELECT
        p_order_id,
        jt.spec_id,
        jt.qty,
        ROUND(ps.price * v_discount, 2),
        COALESCE(jt.sweetness, '正常'),
        COALESCE(jt.ice, '正常')
    FROM JSON_TABLE(p_items, '$[*]' COLUMNS (
        spec_id INT PATH '$.spec_id',
        qty INT PATH '$.qty',
        sweetness VARCHAR(20) PATH '$.sweetness',
        ice VARCHAR(20) PATH '$.ice'
    )) jt
    JOIN product_spec ps ON ps.spec_id = jt.spec_id;

    -- 10. 金额以插入后的明细为准
    UPDATE orders o
    SET o.total_qty = (
            SELECT COALESCE(SUM(oi.qty), 0)
            FROM order_item oi
            WHERE oi.order_id = o.order_id
        ),
        o.total_amount = (
            SELECT COALESCE(SUM(oi.amount), 0)
            FROM order_item oi
            WHERE oi.order_id = o.order_id
        ),
        o.discount_amount = GREATEST(
            (
                SELECT COALESCE(SUM(ps.price * oi.qty), 0)
                FROM order_item oi
                JOIN product_spec ps ON ps.spec_id = oi.spec_id
                WHERE oi.order_id = o.order_id
            ) - (
                SELECT COALESCE(SUM(oi.amount), 0)
                FROM order_item oi
                WHERE oi.order_id = o.order_id
            ), 0
        )
    WHERE o.order_id = p_order_id;

    -- 10.5 会员余额支付：锁会员行，检查余额后扣款
    --     余额扣款与订单/明细/库存流水处于同一事务；失败时整单回滚。
    IF p_pay_method = 4 THEN
        IF p_member_id IS NULL THEN
            ROLLBACK;
            SET p_order_id = 0;
            SET p_code = 4002;
            SET p_msg = '会员余额支付必须选择会员';
            LEAVE proc;
        END IF;

        SELECT o.total_amount INTO v_pay_amount
        FROM orders o
        WHERE o.order_id = p_order_id;

        SELECT m.balance INTO v_balance
        FROM member m
        WHERE m.member_id = p_member_id
        FOR UPDATE;

        IF v_balance < v_pay_amount THEN
            ROLLBACK;
            SET p_order_id = 0;
            SET p_code = 4002;
            SET p_msg = '会员余额不足';
            LEAVE proc;
        END IF;

        UPDATE member
        SET balance = balance - v_pay_amount
        WHERE member_id = p_member_id;
    END IF;

    -- 11. 会员累计消费
    IF p_member_id IS NOT NULL THEN
        UPDATE member
        SET total_amount = total_amount + (
            SELECT o.total_amount FROM orders o WHERE o.order_id = p_order_id
        )
        WHERE member_id = p_member_id;
    END IF;

    COMMIT;

    SET p_code = 0;
    SET p_msg = '下单成功';
END$$

DELIMITER ;

DROP PROCEDURE IF EXISTS sp_cancel_order;

DELIMITER $$

CREATE PROCEDURE sp_cancel_order(
    IN p_order_id BIGINT UNSIGNED,
    IN p_emp_id INT UNSIGNED,
    OUT p_code INT,
    OUT p_msg VARCHAR(255)
)
proc: BEGIN
    DECLARE v_order_id BIGINT UNSIGNED DEFAULT NULL;
    DECLARE v_status TINYINT DEFAULT NULL;
    DECLARE v_store_id INT UNSIGNED DEFAULT NULL;
    DECLARE v_member_id INT UNSIGNED DEFAULT NULL;
    DECLARE v_total_amount DECIMAL(10,2) DEFAULT 0.00;
    DECLARE v_pay_method TINYINT DEFAULT 0;
    DECLARE v_found TINYINT DEFAULT 0;
    DECLARE v_sqlstate CHAR(5) DEFAULT '';
    DECLARE v_errno INT DEFAULT 0;
    DECLARE v_errmsg VARCHAR(255) DEFAULT '';

    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_found = 1;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1
            v_sqlstate = RETURNED_SQLSTATE,
            v_errno = MYSQL_ERRNO,
            v_errmsg = MESSAGE_TEXT;

        ROLLBACK;

        IF v_sqlstate = '45000' THEN
            SET p_code = 3002;
            SET p_msg = LEFT(v_errmsg, 255);
        ELSEIF v_errno IN (1205, 1213) THEN
            SET p_code = 2002;
            SET p_msg = '取消失败：并发冲突，请重试';
        ELSEIF v_errno = 3819 THEN
            SET p_code = 2002;
            SET p_msg = '取消失败：库存数据冲突，请重试';
        ELSE
            SET p_code = 9001;
            SET p_msg = LEFT(CONCAT('取消失败：', v_errmsg), 255);
        END IF;
    END;

    SET p_code = 0;
    SET p_msg = '';

    START TRANSACTION;

    -- 锁住订单行：并发取消时第二个请求会等第一个提交后再判断状态
    SELECT o.order_id, o.status, o.store_id, o.member_id,
           o.total_amount, o.pay_method
    INTO v_order_id, v_status, v_store_id, v_member_id,
         v_total_amount, v_pay_method
    FROM orders o
    WHERE o.order_id = p_order_id
    FOR UPDATE;

    IF v_found = 1 OR v_order_id IS NULL THEN
        ROLLBACK;
        SET p_code = 3001;
        SET p_msg = '订单不存在';
        LEAVE proc;
    END IF;

    IF v_status NOT IN (0, 1) THEN
        ROLLBACK;
        SET p_code = 3002;
        SET p_msg = '当前订单状态不允许取消';
        LEAVE proc;
    END IF;

    -- p_emp_id 只做权限校验；orders 表没有“取消人”字段，
    -- 触发器写 stock_log 时使用订单原 emp_id。
    IF p_emp_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM employee
        WHERE emp_id = p_emp_id
          AND store_id = v_store_id
          AND status = 1
    ) THEN
        ROLLBACK;
        SET p_code = 1001;
        SET p_msg = '取消操作员工无效或不属于该门店';
        LEAVE proc;
    END IF;

    -- 只改状态；库存回补和 stock_log 由 trg_order_cancel_rollback 统一处理
    UPDATE orders
    SET status = 3
    WHERE order_id = p_order_id;

    -- 会员累计消费回退；等级只升不降，不在这里降级
    IF v_member_id IS NOT NULL THEN
        UPDATE member
        SET total_amount = GREATEST(total_amount - v_total_amount, 0)
        WHERE member_id = v_member_id;
    END IF;

    -- 余额支付订单取消：原路退回会员卡余额
    IF v_pay_method = 4 AND v_member_id IS NOT NULL THEN
        UPDATE member
        SET balance = balance + v_total_amount
        WHERE member_id = v_member_id;
    END IF;

    COMMIT;

    SET p_code = 0;
    SET p_msg = '取消成功';
END$$

DELIMITER ;

DROP PROCEDURE IF EXISTS sp_daily_settle;

DELIMITER $$

CREATE PROCEDURE sp_daily_settle(
    IN p_store_id INT UNSIGNED,
    IN p_date DATE,
    OUT p_order_count INT UNSIGNED,
    OUT p_cup_count INT UNSIGNED,
    OUT p_revenue DECIMAL(12,2),
    OUT p_material_cost DECIMAL(12,2),
    OUT p_gross_profit DECIMAL(12,2)
)
BEGIN
    DECLARE v_start DATETIME;
    DECLARE v_end DATETIME;

    SET p_order_count = 0;
    SET p_cup_count = 0;
    SET p_revenue = 0.00;
    SET p_material_cost = 0.00;
    SET p_gross_profit = 0.00;

    IF p_store_id IS NULL OR NOT EXISTS (
        SELECT 1 FROM store WHERE store_id = p_store_id
    ) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '门店不存在';
    END IF;

    IF p_date IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '结算日期不能为空';
    END IF;

    SET v_start = CAST(p_date AS DATETIME);
    SET v_end = DATE_ADD(v_start, INTERVAL 1 DAY);

    -- 订单数、杯数、营业额：取消单不计入
    SELECT
        COUNT(*),
        COALESCE(SUM(o.total_qty), 0),
        COALESCE(SUM(o.total_amount), 0)
    INTO
        p_order_count,
        p_cup_count,
        p_revenue
    FROM orders o
    WHERE o.store_id = p_store_id
      AND o.order_time >= v_start
      AND o.order_time < v_end
      AND o.status <> 3;

    SET p_revenue = ROUND(p_revenue, 2);

    -- 原料成本：按真实 BOM 重算，不使用 seed 的估算成本
    SELECT ROUND(COALESCE(SUM(oi.qty * ri.qty * m.unit_price), 0), 2)
    INTO p_material_cost
    FROM orders o
    JOIN order_item oi ON oi.order_id = o.order_id
    JOIN recipe_item ri ON ri.spec_id = oi.spec_id
    JOIN material m ON m.material_id = ri.material_id
    WHERE o.store_id = p_store_id
      AND o.order_time >= v_start
      AND o.order_time < v_end
      AND o.status <> 3;

    INSERT INTO daily_settle
        (store_id, settle_date, order_count, cup_count, revenue, material_cost)
    VALUES
        (p_store_id, p_date, p_order_count, p_cup_count,
         p_revenue, p_material_cost)
    AS incoming
    ON DUPLICATE KEY UPDATE
        order_count = incoming.order_count,
        cup_count = incoming.cup_count,
        revenue = incoming.revenue,
        material_cost = incoming.material_cost;

    SELECT gross_profit
    INTO p_gross_profit
    FROM daily_settle
    WHERE store_id = p_store_id
      AND settle_date = p_date;
END$$

DELIMITER ;

DROP PROCEDURE IF EXISTS sp_member_upgrade;

DELIMITER $$

CREATE PROCEDURE sp_member_upgrade(OUT p_upgraded INT UNSIGNED)
BEGIN
    DECLARE v_member_id INT UNSIGNED;
    DECLARE v_level_id TINYINT UNSIGNED;
    DECLARE v_total_amount DECIMAL(12,2);
    DECLARE v_target_level TINYINT UNSIGNED;
    DECLARE v_done TINYINT DEFAULT 0;

    DECLARE cur_member CURSOR FOR
        SELECT member_id, level_id, total_amount
        FROM member
        WHERE status = 1;

    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;

    SET p_upgraded = 0;

    OPEN cur_member;

    upgrade_loop: LOOP
        FETCH cur_member INTO v_member_id, v_level_id, v_total_amount;

        IF v_done = 1 THEN
            LEAVE upgrade_loop;
        END IF;

        SET v_target_level = (
            SELECT MAX(level_id)
            FROM member_level
            WHERE upgrade_amount <= v_total_amount
        );

        -- 只升不降：目标等级必须高于当前等级
        IF v_target_level IS NOT NULL AND v_target_level > v_level_id THEN
            UPDATE member
            SET level_id = v_target_level
            WHERE member_id = v_member_id;

            SET p_upgraded = p_upgraded + 1;
        END IF;
    END LOOP;

    CLOSE cur_member;
END$$

DELIMITER ;

DROP PROCEDURE IF EXISTS sp_restock_suggest;

DELIMITER $$

CREATE PROCEDURE sp_restock_suggest()
BEGIN
    DECLARE v_store_id INT UNSIGNED;
    DECLARE v_store_name VARCHAR(50);
    DECLARE v_done TINYINT DEFAULT 0;

    DECLARE cur_store CURSOR FOR
        SELECT store_id, store_name
        FROM store
        WHERE status = 1;

    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;

    DROP TEMPORARY TABLE IF EXISTS tmp_restock_suggest;

    CREATE TEMPORARY TABLE tmp_restock_suggest (
        store_id INT UNSIGNED NOT NULL,
        store_name VARCHAR(50) NOT NULL,
        material_id INT UNSIGNED NOT NULL,
        material_name VARCHAR(50) NOT NULL,
        current_qty INT UNSIGNED NOT NULL,
        safety_qty INT UNSIGNED NOT NULL,
        avg_daily_usage DECIMAL(12,3) NOT NULL,
        suggest_qty INT UNSIGNED NOT NULL,
        PRIMARY KEY (store_id, material_id)
    ) ENGINE=InnoDB;

    OPEN cur_store;

    store_loop: LOOP
        FETCH cur_store INTO v_store_id, v_store_name;

        IF v_done = 1 THEN
            LEAVE store_loop;
        END IF;

        INSERT INTO tmp_restock_suggest
            (store_id, store_name, material_id, material_name,
             current_qty, safety_qty, avg_daily_usage, suggest_qty)
        SELECT
            v_store_id,
            v_store_name,
            x.material_id,
            m.material_name,
            x.current_qty,
            x.safety_qty,
            x.avg_daily_usage,
            x.suggest_qty
        FROM (
            SELECT
                st.material_id,
                st.qty AS current_qty,
                st.safety_qty,
                ROUND(COALESCE(u.avg_daily, 0), 3) AS avg_daily_usage,
                CEIL(
                    GREATEST(
                        CAST(st.safety_qty AS SIGNED) - CAST(st.qty AS SIGNED)
                        + COALESCE(u.avg_daily, 0) * 3,
                        0
                    )
                ) AS suggest_qty
            FROM store_stock st
            LEFT JOIN (
                SELECT
                    material_id,
                    SUM(-change_qty) / 7 AS avg_daily
                FROM stock_log
                WHERE store_id = v_store_id
                  AND change_type = 2
                  -- 近 7 个自然日（含今天）
                  AND log_time >= DATE_SUB(CURDATE(), INTERVAL 6 DAY)
                  AND log_time < DATE_ADD(CURDATE(), INTERVAL 1 DAY)
                GROUP BY material_id
            ) u ON u.material_id = st.material_id
            WHERE st.store_id = v_store_id
        ) x
        JOIN material m ON m.material_id = x.material_id
        WHERE x.suggest_qty > 0;
    END LOOP;

    CLOSE cur_store;

    SELECT
        store_id, store_name, material_id, material_name,
        current_qty, safety_qty, avg_daily_usage, suggest_qty
    FROM tmp_restock_suggest
    ORDER BY store_id, suggest_qty DESC, material_id;

    DROP TEMPORARY TABLE IF EXISTS tmp_restock_suggest;
END$$

DELIMITER ;

-- 验证（在 mysql 客户端执行）：
-- SELECT fn_product_cost(1) AS cost_product_1;
-- SELECT fn_product_cost(99999) AS cost_missing;  -- 应返回 NULL
-- SELECT fn_stock_cups(1, 1) AS cups_store1_product1;
-- SELECT fn_stock_cups(1, 99999) AS cups_missing;  -- 应返回 0
