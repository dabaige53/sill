# 浏览器端

更新：2026-11-30。现行运行代码；通用规则见 [代码规范](../../docs/agent/code-standards.md)。

`cloud-entry.ts` 是产品与默认开发入口，`index.ts` 仅启动合成界面预览。两者共用同一套卡片、状态与交互模块；模块通过 ES imports 声明依赖。预览不提供独立本地工作区或 HTTP 数据服务。

`data/assets.ts` 统一解析图片地址，四份 `data/artwork-*.ts` 分别保存原有 WebP 素材。手机样式按 `phone.css`（页面与导航）、`phone-details.css`（详情与设置）、`phone-search.css`（搜索）和 `phone-overrides.css`（最终覆盖）依次加载；顺序只在 `styles/styles.json` 维护。

普通 Web/PWA 首次读取和轮询在一次工作区请求中取得当前会话与卡片；MCP 内嵌页面仍由宿主管理会话。信息流按实际列数优先请求首行图片，后续图片由浏览器懒加载。封面已预留尺寸，完成加载只更新显现，不重新测量信息流。连续窗口或容器缩放按最新宽度逐帧布局，不重播卡片位移与正文淡入。

`views/app.ts` 保留状态和公开入口，`views/app-*.ts` 按启动、信息流、选择、弹层、反馈、卡片动作、采集、堆叠与输入拆分方法；`app-types.ts` 保存共用类型。方法仍安装到原控制器的原型上。设置保存与重绘位于 `views/settings-controller.ts`，详情打开和定位位于 `views/preview-controller.ts`。`views/actions/` 按导航筛选、卡片、多选、设置、外链交接、提醒媒体、反馈恢复分组；`action()` 只按原名称分发。

`interactions/panels-components.tsx` 汇总卡片、搜索和设置弹层，具体组件分别在 `panel-card.tsx`、`panel-search.tsx`、`panel-settings.tsx`，共用渲染约定在 `panel-contract.ts`。`interactions/gestures.ts` 保留手势状态与通用工具，`gesture-*.ts` 分别负责刷新下拉、弹层和预览手势。

`cloud-entry.ts` 保留云端启动与事件接线；工作区读写在 `cloud-workspace.ts`，刷新、待同步操作确认与退出在 `cloud-compose.ts`。整卡编辑器已移除，标签与备注继续使用独立轻操作界面。样式清单 `styles/styles.json` 保持层叠顺序，并按预览媒体、弹层、动作、手势、卡片堆叠、控件、手机和无障碍分组。

`interactions/panels.ts` 保留弹层入口，`interactions/previews.ts` 按卡片类型组织预览，共用外壳与工具栏。文案键按预览、阅读、照片、搜索、设置等用途命名，实际文字仍只从 `design-system/copy/zh-Hans.json` 读取。


卡片类型从 `contracts/` 导入。浏览器根据导出的 JSON Schema 检查写入，复用纯数据转换与业务规则，不打包 zod。未知卡片类型采用通用卡片；未知字段保持不变。zod 进入页面包时构建报错 `web_bundle_includes_zod`。

云端卡片对象只整体替换，不原地修改：每条云端记录只投影一次界面卡片，内容未变的记录在回执与定时读取后沿用原对象，保存基线共享这些卡片，只复制个人状态与偏好。正文的纯文本、首段摘要、阅读时长与搜索文本按正文或卡片缓存（`atoms/text-memo.ts`、`data/card-source.ts`）。需要改卡片字段时创建新对象，例如 `Store.setTags`。

来源设置的本地状态不是外部连接回执。线上整卡覆盖与虚假连接成功两个 P1 不因本次迁移关闭。浏览器视觉及辅助功能验收需单独执行。

## React 与开发服务

Web 使用 React + TypeScript + Vite，决策见 [ADR 0047](../../docs/adr/0047-react-web.md)。

