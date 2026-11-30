# 数据库变更日志

> 本文件只记**数据结构**的变更。功能层面的更新见 `update_log.md`。
> R2 及更早的账号在 [`docs/old/database_update_log_r2.md`](old/database_update_log_r2.md)。

> **版本号规则**：`PRAGMA user_version` 是**两段式整数** `major * 10000 + minor`
> （minor 占后四位），`3.5 → 30005`、`3.12 → 30012`。破坏性变更升 major，纯追加升 minor；
> 两段都算「新版本」，旧程序打开更高 minor 的库时**照常读写、但不回写版本号**。
> 细则见 [`database.md`](database.md) 的「总体约定」。
>
> 为什么改：老的单调整数只比大小，「加张表」也得升版本，一升旧版就打不开库
> （schema 27 让 3.1.0 完全打不开 3.2.0 写过的书）。两段式把「纯追加」放进了
> 可以前向兼容的 minor 里。

## schema 3.5（30005）—— 版本号改成两段式（当前）

**不改任何表结构**，只换 `user_version` 的编号规则。旧编号 22~27 属于 3.x 的第一到第五次
变更，按 `3.(N-22)` 映射：

| 旧编号 | 新版本 | 编码 | 内容 |
| --- | --- | --- | --- |
| 22 | 3.0 | 30000 | R3 拆库 |
| 23 | 3.1 | 30001 | 目录库：删除时轮号 |
| 24 | 3.2 | 30002 | 书库：封面列 |
| 25 | 3.3 | 30003 | 书库：子模型统计四列 |
| 26 | 3.4 | 30004 | Mod 库：三个提示词列 |
| 27 | 3.5 | 30005 | 书库：书签表 |

本地库各自成线：缓存库 `3.1`（旧 2）、同步基座 `3.0`（旧 1）。
R2 的 `narrchat.db`（v21）与 `narrchat_sync.db`（v1）保持旧编号不动，只被一次性 R2 迁移读。

### 打开与导入的行为

| 情况 | 行为 |
| --- | --- |
| 空库 | 建表并写入程序版本 |
| 库更旧（含旧编号） | 同一事务里迁移 + 写版本，失败整体回滚 |
| 一样 | 什么都不做 |
| **同 major、更高 minor** | **直接兼容使用，`user_version` 与 `database_version` 镜像都不回写** |
| **major 更高** | 不打开：启动闸门给「需要更新」界面；本地导入 / 云端还原拒绝；派生库删库重建 |

- `openAppDatabase` 不再用 sqflite 的 `version:` 参数（它迁移后一定会把版本写低），
  改成自己读 `PRAGMA user_version` 再决定；建表 / 迁移在 `db.transaction` 里执行。
- 启动顺序：**先探版本，再迁移 / 开库**。有库的 major 比程序新时，一个数据库都不打开，
  直接进入「需要更新 NarrChat」界面（背景变暗、不可关闭，只有「检查更新」——强制包含
  预发布——和「退出程序」；系统返回键退出程序）。
- 本地导入：先扫包内全部库文件。major 更高 → 一个文件都不落地，界面给「前往下载最新版」；
  旧版本照常导入（打开时自动升级）；同 major 更高 minor 照常导入。
- 云端还原 / 拉取：快照落盘前先看它自己的 `user_version`，major 更高 → 中止整轮同步、
  提示「请先更新应用」，本地文件不动；同 major 更高 minor 照常落盘，打开时兼容使用。

### 兼容性

- **旧版本（≤ 3.2.0-beta.1）打不开升级后的库**：它们只认 27，看到 30005 会按「版本过高」
  拒绝打开（自己那套降级守卫）。这是换编码本身带来的，两端要一起升级。
- 同 major 更高 minor 是**真前向兼容**：老程序能读能写，只是新列的数值可能在老程序的
  整行覆盖写入里被冲成默认值（见 `database.md` 的 minor 红线）。
- 内容摘要口径不变（版本号与镜像本来就不参与哈希），升级后首次同步不会平白多推一代。

### 测试

`db_version_test.dart`（编码 / 解析 / 关系）、`db_open_version_test.dart`（建库 / 升级 /
兼容 / 拒绝 / 回滚 / 文件头快读）、`db_version_gate_test.dart`（启动扫描）、
`database_update_required_app_test.dart`（阻断界面）、`backup_runner_test.dart` 与
`backup_replace_test.dart`（云端版本预检）、`storage_service_test.dart`（导入版本兼容）、
`v3_schema_test.dart`（各库版本断言）、`debug_database_service_test.dart` /
`debug_screen_test.dart`（调试页版本展示）。

