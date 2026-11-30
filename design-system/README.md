> 东西在光里，安放一会儿。

Sill（窗台）是由 AI 助手整理内容的个人卡片工作台：文章、消息、笔记、媒体、待办、日程和 AI 整理，都以卡片的形式放在同一张桌面上。内容在不透明的白色表面上，半透明玻璃只属于按需出现的工具。中性白灰、石墨文字，只有一种蓝色动作色。

## 手册

| 主题 | 位置 |
| --- | --- |
| 产品立场、主屏幕启动、文案 | [基础与组件](handbook/foundation.md#产品立场) |
| 颜色、玻璃、字体、卡片积木、文字长度、图标 | [基础与组件](handbook/foundation.md#颜色) |
| 两端对照：移动（650px 及以下）与网页 | [页面与交互](handbook/interaction.md#两端对照) |
| 手机主页、搜索与键盘、底部导航与反馈 | [页面与交互](handbook/interaction.md#移动650px-及以下) |
| 预览与叠放、量大与时间 | [页面与交互](handbook/card-interaction.md#预览与叠放) |
| 桌面顶栏与 AI 框、网页键盘、设置弹窗、资讯阅读 | [网页交互](handbook/web-interaction.md) |
| AI 对话：一行、展开、完整，结果行，手机 AI 页 | [AI 对话](handbook/ai-conversation.md) |
| 间距（含纵向间距六级）、尺寸与排版偏好 | [内容布局](handbook/content-layout.md) |

| 阅读、媒体与登录 | [网页阅读与系统页面](handbook/web-reading.md) |
| 动效 | [动效](handbook/motion.md) |
| 设计参考：Apple Music、X、Medium 的原图与采用范围 | [设计参考](references/README.md) |

## 数值与组件

- 数值的来源是设计变量：`tokens/*.json` 生成 `tokens.json`、Web `tokens.css` 和 macOS `AppleMetrics`。手册写数值时同时写变量名；改数值先改变量，再用 `scripts/design-init.sh trace <变量名>` 找出要同步的文字和代码。组件说明只写变量名。
- 组件示例由 `scripts/previews.ts` 从产品代码生成，和页面实际渲染一致，不手改。组件脚本的全局名是 `Sill`（`window.Sill`）。
- 产品代码里的 `@design <编号>` 是设计印记，编号登记在 `marks.json`，指向手册小节、变量、ADR 和现行画板。
- 更新、检查、反查和发布准备都用 `scripts/design-init.sh`，见 [设计约束](../docs/agent/DESIGN.md)。

## 登录与授权

见[网页交互](handbook/web-interaction.md#登录与授权)；现行画板为 [Login](boards/Login.dc.html) 、[Authorization](boards/Authorization.dc.html)、[LoginMobile](boards/LoginMobile.dc.html) 和 [AuthorizationMobile](boards/AuthorizationMobile.dc.html)。

## 设置

[桌面设置](boards/SettingsDesktop.dc.html)与[手机设置](boards/SettingsMobile.dc.html)由产品组件生成，可切换分组。画板中的内容和开关只展示，不写入数据。

## 阅读与媒体

阅读与媒体使用 [资讯阅读](boards/ArticleReading.dc.html)、[卡片阅读](boards/CardTypeReading.dc.html)与[卡片详情](boards/CardTypeDetails.dc.html)画板。组件预览从产品实现生成，阅读规则集中在[阅读与系统页面](handbook/web-reading.md)，不再维护另一套阅读原型、交互引擎和产品 CSS 副本。

仓库只维护现行设计。旧画板、候选方案与专用截图通过 Git 历史查阅；删除画板时同步更新画布索引、设计印记和引用。