- `views/shell.tsx` 与 `views/feed.tsx` 组成页面；卡片在 `cards/components.tsx`，弹层和详情在 `interactions/*-components.tsx`，云端欢迎与恢复提示在 `views/cloud-views.tsx`。
- `views/react-renderer.ts` 管理 React 根与同步测量边界。信息流保留稳定 key；详情覆盖搜索时保留搜索容器及节点。控制器仍负责动作、手势、焦点和网络适配，新内容布局写成 TSX，不新增整页 HTML 模板。
- `cards/templates.ts`、`interactions/panels.ts` 和 `interactions/previews.ts` 保留静态 HTML 兼容出口，供 Node 测试和画板使用。浏览器运行时直接导入组件，避免包含服务端渲染器。
- `npm run dev` 默认运行云端界面，打开 http://localhost:5173。Vite 提供 TSX Fast Refresh，将 API、登录与授权请求代理到 `SILL_DEV_API`（默认 `http://127.0.0.1:8787`），需另行准备隔离的开发 Worker；不会自动连接生产账号。
- `npm run dev:preview` 使用合成卡片，只读写专用的 `sill-preview` 浏览器存储，不读取、迁移或删除旧本地工作区。预览服务中打开 http://localhost:5173/?ai-preview 可加载 AI 设计样例会话，检查展开面板、完整视图和手机 AI 页；样例只在开发服务生效，发送仍禁用。AI 产品界面、会话与上下文交接不受预览拆分影响。
- `apps/web/index.html` 是 Vite 页面入口，`vite.config.ts` 读取原有样式清单及文案。生产用 singlefile 插件输出单文件 HTML，保留云端 MCP 的宿主脚本注入顺序。
- Node 的 Web 测试通过 tsx 加载 TSX。JSDOM 的浏览器 API 补充集中在 `tests/web/react-browser-fixture.ts`，不改变生产代码。

动效由 Motion 统一控制：`interactions/motion.ts` 管理按压、进出场和键盘立即响应；`interactions/motion-playback.ts` 管理取消、播放完成与手势速度；`interactions/phone-drawer.tsx` 用 Vaul Root / NestedRoot、Portal 和 Handle 管理手机产品详情的嵌套、拖动、滚动锁定和退出；`interactions/motion-sheet.ts` 保留独立示例的旧尺寸动画。`interactions/reading-feedback.ts` 将手机阅读中的背景主页更新合并到关闭后。CSS 只描述静止状态。控制器测试用 `tests/web/motion-fixture.ts`，浏览器回归运行真实 Motion。


## 添加到 iPhone／iPad 主屏幕

云端页面使用 manifest 的 standalone 模式和 Apple 兼容元数据。Safari 打开云端首页后，选择分享 → 添加到主屏幕，再从新图标启动。iOS 26 的「作为网页 App 打开」（Open as Web App）须保持开启。普通 Safari 标签页仍有地址栏。

已安装的旧书签可能保留旧启动方式。先确认云端内容已保存，再重新添加；不要为此清除网站数据。安装后如需重新登录，继续现有登录流程。跨站登录／原文链接可能由系统打开浏览器，这是正常边界，不强制拦截。


发布后设备验收：从主屏幕冷启动，检查没有 Safari 底部地址栏；检查登录、重新打开、卡片详情、搜索键盘开关、横竖屏及底部安全区。

依据：[WebKit Safari 26](https://webkit.org/blog/17333/webkit-features-in-safari-26-0/#every-site-can-be-a-web-app-on-ios-and-ipados)、[Apple Web App 配置](https://developer.apple.com/library/archive/documentation/AppleApplications/Reference/SafariWebContent/ConfiguringWebApplications/ConfiguringWebApplications.html)。

播客介绍样式位于 `styles/detail-podcast.css`，通用详情样式位于 `styles/detail-content.css`；两者按 `styles/styles.json` 顺序加载。

`styles/search-suggestions.css` 保存搜索建议行和手机搜索结果区域样式，在 `styles.json` 中紧接 `panels.css` 加载。
