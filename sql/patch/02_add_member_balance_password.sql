-- =============================================================================
-- 02_add_member_balance_password.sql   会员卡余额与支付密码（A 维护）
-- 说明：v0.1-schema 冻结后的增量补丁，不改动 01_schema.sql。
--       新增会员卡余额与支付密码哈希字段，供收银台“会员余额”支付使用。
--       密码只保存加盐哈希（Werkzeug scrypt），不保存明文；不要使用 MD5/AES。
-- 执行顺序：00_init.sql -> 01_schema.sql -> patch/01_add_stock_warn.sql -> 本文件
-- 用法：mysql -u root -p milktea < sql/patch/02_add_member_balance_password.sql
-- 注意：本文件为一次性 ALTER，不要在已存在这两个字段的库上重复执行。
-- =============================================================================

SET NAMES utf8mb4;
USE `milktea`;

ALTER TABLE `member`
  ADD COLUMN `balance` DECIMAL(12,2) NOT NULL DEFAULT 0.00
    COMMENT '会员卡余额（元）' AFTER `points`,
  ADD COLUMN `pay_password_hash` VARCHAR(255) NULL
    COMMENT '支付密码加盐哈希（Werkzeug scrypt），不存明文' AFTER `balance`,
  ADD CONSTRAINT `chk_member_balance` CHECK (`balance` >= 0);

-- 自检：应能看到 balance 与 pay_password_hash 两列
SELECT column_name, column_type, is_nullable, column_default, column_comment
  FROM information_schema.columns
 WHERE table_schema = DATABASE()
   AND table_name = 'member'
   AND column_name IN ('balance', 'pay_password_hash')
 ORDER BY ordinal_position;

SELECT constraint_name, check_clause
  FROM information_schema.check_constraints
 WHERE constraint_schema = DATABASE()
   AND constraint_name = 'chk_member_balance';
