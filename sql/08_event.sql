-- ============================================================
-- 08_event.sql
-- 成员 C：事件调度
-- 每日 02:00 汇总前一营业日各门店日结
-- 依赖：06_proc_function.sql 中的 sp_daily_settle
-- ============================================================

USE milktea;

DROP EVENT IF EXISTS ev_daily_settle;

DELIMITER $$

CREATE EVENT ev_daily_settle
ON SCHEDULE EVERY 1 DAY
STARTS (TIMESTAMP(CURRENT_DATE) + INTERVAL 1 DAY + INTERVAL 2 HOUR)
ON COMPLETION PRESERVE
ENABLE
COMMENT '每日 02:00 汇总前一营业日各门店日结'
DO
BEGIN
    DECLARE v_store_id INT UNSIGNED;
    DECLARE v_settle_date DATE;
    DECLARE v_done TINYINT DEFAULT 0;

    DECLARE v_order_count INT UNSIGNED;
    DECLARE v_cup_count INT UNSIGNED;
    DECLARE v_revenue DECIMAL(12,2);
    DECLARE v_material_cost DECIMAL(12,2);
    DECLARE v_gross_profit DECIMAL(12,2);

    DECLARE cur_store CURSOR FOR
        SELECT store_id
        FROM store
        WHERE status = 1;

    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;

    SET v_settle_date = DATE_SUB(CURDATE(), INTERVAL 1 DAY);

    OPEN cur_store;

    store_loop: LOOP
        FETCH cur_store INTO v_store_id;

        IF v_done = 1 THEN
            LEAVE store_loop;
        END IF;

        CALL sp_daily_settle(
            v_store_id,
            v_settle_date,
            v_order_count,
            v_cup_count,
            v_revenue,
            v_material_cost,
            v_gross_profit
        );
    END LOOP;

    CLOSE cur_store;
END$$

DELIMITER ;

-- 验证（在 mysql 客户端执行）：
-- SHOW VARIABLES LIKE 'event_scheduler';
-- SHOW EVENTS LIKE 'ev_daily_settle';
-- SHOW CREATE EVENT ev_daily_settle\G
--
-- 如果 event_scheduler 为 OFF，先用 root 执行：
-- SET GLOBAL event_scheduler = ON;
