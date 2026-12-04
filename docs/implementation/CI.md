# CI 运行说明

更新：2026-12-04。

[Sill CI](../../.github/workflows/ci.yml) 定义触发条件和检查顺序。[npm 命令](../../package.json)、[变更分流](../../scripts/ci-changes.ts)和[浏览器分组](../../scripts/ci-browser.ts)包含实际执行范围。[发布工作流](../../.github/workflows/release.yml)使用同一提交的验证结果和产物，操作见[发布手册](operations/release-runbook.md)。

在 Actions 手动运行 Sill CI 时，可以关闭 `full`，只验证最近一次提交触发的检查。排查分流时看 `changes` 的运行摘要，排查浏览器回归时打开对应组的截图和 JUnit 产物。

集成工作流使用 Node 26，以避开 Node 24 在 PGlite 清理 WebAssembly 模块时的崩溃。更换运行时之前先验证该工作流。[集成工作流](../../.github/workflows/test.yml)
