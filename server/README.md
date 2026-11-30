# 服务端

更新：2026-11-30。现行云端服务；通用规则见 [代码规范](../docs/agent/code-standards.md)。

- `cloud/worker.ts`：HTTP 与 MCP 的云端入口，统一应用用户 JWT、scope、账号与资源所有权限制。
- 工作区、卡片、备份和提醒由云端服务按账号处理；共享定义位于 `contracts/`，客户端不直接读取服务端实现。
- 独立本地 HTTP 服务与文件仓库已经退役。界面开发使用云端开发服务或不带数据 API 的合成预览，见[开发与合成预览](../docs/implementation/operations/local-operations.md)。

云端构建入口为 `npm run build:cloud`，例行构建与测试由 GitHub Actions 执行。构建不读取秘密、不部署；秘密由宿主或部署环境提供，不能进入卡片和前端包。

Web/PWA 读取 `/api/v1/workspace` 时使用 `X-Sill-Session: 1`，在同一认证请求中并行读取工作区和权限，响应额外携带 `session`。即使 `X-Sill-Revision` 命中未变化结果，仍重新检查并返回当前权限。`X-Sill-Owner` 继续阻止跨账号读取；响应保持 `no-store`。没有该请求头的调用方保持原响应结构，MCP 宿主继续使用自己的会话交接。

备份仅配置和执行 R2。历史 WebDAV 登记保留为停用记录，服务在解密凭据或访问外部地址前拒绝操作，见[备份与提醒](../docs/implementation/operations/backup-and-reminders.md)。

未知字段保留；读取旧来源仅转换内存副本。真实用户数据迁移不属于构建步骤。
