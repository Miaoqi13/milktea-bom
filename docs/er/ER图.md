# 数据库 ER 图（概念结构设计）

> 本文件中的 Mermaid 图在 GitHub 上可直接渲染；`er.mmd` 为同名源文件，可粘贴到 <https://mermaid.live> 导出 PNG/SVG 插入设计报告。

## 1. 实体与联系总图

```mermaid
erDiagram
    %% store 门店
    %% employee 员工
    %% member_level 会员等级
    %% member 会员
    %% category 商品品类
    %% product 单品
    %% product_spec 商品规格
    %% material_category 原料类别
    %% supplier 供应商
    %% material 原料
    %% recipe_item 配方明细（BOM）
    %% purchase_order 采购单
    %% purchase_item 采购明细
    %% store_stock 门店库存
    %% orders 订单
    %% order_item 订单明细
    %% stock_log 库存流水
    %% daily_settle 日结报表
    store ||--o{ employee : "1:N"
    store ||--o{ orders : "1:N"
    store ||--o{ store_stock : "1:N"
    store ||--o{ purchase_order : "1:N"
    store ||--o{ stock_log : "1:N"
    store ||--o{ daily_settle : "1:N"
    member_level ||--o{ member : "1:N"
    member ||--o{ orders : "1:N"
    employee ||--o{ orders : "1:N"
    category ||--o{ product : "1:N"
    product ||--o{ product_spec : "1:N"
    product_spec ||--o{ recipe_item : "1:N"
    material ||--o{ recipe_item : "1:N"
    material_category ||--o{ material : "1:N"
    supplier ||--o{ material : "1:N"
    supplier ||--o{ purchase_order : "1:N"
    purchase_order ||--o{ purchase_item : "1:N"
    material ||--o{ purchase_item : "1:N"
    material ||--o{ store_stock : "1:N"
    material ||--o{ stock_log : "1:N"
    orders ||--o{ order_item : "1:N"
    product_spec ||--o{ order_item : "1:N"
    store {
        int store_id PK
    }
    employee {
        int emp_id PK
        int store_id FK
    }
    member_level {
        tinyint level_id PK
    }
    member {
        int member_id PK
        tinyint level_id FK
    }
    category {
        smallint category_id PK
    }
    product {
        int product_id PK
        smallint category_id FK
    }
    product_spec {
        int spec_id PK
        int product_id FK
    }
    material_category {
        tinyint mcat_id PK
    }
    supplier {
        smallint supplier_id PK
    }
    material {
        int material_id PK
        tinyint mcat_id FK
        smallint supplier_id FK
    }
    recipe_item {
        int spec_id PK
        int material_id PK
    }
    purchase_order {
        int po_id PK
        smallint supplier_id FK
        int store_id FK
        int emp_id FK
    }
    purchase_item {
        int po_id PK
        int material_id PK
    }
    store_stock {
        int store_id PK
        int material_id PK
    }
    orders {
        bigint order_id PK
        int store_id FK
        int member_id FK
        int emp_id FK
    }
    order_item {
        bigint item_id PK
        bigint order_id FK
        int spec_id FK
    }
    stock_log {
        bigint log_id PK
        int store_id FK
        int material_id FK
        int emp_id FK
    }
    daily_settle {
        int store_id PK
        date settle_date PK
    }
```

## 2. 联系类型一览

| 序号 | 实体 A | 实体 B | 类型 | 语义 |
|---|---|---|---|---|
| 1 | store | employee | 1:N | 一个门店有多名员工 |
| 2 | store | orders | 1:N | 一个门店产生多条订单 |
| 3 | store | store_stock | 1:N | 一个门店存放多种原料 |
| 4 | store | purchase_order | 1:N | 一个门店有多张采购单 |
| 5 | store | stock_log | 1:N | 一个门店有多条库存流水 |
| 6 | store | daily_settle | 1:N | 一个门店每天一条日结 |
| 7 | member_level | member | 1:N | 一个等级有多名会员 |
| 8 | member | orders | 1:N | 一名会员可下多单（散客为空） |
| 9 | employee | orders | 1:N | 一名员工可收银多单 |
| 10 | category | product | 1:N | 一个品类下有多个单品 |
| 11 | product | product_spec | 1:N | 一个单品有多种杯型规格 |
| 12 | product_spec | recipe_item | 1:N | 一个规格对应多条配方 |
| 13 | material | recipe_item | 1:N | 一种原料出现在多条配方中 |
| 14 | material_category | material | 1:N | 一个类别下有多种原料 |
| 15 | supplier | material | 1:N | 一个供应商供应多种原料 |
| 16 | supplier | purchase_order | 1:N | 一个供应商收到多张采购单 |
| 17 | purchase_order | purchase_item | 1:N | 一张采购单包含多条明细 |
| 18 | material | purchase_item | 1:N | 一种原料出现在多条采购明细中 |
| 19 | material | store_stock | 1:N | 一种原料存在于多个门店库存 |
| 20 | material | stock_log | 1:N | 一种原料有多条流水 |
| 21 | orders | order_item | 1:N | 一张订单包含多条明细 |
| 22 | product_spec | order_item | 1:N | 一个规格出现在多条明细中 |

## 3. 联系说明（重点）

### 3.1 单品—规格—配方：本系统的核心三元结构

配方（recipe_item）挂在**规格**而不是单品上。原因很直接：中杯和大杯的杨枝甘露，茶底、椰浆、西米的用量都不同，价格也不同。如果配方挂在单品上，就只能按一种杯型扣料，做出来的库存账必然是错的。

于是形成：product 1:N product_spec 1:N recipe_item N:1 material，而 order_item 通过 spec_id 关联规格，触发器沿 `order_item.spec_id → recipe_item.spec_id` 找到该杯型需要消耗的全部原料。

### 3.2 订单—明细：主细结构

orders 与 order_item 是典型的主细表，删除订单时明细用 `ON DELETE CASCADE` 一并清理；而明细引用的商品规格用 `RESTRICT` 保护，防止误删在售商品导致历史订单无法解释。

### 3.3 采购—入库—库存流水：三方对账

purchase_order / purchase_item 记录“买了什么”，store_stock 记录“现在有多少”，stock_log 记录“怎么变成这么多的”。三者数量必须闭合：期初 + 入库 − 出库 = 期末，这是库存对账查询的依据。