# MCP 接口说明

更新：2026-12-04。连接与验收说明。

## 能力入口

工具和字段以当前连接的发现结果为准。检查本仓库实现时可读[注册入口](../../server/cloud/mcp.ts)和[工具约定](../../contracts/README.md)。

## 应用配置与个人授权

OAuth 客户端按接入应用登记，Client ID 是应用编号，可供该应用的用户共用。
用户各自使用 Sill 账号和密码登录，在同意页确认权限后返回宿主。
令牌和卡片访问权限始终属于各自账号；已有 Sill 账号首次连接公共应用不需要管理员逐个补配客户端策略。

公共应用的默认策略保存在 `sill_private.oauth_applications`。授权页读取策略时，
只为具备工作区访问权限的当前账号初始化缺失的客户端策略，不创建卡片访问 grant。
用户点击允许后，原有同意流程才生成授权。已有账号的策略、资源限制和停用状态不被默认配置覆盖。
应用默认配置的变更仅影响后续首次接入，不改变已有授权。

迁移仅将已确认固定回调的 Muse、ChatGPT 登记为公共应用，新账号默认只读个人工作区。
运行环境仍需在 `OAUTH_CLIENT_IDS` 中允许该应用，回调必须与提供方登记和 Sill 策略一致。

当前 Muse 连接参数：

| 参数 | 共用值 |
| --- | --- |
| MCP / 资源地址 | `https://sill-web-preview.scs1213-temp-email.workers.dev/mcp` |
| 连接类型 | Streamable HTTP |
| Client ID | `0a610891-c2a1-48c9-b0e9-add6f0312e1f` |
| 回调 | `https://agent.meta.ai/api/hatch/oauth/callback` |
| 发行方 | `https://moeabktxrgidrdkplvac.supabase.co/auth/v1` |
| 授权地址 | 发行方后接 `/oauth/authorize` |
| 令牌地址 | 发行方后接 `/oauth/token` |
| 身份范围 | `openid profile email offline_access` |
| 令牌认证 / PKCE | `none`，无客户端密钥 / `S256` |

宿主要求 Client ID 时，使用同一个应用编号，不按用户新增客户端。
实际启用需应用 [共享应用迁移](../../supabase/migrations/20261103032753_shared_oauth_applications.sql)；

## 读写约定

发生写入冲突时，重读当前内容并合并用户要求。遇到缺失权限或过期连接时，使用宿主的授权入口。恢复备份前，先核对预览中将改变的数据范围。[备份与提醒](operations/backup-and-reminders.md)

## 回执与提示

用 `request_id` 查请求，用 `issues` 定位字段校验失败。外部操作完成需要宿主回执。

## 事件与助手


支持宿主消息的 MCP 页面提供当前卡片讨论：显式点击后重新读取卡片，发送必要引用；助手仍须经工具读取最新内容并按用户要求处理。回执未知时先在宿主核对，不自动重发。独立网页只提供其实际支持的入口。

## 实现与验收

Web 本地通道与云端账号工作区保持独立；Mac 连接云端时使用同一账号能力。各端支持见[功能矩阵](feature-matrix.md)。

上线按[部署规范](../agent/deployment.md)与[发布操作](operations/release-runbook.md)分别核对服务、工具、页面和账号。源码检查不代替当前宿主的发现、权限或实际界面验收。
