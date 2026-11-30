# CI 运行说明

更新：2026-11-29。说明 GitHub Actions 的检查入口、环境与编排。测试范围见[测试目录](../../tests/README.md)，发布与部署见[发布操作手册](operations/release-runbook.md)。

## 检查入口

工作流直接调用 [package.json](../../package.json) 中的检查命令或现有脚本。检查参数和文件清单在对应入口维护；组合检查只保留有独立职责的入口。

| 任务 | 命令 | 用途 |
| --- | --- | --- |
| 格式与规则 | `npm run lint:web`、`npm run lint:apple` | 按端检查，不改写文件 |
| 完整 Node 检查 | `npm test` | 文件、合成预览页构建、语法、类型、契约、Web 核心、全部服务端测试与性能报告解析 |
| TypeScript 类型 | `npm run typecheck` | 检查活跃源码、脚本与测试 |
| 指定 Node 测试 | `node --import tsx --test tests/web/card.test.ts` | 按需选择测试文件；CI 全量使用 `npm test` |
| 合成预览页构建 | `npm run build`、`node scripts/build.ts --check` | 首次生成 `dist/web/index.html`；再次构建比较产物一致性 |
| 文档轻量检查 | `npm run ci:docs` | 分流规则自检、文件与适用的文档链接检查；不安装依赖、不构建产品 |
| Actions 范围判断 | `npm run ci:scope` | 读取 GitHub 事件与 Git 差异，写入后续 Job 的选择标记；只供 Actions 调用 |
| Web 浏览器回归 | `npm run test:e2e -- <group>` | motion、navigation、layout 三组共 12 个入口；省略 group 执行全部。组内完整执行，有任一失败即返回失败 |
| 共享卡片专项 | `npm run ci:verify:card-content` | 契约、Web lint、类型、构建及指定卡片测试；Mac 手动运行的可选步骤 |
| Swift 后台测试 | `node tests/apple/run.ts` | 执行 Swift 测试，支持追加 Swift test 参数 |
| 发布版本 | `npm run ci:release:version` | 检查运行 tag 与产品版本一致 |

入口不安装依赖。GitHub Actions 负责程序验证、浏览器回归、Web 构建和 Mac 打包。本地默认仅做文件、差异等轻量检查；针对性排查按[测试规范](../agent/test.md)执行。项目未安装 pre-push hook。

## 工作流与触发

| 工作流 | Job | 触发 | 检查入口 | 超时 |
| --- | --- | --- | --- | --- |
| `ci.yml` | `changes`、`web`、`data`、`apple` | main push、PR、手动 | 分流自检、文件与文档链接检查；按差异调用三类检查 | changes 5 分钟 |
| `verify.yml` | `verify`、`browser (motion/navigation/layout)` | 复用调用 | Web lint、`npm test`、再次构建比较产物、`plugin:build`；三个浏览器组各自构建后执行 `test:e2e` | verify 15、各浏览器组 10 分钟 |
| `supabase.yml` | `boundary` | 复用调用 | `test:supabase:postgres`、`build:cloud`，以及云端、宿主、操作、欢迎页、OAuth 浏览器入口 | 20 分钟 |
| `macos.yml` | `macos` | 手动、复用调用 | `lint:apple`、`node tests/apple/run.ts`；手动可选 `ci:verify:card-content` | 30 分钟 |
| `macos-package.yml` | `package` | 手动、复用调用 | `build:macos`、`package:macos` | 30 分钟 |
| `release.yml` | `version`、三类复用检查、打包、`publish` | `v*` tag push、手动选择版本 tag | 版本检查 → Web、数据与 Apple 检查 → 云端与 Mac 打包 → 发布 | version 5、cloud-package 10、publish 10 分钟；复用任务沿用各自限制 |
| `release-tag.yml` | `tag` | 手动，在 main 运行 | 按产品版本创建 tag，再触发 `release.yml` | 5 分钟 |

自动检查由 [ci.yml](../../.github/workflows/ci.yml) 触发，分为 Web、数据与 Apple 三类。`verify.yml` 同时承接 Node 集成检查与 Web 浏览器回归；服务端和授权策略测试随 `npm test` 执行一次。`supabase.yml` 负责真实 Postgres 与账号页面浏览器检查，`macos.yml` 负责 Apple 检查。检查显示名称带调用方前缀，例如 `web / verify` 和 `apple / macos`。

本项目不配置分支保护或必需检查汇总 Job。各检查保留非零失败退出。发布直接调用三类完整检查，不经过文档分流，全部通过后才打包。

## 文档变更分流

[ci-changes.ts](../../scripts/ci-changes.ts) 统一决定范围。纯文档指 `docs/**/*.md`、`docs/LICENSE`、根 README/AGENTS/GLOSSARY、设计手册 Markdown，以及脚本中列明目录的 README。产品交付的 `skills/` 正文不属于纯文档；未知文件也不按文档跳过。

