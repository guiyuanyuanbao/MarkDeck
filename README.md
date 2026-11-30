<p align="center">
  <img src="docs/logo.png" width="140" alt="MarkDeck logo" />
</p>

<h1 align="center">MarkDeck</h1>

<p align="center">
  <strong>自托管书签同步中枢</strong> —— 一个 Go 单二进制 + 浏览器插件 + Android App<br/>
  让书签在 Chrome、Edge 和手机之间<b>双向实时同步、离线可用</b>，数据完全掌握在自己手里
</p>

<p align="center">
  <a href="#-快速开始"><img src="https://img.shields.io/badge/部署-Docker_一条命令-2496ED?logo=docker&logoColor=white" alt="Docker" /></a>
  <a href="https://github.com/guiyuanyuanbao/MarkDeck/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/guiyuanyuanbao/MarkDeck/ci.yml?branch=main&label=CI" alt="CI" /></a>
  <a href="https://github.com/guiyuanyuanbao/MarkDeck/releases"><img src="https://img.shields.io/github/v/release/guiyuanyuanbao/MarkDeck?include_prereleases" alt="Release" /></a>
  <a href="https://github.com/guiyuanyuanbao/MarkDeck/pkgs/container/markdeck"><img src="https://img.shields.io/badge/GHCR-ghcr.io%2Fguiyuanyuanbao%2Fmarkdeck-2088FF?logo=docker&logoColor=white" alt="GHCR" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-green" alt="MIT License" /></a>
  <img src="https://img.shields.io/badge/Go-1.26-00ADD8?logo=go&logoColor=white" alt="Go 1.26" />
  <img src="https://img.shields.io/badge/Vue-3-42B883?logo=vuedotjs&logoColor=white" alt="Vue 3" />
  <img src="https://img.shields.io/badge/Flutter-3.38-02569B?logo=flutter&logoColor=white" alt="Flutter" />
</p>

<p align="center">
  <a href="#-目录">目录</a> ·
  <a href="#-为什么是-markdeck">为什么是 MarkDeck</a> ·
  <a href="#-界面预览">界面预览</a> ·
  <a href="#-快速开始">快速开始</a> ·
  <a href="#-架构与同步协议">架构与协议</a> ·
  <a href="#-从源码构建">从源码构建</a> ·
  <a href="#-常见问题">FAQ</a>
</p>

---

## 📑 目录

