<img src="assets/sill-icon.png" alt="Sill 图标" width="72">

# Sill · 窗台

由 AI 助手整理内容的个人卡片工作台。

> 东西在光里，安放一会儿。

让助手创建和整理卡片，在 Web、PWA 或 Mac 中阅读、查找内容，查看待办与日程，完成收藏、勾选、提醒和备注。

[打开 Web](https://sill-web-preview.scs1213-temp-email.workers.dev) · [版本与下载](https://github.com/dabaige53/sill/releases) · [连接助手](docs/implementation/agent-mcp.md) · [文档](docs/README.md)

![Sill 桌面工作台：多列卡片展示任务、日程、文章、照片和 PR](assets/screenshots/desktop-workspace.png)


## 用 Sill 做什么

- **让助手整理内容**：将文章、笔记、邮件、任务和日程整理成卡片，保留来源与关联内容。
- **集中阅读与查找**：在同一个工作台浏览卡片，通过搜索、标签和筛选找到内容。
- **完成轻操作**：收藏、稍后读、勾选待办、设置提醒、添加备注与归档。正文和结构字段交给助手处理。

## 开始使用

1. 打开 Web 并登录已有账号；手机可通过浏览器添加到主屏幕，以 PWA 使用。
2. 在支持 Sill 的助手宿主中连接 Sill，完成账号授权。可用工具见 [MCP 说明](docs/implementation/agent-mcp.md)。
3. 告诉助手要整理什么，再到 Sill 阅读和处理卡片。例如：“把这篇文章整理成阅读卡片，保留原文链接。”

Mac 安装包目前供内部测试，采用临时签名且未经公证；以 Releases 中实际附件为准。原生 iOS 界面尚未完成，手机使用 Web/PWA。各端支持见[功能矩阵](docs/implementation/feature-matrix.md)。

## 手机卡片详情

<img src="assets/screenshots/mobile-card-detail.png" alt="Sill 手机 PR 卡片详情，展示来源、审阅状态、改动说明和底部轻操作" width="360">

*2026-10-29 用户提供的本地示例截图。图中的 PR、人物与检查结果是合成示例，不对应真实 GitHub 审阅。*

## 数据与边界

Web/PWA 与 Mac 使用同一套云端账号数据。卡片正文与结构由助手维护，应用提供阅读、搜索、标签、备注和状态操作。AI 对话界面、会话状态、卡片引用与宿主交接继续保留；内置模型与可靠执行器仍在路线图中。

账号备份使用 R2。旧 WebDAV 位置和备份登记仍可查看，并标记为停用；已有远端文件不删除。独立本地文件工作区、整卡手工编辑和日历文件导出已经退役。

产品范围见 [PRODUCT.md](docs/agent/PRODUCT.md)，后续方向见[路线图](docs/plans/roadmap.md)。图标与截图的使用说明见[品牌素材](docs/implementation/brand-assets.md)。

## 本地开发

Node.js 版本按 `package.json` 的 `engines` 要求。Mac 构建另需 Xcode 工具链，见 [Apple 应用说明](apps/apple/README.md)。

```sh
npm ci
npm run dev
```

打开 http://localhost:5173。开发入口默认运行云端界面，API 代理到隔离的开发 Worker `http://127.0.0.1:8787`；可通过 `SILL_DEV_API` 指定测试服务。启动方法见[开发与合成预览](docs/implementation/operations/local-operations.md)。

只检查界面时运行 `npm run dev:preview`，使用隔离的合成卡片，不需要本地数据服务或账号。预览与云端开发服务共用 5173 端口，按需要启动其中一个。Web 使用 React、TypeScript 和 Vite，Mac 使用 SwiftUI；例行测试和构建由 GitHub Actions 执行。

## AI 操作

助手通过账号授权的 MCP 创建、修改和整理卡片，工具、权限和限制见[Agent 与 MCP](docs/implementation/agent-mcp.md)。开发预览不提供独立的文件写入协议或 CLI。

## 开发与文档

- [Changelog](docs/records/CHANGELOG.md)：版本变化与未发布调整。
- [LICENSE](docs/LICENSE)：Copyright (c) 2026 wuwenyuan，保留所有权利，暂不开放授权。
- [文档目录](docs/README.md)：项目准则、设计规范、实现说明及按需查阅的任务材料。
- [脚本目录](scripts/README.md)与[测试目录](tests/README.md)：构建输入、输出和检查入口。
- [设计系统](design-system/README.md)：手册、变量、组件与画板。
- [发布操作手册](docs/implementation/operations/release-runbook.md)：准备候选、部署与验收步骤。
