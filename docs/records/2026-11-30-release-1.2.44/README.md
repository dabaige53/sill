# 1.2.44 发布记录

11 月 30 日 11:12（北京时间），Web/PWA 与 MCP 页面上线，内部 Mac arm64 安装包已发布。本版包含 [PR #134](https://github.com/dabaige53/sill/pull/134) 的启动、图片加载和连续缩放修复。

## 发布与复查

- `v1.2.44` 固定到提交 [`99cb9ed`](https://github.com/dabaige53/sill/commit/99cb9ed9e53c38147268810f0b4f9e943bc7beb7)。全量检查、云端与 Mac 打包及发布共 10 个任务，全部通过。[Release Sill](https://github.com/dabaige53/sill/actions/runs/46344144733)
- Cloudflare 部署 `6e92b84d-7096-403c-866a-802623fe2006`，Worker 版本 `bc17c081-055f-4b1f-b2b7-68fff0598dbd` 承载 100% 流量。版本标记与 tag 及完整提交一致，发布回执为 `verified`。
- Web 首页和 PWA 清单返回 `200`，健康接口返回 `200 ready`。未登录的会话、内容和合并启动接口均返回 `401`。原 MCP 连接成功只读获取 1 张卡片，正文为字符串。
- 生产数据库仍有 22 项迁移，末项为 `20261103060450`。82 张未删除卡片全部通过只读校验。本次没有执行迁移。
- [内部 Mac arm64 DMG](https://github.com/dabaige53/sill/releases/download/v1.2.44/Sill-1.2.44-macOS-arm64-internal.dmg) 为 6,670,684 bytes，与同次 CI 产物逐字节一致。SHA-256 为 `624f9465afcb401f3c47aff91af27b9be8337fc542d179b34933b848bd09d1ff`。`hdiutil verify` 通过。CI 验证包内 App 签名、应用程序快捷方式和 Finder 布局。
- Mac 包使用固定自签证书，未经 Apple 公证。本轮未进行安装启动、真实账号的浏览器启动或外部图片网速验收。

## 回退基准

上一版 Cloudflare 部署为 `dd313c63-4dfd-4ad9-a670-a06318ec17c2`，Worker 版本为 `9cba4de6-c62f-4236-b111-1b9b650dedc4`。[上一版发布记录](../2026-11-30-release-1.2.43/README.md)
