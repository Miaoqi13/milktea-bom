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

会员余额支付：演示会员余额各不相同（会员 1 为 100.00 元，其余在 50.00～500.00 元之间随机且互不相同），且每人一个独立的 8 位复杂支付密码（同时包含大写字母、小写字母、数字和特殊字符）；会员 1（卡号 `M00000000001`、手机号 `15362316658`）的演示密码固定为 `Mt@2026!`。选择“会员余额”支付时必须在收银台输入支付密码；服务端用 Werkzeug scrypt 加盐哈希校验，余额在数据库事务内扣减，取消订单原路退回。数据库只保存 `pay_password_hash`，不保存明文；其余会员明文口令只写在本地 `data/local/member_payment_passwords.csv`（已忽略，不进 git）。

库存管理：门店原料库存、安全库存预警、库存流水全程留痕。

经营分析：营业额、客单价、单品销量排行、原料消耗、毛利等统计查询与视图。

业务规则：通过存储过程、函数、触发器保障扣料、拦截与成本核算的一致性。

订单管理：支持取消订单与删除已取消订单（`sp_delete_order`，明细按外键级联删除，库存流水保留作审计）。

权限控制：三个演示账号（只读分析 / 收银 / 店长）+ 视图级、列级、存储过程级授权，可用 `scripts/verify_security.py` 一键验收。

备份恢复：`scripts/backup_restore.py demo` 完成全库备份 → 临时库恢复 → 行数与对象数对账（不碰正式演示库）。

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

`data/sample/` 是给 `sql/03_load.sql` 做 LOAD DATA 演示的轻量样例：订单、订单明细、日结按前 300 张订单一致导出（300 单 / 926 条明细 / 234 行日结），导入后可直接对账；`stock_log`、`store_stock` 等其余表是独立演示数据，不与这 300 单逐笔对账。需要完整经营数据时，用 `python scripts/seed.py` 重新造数。

**环境依赖**

Python 3.10+，在仓库根目录执行：

```bash
python -m pip install -r requirements.txt
```

需要 `pymysql`、`cryptography`（MySQL 8 默认认证方式）和 `faker`（造数脚本使用）。数据库要求 MySQL 8.0.19+；C 侧的 `INSERT ... AS incoming` upsert 语法从 8.0.19 开始支持。

**全量与样例规模**

`python scripts/seed.py` 默认按全量目标生成：5000 会员、80000 订单；`python scripts/seed.py --sample` 生成小样本：1000 会员、10000 订单。当前样例 CSV 固定为前 300 单（300 单 / 926 条明细 / 234 行日结），适合课堂演示和快速对账。

**初始化顺序**

```bash
mysql -u root -p < sql/00_init.sql
mysql -u root -p milktea < sql/01_schema.sql
mysql -u root -p milktea < sql/patch/01_add_stock_warn.sql
mysql -u root -p milktea < sql/patch/02_add_member_balance_password.sql
python scripts/seed.py --sample          # 或 python scripts/seed.py 走全量
mysql -u root -p milktea < sql/05_view_index.sql
mysql -u root -p milktea < sql/06_proc_function.sql
mysql -u root -p milktea < sql/10_delete_order.sql
mysql -u root -p milktea < sql/07_trigger.sql
mysql -u root -p milktea < sql/08_event.sql
mysql -u root -p -e "SOURCE sql/09_security.sql"   # 三个演示账号，需 CREATE USER 权限
```

如果改用样例 CSV，按 `01 → patch01+patch02 → 02_seed.sql → 03_load.sql → 05 → 06 → 07 → 08` 执行；不要再先跑 `seed.py`，否则订单会重复。`07_trigger.sql` 必须放在所有历史订单和明细灌入之后，否则 seed / CSV 的直接 INSERT 会被库存检查和扣料触发器拦截。事件还需要 `SET GLOBAL event_scheduler = ON;`。

**一键初始化（推荐：D 维护）**

```bash
# 空库一键建好全部对象 + 灌数据，顺序已固定为「清理 → 建表 → 灌数 → 建触发器/事件 → 建演示账号」
# 09_security 要 CREATE USER，请用 root（或同权限账号）执行；只用 mtapp 会在最后一步报 1044
mysql -h 127.0.0.1 --protocol=TCP -u root -p < sql/run_all.sql [-- 可选 --sample]
```

`sql/run_all.sql` 会先 DROP 旧的函数/过程/触发器/事件/视图，所以可以在已有库上反复执行；`06/07/08` 只 CREATE 不 DROP，单独重复执行会报 1304，交给 run_all 处理。灌数环节完成之后才创建触发器，保持“先灌数、后建触发器”的顺序。

**已有库升级（会员余额支付）**：如果不想用 run_all 重建，至少执行

```bash
mysql -u root -p milktea < sql/patch/02_add_member_balance_password.sql
# 重新创建含余额扣款/取消退款逻辑的过程（06 会 DROP 再 CREATE）
mysql -u root -p milktea < sql/06_proc_function.sql
```

然后执行下面的脚本，把全部会员重设为互不相同的余额（会员 1 为 100.00 元，其余 50.00～500.00 元），并生成每人不同的 8 位复杂支付密码及本地口令表：

```bash
python scripts/set_member_payment_passwords.py
```

`run_all` 会直接加载 `data/sample/member.csv` 中已经预置好的 5000 个会员密码哈希；`seed.py` 会在造数时自动生成。三者都会写本地口令表 `data/local/member_payment_passwords.csv`（已被 `.gitignore` 忽略）。会员 1 的密码固定为 `Mt@2026!`。

**应用启动**

```bash
export MILKTEA_DB_HOST=127.0.0.1 MILKTEA_DB_PORT=3306 \
       MILKTEA_DB_USER=mtapp MILKTEA_DB_PASSWORD='你的密码' \
       MILKTEA_DB_NAME=milktea
python3 app/app.py                      # 默认 5000 端口，可用 APP_PORT 覆盖
```

打开 <http://127.0.0.1:5000> 即为登录页，登录后进入收银台；`/stock` 库存看板、`/dashboard` 经营看板、`/orders` 订单列表、`/system` 系统管理（备份/恢复；权限验收接口 `/api/system/security-check`）。接口清单、页面说明与验收自检见 `docs/接口契约.md`；补充功能说明见仓库根目录外的 `答辩补充_删除_备份_权限.md`。
