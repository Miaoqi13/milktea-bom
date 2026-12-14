# 应用层（成员 D：应用与集成）

四个页面 + 六个核心接口，全部通过 `pymysql` 直连 MySQL 8 调用 C 侧函数/存储过程/视图。
页面为 Jinja 模板 + 纯本地 CSS/JS，**不依赖任何 CDN**，断网也能演示。

## 1. 启动

```bash
python3 -m pip install -r requirements.txt     # 需要 flask
export MILKTEA_DB_HOST=127.0.0.1 MILKTEA_DB_PORT=3306 \
       MILKTEA_DB_USER=mtapp MILKTEA_DB_PASSWORD='你的密码' \
       MILKTEA_DB_NAME=milktea
python3 app/app.py                              # 默认 127.0.0.1:5000
```

连接信息只从环境变量读取，代码里没有明文账号密码。默认账号只有 `milktea.*` 权限。

## 2. 页面

| 路由 | 页面 | 关键内容 |
| --- | --- | --- |
| `/` | 收银台 | 门店/收银员选择、会员查找、菜单卡片（含 BOM 成本与可做杯数）、购物车、下单结果与库存流水 |
| `/stock` | 库存看板 | 60 种原料库存、缺货/预警/正常统计、缺料标红、右侧补货建议 |
| `/dashboard` | 经营看板 | 营业额/订单数/杯数/客单价/成本/毛利、近 7 个营业日柱状图、热销 TOP5、单品成本与毛利率 |
| `/orders` | 订单列表 | 门店+日期+状态筛选、订单表格、明细面板与销售扣减流水、取消订单 |

## 3. 接口

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/api/health` | 连通性与订单数量 |
| GET | `/api/stores` | 门店列表 |
| GET | `/api/stores/<id>/employees` | 店员（店长/收银员，供取消时校验权限） |
| GET | `/api/stores/<id>/menu` | 菜单：只出 `product_spec.status=0`，带 `fn_product_cost`、`fn_stock_cups` |
| GET | `/api/members/lookup?keyword=` | 会员按手机号/卡号/姓名查找，返回等级与折扣 |
| GET | `/api/stores/<id>/stock` | 库存看板数据（`v_stock_warn` 口径） |
| GET | `/api/stores/<id>/restock` | 补货建议（`suggest_qty>0`） |
| GET | `/api/stores/<id>/dashboard?date=` | 经营看板（`v_daily_sales` / `v_hot_product` / `v_product_cost`） |
| POST | `/api/orders` | 下单 → `sp_place_order` |
| POST | `/api/orders/<id>/cancel` | 取消 → `sp_cancel_order`（校验收银员权限） |
| GET | `/api/orders?store_id=&date=&status=&limit=` | 订单列表 |
| GET | `/api/orders/<id>` | 订单明细 + 扣料流水 |

约定：

- **不在应用层开事务**。`sp_place_order` / `sp_cancel_order` 内部自带 `START TRANSACTION`，连接为 `autocommit=True`，应用层再包一层会变成嵌套事务，回滚语义会失真。
- **金额只读数据库**。`total_amount` 等是生成列，接口原样返回，应用层不做二次计算，避免与报表对不上。
- **错误码直传**。存储过程 `SIGNAL` 的 `MYSQL_ERRNO` 已映射为业务码（2001 原料不足 / 3001 订单不存在 / 3002 状态不允许取消），前端按码分支展示。

## 4. 自检

```bash
python3 app/selfcheck.py     # 应用已启动的前提下，21 项全 PASS
```

会真实下一单再取消（订单号会变），跑完执行 `bash scripts/reset_demo.sh --sample` 复位。

## 5. 截图

`app/make_screenshots.py` 用 playwright + 系统 chromium 生成 `app/screenshots/` 下 7 张演示图：

01 收银台 / 02 下单成功 / 03 缺料拒绝 / 04 库存看板 / 05 经营看板 / 06 订单列表 / 07 订单明细与扣料流水。

```bash
bash scripts/reset_demo.sh --sample
python3 app/make_screenshots.py
```

脚本会先复位演示库再截图，保证每次截图内容一致（缺料场景通过临时把「白茶汤」库存改成 3 制造，截完自动恢复）。
