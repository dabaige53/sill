# 跨端数据约定

卡片事实、用户状态和云端版本是独立的数据。卡片留给不同端共同阅读。收藏、阅读进度和任务完成属于账号状态。`revision` 用于确认修改基于哪个版本。

| 查找 | 定义文件 |
| --- | --- |
| 卡片事实、专属字段及类型校验 | [card.ts](card.ts)、[card-rich.ts](card-rich.ts)、[card-rules.ts](card-rules.ts) |
| 账号状态、偏好和操作 | [local.ts](local.ts)、[cloud.ts](cloud.ts) |
| MCP 工具、参数和响应 | [mcp-tools.json](design/mcp-tools.json)、[mcp-guidance.ts](mcp-guidance.ts) |
| 备份与恢复 | [backup.ts](backup.ts) |
| 跨端合法与非法样例 | [fixtures.json](fixtures.json)、[media-fixtures.json](media-fixtures.json) |

业务校验会比较日程起止时间和任务 ID 等字段之间的关系。对接方使用完整的写入入口处理校验结果。

## 内容排版偏好

界面与助手共用 [appearance.ts](appearance.ts) 的字段与默认值。修改排版走 `preferences.patch`，保留读取时的版本。部署顺序见[发布手册](../docs/implementation/operations/release-runbook.md)。
