# 发布提交被既有文件大小限制拦截

2026-12-01，准备 1.2.45 时，Codex 的 `PreToolUse` 返回「提交已阻止：以下文件超过大小限制」。检查读取全部跟踪文件，两份在 `v1.2.44` 已超限的测试文件也进入了检查。

| 文件 | 拆分前 | 拆分后 |
| --- | ---: | --- |
| `apps/apple/Tests/CloudWorkspaceTests.swift` | 24,436 bytes | 原文件 16,062 bytes，认证测试扩展 8,467 bytes |
| `tests/e2e/material-density-browser.ts` | 22,561 bytes | 原文件 17,904 bytes，缩放场景与几何检查 4,760 bytes |

Swift 测试仍在同一个串行套件内。浏览器脚本保留原入口和场景顺序。逐项比较确认 17 个 Swift 用例的内容相同，浏览器缩放断言与拆分前一致。

`npm run files:check`、本地文件大小检查、两份 TypeScript 文件的语法检查以及两份 Swift 文件的格式与语法检查均通过。

## Web 格式检查

GitHub Actions 的 `lint:web` 在 `v1.2.45` 报出三处错误。`card-face.tsx` 和 `backup-providers.ts` 的导入排序未通过，`material-density-resize.ts` 的一行断言需要重新排版。只调整了这三处，保留了原有逻辑与断言。[失败步骤](https://github.com/dabaige53/sill/actions/runs/46658221394/job/142680491061)

## Swift 刷新测试

`buttonRefreshAndRetryKeepCardsInPlace` 与 `refreshFailureRetryAndSuccess` 用固定等待后的一次取样判断刷新结果。GitHub runner 上取样时刷新仍在执行，导致后续重试与成功状态的断言接连失败。两项测试改用既有的有界等待，分别等到失败、成功或空闲后再断言。刷新实现没有改动。[失败步骤](https://github.com/dabaige53/sill/actions/runs/46658221394/job/142680491078) · [同类历史记录](../2026-10-31-card-content-consistency/README.md)