## schema 27 —— 书签（历史）

`user_data` 下四个库的版本从 26 升到 27。

### 新增表

书库 `narrbook_<uuid>.db` 新增：

```sql
CREATE TABLE bookmarks (
  uuid        TEXT PRIMARY KEY,
  created_at  TEXT NOT NULL,
  description TEXT NOT NULL DEFAULT ''
)
```

- `uuid` = 被标记的 `round_stack.uuid`；一代至多一条；
- 不建外键、不级联：删轮 / 删代 / 删分支后书签保留，界面提示「书签对应的行不存在」
  并让用户删；
- 不建额外索引（主键查行；列表是一次扫描 + 主键连接）。

### 迁移

- 书库打开时若 `user_version < 27`，执行 `CREATE TABLE IF NOT EXISTS bookmarks`；
  `IF NOT EXISTS` 幂等，版本回退后再升不会报错。
  （按新规矩，这类追加以后不再升版本，ensure 改成每次打开都跑，见顶部规则。）
- 目录库 / Mod 库没有新表，只把 `database_version` 镜像写成 27。
- 不迁移旧数据：老版本没有书签概念，升级后书签表为空。

### 行为变化

- **摘要**：`bookmarks` 的 `uuid` + `description` 参与书籍内容摘要，`created_at` 不参与。
  **空表或缺表时整张表（连同表头）跳过**——升级后没有书签的书摘要与 v26 逐字节
  一致，不会把每本书重推一遍（因此不升 `backupDigestVersion`）。
- **同步触发**：加书签、改描述、删书签都会刷新 `book_meta.updated_at` 并触发云备份。
- **跳转激活**：把目标代与整条祖先路径设为选中（必要时切分支），只改 `is_using` /
  `branch_working`，不刷新时间、不触发同步。
- **跨版本**：27 的库文件被 26 及更早版本打开时会被降级守卫拒绝（与以往升版一致），
  建议两端一起升级；旧版本不认 `bookmarks` 表，摘要口径也不同。

### 测试

`v3_schema_test.dart`（建表 / v26→v27 幂等升级）、`backup_digest_test.dart`
（空表与缺表摘要一致、书签内容参与摘要、创建时间不影响）、`bookmark_repository_test.dart`、
`bookmark_jump_test.dart`、`bookmark_provider_test.dart`、`bookmark_page_test.dart`、
`chat_bookmark_menu_test.dart`。

## schema 26 —— Mod 提示词七通道（历史）

`user_data` 下四个库的版本从 25 升到 26。

### 新增字段

Mod 库 `mods` 增加三列，全部非空、默认空串：

- `system_must TEXT NOT NULL DEFAULT ''`：最高优先约束，进 `{system_must}` 的段 2~n，
  并在 system 末尾以逆序复述一次（token 翻倍）；
- `system_setting TEXT NOT NULL DEFAULT ''`：设定，紧随书籍设定注入；
- `system_writing_style TEXT NOT NULL DEFAULT ''`：文笔要求与参考段落，
  排在书范文之前。

`system_prompt` 的语义收窄为「通用约束」（列名不变，老内容原样保留、只是注入位置
改到 `{system_extra}`）。三列的物理位置在 `deleted_at` 之后：老库只能 `ALTER TABLE`
追加到表尾，新装库照同一位置写。

### 迁移

- `ModsDb` 打开老库时先确认 `mods` 表存在，再按 `PRAGMA table_info` 逐列
  `ALTER TABLE mods ADD COLUMN ... TEXT NOT NULL DEFAULT ''`；重复执行 / 版本回退后再升
  都不会报重复列。
- 目录库 / 书库没有 `mods` 表，只把 `database_version` 镜像写成 26。
- **降级守卫**：`openAppDatabase` 新增 `onDowngrade`，库版本高于当前应用支持版本时
  抛 `DbIntegrityException` 拒绝打开（四个库共用），不再让 sqflite 把版本静默写低。
- **降级预检**：Mod 库打开前做一次只读预检（`user_version` + `table_info`）；
  「版本 25 但三列已存在」说明库被旧版本（3.0）写过，Mod 管理页提示一次
  「检测到旧版本访问，新列内容可能已被清空，请检查 Mod 内容」。预检必须在
  首次打开**之前**做，否则升级完版本就查不出来。

### 行为变化

- 三个新列**空值不参与整库摘要**（缺列同样按空处理）：升级后首次同步的摘要与
  升级前逐字节一致，不会把每个单元误判成「本地改过」。