- [为什么是 MarkDeck](#-为什么是-markdeck)
- [界面预览](#-界面预览)
- [功能总览](#-功能总览)
- [快速开始](#-快速开始)
  - [Docker 部署（推荐）](#docker-部署推荐)
  - [接入浏览器插件](#接入浏览器插件)
  - [接入 Android App](#接入-android-app)
- [配置](#配置)
- [部署建议](#部署建议)
- [架构与同步协议](#架构与同步协议)
- [从源码构建](#从源码构建)
- [开发与测试](#开发与测试)
- [版本与发布](#版本与发布)
- [常见问题](#常见问题)
- [已知边界](#已知边界)
- [参与贡献](#参与贡献)
- [License](#license)

## 🖼️ 界面预览

**管理页面**（Vue3，四套主题，这里展示靖紫 / 暗夜）

| 书签 · 图标视图 | 书签 · 列表视图 |
|:---:|:---:|
| ![书签图标视图](docs/screenshots/web-grid.png) | ![书签列表视图](docs/screenshots/web-list.png) |
| **全文搜索** | **暗夜主题** |
| ![全文搜索](docs/screenshots/web-search.png) | ![暗夜主题](docs/screenshots/web-dark.png) |
| **标签管理** | **工具中心** |
| ![标签管理](docs/screenshots/web-tags.png) | ![工具中心](docs/screenshots/web-tools.png) |
| **回收站** | **设置中心** |
| ![回收站](docs/screenshots/web-trash.png) | ![设置中心](docs/screenshots/web-settings.png) |

**Android App**（Flutter，本地镜像 + 实时同步）

| 书签首页 | 文件夹 · 图标视图 |
|:---:|:---:|
| <img src="docs/screenshots/app-home.png" width="280" /> | <img src="docs/screenshots/app-folder.png" width="280" /> |

## ✨ 为什么是 MarkDeck

| 痛点 | MarkDeck 的答案 |
|---|---|
| Chrome 和 Edge 的书签互不同步 | 一套服务端打通所有 Chromium 内核浏览器，手机端同步纳入同一棵树 |
| 不想为同步书签登录 Google/Microsoft 账号 | 自托管，数据完全在你手里 |
| 浏览器同步没有回收站，误删即丢 | 服务端回收站 + 每日快照，随时恢复 |
| 换浏览器/换电脑/换手机迁移书签麻烦 | 新设备配对一次，自动全量同步 |
| 书签越攒越乱 | 全文搜索、标签系统、死链检测、重复清理、拖拽排序 |

## 📦 功能总览

### 同步核心（插件与手机端共用同一套对账引擎）

- 🔁 **双向实时同步** — WebSocket 推送，任何一端变更秒级到达其他设备
- 📴 **离线可用** — 断联时改动保存在本地，恢复后自动对账重放（浏览 / 搜索 / 新增 / 编辑始终可用）
- ⚖️ **冲突自动裁决** — Last-Writer-Wins，确定性收敛
- 🧬 **快照对账引擎** — 每次同步 = 三方对账（上次快照 / 服务端树 / 本地树），映射关系从数据即时推导、无持久映射表可漂移 —— 一次升级自动治愈历史遗留的任何映射损伤
- ↕️ **排序双向同步** — 任意端拖拽换序，位置按整桶重写推送，其余端按 rank 吸收
- 📑 **规范化「其他书签」** — 所有设备的浏览器其他书签共享服务端唯一文件夹，跨设备互通
- 🚨 **同步冲突检测** — 自动发现与浏览器自带书签同步打架产生的重复书签，一键跳转关闭

### 管理页面（Vue3 + Element Plus，嵌入单二进制）

- 📂 文件夹树 + 拖拽整理（插行排序 / 拖入文件夹）+ 批量操作（移动 / 删除 / 打标签）
- 🔍 全文搜索（FTS5 trigram，中文与子串友好）+ 标签筛选
- 🗑️ 回收站（恢复 / 彻底删除）· 🏷️ 标签管理（重命名 / 合并 / 删除）
- 🌐 真实站点图标（favicon）自动抓取缓存，插件反向捐图
- 🛠️ 工具中心：死链检测（区分真死链与反爬拦截）、重复书签合并、同名文件夹合并
- 📥 浏览器书签导入（Chrome/Edge/Firefox HTML，URL 去重）、HTML/JSON 导出
- 💾 快照备份：每日自动 + 手动，保留 30 份，可下载可恢复
- ⚙️ 设置中心：账户（密码 / TOTP）、设备同步（配对码 / 吊销）、网络代理
- 🎨 四套配色主题（靛蓝 / 青碧 / 暗夜 / 琥珀）

### Android App（Flutter，与插件逐场景差分测试同一引擎）

- 📱 底部四 Tab：书签 / 回收站 / 标签 / 我的；无多余顶栏，层级贴合手机习惯
- 🔀 网格 / 列表双视图，原地长按拖动排序（插行 + 拖入文件夹，与网页同语义）
- 🔍 本地镜像全文搜索，离线浏览 / 搜索 / 编辑，恢复联网自动对账
- 📲 系统分享面板一键收藏（「分享 → MarkDeck」）
- 👤 我的页聚合：同步状态、管理员登录（会话持久化，Keystore 加密）、配色主题（四套）、解除配对
- 🔒 管理功能门控：回收站 / 工具 / 导入导出 / 设备管理需管理员登录，未登录可见不可用

### 浏览器插件（Chrome/Edge 通用，MV3）

- 🧩 弹出面板：连接状态、本地搜索（离线可用）
- 🔗 一键打开浏览器同步设置，冲突提醒
- 📖 收藏交给浏览器原生星标，插件专注双向同步

### 安全

- 🔐 argon2id 密码、登录限速锁定、会话 + CSRF
- 🔢 可选 TOTP 两步验证
- 🔑 设备配对：一次性配对码 → 长期令牌（服务端只存哈希），随时吊销
- 🧾 三条鉴权通道严格分离：设备令牌（插件 + App 同步面）、管理员会话（后台管理面）、公开静态面
- 🐳 容器以非 root 用户运行（uid 1000）

## 🚀 快速开始

### Docker 部署（推荐）

```bash
mkdir markdeck && cd markdeck
curl -O https://raw.githubusercontent.com/guiyuanyuanbao/MarkDeck/main/docker-compose.yml
docker compose up -d
```

打开 [http://localhost:8990](http://localhost:8990)，首次运行创建管理员密码，完成。

> 容器内置健康检查；数据（SQLite + 快照）全部在 `./data` 目录，备份此目录即可。
> 想锁定版本：把 `docker-compose.yml` 里的 `image` 换成精确 tag，如 `ghcr.io/guiyuanyuanbao/markdeck:0.1.45`。

### 接入浏览器插件

1. 管理页面 → 设置 → 设备同步 → **生成配对码**
2. [Releases](https://github.com/guiyuanyuanbao/MarkDeck/releases) 下载插件 zip，解压后 Chrome/Edge `chrome://extensions` 开发者模式 → 加载已解压
3. 插件弹出面板 → 填入服务器地址与配对码 → 完成，全量同步自动开始

### 接入 Android App

1. 桌面端生成配对码
2. [Releases](https://github.com/guiyuanyuanbao/MarkDeck/releases) 下载 `markdeck-android-*.apk` 侧载安装（允许未知来源）
3. App 填入服务器地址与配对码，支持任意 App「分享 → MarkDeck」快速收藏、点书签跳系统浏览器、离线使用

> ⚠️ **与浏览器自带书签同步二选一**：如果浏览器账号同步（Chrome Sync / Edge 同步）开着，请在浏览器设置中关闭「书签」一项（密码、历史不受影响），避免两套同步互相覆盖。插件检测到重复书签时会自动提醒并提供一键跳转。

## ⚙️ 配置

| 环境变量 | 默认值 | 说明 |
|---|---|---|
| `MARKDECK_ADDR` | `127.0.0.1:8990` | HTTP 监听地址 |
| `MARKDECK_DATA` | `./data` | 数据目录（SQLite + 快照） |
| `MARKDECK_BASE_URL` | 空 | 对外地址；HTTPS 时 Cookie 加 Secure、TOTP 链接用它 |
| `MARKDECK_SESSION_TTL_HOURS` | `336` | 登录会话有效期（默认 14 天） |

## 🛡️ 部署建议

- **务必走 HTTPS**：Caddy/Nginx 反代 + `MARKDECK_BASE_URL=https://…`
- **备份**：`MARKDECK_DATA` 目录含全部数据（DB + 快照），快照功能本身已每日备份
- **最小权限**：插件只请求你填写的服务器域名的权限；设备令牌可随时在管理页吊销；管理员能力（工具 / 快照 / 导入导出 / 设备管理）在服务端与客户端双侧受会话约束

## 🏗️ 架构与同步协议

```
┌─────────────────────────────────────────────────────────────┐
│                     Go 单二进制服务端                          │
│                                                              │
│  REST API ──── WebSocket hub ──── SQLite (WAL) + FTS5        │
│  同步/管理/导入导出   修订号广播      全局修订号变更日志 + 快照     │
└──────────┬──────────────────────┬────────────────────────────┘
           │ HTTPS + 设备令牌        │ WebSocket 推送
┌──────────┴─────────┐   ┌────────┴──────────┐   ┌──────────────┐
│  浏览器插件 (MV3)    │   │  Android App       │   │  管理页面     │
│  chrome.* 适配层 →  │   │  drift SQLite 镜像 │   │  Vue3 嵌入    │
│  纯 TS 对账引擎      │   │  Dart 对账引擎      │   │  二进制内     │
└────────────────────┘   └───────────────────┘   └──────────────┘
```

- `web/` — Vue3 + Element Plus 管理页面（构建产物嵌入 Go 二进制）
- `extension/` — MV3 插件（同步核心纯 TS 可单测，`chrome.*` 适配层分离）
- `app/` — Flutter Android App（Dart 移植同一对账引擎，SQLite 镜像 + 分享收藏 + 离线可用）
- `server/` — Go 服务端：
  - `internal/store/` SQLite（WAL）、全局修订号变更日志、FTS5
  - `internal/sync/` WebSocket hub（修订号广播）
  - `internal/api/` REST + 快照式对账同步（LWW 裁决）
  - `internal/auth/` argon2id、会话/CSRF、TOTP、设备令牌、限速
  - `internal/favicon/` 站点图标抓取缓存（单飞、正负缓存）
  - `internal/importexport/` Netscape HTML 导入导出、URL 规范化去重
  - `internal/tools/` 死链扫描、重复发现、快照

**同步协议**：服务端为唯一事实源，全局单调修订号。各端对账引擎按三份树（base 快照 / 服务端树 / 本地树）计算差异，一次 `GET /api/sync/tree` 拉取全量状态、一次 `POST /api/sync/apply` 批量提交变更（单事务，服务端 LWW 裁决后返回权威状态）。排序是协议的一部分：拖拽端整桶重写 `position` 后由引擎推送 position-only 更新，其余端按 rank 吸收。WebSocket 广播 `{"t":"rev","rev":M}` 触发对账，1 分钟兜底轮询。协议细节见 [docs/protocol.md](docs/protocol.md)。

插件与 App 的对账引擎是逐场景差分测试的同一套逻辑（Dart 移植自 TS，golden 契约夹具三端共享），单端升级不会静默破坏协议。冲突裁决按轴分离：内容轴（标题/URL）以「相对上次快照的真实差异」为准推送，拖拽/移动等放置类操作只主张位置轴——同秒窗口内的远端改名不会被本地陈旧内容回滚。

## 🔨 从源码构建

依赖：**Go 1.26+** · **Node 22+** · **Flutter 3.38+**（Android App）

```bash
# 服务端（管理页面构建产物嵌入二进制）
cd web && npm ci && npm run build
cd ../server && go build -o markdeck ./cmd/markdeck
MARKDECK_ADDR=127.0.0.1:8990 MARKDECK_DATA=./data ./markdeck
```

```bash
# 浏览器插件 → 加载 extension/dist
cd extension && npm ci && npm run build
```

```bash
# Android App
cd app
flutter pub get && flutter pub run build_runner build --delete-conflicting-outputs   # drift 代码生成
flutter build apk --release --build-name="$(cat ../VERSION)"    # 版本号随仓库 VERSION
```

产物：`app/build/app/outputs/flutter-apk/app-release.apk`。启动图标由 `flutter_launcher_icons` 从 `assets/logo.png` 生成（改动 logo 后执行 `dart run flutter_launcher_icons`）。

## 🧪 开发与测试

```bash
cd server    && go test ./... && golangci-lint run   # 后端：23 个测试文件（lint 门禁见 server/.golangci.yml）
cd web       && npm run lint && npm run typecheck && npm test && npm run build   # 前端 vitest
cd extension && npm run lint && npm test && npm run build   # 插件单测（6 套件 / 73 用例）+ 20 套件 E2E
cd app       && flutter analyze && flutter test       # Android：134 用例（含差分引擎比对与排序回归矩阵）
```

CI（GitHub Actions）在每个 push 到 `main` 时跑全链路：四端 lint + 测试 → 自动提升补丁版本 → 多架构 Docker 镜像推 GHCR → 插件 zip / Android APK / 三平台二进制发 GitHub Release。详见 [VERSIONING.md](VERSIONING.md)。

测试策略一句话：**同步引擎是纯函数核心 + 薄适配层**——TS/Dart 引擎可脱离浏览器单测，三端 golden wire 契约夹具互相锁死协议，多设备 E2E（双向、删除传播、冲突收敛、离线重放、设备吊销、排序收敛）在真实 Chromium 中逐场景验证。

## 📅 版本与发布

push 到 `main` → CI 四端测试通过 → `VERSION` 补丁自动 +1 并打 tag → 多架构镜像推 GHCR（`latest` + 精确版本）→ Release 附带插件 zip、APK 与 linux/amd64、linux/arm64、windows/amd64 二进制。详见 [VERSIONING.md](VERSIONING.md)。

## ❓ 常见问题

**与浏览器自带书签同步是什么关系？**
二选一。MarkDeck 不是浏览器账号同步的替代品，而是跨浏览器/跨设备的独立同步层；开着 Chrome Sync/Edge 同步的「书签」项会产生两套同步互相覆盖，插件检测到重复书签会自动提醒。密码、历史记录等其他同步项不受影响。

**Chrome / Edge 之外的浏览器能用吗？**
所有 Chromium 内核且支持 MV3 的浏览器理论上都可用（插件 zip 为 Chrome/Edge 通用）；Firefox 不支持。

**iOS 支持吗？**
暂无。当前移动端只有 Android（APK 侧载）。Flutter 代码库理论上可扩展 iOS，但未做适配与测试。

**手机端如何快速收藏网页？**
任意 App 里「分享 → MarkDeck」，再点书签跳系统浏览器。浏览器内收藏用原生星标即可，同步自动完成。

**数据存在哪，怎么备份？**
全部在服务端 `MARKDECK_DATA` 目录（SQLite + 每日快照）。Docker 部署时即挂载的 `./data` 卷，备份该目录即可；管理页的快照功能本身已每日备份，可下载可恢复。

**忘记管理员密码怎么办？**
删除数据目录会重置一切（包括所有书签）——不可取。正确做法：用任一已配对设备管理页登录状态下重置密码，或从备份恢复数据目录。密码用 argon2id 哈希存储，无法明文找回。

## ⚠️ 已知边界

- 移动端为 Android APK 侧载分发，未上架应用商店
- 不支持 Firefox / Safari / iOS

## 🤝 参与贡献

欢迎 Issue 与 PR：

1. Fork → 建分支 → 改动（同步引擎改动请附带对应用例，协议变更需先更新 [docs/protocol.md](docs/protocol.md)）
2. 本地跑齐四端测试（见 [开发与测试](#-开发与测试)）
3. 提 PR，CI 全绿后合并

## 📄 License

[MIT](LICENSE) © guiyuanyuanbao
