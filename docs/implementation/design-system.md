# 设计系统维护

更新：2026-12-04。设计材料的位置、生成和发布方法。[设计规范](../agent/DESIGN.md)

## 目录

| 路径 | 职责 |
| --- | --- |
| `design-system/handbook/` | 视觉与交互规则 |
| `design-system/tokens/`、`copy/zh-Hans/` | 设计变量与文案源文件；同名汇总 JSON 由脚本生成 |
| `design-system/components/` | 组件说明和从产品代码生成的预览、渲染包 |
| `design-system/assets/Icons/` | 共用图标 SVG |
| `design-system/product-links.json` | Web 与 Mac 关于页共用的项目链接和图标名；Apple 构建时生成 `ProductInfo`，产品版本仍只维护在根 `package.json` |
| `design-system/boards/` | 现行画板、canvas.json 和目录页 |
| `design-system/history/` | 设计探索与被替代画板，仅供历史查阅 |
| `design-system/marks.json` | 设计编号对应的规则、变量、ADR、画板与实现 |
| `design-system/published.json` | 上次设计发布的文件指纹 |

组件脚本全局名为 `Sill`（`window.Sill`）。组件、图标包与预览从产品实现生成，不手改产物。样式顺序以 `apps/web/styles/styles.json` 为准，源码位置通过设计编号查询，不在文档复制整份文件清单。

## 画板

运行 `npm run boards`，通过 http://127.0.0.1:4310/ 查看目录。画板脚本需通过 HTTP 读取资源。目录页展示现行画板；历史画板按文件名访问，归属见[历史画板索引](../../design-system/history/README.md)。

只有现行画板作为设计依据。关键实现使用 `@design <编号>`，新增编号登记到 marks.json。画板与产品不一致时，按已确认设计修正对应一方；历史截图不当作当前验收。

## 命令

在仓库根目录运行 `npm run design -- <命令>`：

| 命令 | 用途 |
| --- | --- |
| `status` | 比较仓库与上次设计发布 |
| `trace <编号或变量名>` | 查询规则、变量、ADR、画板和实现 |
| `build` | 生成变量、组件包、图标、预览与画板目录 |
| `check` | 检查设计印记、变量、画板、生成预览和文档规范 |
| `retire <画板>` | 将被替代画板移入历史并整理画布 |
| `stage [说明]` | 生成、检查并准备设计发布文件 |
| `record <DS版本> <画布版本> [ADR]` | 发布成功后记录版本与文件指纹 |

设计源文件变化时运行对应生成与检查。产品构建、组件预览与浏览器体验分别验证，范围按[测试规范](../agent/test.md)确定。

## 发布

仓库保存设计材料的源文件。线上副本的地址位于发布计划。

1. 运行 `npm run design -- stage "变更说明"`。读取 `dist/design/plan.json` 中的 `ds` 和 `canvas`，用宿主的 Artifact 工具列出各线上副本的文件。
2. 以其中的 `url` 和 `root` 发布每个 `batches` 条目。改动使用对应路径，删除值填 `null`。`.ts` 等非网页文件以 `text/plain` 上传。需要重新上传的图标见 `warnings`，上传后更新索引中的 `blob` ID。
3. 每个副本的文件处理完后，单独发布对应 `index`。取得两个版本号后运行 `npm run design -- record <DS版本> <画布版本>`。[设计变更日志](../records/design-changelog.md)

线上直接改动需要回收时，对照 `design-system/published.json` 的文件指纹。Design System 的文件放回 `design-system/`，线上 `project/` 对应此目录。画板按当前或历史归属写入 `boards/` 或 `history/`，画布索引写入 `boards/canvas.json`。随后重新生成并检查。

交付前检查源文件与生成产物是否一致。已发布内容须有版本记录，未发布或未验收的内容须列明范围。
