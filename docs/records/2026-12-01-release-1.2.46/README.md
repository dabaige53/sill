# 1.2.46 发布记录

12 月 1 日 22:12（北京时间），Web/PWA 与 MCP 页面上线，内部 Mac arm64 安装包已发布。本版整合未使用代码清理、重复实现合并和 npm 依赖清理。

## 发布与复查

- `v1.2.46` 固定到提交 [`8656542`](https://github.com/dabaige53/sill/commit/8656542dddeca02be3ee24704effac0a0f7f86ce)。候选的 7 项检查通过，正式流程第 2 轮的 10 项任务全部通过。[候选检查](https://github.com/dabaige53/sill/actions/runs/46659874554) · [Release Sill](https://github.com/dabaige53/sill/actions/runs/46661103435/attempts/2)
- Cloudflare 部署 `581c1a35-16ae-4d1f-a21a-dc30c9f7d3a1`，Worker 版本 `0b1f0366-267b-46c4-bb40-b7f751db9008` 承载 100% 流量。版本标记与 tag 及完整提交一致，发布回执为 `verified`。
- Web 首页和 PWA 清单返回 `200`，健康接口返回 `200 ready`。未登录请求会话、卡片内容和合并启动接口均返回 `401`。原 MCP 连接只读获取了 1 张卡片，正文为字符串。
- 生产数据库仍有 22 项迁移，末项为 `20261103060450`。82 张未删除卡片全部通过只读校验，正文均为字符串。本次没有执行迁移。
- 发布的内部 Mac arm64 DMG 为 6,669,576 bytes，与同次 CI 产物逐字节一致。SHA-256 为 `34ca112904d662ba30402ea73521ebb724efe9c73882dfde040d6f101eaccfe3`，`hdiutil verify` 通过。CI 验证了包内签名、应用程序快捷方式和 Finder 布局。安装包使用固定自签证书，未经 Apple 公证。[下载 DMG](https://github.com/dabaige53/sill/releases/download/v1.2.46/Sill-1.2.46-macOS-arm64-internal.dmg)
- 本轮未验收实际安装启动、登录后的浏览器界面及 Codex 宿主内页面显示。

## 发布检查重跑

`v1.2.45` 因格式检查和 Swift 刷新测试失败未部署。1.2.46 修正格式，并让两项 Swift 测试等到对应刷新状态再断言。见[1.2.45 发布记录](../2026-12-01-release-1.2.45/README.md)。

1.2.46 首轮导航检查在安装 Chromium 时遇到 Ubuntu 镜像连接超时。对同一标签重跑失败任务后，安装、导航回归及后续打包和发布均通过。[首轮失败](https://github.com/dabaige53/sill/actions/runs/46661103435/job/142690698465)

## 回退基准

上一版 Cloudflare 部署为 `6e92b84d-7096-403c-866a-802623fe2006`，Worker 版本为 `bc17c081-055f-4b1f-b2b7-68fff0598dbd`。[1.2.44 发布记录](../2026-11-30-release-1.2.44/README.md)
