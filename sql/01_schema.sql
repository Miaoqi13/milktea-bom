-- =============================================================================
-- 01_schema.sql   18 张表的建表脚本（A 维护）
-- 项目：奶茶 BOM 数据库应用系统
-- 环境：MySQL 8.0.16+（CHECK 约束自 8.0.16 起真正生效）
-- 约定：InnoDB / utf8mb4 / utf8mb4_0900_ai_ci；代理主键 + 业务唯一键；
--       金额 DECIMAL、时间 DATETIME；全部字段带 COMMENT
-- 用法：mysql -u root -p milktea < sql/01_schema.sql
-- 说明：脚本可重复执行（先 DROP 后 CREATE），执行前请确认库内无正式数据
-- =============================================================================

SET NAMES utf8mb4;

-- 允许脚本重复执行：先关外键检查，再逐张 DROP，最后恢复
SET FOREIGN_KEY_CHECKS = 0;

CREATE DATABASE IF NOT EXISTS `milktea`
  DEFAULT CHARACTER SET utf8mb4
  DEFAULT COLLATE utf8mb4_0900_ai_ci;
USE `milktea`;


-- ---------------------------------------------------------------- 1. 门店（store）
DROP TABLE IF EXISTS `store`;
CREATE TABLE `store` (
  `store_id` INT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '门店ID（自增代理键）',
  `store_code` CHAR(6) NOT NULL COMMENT '门店编码，如 S001',
  `store_name` VARCHAR(50) NOT NULL COMMENT '门店名称',
  `city` VARCHAR(30) NOT NULL COMMENT '所在城市',
  `address` VARCHAR(200) NOT NULL COMMENT '详细地址',
  `phone` VARCHAR(20) NULL COMMENT '门店电话',
  `open_time` TIME NOT NULL DEFAULT '08:00:00' COMMENT '每日营业开始时间',
  `close_time` TIME NOT NULL DEFAULT '22:00:00' COMMENT '每日营业结束时间',
  `status` TINYINT NOT NULL DEFAULT 1 COMMENT '状态：0=停业，1=营业',
  `created_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `updated_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  PRIMARY KEY (`store_id`),
  UNIQUE KEY `uk_store_code` (`store_code`),
  KEY `idx_store_city` (`city`),
  CONSTRAINT `chk_store_time` CHECK (close_time > open_time),
  CONSTRAINT `chk_store_status` CHECK (status IN (0, 1))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='门店信息表：一个门店对应一个营业网点';

-- ---------------------------------------------------------------- 2. 员工（employee）
DROP TABLE IF EXISTS `employee`;
CREATE TABLE `employee` (
  `emp_id` INT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '员工ID（自增代理键）',
  `emp_no` VARCHAR(12) NOT NULL COMMENT '工号，如 E2026001',
  `store_id` INT UNSIGNED NOT NULL COMMENT '所属门店',
  `emp_name` VARCHAR(30) NOT NULL COMMENT '姓名',
  `gender` CHAR(1) NOT NULL COMMENT '性别：M=男，F=女',
  `phone` VARCHAR(20) NOT NULL COMMENT '手机号',
  `position` VARCHAR(10) NOT NULL COMMENT '岗位：店长/副店长/店员/兼职',
  `hire_date` DATE NOT NULL COMMENT '入职日期',
  `status` TINYINT NOT NULL DEFAULT 1 COMMENT '状态：0=离职，1=在职',
  `created_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  PRIMARY KEY (`emp_id`),
  UNIQUE KEY `uk_employee_no` (`emp_no`),
  UNIQUE KEY `uk_employee_phone` (`phone`),
  KEY `idx_employee_store` (`store_id`),
  CONSTRAINT `fk_employee_store` FOREIGN KEY (`store_id`) REFERENCES `store` (`store_id`) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT `chk_employee_gender` CHECK (gender IN ('M', 'F')),
  CONSTRAINT `chk_employee_position` CHECK (position IN ('店长', '副店长', '店员', '兼职')),
  CONSTRAINT `chk_employee_status` CHECK (status IN (0, 1))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='员工信息表：门店店员、店长与兼职';

-- ---------------------------------------------------------------- 3. 会员等级（member_level）
DROP TABLE IF EXISTS `member_level`;
CREATE TABLE `member_level` (
  `level_id` TINYINT UNSIGNED NOT NULL COMMENT '等级ID（1~5，手工指定）',
  `level_name` VARCHAR(20) NOT NULL COMMENT '等级名称，如 银卡/金卡/黑卡',
  `discount` DECIMAL(3,2) NOT NULL DEFAULT 1.00 COMMENT '折扣率，如 0.95 表示 95 折',
  `upgrade_amount` DECIMAL(10,2) NOT NULL DEFAULT 0.00 COMMENT '升级所需累计消费额（元）',
  `remark` VARCHAR(100) NULL COMMENT '备注',
  PRIMARY KEY (`level_id`),
  UNIQUE KEY `uk_level_name` (`level_name`),
  CONSTRAINT `chk_level_discount` CHECK (discount > 0 AND discount <= 1),
  CONSTRAINT `chk_level_amount` CHECK (upgrade_amount >= 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='会员等级表：等级、折扣率与升级门槛';

-- ---------------------------------------------------------------- 4. 会员（member）
DROP TABLE IF EXISTS `member`;
CREATE TABLE `member` (
  `member_id` INT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '会员ID（自增代理键）',
  `member_no` CHAR(12) NOT NULL COMMENT '会员卡号，如 M00000000001',
  `phone` CHAR(11) NOT NULL COMMENT '手机号，唯一登录标识',
  `nickname` VARCHAR(30) NULL COMMENT '昵称',
  `gender` CHAR(1) NULL COMMENT '性别：M=男，F=女，U=未知',
  `birthday` DATE NULL COMMENT '生日',
  `level_id` TINYINT UNSIGNED NOT NULL DEFAULT 1 COMMENT '会员等级',
  `total_amount` DECIMAL(12,2) NOT NULL DEFAULT 0.00 COMMENT '累计消费金额（元）',
  `points` INT UNSIGNED NOT NULL DEFAULT 0 COMMENT '可用积分',
  `register_time` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '注册时间',
  `status` TINYINT NOT NULL DEFAULT 1 COMMENT '状态：0=冻结，1=正常',
  PRIMARY KEY (`member_id`),
  UNIQUE KEY `uk_member_no` (`member_no`),
  UNIQUE KEY `uk_member_phone` (`phone`),
  KEY `idx_member_level` (`level_id`),
  CONSTRAINT `fk_member_level` FOREIGN KEY (`level_id`) REFERENCES `member_level` (`level_id`) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT `chk_member_gender` CHECK (gender IN ('M', 'F', 'U')),
  CONSTRAINT `chk_member_status` CHECK (status IN (0, 1)),
  CONSTRAINT `chk_member_amount` CHECK (total_amount >= 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='会员信息表：以手机号为唯一登录标识';

-- ---------------------------------------------------------------- 5. 商品品类（category）
DROP TABLE IF EXISTS `category`;
CREATE TABLE `category` (
  `category_id` SMALLINT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '品类ID',
  `category_name` VARCHAR(30) NOT NULL COMMENT '品类名称',
  `sort_no` SMALLINT NOT NULL DEFAULT 0 COMMENT '菜单排序号',
  `status` TINYINT NOT NULL DEFAULT 1 COMMENT '状态：0=停用，1=启用',
  PRIMARY KEY (`category_id`),
  UNIQUE KEY `uk_category_name` (`category_name`),
  CONSTRAINT `chk_category_status` CHECK (status IN (0, 1))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='商品品类表：奶茶、果茶、咖啡、小料等';

-- ---------------------------------------------------------------- 6. 单品（product）
DROP TABLE IF EXISTS `product`;
CREATE TABLE `product` (
  `product_id` INT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '单品ID',
  `product_code` VARCHAR(10) NOT NULL COMMENT '单品编码，如 P001',
  `product_name` VARCHAR(50) NOT NULL COMMENT '单品名称，如 杨枝甘露',
  `category_id` SMALLINT UNSIGNED NOT NULL COMMENT '所属品类',
  `description` VARCHAR(200) NULL COMMENT '简介',
  `base_price` DECIMAL(10,2) NOT NULL COMMENT '中杯基准价（元）',
  `is_on_sale` TINYINT NOT NULL DEFAULT 1 COMMENT '是否在售：0=下架，1=在售',
  `created_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `updated_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  PRIMARY KEY (`product_id`),
  UNIQUE KEY `uk_product_code` (`product_code`),
  UNIQUE KEY `uk_product_name` (`product_name`),
  KEY `idx_product_category` (`category_id`),
  CONSTRAINT `fk_product_category` FOREIGN KEY (`category_id`) REFERENCES `category` (`category_id`) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT `chk_product_price` CHECK (base_price >= 0),
  CONSTRAINT `chk_product_onsale` CHECK (is_on_sale IN (0, 1))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='单品表：菜单上的一个商品，价格由规格决定';

-- ---------------------------------------------------------------- 7. 商品规格（product_spec）
DROP TABLE IF EXISTS `product_spec`;
CREATE TABLE `product_spec` (
  `spec_id` INT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '规格ID',
  `product_id` INT UNSIGNED NOT NULL COMMENT '所属单品',
  `spec_name` VARCHAR(20) NOT NULL COMMENT '规格名称：中杯/大杯/超大杯',
  `size_ml` SMALLINT UNSIGNED NOT NULL COMMENT '容量（毫升）',
  `price` DECIMAL(10,2) NOT NULL COMMENT '该规格售价（元）',
  `status` TINYINT NOT NULL DEFAULT 1 COMMENT '状态：0=停用，1=启用',
  PRIMARY KEY (`spec_id`),
  UNIQUE KEY `uk_spec_product_name` (`product_id`, `spec_name`),
  KEY `idx_spec_product` (`product_id`),
  CONSTRAINT `fk_spec_product` FOREIGN KEY (`product_id`) REFERENCES `product` (`product_id`) ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT `chk_spec_size` CHECK (size_ml > 0),
  CONSTRAINT `chk_spec_price` CHECK (price >= 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='商品规格表（杯型）：不同杯型的售价与配方用量不同';

-- ---------------------------------------------------------------- 8. 原料类别（material_category）
DROP TABLE IF EXISTS `material_category`;
CREATE TABLE `material_category` (
  `mcat_id` TINYINT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '原料类别ID',
  `mcat_name` VARCHAR(30) NOT NULL COMMENT '类别名称',
  `sort_no` SMALLINT NOT NULL DEFAULT 0 COMMENT '排序号',
  PRIMARY KEY (`mcat_id`),
  UNIQUE KEY `uk_mcat_name` (`mcat_name`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='原料类别表：乳制品、茶底、水果、小料、包材';

-- ---------------------------------------------------------------- 9. 供应商（supplier）
DROP TABLE IF EXISTS `supplier`;
CREATE TABLE `supplier` (
  `supplier_id` SMALLINT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '供应商ID',
  `supplier_name` VARCHAR(60) NOT NULL COMMENT '供应商名称',
  `contact_person` VARCHAR(30) NULL COMMENT '联系人',
  `phone` VARCHAR(20) NULL COMMENT '联系电话',
  `address` VARCHAR(200) NULL COMMENT '地址',
  `status` TINYINT NOT NULL DEFAULT 1 COMMENT '状态：0=停用，1=合作中',
  PRIMARY KEY (`supplier_id`),
  UNIQUE KEY `uk_supplier_name` (`supplier_name`),
  CONSTRAINT `chk_supplier_status` CHECK (status IN (0, 1))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='供应商信息表';

-- ---------------------------------------------------------------- 10. 原料（material）
DROP TABLE IF EXISTS `material`;
CREATE TABLE `material` (
  `material_id` INT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '原料ID',
  `material_code` VARCHAR(10) NOT NULL COMMENT '原料编码，如 M001',
  `material_name` VARCHAR(50) NOT NULL COMMENT '原料名称，如 椰浆',
  `mcat_id` TINYINT UNSIGNED NOT NULL COMMENT '原料类别',
  `supplier_id` SMALLINT UNSIGNED NULL COMMENT '主供应商',
  `unit` VARCHAR(10) NOT NULL COMMENT '计量单位：g / ml / 个 / 包',
  `unit_price` DECIMAL(10,4) NOT NULL COMMENT '参考单价（元/单位）',
  `shelf_life_days` SMALLINT UNSIGNED NULL COMMENT '保质期（天）',
  `status` TINYINT NOT NULL DEFAULT 1 COMMENT '状态：0=停用，1=启用',
  PRIMARY KEY (`material_id`),
  UNIQUE KEY `uk_material_code` (`material_code`),
  KEY `idx_material_mcat` (`mcat_id`),
  KEY `idx_material_supplier` (`supplier_id`),
  CONSTRAINT `fk_material_mcat` FOREIGN KEY (`mcat_id`) REFERENCES `material_category` (`mcat_id`) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT `fk_material_supplier` FOREIGN KEY (`supplier_id`) REFERENCES `supplier` (`supplier_id`) ON DELETE SET NULL ON UPDATE CASCADE,
  CONSTRAINT `chk_material_price` CHECK (unit_price >= 0),
  CONSTRAINT `chk_material_shelf` CHECK (shelf_life_days > 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='原料表：配方的最小计量单位（g / ml / 个）';

-- ---------------------------------------------------------------- 11. 配方明细（BOM）（recipe_item）
DROP TABLE IF EXISTS `recipe_item`;
CREATE TABLE `recipe_item` (
  `spec_id` INT UNSIGNED NOT NULL COMMENT '规格ID',
  `material_id` INT UNSIGNED NOT NULL COMMENT '原料ID',
  `qty` DECIMAL(10,3) NOT NULL COMMENT '单杯用量（单位同 material.unit）',
  `remark` VARCHAR(100) NULL COMMENT '备注，如 仅大杯加',
  PRIMARY KEY (`spec_id`, `material_id`),
  KEY `idx_recipe_material` (`material_id`),
  CONSTRAINT `fk_recipe_spec` FOREIGN KEY (`spec_id`) REFERENCES `product_spec` (`spec_id`) ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT `fk_recipe_material` FOREIGN KEY (`material_id`) REFERENCES `material` (`material_id`) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT `chk_recipe_qty` CHECK (qty > 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='配方明细表（BOM）：一个规格由哪些原料、各用多少构成';

-- ---------------------------------------------------------------- 12. 采购单（purchase_order）
DROP TABLE IF EXISTS `purchase_order`;
CREATE TABLE `purchase_order` (
  `po_id` INT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '采购单ID',
  `po_no` VARCHAR(20) NOT NULL COMMENT '采购单号，如 PO20261201001',
  `supplier_id` SMALLINT UNSIGNED NOT NULL COMMENT '供应商',
  `store_id` INT UNSIGNED NOT NULL COMMENT '收货门店',
  `emp_id` INT UNSIGNED NULL COMMENT '经办员工',
  `order_date` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '下单时间',
  `total_amount` DECIMAL(12,2) NOT NULL DEFAULT 0.00 COMMENT '采购金额（元）',
  `status` TINYINT NOT NULL DEFAULT 0 COMMENT '状态：0=待收货，1=已入库，2=已取消',
  `remark` VARCHAR(200) NULL COMMENT '备注',
  PRIMARY KEY (`po_id`),
  UNIQUE KEY `uk_po_no` (`po_no`),
  KEY `idx_po_store_date` (`store_id`, `order_date`),
  KEY `idx_po_supplier` (`supplier_id`),
  CONSTRAINT `fk_po_supplier` FOREIGN KEY (`supplier_id`) REFERENCES `supplier` (`supplier_id`) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT `fk_po_store` FOREIGN KEY (`store_id`) REFERENCES `store` (`store_id`) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT `fk_po_emp` FOREIGN KEY (`emp_id`) REFERENCES `employee` (`emp_id`) ON DELETE SET NULL ON UPDATE CASCADE,
  CONSTRAINT `chk_po_amount` CHECK (total_amount >= 0),
  CONSTRAINT `chk_po_status` CHECK (status IN (0, 1, 2))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='采购单主表：一次向供应商的订货';

-- ---------------------------------------------------------------- 13. 采购明细（purchase_item）
DROP TABLE IF EXISTS `purchase_item`;
CREATE TABLE `purchase_item` (
  `po_id` INT UNSIGNED NOT NULL COMMENT '采购单ID',
  `material_id` INT UNSIGNED NOT NULL COMMENT '原料ID',
  `qty` DECIMAL(10,3) NOT NULL COMMENT '采购数量',
  `unit_price` DECIMAL(10,4) NOT NULL COMMENT '采购单价（元/单位）',
  `amount` DECIMAL(12,2) GENERATED ALWAYS AS (ROUND(qty * unit_price, 2)) STORED COMMENT '小计金额（元，生成列）',
  PRIMARY KEY (`po_id`, `material_id`),
  KEY `idx_pi_material` (`material_id`),
  CONSTRAINT `fk_pi_po` FOREIGN KEY (`po_id`) REFERENCES `purchase_order` (`po_id`) ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT `fk_pi_material` FOREIGN KEY (`material_id`) REFERENCES `material` (`material_id`) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT `chk_pi_qty` CHECK (qty > 0),
  CONSTRAINT `chk_pi_price` CHECK (unit_price >= 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='采购单明细表：一张采购单中的每种原料';

-- ---------------------------------------------------------------- 14. 门店库存（store_stock）
DROP TABLE IF EXISTS `store_stock`;
CREATE TABLE `store_stock` (
  `store_id` INT UNSIGNED NOT NULL COMMENT '门店',
  `material_id` INT UNSIGNED NOT NULL COMMENT '原料',
  `qty` DECIMAL(12,3) NOT NULL DEFAULT 0.000 COMMENT '当前库存量',
  `safety_qty` DECIMAL(12,3) NOT NULL DEFAULT 0.000 COMMENT '安全库存，低于该值触发预警',
  `updated_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '最后更新时间',
  PRIMARY KEY (`store_id`, `material_id`),
  KEY `idx_stock_material` (`material_id`),
  CONSTRAINT `fk_stock_store` FOREIGN KEY (`store_id`) REFERENCES `store` (`store_id`) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT `fk_stock_material` FOREIGN KEY (`material_id`) REFERENCES `material` (`material_id`) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT `chk_stock_qty` CHECK (qty >= 0),
  CONSTRAINT `chk_stock_safety` CHECK (safety_qty >= 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='门店库存表：每个门店每种原料的当前库存与安全库存';

-- ---------------------------------------------------------------- 15. 订单（orders）
DROP TABLE IF EXISTS `orders`;
CREATE TABLE `orders` (
  `order_id` BIGINT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '订单ID',
  `order_no` VARCHAR(24) NOT NULL COMMENT '订单号，如 20261210093000001',
  `store_id` INT UNSIGNED NOT NULL COMMENT '下单门店',
  `member_id` INT UNSIGNED NULL COMMENT '会员（散客为空）',
  `emp_id` INT UNSIGNED NULL COMMENT '收银员工',
  `order_time` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '下单时间',
  `order_type` TINYINT NOT NULL DEFAULT 1 COMMENT '类型：1=堂食，2=外带，3=外卖',
  `total_qty` INT UNSIGNED NOT NULL DEFAULT 0 COMMENT '总杯数',
  `total_amount` DECIMAL(10,2) NOT NULL DEFAULT 0.00 COMMENT '实付金额（元）',
  `discount_amount` DECIMAL(10,2) NOT NULL DEFAULT 0.00 COMMENT '优惠金额（元）',
  `pay_method` TINYINT NOT NULL DEFAULT 1 COMMENT '支付方式：1=微信，2=支付宝，3=现金，4=会员余额',
  `status` TINYINT NOT NULL DEFAULT 0 COMMENT '状态：0=待支付，1=制作中，2=已完成，3=已取消',
  `remark` VARCHAR(200) NULL COMMENT '备注',
  PRIMARY KEY (`order_id`),
  UNIQUE KEY `uk_order_no` (`order_no`),
  KEY `idx_order_store_time` (`store_id`, `order_time`),
  KEY `idx_order_member` (`member_id`),
  KEY `idx_order_status` (`status`),
  CONSTRAINT `fk_order_store` FOREIGN KEY (`store_id`) REFERENCES `store` (`store_id`) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT `fk_order_member` FOREIGN KEY (`member_id`) REFERENCES `member` (`member_id`) ON DELETE SET NULL ON UPDATE CASCADE,
  CONSTRAINT `fk_order_emp` FOREIGN KEY (`emp_id`) REFERENCES `employee` (`emp_id`) ON DELETE SET NULL ON UPDATE CASCADE,
  CONSTRAINT `chk_order_amount` CHECK (total_amount >= 0 AND discount_amount >= 0),
  CONSTRAINT `chk_order_type` CHECK (order_type IN (1, 2, 3)),
  CONSTRAINT `chk_order_pay` CHECK (pay_method IN (1, 2, 3, 4)),
  CONSTRAINT `chk_order_status` CHECK (status IN (0, 1, 2, 3))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='订单主表：一次收银对应一条订单（表名用复数以避开 order 关键字）';

-- ---------------------------------------------------------------- 16. 订单明细（order_item）
DROP TABLE IF EXISTS `order_item`;
CREATE TABLE `order_item` (
  `item_id` BIGINT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '明细ID',
  `order_id` BIGINT UNSIGNED NOT NULL COMMENT '所属订单',
  `spec_id` INT UNSIGNED NOT NULL COMMENT '商品规格（决定售价与配方）',
  `qty` SMALLINT UNSIGNED NOT NULL COMMENT '杯数',
  `unit_price` DECIMAL(10,2) NOT NULL COMMENT '成交单价（元，下单时快照）',
  `sweetness` VARCHAR(6) NOT NULL DEFAULT '正常' COMMENT '甜度：无糖/三分/五分/七分/正常',
  `ice` VARCHAR(6) NOT NULL DEFAULT '正常' COMMENT '冰量：去冰/少冰/正常/热',
  `amount` DECIMAL(10,2) GENERATED ALWAYS AS (qty * unit_price) STORED COMMENT '小计金额（元，生成列）',
  `remark` VARCHAR(100) NULL COMMENT '备注',
  PRIMARY KEY (`item_id`),
  KEY `idx_item_order` (`order_id`),
  KEY `idx_item_spec` (`spec_id`),
  CONSTRAINT `fk_item_order` FOREIGN KEY (`order_id`) REFERENCES `orders` (`order_id`) ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT `fk_item_spec` FOREIGN KEY (`spec_id`) REFERENCES `product_spec` (`spec_id`) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT `chk_item_qty` CHECK (qty > 0),
  CONSTRAINT `chk_item_sweetness` CHECK (sweetness IN ('无糖', '三分', '五分', '七分', '正常')),
  CONSTRAINT `chk_item_ice` CHECK (ice IN ('去冰', '少冰', '正常', '热'))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='订单明细表：订单中的每一杯饮品，触发器据此按配方扣料';

-- ---------------------------------------------------------------- 17. 库存流水（stock_log）
DROP TABLE IF EXISTS `stock_log`;
CREATE TABLE `stock_log` (
  `log_id` BIGINT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '流水ID',
  `store_id` INT UNSIGNED NOT NULL COMMENT '门店',
  `material_id` INT UNSIGNED NOT NULL COMMENT '原料',
  `change_type` TINYINT NOT NULL COMMENT '类型：1=采购入库，2=销售扣减，3=盘点调整，4=退货，5=报损',
  `change_qty` DECIMAL(12,3) NOT NULL COMMENT '变动量：正数入库，负数出库',
  `before_qty` DECIMAL(12,3) NOT NULL COMMENT '变动前库存',
  `after_qty` DECIMAL(12,3) NOT NULL COMMENT '变动后库存',
  `ref_type` TINYINT NULL COMMENT '来源单据类型：1=订单，2=采购单',
  `ref_id` BIGINT UNSIGNED NULL COMMENT '来源单据ID',
  `batch_no` VARCHAR(30) NULL COMMENT '批次号',
  `emp_id` INT UNSIGNED NULL COMMENT '操作员工',
  `log_time` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '发生时间',
  PRIMARY KEY (`log_id`),
  KEY `idx_log_store_material` (`store_id`, `material_id`, `log_time`),
  KEY `idx_log_time` (`log_time`),
  KEY `idx_log_ref` (`ref_type`, `ref_id`),
  CONSTRAINT `fk_log_store` FOREIGN KEY (`store_id`) REFERENCES `store` (`store_id`) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT `fk_log_material` FOREIGN KEY (`material_id`) REFERENCES `material` (`material_id`) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT `fk_log_emp` FOREIGN KEY (`emp_id`) REFERENCES `employee` (`emp_id`) ON DELETE SET NULL ON UPDATE CASCADE,
  CONSTRAINT `chk_log_type` CHECK (change_type IN (1, 2, 3, 4, 5)),
  CONSTRAINT `chk_log_after` CHECK (after_qty >= 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='库存流水表：所有出入库留痕，是库存对账的唯一依据';

-- ---------------------------------------------------------------- 18. 日结报表（daily_settle）
DROP TABLE IF EXISTS `daily_settle`;
CREATE TABLE `daily_settle` (
  `store_id` INT UNSIGNED NOT NULL COMMENT '门店',
  `settle_date` DATE NOT NULL COMMENT '营业日期',
  `order_count` INT UNSIGNED NOT NULL DEFAULT 0 COMMENT '订单数',
  `cup_count` INT UNSIGNED NOT NULL DEFAULT 0 COMMENT '杯数',
  `revenue` DECIMAL(12,2) NOT NULL DEFAULT 0.00 COMMENT '营业额（元）',
  `material_cost` DECIMAL(12,2) NOT NULL DEFAULT 0.00 COMMENT '原料成本（元）',
  `gross_profit` DECIMAL(12,2) GENERATED ALWAYS AS (revenue - material_cost) STORED COMMENT '毛利（元，生成列）',
  `created_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '生成时间',
  PRIMARY KEY (`store_id`, `settle_date`),
  KEY `idx_settle_date` (`settle_date`),
  CONSTRAINT `fk_settle_store` FOREIGN KEY (`store_id`) REFERENCES `store` (`store_id`) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT `chk_settle_revenue` CHECK (revenue >= 0),
  CONSTRAINT `chk_settle_cost` CHECK (material_cost >= 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='日结报表：事件调度器每日 02:00 汇总写入';

-- ---------------------------------------------------------------- 自检
SET FOREIGN_KEY_CHECKS = 1;
SELECT COUNT(*) AS table_count FROM information_schema.tables WHERE table_schema = 'milktea';
SELECT table_name, table_comment FROM information_schema.tables WHERE table_schema = 'milktea' ORDER BY table_name;