-- =============================================================================
-- 01_add_stock_warn.sql   扩展表：库存预警（A 维护）
-- 说明：v0.1-schema 冻结后的增量补丁，不改动 01_schema.sql。
--       执行顺序：00_init.sql -> 01_schema.sql -> 本文件
--       本表不计入 18 张核心表，只服务于 trg_stock_warn 触发器。
-- 用法：mysql -u root -p milktea < sql/patch/01_add_stock_warn.sql
-- =============================================================================

SET NAMES utf8mb4;
USE `milktea`;

DROP TABLE IF EXISTS `stock_warn`;
CREATE TABLE `stock_warn` (
  `store_id` INT UNSIGNED NOT NULL COMMENT '门店',
  `material_id` INT UNSIGNED NOT NULL COMMENT '原料',
  `warn_level` TINYINT NOT NULL DEFAULT 1 COMMENT '预警级别：1=预警，2=缺货',
  `gap_qty` DECIMAL(12,3) NOT NULL DEFAULT 0.000 COMMENT '缺口数量 = 安全库存 - 当前库存',
  `status` TINYINT NOT NULL DEFAULT 0 COMMENT '状态：0=未处理，1=已恢复',
  `first_warn_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '首次预警时间',
  -- last_warn_at 不加 ON UPDATE：恢复预警时只写 resolved_at，避免把“最近预警时间”改成恢复时间
  `last_warn_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '最近一次预警时间',
  `resolved_at` DATETIME NULL COMMENT '恢复时间，status 置 1 时写入',
  PRIMARY KEY (`store_id`, `material_id`),
  KEY `idx_warn_material` (`material_id`),
  KEY `idx_warn_status` (`status`, `last_warn_at`),
  CONSTRAINT `fk_warn_store` FOREIGN KEY (`store_id`) REFERENCES `store` (`store_id`)
    ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT `fk_warn_material` FOREIGN KEY (`material_id`) REFERENCES `material` (`material_id`)
    ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT `chk_warn_level` CHECK (warn_level IN (1, 2)),
  CONSTRAINT `chk_warn_status` CHECK (status IN (0, 1)),
  CONSTRAINT `chk_warn_gap` CHECK (gap_qty >= 0),
  CONSTRAINT `chk_warn_time` CHECK (last_warn_at >= first_warn_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
  COMMENT='库存预警扩展表：只服务于库存预警触发器，不计入 18 张核心表';

-- 自检：执行后核心表 18 张 + 扩展表 1 张
SELECT COUNT(*) AS table_count
  FROM information_schema.tables
 WHERE table_schema = 'milktea';

SELECT table_name, table_comment
  FROM information_schema.tables
 WHERE table_schema = 'milktea' AND table_name = 'stock_warn';