- 逐 Mod 指纹与行读取对 v25 快照的缺列用空串占位，两侧空值仍判「一致」。
- 单 Mod 导出升到 `version: 2`（多带三个键）；v1 包仍可导入，缺键按空处理。
- **3.0 与 3.1 的 Mod 库不互通**：3.0 打开 v26 库时仍会降级，且保存 Mod 时整行覆盖
  会把三个新列清空。发布说明要写清楚，升级前建议先导出重要 Mod。

## schema 25 —— 非创作步子模型统计（历史）

`user_data` 下四个库的版本从 24 升到 25。

### 新增字段

书库 `round_stack` 增加四列，全部可空：

- `subagent_model_name TEXT`：非创作步（第二步状态维护）实际使用的子模型名，
  NULL = 未启用子模型；
- `subagent_tokens_in INTEGER`：子模型输入 Token；
- `subagent_tokens_out INTEGER`：子模型输出 Token；
- `subagent_cached_tokens_in INTEGER`：子模型缓存命中输入 Token。

`model_name` / `tokens_in` / `tokens_cached_in` / `tokens_out` 的语义收窄为
**主模型（第一步调研 + 正文）**；第二步的用量进 `subagent_*`。四列全 NULL
表示未启用子模型（与主模型相同也会折叠成未启用）。

### 迁移

- `BookDb` 打开旧书库时按 `PRAGMA table_info` 预检后
  `ALTER TABLE round_stack ADD COLUMN ...`；先确认 `round_stack` 存在，缺表的
  极老测试库/损坏库不会让迁移直接报错。
- 书库是一本一个文件，老书在各自第一次打开时补列；重复执行 / 降级再升都幂等。
- 目录库 / Mod 库 / 缓存库的表结构不变，只把 `database_version` 镜像写成 25。

### 行为变化

- 设置页「通用设置 → 会话工作模式（实验性）」新增「非创作步所使用的模型
  （子模型）」：跟随当前激活主模型，或选任意平台下的模型。
- 维护步按子模型自己的温度 / 思考 / 最大输出 / 流式能力 / 默认思考强度请求；
  系统提示词不变，工具 schema 按子平台协议重新生成；进入维护步前断开
  `previous_response_id`。
- Token 统计卡在有子模型时拆成主模型 / 子模型 / 总计三组；无子模型时保持原样。
- 四个 `subagent_*` 列**不参与内容摘要**，`backupDigestVersion` 保持不变，
  避免升级后全量同步冲突；统计随快照上传。

## schema 24 —— 书籍自定义封面（历史）

`user_data` 下的库版本从 23 升到 24；本地缓存库 `library_cache.db` 从 1 升到 2。

### 新增字段

- 书库的 `book_meta` 增加 `book_cover_img TEXT`：书籍自定义封面的图片相对路径，
  格式与 `round_stack.user_images` 数组里的元素一致（`img/<哈希>.<扩展名>`）。
  允许为 NULL，NULL = 没有自定义封面，首页走「默认封面」。
- 列表缓存 `library_cache.book_index` 增加同名副本列 `book_cover_img TEXT`
  （可空）。首页不打开书库，只读这份副本，所以封面必须跟着进缓存。

### 迁移

- `BookDb` 打开旧书库时执行
  `ALTER TABLE book_meta ADD COLUMN book_cover_img TEXT`；老书这一列保持 NULL。
- 书库是一本一个文件，所以每本老书在第一次打开时各自补一次列；加列前先查
  `PRAGMA table_info`，重复执行不会报 duplicate column。
- 缓存库沿用「纯派生数据升级即整表重建」的老规矩：版本变了直接
  `DROP TABLE` 后按新 DDL 重建，旧索引行丢弃，等下次 `listBooks` 自愈重建。
- 目录库 / Mod 库的表结构没变，只把 `database_version` 镜像写成 24。

### 行为变化

- 设置页（书籍概览 → 标题上方）可以选图、裁剪成 2:3 后落盘；图片走
  `img/` 内容寻址（与剧情图片同一套），库里只存相对路径。
- 保存书籍设置以**传入的 `Book` 为准**写封面：换封面就是新路径，
  「移除封面」写真正的 NULL。
- 首页显示：有封面且能读就显示；没封面 / 文件丢了 / 解码失败都回落
  「默认封面」（插画 1 或程序生成的封面），首页不出现灰块。
- 内容摘要（`BackupDigest`）**仍然不含封面**：单独换封面不会改变摘要，
  因此不会单独触发一次数据面推送；图片文件本身随图片平面同步照常上传。
  等下一次内容变更时，封面会随书库快照一起上云。

