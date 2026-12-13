-- ============================================================
-- 07_trigger.sql
-- 成员 C：触发器定义
-- 依赖：01_schema.sql + sql/patch/01_add_stock_warn.sql
-- 说明：
--   1) 订单明细插入前检查库存，插入后按 BOM 扣料并写 stock_log
--   2) 订单取消时由触发器统一回滚库存，避免过程与触发器重复回补
--   3) 库存更新后维护 stock_warn 预警/恢复状态
-- ============================================================

USE milktea;

DROP TRIGGER IF EXISTS trg_orderitem_check_stock;
DROP TRIGGER IF EXISTS trg_orderitem_deduct;
DROP TRIGGER IF EXISTS trg_order_cancel_rollback;
DROP TRIGGER IF EXISTS trg_stock_warn;

DELIMITER $$

-- ------------------------------------------------------------
-- 1. 插入订单明细前：按该规格配方检查门店库存
-- ------------------------------------------------------------
CREATE TRIGGER trg_orderitem_check_stock
BEFORE INSERT ON order_item
FOR EACH ROW
BEGIN
    DECLARE v_store_id INT UNSIGNED DEFAULT NULL;
    DECLARE v_order_status TINYINT DEFAULT NULL;
    DECLARE v_material_id INT UNSIGNED;
    DECLARE v_material_name VARCHAR(50);
    DECLARE v_need DECIMAL(12,3);
    DECLARE v_have DECIMAL(12,3);
    DECLARE v_msg VARCHAR(128);
    DECLARE v_done TINYINT DEFAULT 0;

    DECLARE cur_recipe CURSOR FOR
        SELECT ri.material_id, m.material_name, ri.qty * NEW.qty
        FROM recipe_item ri
        JOIN material m ON m.material_id = ri.material_id
        WHERE ri.spec_id = NEW.spec_id;

    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;

    -- order_item 没有 store_id，必须通过 orders 取门店
    SET v_store_id = (
        SELECT o.store_id FROM orders o WHERE o.order_id = NEW.order_id
    );
    SET v_order_status = (
        SELECT o.status FROM orders o WHERE o.order_id = NEW.order_id
    );

    IF v_store_id IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '订单不存在';
    END IF;

    IF v_order_status NOT IN (0, 1) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '订单已完成或已取消，不能新增明细';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM recipe_item WHERE spec_id = NEW.spec_id
    ) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '该规格没有配方，不能下单';
    END IF;

    OPEN cur_recipe;

    read_loop: LOOP
        FETCH cur_recipe INTO v_material_id, v_material_name, v_need;

        IF v_done = 1 THEN
            LEAVE read_loop;
        END IF;

        SET v_have = COALESCE((
            SELECT st.qty
            FROM store_stock st
            WHERE st.store_id = v_store_id
              AND st.material_id = v_material_id
        ), 0);

        IF v_have < v_need THEN
            SET v_msg = CONCAT(
                '原料不足：', v_material_name,
                ' 需要 ', v_need, '，当前库存 ', v_have
            );
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
        END IF;
    END LOOP;

    CLOSE cur_recipe;
END$$

-- ------------------------------------------------------------
-- 2. 插入订单明细后：按 BOM 扣料，并写销售扣减流水
-- ------------------------------------------------------------
CREATE TRIGGER trg_orderitem_deduct
AFTER INSERT ON order_item
FOR EACH ROW
BEGIN
    DECLARE v_store_id INT UNSIGNED DEFAULT NULL;
    DECLARE v_emp_id INT UNSIGNED DEFAULT NULL;
    DECLARE v_material_id INT UNSIGNED;
    DECLARE v_need DECIMAL(12,3);
    DECLARE v_before DECIMAL(12,3);
    DECLARE v_after DECIMAL(12,3);
    DECLARE v_msg VARCHAR(128);
    DECLARE v_done TINYINT DEFAULT 0;

    DECLARE cur_recipe CURSOR FOR
        SELECT ri.material_id, ri.qty * NEW.qty
        FROM recipe_item ri
        WHERE ri.spec_id = NEW.spec_id;

    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;

    SET v_store_id = (
        SELECT o.store_id FROM orders o WHERE o.order_id = NEW.order_id
    );
    SET v_emp_id = (
        SELECT o.emp_id FROM orders o WHERE o.order_id = NEW.order_id
    );

    IF v_store_id IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '订单不存在，无法扣料';
    END IF;

    OPEN cur_recipe;

    deduct_loop: LOOP
        FETCH cur_recipe INTO v_material_id, v_need;

        IF v_done = 1 THEN
            LEAVE deduct_loop;
        END IF;

        SET v_before = COALESCE((
            SELECT st.qty
            FROM store_stock st
            WHERE st.store_id = v_store_id
              AND st.material_id = v_material_id
        ), 0);

        SET v_after = v_before - v_need;

        -- 前置检查已拦截；这里再做一次最终守卫，防止并发或直接改库存后绕过
        IF v_after < 0 THEN
            SET v_msg = CONCAT(
                '扣料后库存为负：material_id=', v_material_id,
                ' 需要 ', v_need, '，当前库存 ', v_before
            );
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
        END IF;

        UPDATE store_stock
        SET qty = v_after
        WHERE store_id = v_store_id
          AND material_id = v_material_id;

        INSERT INTO stock_log
            (store_id, material_id, change_type, change_qty,
             before_qty, after_qty, ref_type, ref_id, emp_id)
        VALUES
            (v_store_id, v_material_id, 2, -v_need,
             v_before, v_after, 1, NEW.order_id, v_emp_id);
    END LOOP;

    CLOSE cur_recipe;
