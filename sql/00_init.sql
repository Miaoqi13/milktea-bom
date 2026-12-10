-- =============================================================================
-- 00_init.sql    建库脚本（A 维护）
-- 项目：奶茶 BOM 数据库应用系统
-- 环境：MySQL 8.0（utf8mb4 / InnoDB）
-- 用法：mysql -u root -p < sql/00_init.sql
-- =============================================================================

SET NAMES utf8mb4;
SET SESSION sql_mode = 'ONLY_FULL_GROUP_BY,STRICT_TRANS_TABLES,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION';

-- 建库：字符集必须是 utf8mb4，否则表情符号和部分生僻字存不进去
CREATE DATABASE IF NOT EXISTS `milktea`
  DEFAULT CHARACTER SET utf8mb4
  DEFAULT COLLATE utf8mb4_0900_ai_ci;

USE `milktea`;

-- 自检：版本、字符集、SQL 模式
SELECT VERSION()                AS mysql_version,
       @@character_set_database AS charset,
       @@collation_database     AS collation,
       @@sql_mode               AS sql_mode;
