**奶茶 BOM 数据库应用系统**

**项目简介**

面向连锁奶茶门店的点单、配方扣料与经营分析系统。订单落库时按配方校验并扣减多种原料库存，原料不足时由数据库层直接拒绝交易，核心能力包括存储过程、触发器、事务与索引设计。

**项目成员**

本项目由以下成员共同完成：

| 成员 | GitHub | 主要负责 |
| --- | --- | --- |
| 徐苗淇（A） | [@Miaoqi13](https://github.com/Miaoqi13) | 需求分析、ER 图与数据库设计 |
| 孙雨欣（B） | [@Syxin0509](https://github.com/Syxin0509) | 数据生成、样例数据与备份恢复 |
| 刘嘉慧（C） | [@liujiahui12](https://github.com/liujiahui12) | 函数、存储过程、触发器、事件与接口契约 |
| 高士研 (D) | — | 应用接口、四个页面与系统集成 |
| 张可欣 (E) | — | 答辩 PPT、演示脚本与现场演示 |

**功能特性**

点单下单：按配方（BOM）校验原料并扣减库存，事务内完成订单与库存流水写入。

库存管理：门店原料库存、安全库存预警、库存流水全程留痕。

经营分析：营业额、客单价、单品销量排行、原料消耗、毛利等统计查询与视图。

业务规则：通过存储过程、函数、触发器保障扣料、拦截与成本核算的一致性。

接口契约：函数、存储过程、触发器与事件的参数和错误码见 `docs/接口契约.md`。

数据与备份：批量造数、数据加载、索引对比与备份恢复脚本。

**目录结构**

```
milktea-bom/
├── sql/            数据库脚本：建表、查询、视图、存储过程、触发器、事件等
├── scripts/        数据生成与备份恢复脚本
├── app/            后端应用与前端页面
├── docs/           数据字典、接口契约、ER 图
├── data/sample/    样例数据
└── requirements.txt Python 依赖
```

**样例数据**

`data/sample/` 是给 `sql/03_load.sql` 做 LOAD DATA 演示的轻量样例：订单、订单明细、日结按前 300 张订单一致导出（300 单 / 929 条明细 / 230 行日结），导入后可直接对账；`stock_log`、`store_stock` 等其余表是独立演示数据，不与这 300 单逐笔对账。需要完整经营数据时，用 `python scripts/seed.py` 重新造数。

**环境依赖**

Python 3.10+，在仓库根目录执行：

```bash
python -m pip install -r requirements.txt
```

需要 `pymysql`、`cryptography`（MySQL 8 默认认证方式）和 `faker`（造数脚本使用）。数据库要求 MySQL 8.0.19+；C 侧的 `INSERT ... AS incoming` upsert 语法从 8.0.19 开始支持。

**全量与样例规模**

`python scripts/seed.py` 默认按全量目标生成：5000 会员、80000 订单；`python scripts/seed.py --sample` 生成小样本：1000 会员、10000 订单。当前样例 CSV 固定为前 300 单（300 单 / 929 条明细 / 230 行日结），适合课堂演示和快速对账。

**初始化顺序**

```bash
mysql -u root -p < sql/00_init.sql
mysql -u root -p milktea < sql/01_schema.sql
mysql -u root -p milktea < sql/patch/01_add_stock_warn.sql
python scripts/seed.py --sample          # 或 python scripts/seed.py 走全量
mysql -u root -p milktea < sql/05_view_index.sql
mysql -u root -p milktea < sql/06_proc_function.sql
mysql -u root -p milktea < sql/07_trigger.sql
mysql -u root -p milktea < sql/08_event.sql
```

如果改用样例 CSV，按 `01 → patch → 02_seed.sql → 03_load.sql → 05 → 06 → 07 → 08` 执行；不要再先跑 `seed.py`，否则订单会重复。`07_trigger.sql` 必须放在所有历史订单和明细灌入之后，否则 seed / CSV 的直接 INSERT 会被库存检查和扣料触发器拦截。事件还需要 `SET GLOBAL event_scheduler = ON;`。

`sql/run_all.sql` 由 D 维护；在 D 把 06/07/08 接入一键脚本时，必须保持“先灌数、后建触发器”的顺序。
