# 代码规范

更新：2026-12-04。工程取舍与兼容规则。

本规范适用于 Web、Mac、iOS、服务端和 `contracts/`。部署授权、产物交付与上线验收按[部署规范](deployment.md)执行。各端 README（`apps/web/`、`apps/apple/`、`server/`、`contracts/`）只写本端的补充规则，不重复本文。

## 1. 语言

| 语言 | 用于 |
| --- | --- |
| TypeScript | Web、服务端、`contracts/`、构建与检查脚本、测试 |
| Swift | Mac 与 iOS |
| SQL | Supabase 迁移 |

- 不引入其他语言。需要引入时先写 ADR。
- Mac 与 iOS 的界面与数据层用 Swift 实现，不随包运行 Node 或其他服务进程。Mac 唯一的 WebView 例外是视频区域的官方嵌入播放器；其他界面仍原生，见 [ADR 0061](../adr/0061-in-app-media-playback-and-pr-cards.md)。

## 2. 结构与依赖

- 目录结构见 [文件管理规范](file-management.md#2-顶层目录)。
- 跨端共用的类型、界面变量和文案分别归入 `contracts/` 和 `design-system/`。
- Apple 端共享代码放 `SillKit/`。只有一端用到的代码才放 `macOS/` 或 `iOS/`。
- 新增模块前，先确定它属于哪一端、哪一层。

## 3. 命名

- 代码标识符、文件名和代码注释使用英文。用户可见文字放在文案文件中（见第 6 节）。
- 新增业务概念使用 [GLOSSARY](../../GLOSSARY.md) 中的名称：卡片写作 `Card`，来源写作 `sources`。已有对外字段和工具名（如 `contents`、`item.patch`）按兼容约定保留，不因统一称呼改名。
- TypeScript：普通模块用 `kebab-case.ts`，React 组件用 `kebab-case.tsx`；类型和类用 `PascalCase`；函数和变量用 `camelCase`；常量对象也用 `camelCase`，不使用全局变量。
- Swift：一个主要类型一个文件，文件名与类型名相同，使用 `UpperCamelCase`。
- 测试文件与被测文件同名：`card-store.ts` 对应 `card-store.test.ts`；`CardStore.swift` 对应 `CardStoreTests.swift`。

## 4. 数据契约

- 每个契约标明「已实现」或「设计中」。客户端只依赖已实现的契约。
- `contracts/` 提供合法样例和非法样例。每一端的契约测试必须接受全部合法样例、拒绝全部非法样例，并在解析后写回时保持合法样例不变。
- 无法导出为 JSON Schema 的业务规则（例如日程结束时间晚于开始时间），在每个会写入数据的端都要实现，并用非法样例覆盖。
- 宽容读取：不认识的字段原样保留并在写回时带上；不认识的卡片类型显示为通用卡片。不因为未知内容报错或丢数据。
- 契约只做向后兼容的新增。不兼容的修改先写 ADR，再升契约主版本号。

## 5. 写入、冲突与错误

- 写入结果未知时（例如超时或回执丢失），先查询结果，再决定是否重试；重试使用同一个幂等键和同一份请求内容。
- 本地状态只表示本地已记录。没有真实回执时，不显示外部已完成、已连接或已同步。
- 服务端返回错误码，不返回界面文字。各端按错误码在文案文件中取提示语。

## 6. 设计 tokens 与文案

- 颜色、间距、圆角、字号和动效只引用共享设计变量生成的 CSS 变量或 Swift 常量，不在代码中直接写数值。设计变量源文件按类别放在 `design-system/tokens/*.json`，生成兼容文件 `tokens.json`。
- 用户可见文字按职责维护。文案 key 使用英文点分格式，例如 `card.type.article`。
- 当前只提供简体中文。增加语言时新增同结构的文件，不修改 key。

## 7. 平台差异

- 交互可以按平台不同；同一张卡片的数据含义、状态和写入规则在三端相同。
- [功能矩阵](../implementation/feature-matrix.md)记录每项能力在 Web、Mac、iOS、云端的状态：已实现、设计中、不支持。改变能力状态的 PR 同时更新矩阵，并在 PR 的 Evidence 中写明改了哪一格。
- 功能矩阵只写当前状态，不写计划版本。

## 8. 秘密与配置

- 秘密只放在宿主或 MCP 的安全配置、不提交的 `.env`、部署平台 secret 或系统钥匙串中。
- 配置示例只写变量名和非秘密的默认值。

## 9. 测试

- 测试按端放在 `tests/web/`、`tests/apple/`、`tests/server/`、`tests/contracts/`；跨端流程放 `tests/e2e/`。Apple 端也可以把单元测试放在 Swift Package 的测试 target 中，由 `swift test` 运行。
- 修改契约时，必须同时更新合法与非法样例，并通过每一端的契约测试。
- 修改写入逻辑时，必须覆盖版本冲突和结果未知两种情况。
- 界面验证证据的保存位置见文件管理规范第 5 节。

## 10. 格式与检查

整体格式化单独提交，并把提交号写入 `.git-blame-ignore-revs`。

## 11. 依赖

- 依赖写确切版本，并提交锁文件：npm 用 `package-lock.json`，Swift 用 `Package.resolved`。不手改锁文件。
- 新增依赖时，在 PR 中写明用途、维护状态和许可证。

## 12. 构建与版本

- 契约版本写在 `contracts/` 中，只随接口变化升级。

## 13. 提交与 PR

- PR 正文按 [PR 编写指南](pr.md) 填写。
- 一个 PR 只做一类改动。移动文件、修改行为和整体格式化分开提交。
- 迁移按端分批。
