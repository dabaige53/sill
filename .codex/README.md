# Codex 项目配置

首次使用或修改 hook 后，在 Codex CLI 的 `/hooks` 中审阅并信任项目 hook。已有会话需要重新进入项目才能加载配置。

手动检查暂存版本运行 `node .codex/hooks/check-staged-file-tokens.ts`。加 `--local` 检查当前文件。报错会列出路径、限额和对应的检查范围。[检查实现](hooks/check-staged-file-tokens.ts)
