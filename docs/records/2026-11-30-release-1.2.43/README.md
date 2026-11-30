# 1.2.43 发布记录

11 月 30 日 09:14（北京时间），Web/PWA 与 MCP 页面上线，内部 Mac arm64 安装包已发布。个人 Codex 插件仍为 1.2.42。

## 发布与复查

- `v1.2.43` 固定提交 [`95b0db9`](https://github.com/dabaige53/sill/commit/95b0db91bd25afa8bd6f865218e1b30391a9b7d4)。版本、Web 程序与浏览器、Postgres 与云端浏览器、Swift、云端及 Mac 打包和发布任务全部通过。[Release Sill](https://github.com/dabaige53/sill/actions/runs/46332835964)
- Cloudflare 部署 `dd313c63-4dfd-4ad9-a670-a06318ec17c2`，Worker 版本 `9cba4de6-c62f-4236-b111-1b9b650dedc4` 承载 100% 流量。版本标记与 tag 及完整提交一致，发布回执为 `verified`。
- Web 首页和 PWA 清单返回 `200`，健康接口返回 `200 ready`。未登录的会话和内容接口返回 `401`。原 Sill MCP 连接只读列出 1 张卡片，正文为字符串。
- 发布前确认生产的 22 项数据库迁移与上一版一致，末项为 `20261103060450`。82 张未删除卡片通过只读校验，正文均序列化为字符串。备份 RPC 可用，生产没有已登记的 WebDAV 或 R2 位置，Worker 尚未配置备份加密密钥。
- [内部 Mac arm64 DMG](https://github.com/dabaige53/sill/releases/download/v1.2.43/Sill-1.2.43-macOS-arm64-internal.dmg) 为 6,619,139 bytes，与同次 CI 产物逐字节一致。SHA-256 为 `85729d6150c525e33c7ccf15cfcf36268ecf32dedf26a6d23e64ebb901c7f096`。`hdiutil verify` 通过。CI 验证了包内签名、应用程序快捷方式与 Finder 布局。
- Mac 使用固定自签证书，未经 Apple 公证。实际安装、Mac 窗口和 Codex 嵌入页面的显示未验收。

## 回退基准

上一版 Cloudflare 部署为 `30699dfe-639b-4b71-8010-d5032ecb2ba5`，Worker 版本为 `af0a5b06-4607-43f9-9375-0427ec3566be`。本次没有数据库迁移。[上一版发布记录](../2026-11-21-release-1.2.40/README.md)