END$$

-- ------------------------------------------------------------
-- 3. 订单取消后：按整单 BOM 聚合回滚库存，并写退货流水
--    取消回滚只在这里做，sp_cancel_order 不要再加库存
-- ------------------------------------------------------------
CREATE TRIGGER trg_order_cancel_rollback
AFTER UPDATE ON orders
FOR EACH ROW
BEGIN
    IF NEW.status = 3 AND OLD.status <> 3 THEN

        IF OLD.status NOT IN (0, 1) THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = '只有待支付或制作中的订单可以取消';
        END IF;

        -- 先按 (门店, 原料) 聚合再更新；否则同一原料被多张明细共用时会少回补
        UPDATE store_stock st
        JOIN (
            SELECT ri.material_id, SUM(ri.qty * oi.qty) AS qty
            FROM order_item oi
            JOIN recipe_item ri ON ri.spec_id = oi.spec_id
            WHERE oi.order_id = NEW.order_id
            GROUP BY ri.material_id
        ) x ON x.material_id = st.material_id
        SET st.qty = st.qty + x.qty
        WHERE st.store_id = NEW.store_id;

        -- 此时 st.qty 已是回补后的值，before_qty = st.qty - 回补量
        INSERT INTO stock_log
            (store_id, material_id, change_type, change_qty,
             before_qty, after_qty, ref_type, ref_id, emp_id)
        SELECT NEW.store_id, x.material_id, 4, x.qty,
               st.qty - x.qty, st.qty, 1, NEW.order_id, NEW.emp_id
        FROM (
            SELECT ri.material_id, SUM(ri.qty * oi.qty) AS qty
            FROM order_item oi
            JOIN recipe_item ri ON ri.spec_id = oi.spec_id
            WHERE oi.order_id = NEW.order_id
            GROUP BY ri.material_id
        ) x
        JOIN store_stock st
          ON st.store_id = NEW.store_id
         AND st.material_id = x.material_id;
    END IF;
END$$

-- ------------------------------------------------------------
-- 4. 库存更新后：维护 stock_warn 的预警 / 恢复状态
--    last_warn_at 只在预警时显式写；恢复时不动它
-- ------------------------------------------------------------
CREATE TRIGGER trg_stock_warn
AFTER UPDATE ON store_stock
FOR EACH ROW
BEGIN
    IF NEW.safety_qty > 0 AND NEW.qty <= NEW.safety_qty THEN

        INSERT INTO stock_warn
            (store_id, material_id, warn_level, gap_qty, status,
             first_warn_at, last_warn_at, resolved_at)
        VALUES
            (NEW.store_id, NEW.material_id,
             IF(NEW.qty <= 0, 2, 1),
             NEW.safety_qty - NEW.qty,
             0, NOW(), NOW(), NULL)
        AS incoming
        ON DUPLICATE KEY UPDATE
            -- 必须把 first_warn_at 放第一条：此时 status 还是旧值
            first_warn_at = IF(stock_warn.status = 1, NOW(), stock_warn.first_warn_at),
            last_warn_at = NOW(),
            status = 0,
            resolved_at = NULL,
            warn_level = incoming.warn_level,
            gap_qty = incoming.gap_qty;

    ELSEIF NEW.qty > NEW.safety_qty
           AND OLD.qty <= OLD.safety_qty THEN

        UPDATE stock_warn
        SET status = 1,
            gap_qty = 0,
            resolved_at = NOW()
        WHERE store_id = NEW.store_id
          AND material_id = NEW.material_id
          AND status = 0;
    END IF;
END$$

DELIMITER ;
