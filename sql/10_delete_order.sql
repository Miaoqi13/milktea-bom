-- ============================================================
-- 10_delete_order.sql
-- 答辩补充：订单物理删除（存储过程）
-- 依赖：01_schema.sql（orders / order_item 的 ON DELETE CASCADE）
--
-- 设计口径：
--   1. 只有“已取消”(status=3) 的订单才允许删除：
--      取消时触发器 trg_order_cancel_rollback 已经把库存回补过了，
--      删除订单不会影响库存数量。
--   2. 删除 orders 行，order_item 通过外键 ON DELETE CASCADE 自动级联删除；
--      不手写 DELETE order_item，交给外键完整性约束完成。
--   3. stock_log 是库存审计流水，不删除，保留 ref_id 追溯历史。
--   4. 过程内部 START TRANSACTION + SELECT ... FOR UPDATE：
--      并发删除同一订单时第二个请求会等第一个提交后读到“订单不存在”返回 3001。
-- ============================================================

USE milktea;

DROP PROCEDURE IF EXISTS sp_delete_order;

DELIMITER $$

CREATE PROCEDURE sp_delete_order(
    IN p_order_id BIGINT UNSIGNED,
    OUT p_code INT,
    OUT p_msg VARCHAR(255)
)
proc: BEGIN
    DECLARE v_status TINYINT DEFAULT NULL;
    DECLARE v_found TINYINT DEFAULT 0;
    DECLARE v_item_count INT UNSIGNED DEFAULT 0;
    DECLARE v_log_count INT UNSIGNED DEFAULT 0;
    DECLARE v_errno INT DEFAULT 0;

    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_found = 1;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO;
        ROLLBACK;
        IF v_errno IN (1205, 1213) THEN
            SET p_code = 2002;
            SET p_msg = '删除失败：并发冲突，请重试';
        ELSE
            SET p_code = 9001;
            SET p_msg = '删除失败，请重试';
        END IF;
    END;

    SET p_code = 0;
    SET p_msg = '';

    IF p_order_id IS NULL OR p_order_id = 0 THEN
        SET p_code = 3001;
        SET p_msg = '订单不存在';
        LEAVE proc;
    END IF;

    START TRANSACTION;

    -- 锁住订单行，防止并发重复删除
    SELECT o.status
      INTO v_status
      FROM orders o
     WHERE o.order_id = p_order_id
       FOR UPDATE;

    IF v_found = 1 OR v_status IS NULL THEN
        ROLLBACK;
        SET p_code = 3001;
        SET p_msg = '订单不存在';
        LEAVE proc;
    END IF;

    IF v_status <> 3 THEN
        ROLLBACK;
        SET p_code = 3002;
        SET p_msg = '只有已取消的订单才可以删除，请先取消订单';
        LEAVE proc;
    END IF;

    SELECT COUNT(*) INTO v_item_count
      FROM order_item
     WHERE order_id = p_order_id;

    SELECT COUNT(*) INTO v_log_count
      FROM stock_log
     WHERE ref_type = 1 AND ref_id = p_order_id;

    -- order_item 通过 fk_item_order ON DELETE CASCADE 自动删除
    DELETE FROM orders WHERE order_id = p_order_id;

    COMMIT;

    SET p_code = 0;
    SET p_msg = CONCAT('订单已删除：级联删除明细 ', v_item_count,
                        ' 条，保留库存审计流水 ', v_log_count, ' 条');
END$$

DELIMITER ;