- PR 比较共同祖先到 PR head 的完整差异，不只看最后一笔提交。包含代码的 PR 后续补文档，仍运行代码检查。
- main push 比较事件的 before/after，覆盖一次推送中的全部提交。
- 纯文档只运行一个轻量 Job：不安装 npm 依赖，执行分流自检和 `npm run files:check`，检查目录、导航与适用的文档链接。产品测试、浏览器、数据库和 Swift 检查不分配 Runner。
- 非文档改动运行 Web 与数据检查。Apple、共享契约、设计、素材、Apple 测试、Mac 构建/格式脚本、根配置和 CI 配置触发 Mac；其他已知非 Apple 目录只运行 Web 与数据检查，未知目录运行全部检查。
- 无法取得差异或差异为空时运行全部检查。重命名按删除旧路径、新增新路径判断。
- 手动运行 `Sill CI` 默认 `full=true`，强制运行全部检查；关闭它时按最近一笔提交判断，便于验证或重跑该提交的分流。发布入口始终全量。

分流规则的测试在 [ci-changes.test.ts](../../tests/server/ci-changes.test.ts)，每次 CI 都先执行；覆盖纯文档、混合提交、产品技能正文、全局配置、未知目录、缺失差异、PR 共同祖先和源码重命名。判断或文件检查失败时，CI 保持失败，不将其当作正常跳过。

## 环境准备

检查、构建和发布 Job 在 checkout 后使用 [.github/actions/setup/action.yml](../../.github/actions/setup/action.yml)。输入为 `node-version`、`cache`、`cache-write` 和 `install`。`install` 支持 `standard`（`npm ci`）、`ignore-scripts`（保留禁止生命周期脚本、关闭 audit/fund 的参数）、`none`（只准备 Node）。手动创建 tag 的 `release-tag.yml` 直接使用 Runner 现有工具发起发布。

| 范围 | Node | npm 缓存 | 安装模式 |
| --- | --- | --- | --- |
| Web 与 Node 验证 | 26 | 有，可写 | ignore-scripts |
| Web 浏览器组 | 24 | 有，只读 | ignore-scripts |
| 数据与云端检查 | 24 | 有 | standard |
| Mac 验证 | 24 | 有 | ignore-scripts |
| Mac 打包 | 26 | 有 | ignore-scripts |
| 云端发布构建 | 26 | 有 | standard |
| 文档分流 | 24 | 无 | none |
| 发布版本与部署 | 26 | 无 | none |

Web 验证中的 Node 测试使用 Node 26，以保留现有 PGlite 运行环境。Node 版本和安装模式由调用方显式指定。npm 仅缓存下载内容目录 `_cacache`，key 绑定系统、架构、实际 Node/npm 版本和锁文件；仅精确匹配，命中后仍执行 npm ci。不缓存 node_modules、日志、凭据或整个工作区。

npm 缓存默认只读。Linux Node 24 由数据检查负责写入，Node 26 由 Web 验证负责写入；Mac 检查与打包分别写入对应 Node 版本。写入还要求默认分支或手动运行，普通 PR 不保存缓存。

## Swift 缓存

Mac 检查与打包使用共享 [Swift 缓存 Action](../../.github/actions/swift-cache/action.yml)，debug 与 release 分开。key 绑定系统、架构、Xcode/Swift 工具链、Apple 源码和资源、contracts、design-system、assets、package.json、构建及测试脚本和缓存 Action；源码输入排除 `.build` 与 `.swiftpm`。仅精确匹配，不从不同构建输入恢复编译产物。

缓存保存 `apps/apple/.build`，排除 config、security、构建号计数和生成的 String Catalog。恢复和保存使用构建前计算的同一个 key。缓存命中不跳过格式检查、Swift 测试、构建或 DMG 验证。

Linux 使用 `ubuntu-latest`，Mac 使用 `xcode-27` Runner 并选择 `/Applications/Xcode_27.2.app`。检查工作流只有 `contents: read`；发布 Job 使用 `contents: write`，手动创建 tag 的工作流另需 `actions: write` 以触发发布。

## 并发与失败

CI 入口按 PR 编号分组，新推送取消旧运行。三类复用检查保留各自分组；其他事件按调用工作流和提交 SHA 分组，不主动取消正在执行的运行。组名包含被调用工作流的固定前缀和调用方名称，避免子任务取消调用方，或与发布中的复用任务共用分组。

Web 浏览器分组在 [ci-browser.ts](../../scripts/ci-browser.ts) 维护；`npm run test:e2e -- --list` 只输出分组。矩阵关闭 fail-fast，各组独立 Runner，组内保留全部入口执行后的统一失败结果。各组独立上传截图、耗时 JSON 和按脚本入口计数的 JUnit。云端浏览器步骤保留构建和 Chromium 安装成功后继续检查的条件。Swift 测试保留未取消即继续运行的条件。其他步骤沿用 GitHub Actions 的前序成功条件。

## 触发与构建去重

工作分支通过 PR 检查，push 检查限定 main；未开 PR 的工作分支不自动运行。发布复用入口保持不变。

`plugin:build` 只包装清单、skills 和宿主配置，包装脚本不读取 Web 产物。`verify.yml` 由 `npm test` 构建并验证合成预览页，再比较第二次构建产物；插件包装复用同一 Job。三个浏览器组各自构建隔离页面。账号页面与 Worker 在数据检查中使用 `build:cloud` 构建。

## 维护与验证

新增检查先维护 package.json 入口，再接入相应工作流，并更新本文。修改编排时比较前后的检查命令、事件、条件、测试文件与失败退出方式；自动审计无法展开的汇总入口需要逐项核对。

本地先做差异和文件检查，交付前执行 `npm run files:check`。没有远端运行结果时，不宣称 CI 已通过或已有提速收益。运行耗时和当次验证结果保存到事件记录，不持续追加到本说明。
