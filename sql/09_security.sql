-- =============================================================================
-- 09_security.sql   自主存取控制（实验 5.1 / 第 5 章 安全性语言）
-- 维护：成员 C
-- 对应知识点：CREATE USER、GRANT（视图 / 列级 / 存储过程 / 库级 + WITH GRANT OPTION）、
--             SHOW GRANTS、DROP USER
-- 环境：MySQL 8.0.19+，库 milktea
-- 依赖：05_view_index.sql（视图）、06_proc_function.sql（存储过程）已执行
-- 用法：mysql -u root -p --default-character-set=utf8mb4 -e "SOURCE sql/09_security.sql"
--       或在 mysql 交互界面里：SOURCE sql/09_security.sql;
-- 说明：
--   1. 脚本可重复执行：开头先 DROP USER IF EXISTS，再重建三个演示账号；
--   2. 三个账号的密码只用于课程实验，演示和截图完成后可用末尾注释清理；
--   3. CREATE USER / GRANT 直接更新授权表，不需要 FLUSH PRIVILEGES。
-- =============================================================================

SET NAMES utf8mb4;
USE `milktea`;

-- -----------------------------------------------------------------------------
-- 0. 可重复执行：先清掉旧的演示账号
-- -----------------------------------------------------------------------------
DROP USER IF EXISTS 'mt_readonly'@'localhost';
DROP USER IF EXISTS 'mt_cashier'@'localhost';
DROP USER IF EXISTS 'mt_manager'@'localhost';

-- -----------------------------------------------------------------------------
-- 1. 创建用户（CREATE USER）
--    mt_readonly  只读分析账号：只授视图 SELECT，不碰基表
--    mt_cashier   收银账号：EXECUTE 下单/取消过程 + 会员表列级 SELECT
--    mt_manager   店长账号：库级权限，并带 WITH GRANT OPTION
-- -----------------------------------------------------------------------------
CREATE USER 'mt_readonly'@'localhost' IDENTIFIED BY 'Mt_Read_2026';
CREATE USER 'mt_cashier'@'localhost'  IDENTIFIED BY 'Mt_Cash_2026';
CREATE USER 'mt_manager'@'localhost'  IDENTIFIED BY 'Mt_Man_2026';

-- -----------------------------------------------------------------------------
-- 2. 授权（GRANT）
-- -----------------------------------------------------------------------------
-- 2.1 只读分析账号：只授视图的 SELECT —— 对应 1.4 节“视图简化权限管理”
GRANT SELECT ON `milktea`.`v_product_cost`     TO 'mt_readonly'@'localhost';
GRANT SELECT ON `milktea`.`v_store_stock_warn` TO 'mt_readonly'@'localhost';
GRANT SELECT ON `milktea`.`v_daily_sales`      TO 'mt_readonly'@'localhost';
GRANT SELECT ON `milktea`.`v_hot_product`      TO 'mt_readonly'@'localhost';
GRANT SELECT ON `milktea`.`v_member_consume`   TO 'mt_readonly'@'localhost';
GRANT SELECT ON `milktea`.`v_category_sales`   TO 'mt_readonly'@'localhost';

-- 2.2 收银账号：存储过程 EXECUTE（下单/取消/删除）+ 在售视图/规格查询 + 会员表列级 SELECT
GRANT EXECUTE ON PROCEDURE `milktea`.`sp_place_order`  TO 'mt_cashier'@'localhost';
GRANT EXECUTE ON PROCEDURE `milktea`.`sp_cancel_order` TO 'mt_cashier'@'localhost';
GRANT EXECUTE ON PROCEDURE `milktea`.`sp_delete_order` TO 'mt_cashier'@'localhost';
GRANT SELECT ON `milktea`.`v_on_sale_product` TO 'mt_cashier'@'localhost';
GRANT SELECT ON `milktea`.`product_spec`       TO 'mt_cashier'@'localhost';
-- 列级权限：只看会员卡号、昵称、等级、积分，看不到手机号 phone
GRANT SELECT (`member_no`, `nickname`, `level_id`, `points`)
  ON `milktea`.`member` TO 'mt_cashier'@'localhost';

-- 2.3 店长账号：库级权限，并允许把权限再授予别人（WITH GRANT OPTION）
GRANT ALL PRIVILEGES
  ON `milktea`.* TO 'mt_manager'@'localhost' WITH GRANT OPTION;

-- -----------------------------------------------------------------------------
-- 3. 查看授权结果（SHOW GRANTS）—— 输出可截图进报告
-- -----------------------------------------------------------------------------
SHOW GRANTS FOR 'mt_readonly'@'localhost';
SHOW GRANTS FOR 'mt_cashier'@'localhost';
SHOW GRANTS FOR 'mt_manager'@'localhost';

-- -----------------------------------------------------------------------------
-- 4. 登录验证清单（另开终端，用三个账号分别登录）
--    mt_readonly / Mt_Read_2026：
--      SELECT COUNT(*) FROM milktea.v_daily_sales;   -- 成功
--      SELECT * FROM milktea.orders;                 -- ERROR 1142 SELECT 被拒绝
--    mt_cashier / Mt_Cash_2026：
--      SELECT member_no, nickname FROM milktea.member LIMIT 3;  -- 成功
--      SELECT phone FROM milktea.member LIMIT 1;                 -- ERROR 1143 列级拒绝
--      CALL milktea.sp_cancel_order(...);  -- 有 EXECUTE 权限；参数不合法的报错是业务错误，不是权限错误
--      CALL milktea.sp_delete_order(999999, @c, @m); SELECT @c;  -- 返回 3001（订单不存在）：说明有 EXECUTE 权限
--      DELETE FROM milktea.orders WHERE order_id = 999999;       -- ERROR 1142：没有表的 DELETE 权限
--    mt_manager / Mt_Man_2026：
--      SELECT COUNT(*) FROM milktea.orders;          -- 成功
--
--    命令行登录示例：
--      mysql -u mt_readonly -p --default-character-set=utf8mb4 milktea
-- -----------------------------------------------------------------------------

-- -----------------------------------------------------------------------------
-- 5. 可选清理：演示和截图完成后取消注释，删掉三个演示账号
-- -----------------------------------------------------------------------------
-- DROP USER IF EXISTS 'mt_readonly'@'localhost';
-- DROP USER IF EXISTS 'mt_cashier'@'localhost';
-- DROP USER IF EXISTS 'mt_manager'@'localhost';