## schema 23 —— 删除书籍回收站（历史）

`user_data` 下四个库的版本从 22 升到 23。

### 新增字段

- `narrchat_library.db` 的 `books` 增加 `deleted_round_index INTEGER`：
  删除一本书时记录全书最大轮号（0 = 删除时还没有轮次；NULL = 老墓碑没记）。
  只用于云同步「书籍回收站」的展示，不参与内容摘要。

### 迁移

- `LibraryDb` 打开旧库时执行
  `ALTER TABLE books ADD COLUMN deleted_round_index INTEGER`；老墓碑保持 NULL。
- 书库 / Mod 库的表结构没变，只把 `database_version` 镜像写成 23。

### 行为变化

- 删除书籍不再清空云端：云端只留最新同步的一代快照（更早的代删掉），
  在云同步列表末尾「已删除」→「书籍回收站」里还原或彻底删除。
- 「彻底删除」删掉云端最后一份备份与本机同步记录，`library` 墓碑保留。

## schema 22 —— V3 拆库（历史）

一次性从"单库 `narrchat.db`"换成"分库 + 分支/代"。**不兼容旧库**，靠启动时的
一次性迁移（`r2_to_v3`)把老数据搬过来，老库改名成 `.r2.bak` 留档。

### 库的拆分

| 老 | 新 |
| --- | --- |
| `narrchat.db` 的 `books` | `user_data/narrchat_library.db` 的 `books`（只留身份 + 墓碑） |
| `narrchat.db` 的 `mods` | `user_data/narrchat_mods.db` 的 `mods` |
| `narrchat.db` 的 `rounds` / `round_stack` / `book_mods` / `world_book` / 书设置列 | `user_data/books/narrbook_<uuid>.db` |
| `narrchat.db` 的 `book_index` | `local_config/local_db/library_cache.db` |
| `narrchat_sync.db` | `local_config/local_db/sync.db`（整库重写，不迁移） |

### 轮次表合并成一张

老的 `rounds`（投影）+ `round_stack`（版本树）两张表合成一张 `round_stack`：

```sql
CREATE TABLE round_stack (
  uuid            TEXT PRIMARY KEY,
  father_uuid     TEXT,            -- NULL/空串 = 链首
  branch_uuid     TEXT NOT NULL DEFAULT '',
  round_index     INTEGER NOT NULL,
  round_serial_num INTEGER NOT NULL,
  is_using        INTEGER NOT NULL DEFAULT 0,
  operated_at     TEXT NOT NULL,
  message_status  TEXT NOT NULL DEFAULT '',   -- ''/info/warning/error
  message         TEXT NOT NULL DEFAULT '',
  ...正文列
);
```

不建 `father_uuid` 自引用外键：删父行时会被外键挡住，不可达行靠"父查不到 = 不可达"
规则清理。`branch_uuid` 也不指向分支表，默认分支用空串表示（不进表）。

### 新增/改动字段

- `books`：去掉书设置的全部列（搬到书库的 `book_meta`），只留 `uuid` / `title` /
  `created_at` / `updated_at` / `deleted_at`。
- `book_meta`（新表）：`book_uuid` / `master_uuid` / `database_version` + 全部书设置列。
- `branches`（新表）：`uuid` / `name` / `father_uuid` / `father_snapshot` /
  `created_at` / `updated_at` / `deleted_at`。`branch_working` 存在 `book_meta` 上。
- `use_mods`（代替 `book_mods`）：只有 `mod_uuid` + `sort_order`，**只记录已启用**。
  预置 Mod 的引用串是 `preset::<key>`。
- `world_book`：主键从自增 `id` 改成 `uuid`，多一列 `is_using`（原来叫 `is_active`）。
- Mod：`mods.db` 里主键列名是 `mod_uuid`，读的时候别名成 `uuid` 复用同一个模型。

### 时间戳

全部改成固定长度 UTC 文本 `YYYY-MM-DDTHH:MM:SS.sssZ`（原来是 epoch 毫秒整数或本地时间串）。
好处是能直接按字符串比较排序，跨时区也不会错。

### 迁移注意

- 迁移前先把旧库按老链路升到 v21，再搬数据；
- 世界书条目用确定性 uuid v5 生成身份（同一本书重复迁移得到同一批 uuid）；
- 迁移失败的书单独记在 `migration_state.json`，不阻塞其它书，启动后可重试。

## schema 21 及更早

见 [`docs/old/database_update_log_r2.md`](old/database_update_log_r2.md)。
