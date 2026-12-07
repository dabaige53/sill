# 错误索引

按报错、现象或模块查找诊断正文。状态、原因和解决情况以链接内的记录为准；旧记录的验证只对当时环境成立。收录与维护方式见[错误记录规范](../agent/error.md)。

| 记录日期 | 平台或模块 | 症状与检索词 | 诊断正文 |
| --- | --- | --- | --- |
| 2026-12-07 | Mac 首页与详情滚动 | 上下滑动卡顿、不流畅、1.2.49、高 CPU、61.2ms、onGeometryChange、ReaderProgress、MarkdownNSTextView、drawBackground、boundsDidChangeNotification | [Mac 首页与详情页上下滑动卡顿（1.2.49 复查）](2026-12-07-macos-scroll-stutter/README.md) |
| 2026-12-01 | 发布检查 | Ubuntu 镜像超时、Install Chromium、浏览器导航组 | [1.2.46 发布检查重跑](2026-12-01-release-1.2.46/README.md#发布检查重跑) |
| 2026-12-01 | Mac 刷新测试 | MotionFlowTests、refreshFailureRetryAndSuccess、固定等待 | [1.2.45 Swift 刷新测试](2026-12-01-release-1.2.45/diagnosis.md#swift-刷新测试) |
| 2026-12-01 | 发布提交 | PreToolUse、超过大小限制、既有测试文件 | [发布提交被既有文件大小限制拦截](2026-12-01-release-1.2.45/diagnosis.md) |
| 2026-11-30 | Web / Mac 加载与布局 | 打开慢、封面加载慢、AsyncImage、重复解码、resize、220ms、字号缩小、偏好保存等待 | [启动、图片与连续缩放性能](2026-11-30-loading-resize-performance/README.md) |
| 2026-11-25 | Mac 信息流 | 卡片重叠、横向越界、宽封面、列宽 | [宽封面撑大卡片外框](2026-11-25-macos-feed-cover-overlap/README.md) |
| 2026-11-25 | 1.2.40 发布检查 | Biome、Swift 格式、日程与提醒概要、complete-reminder | [首轮发布检查](2026-11-21-release-1.2.40/README.md#首轮发布检查) |
| 2026-11-25 | 1.2.41 发布检查 | lastNotifiedAt、aiLocal、references/fields.md、插件打包 | [第二轮发布检查](2026-11-21-release-1.2.40/README.md#第二轮发布检查) |
| 2026-11-09 | 发布后健康探测 | Cloudflare 1010、Python urllib 403、Node fetch 200、ready | [健康探测请求方式差异](2026-11-09-release-1.2.39/README.md#发布后复查与未验证范围) |
| 2026-11-09 | 1.2.39 候选 CI | agentAction、readFileSync、theme-color、completed task must return focus to its title、SelectionTests、Biome | [候选格式、类型与旧行为断言](2026-11-09-release-1.2.39/diagnosis.md) |
| 2026-11-09 | PostgreSQL 测试类型 | Promise.withResolvers、PromiseConstructor、ES2023、supabase-postgres.ts、LSP | [测试事务辅助函数类型库不兼容](2026-11-08-local-task-consolidation/README.md#2026-11-09-lsp-诊断) |
| 2026-11-08 | 发布流程 | Database migration and stored-card compatibility have not been verified、SILL_DATABASE_VERIFIED_COMMIT、production environment、仓库级变量、publish 失败 | [发布核对变量设到仓库级不生效](2026-11-08-release-1.2.38/diagnosis-verified-commit-scope.md) |
| 2026-11-08 | Web 浏览器测试 | cancel restores the drawer position、Real touchCancel、web / browser (motion)、偶发失败、手机抽屉 | [手机抽屉 touchCancel 用例偶发失败](2026-11-08-release-1.2.38/diagnosis-touch-cancel-flake.md) |
| 2026-11-08 | Web / Mac 数据与加载 | 操作卡顿、搜索慢、读长文每 5 秒停顿、整库投影、深拷贝基线、Markdown 重复解析、阅读时长、zod 进包、包体、定时整库下载、写入前整库读取、X-Sill-Revision、unchanged | [Web 与 Mac 整库处理与加载优化](2026-11-08-workspace-performance/README.md) |
| 2026-11-08 | Web 阅读与保存 | 阅读时频繁保存、每 5 秒、500ms、reading.add、阅读进度、整个工作区回执、receipts、流量大、未保存秒数被覆盖 | [Web 阅读时频繁保存整个工作区](2026-11-07-web-markdown-reparse/diagnosis-reading-writes.md) |
| 2026-11-08 | Web 信息流 | 点按刷新慢、卡片多时卡顿、Store.card、线性查找、平方增长、refreshCard | [Web 刷新单张卡片时逐张扫描卡片库](2026-11-07-web-markdown-reparse/diagnosis-feed-refresh.md) |
| 2026-11-07 | Web 搜索与信息流 | 搜索输入卡顿、按键延迟、点按重绘慢、markdown-it、markdownText、readingMinutes、阅读时长、正文反复解析、缓存失效、500 张 | [Web 搜索与信息流反复解析正文](2026-11-07-web-markdown-reparse/diagnosis-markdown-reparse.md) |
| 2026-11-06 | 测试类型引用 | TS2304、AgentScope、Card、Locator、environment.d.ts、测试辅助代码清理 | [测试清剿类型引用检查](2026-11-06-test-purge/validation.md#类型引用检查) |
| 2026-11-05 | Mac 卡片详情 | 放大缩小卡顿、空白帧、关闭后白框、白边、回落表面、readCard、CardFlightSurface、geometryReady | [Mac 详情放大缩小卡顿与关闭后白框](2026-11-05-macos-reader-resize/README.md) |
| 2026-11-05 | Mac 卡片详情 | 打开长文卡片卡顿、主线程延迟、458ms、长正文排版、MarkdownText、LazyVStack、目录高亮 | [Mac 打开长文卡片卡顿](2026-11-05-macos-long-article-open/README.md) |
| 2026-11-03 | Mac 打包 | 线上 DMG 与本地不一致、顶部玻璃不同、性能差、Liquid Glass、LC_BUILD_VERSION、sdk 14.0、Xcode 26.6、Xcode 27.2 | [Mac 线上包与本地包不一致](2026-11-03-macos-build-parity/diagnosis.md) |
| 2026-11-03 | Mac 卡片封面 | SVG 封面不显示、只有底色、AsyncImage、LoadingError、CGImageSource、image/svg+xml | [Mac 卡片 SVG 封面不显示](2026-11-03-macos-svg-cover/diagnosis.md) |
| 2026-11-03 | 发布检查 | missing_standard_top_bar_backdrop_filter、edge-material、AddLines、capsule fades、detail-summary | [1.2.32 发布检查失败](2026-11-03-release-1.2.32/diagnosis.md) |
| 2026-11-03 | 摘要与播客设计画板 | html-validate、146 条诊断、Inline style、helmet、onClick | [摘要与播客设计画板诊断](2026-11-03-summary-podcast-design/README.md) |
| 2026-11-03 | 备份设计画板 | html-validate、135 条诊断、Inline style、helmet、onClick、autocomplete | [备份设计画板诊断](2026-11-03-backup-design/README.md) |
| 2026-11-03 | Mac 登录与签名 | 每次打开询问钥匙串、one.sill.cloud-session、始终允许、adhoc、cdhash | [Mac 启动反复询问钥匙串权限](2026-11-03-macos-keychain/diagnosis.md) |
| 2026-11-03 | Web 放大阅读 | 封面顶部空白过大、旧 88px 留白、正文嵌套选择器未匹配 | [放大阅读页封面顶部留白](2026-11-03-reader-cover-spacing/README.md) |
| 2026-11-03 | Web / Mac 概要 | 正文裁切只露一条、缩放高度误测、无展开收起动画、收起带动标题、缺少图标、右侧点击范围 | [概要展开收起与图标](2026-11-03-summary-fold/README.md) |
| 2026-11-03 | Muse / OAuth | 回调登记、invalid redirect_uri、客户端允许列表、Supabase 管理权限 | [Muse OAuth 接入检查](2026-11-03-muse-oauth/README.md) |
| 2026-11-03 | Mac 卡片列表滚动 | 滚动卡顿、起手掉帧、跳帧、主线程占满、悬停命中测试、HoverResponder、SourceBrandShape、SVGPathParser | [Mac 卡片列表滚动卡顿](2026-11-03-macos-feed-scroll/README.md) |
| 2026-11-02 | Web/PWA 手机标签面板 | 点标签卡死、加载异常、键盘自动弹出、tag-new 聚焦、备注折叠、--kb、--visible-height | [手机标签面板卡死与重做](2026-11-02-phone-tag-sheet/README.md) |
| 2026-10-31 | 卡片内容与操作 | summary 裁剪、详情概要、待办/提醒名称、截止位置、缺时间、6 项清单、邮件时间、PR 时间、搜索顺序、标签键盘、已保存、附到对话、MotionFlowTests、refreshFailureRetryAndSuccess | [卡片体验定位与修改](2026-10-31-card-content-consistency/README.md) |
| 2026-10-31 | Linear 插件 | get_agent_context、Tool not found、-32602、发现与调用不一致 | [Linear 字段笔记发现与调用不一致](2026-10-31-production-acceptance/diagnosis.md#linear-字段笔记发现与调用不一致) |
| 2026-10-31 | MCP 工作台入口 | 首次未能显示 sill、重试恢复、1.2.21、网络证据未取得 | [工作台首次加载再次失败](2026-10-31-production-acceptance/diagnosis.md#工作台首次加载再次失败) |
| 2026-10-31 | 卡片类型与来源 | missing_video_image、invalid_authors_type、播客全文超时、Drive 元数据非全文 | [新增类型校验与来源缺口](2026-10-31-production-acceptance/diagnosis.md#新增类型校验与来源缺口) |
| 2026-10-31 | 插件包装与发布 | tar、AppleDouble、._ 文件、插件与云端版本差异 | [生产发布与包装清理](2026-10-31-production-acceptance/release.md#1220-实际发布与复验) |
| 2026-10-31 | 生产 MCP、skills 与工作台 | INVALID_ARGUMENT、冲突原因缺失、旧游标、回执截断、搜索工具发现、summary 示例、控件超时、日程下载回执、来源认证 | [生产流程与兼容性](2026-10-31-production-acceptance/diagnosis.md) |
| 2026-10-31 | CI 与测试 | main 持续变红、PR 继承失败、排序断言、新卡在顶部、打开即已读、missing_summary、下拉取样、Date.now 平局 | [main CI 失败诊断](2026-10-31-main-ci-tests/diagnosis.md) |
| 2026-10-31 | MCP 写入与卡片跳转 | 目录误开外链、全屏首击定位偏差、defaultPrevented、封面未显示、链接写不进去、HTTPS pattern、connector schema validation、files url、去原文打不开、加入会议无效、openLinks、mailto、sources url、missing_summary | [卡片链接写入与跳转](2026-10-31-card-links/diagnosis.md) |
| 2026-10-31 | 文章正文与原文入口 | Markdown 图片不显示、Readwise 图文顺序、原文按钮、noopener | [正文图片与原文入口](2026-10-31-inline-images/README.md) |
| 2026-10-30 | 设置画板生成 | ERR_UNKNOWN_FILE_EXTENSION、avatar.png、window is not defined、AIDock、previews.ts | [设置画板生成修正](2026-10-30-settings-about-backup/README.md#检查) |
| 2026-10-30 | MCP 写入与信息流排序 | 导入缺时间、提醒没有 due、秒级时间、1970、正文被精简、广告没删、新卡在底部、没有新内容提示、排序乱 | [导入缺时间与新卡沉底](2026-10-30-import-time-feed-order/diagnosis.md) |
| 2026-10-30 | Mac 启动与资源包 | 打开即崩溃、EXC_BREAKPOINT、NSBundle.module、Cover.image、Sill_Sill.bundle、头像体积 | [Mac 资源包定位与头像压缩](2026-10-30-macos-resource-bundle/README.md) |
| 2026-10-30 | 手机搜索 | 点分类白闪、分类网格消失、关闭卡片后空白页、只剩搜索框和取消、分类网格截断只显示一行、--kb 残留、切换搜索一帧空白 | [手机搜索闪屏与空白页](2026-10-30-phone-search-flash/diagnosis.md) |
| 2026-10-30 | Codex 插件技能列表 | Dev 长前缀、dev mode、display_name、技能详情与输入框名称不一致 | [技能显示名称](2026-10-30-plugin-skill-names/diagnosis.md) |
| 2026-10-30 | 手机 AI 输入框与搜索抽屉 | 输入框第二次点击底部上移、键盘收起露出主页、正文截断与底部留白、下滑关闭失效、导航胶囊出现、search-background | [手机页面状态交接排查](2026-10-30-phone-page-lifecycle/README.md) |
| 2026-10-29 | Web/PWA 手机下拉刷新 | 惯性后下拉失灵、断触、要松手重拉、滑回顶部刷新异常、斜向起手、按钮上下拉无效、touchmove cancelable、scrollY | [手机下拉刷新惯性后失灵](2026-10-29-pull-refresh-handover/README.md) |
| 2026-10-29 | Web 多选操作栏 | 稍后读无法取消、按钮不生效、AI 输入框遮挡、服务器保存 | [多选操作与保存验证](2026-10-29-interface-hardening/README.md#多选稍后读按钮2026-10-29) |
| 2026-10-29 | Web 桌面分栏 | 两个 Sill、重复字标、菜单字标偏小 | [重复字标诊断](2026-10-29-interface-hardening/README.md#web-桌面重复字标2026-10-29) |
| 2026-10-29 | Web 搜索画板 | html-validate、helmet、Inline style、label、fieldset | [搜索画板诊断](2026-10-29-interface-hardening/README.md#web-搜索画板诊断2026-10-29) |
| 2026-10-29 | Web/PWA 备份与错误恢复 | 保存期间输入被清空、小屏长地址、错误消息溢出 | [跨端界面健壮性检查](2026-10-29-interface-hardening/README.md) |
| 2026-10-29 | 视频预览 | Vite、刷新仍显示旧布局、全屏页签 | [视频预览旧布局](2026-10-29-video-preview/diagnosis.md) |
| 2026-10-29 | 发布前界面审核 | 归档分组顺序、Mac 目录位置、播客空封面、键盘多选、重复清空文案 | [首次发布界面审核](2026-10-29-release-ui-polish/README.md) |
| 2026-10-29 | 设计生成检查 | stale、FeedCard、CheckItem、组件预览过期 | [设计预览检查失败](2026-10-29-doc-layers/diagnosis-design-preview.md) |
| 2026-10-23 | MCP 页面资源 | 未能显示 Sill、Resource unavailable、旧版本 URI、404、工具成功但页面打不开 | [MCP 工作台旧入口恢复](2026-10-23-mcp-resource-recovery/README.md) |
| 2026-10-23 | 登录与宿主授权 | 登录失败但刷新恢复、新标签页、会话建立但插件调用失败、over_email_send_rate_limit | [账号密码登录与授权恢复](2026-10-23-login-completion/README.md) |
| 2026-10-29 | 手机文章详情 | 关闭按钮偏低、封面、顶部间距 | [文章关闭按钮间距](2026-10-29-article-close-spacing/README.md) |
| 2026-10-29 | 手机搜索与抽屉 | 底部变白、分类截断、抽屉底部透出卡片 | [手机底部显示问题](2026-10-29-phone-bottom/README.md) |
| 2026-10-29 | Web 云端卡片与状态同步 | 闪屏、展开结束闪一下、待办打勾闪烁、收藏、稍后读、保存回执、详情重建、opacity | [卡片状态闪屏诊断与发布](2026-10-29-card-state-flash-release/README.md#闪屏诊断) |
| 2026-10-30 | 手机卡片抽屉 | 打开卡片后闪一下、关闭后卡片空白、详情白帧、背景尺寸跳变、底部工具栏、遮罩、图层重绘、Vaul | [手机抽屉打开结束闪一下](2026-10-29-card-state-flash-release/diagnosis-phone-drawer.md) |
| 2026-10-29 | Web 旧速记流程 | 记一笔已删除仍进入速记编辑、内联编辑残留、自动保存 | [删除速记专属流程](2026-10-29-quick-capture-removal/README.md) |
| 2026-10-29 | 本地同步测试 | local-sync、备注冲突、bulk tags、editorLayer、旧测试模拟 | [发布检查诊断](2026-10-29-product-refresh/README.md#发布检查诊断) |
| 2026-10-29 | 云端示例 | welcome-demo、loadDemo、示例写入账号、无法退出示例 | [发布产品仅使用云端数据](2026-10-29-cloud-only/README.md) |

| 2026-10-29 | MCP SDK | McpUiInitializeResultSchema、request、isError 类型错误 | [Codex 卡片引用发布](2026-10-29-codex-card-context/README.md#发布检查诊断) |

| 2026-10-29 | Web/PWA 与 Mac 性能 | 全量轮询、保存序列化、布局测量、页面重复下载 | [跨端性能优化](2026-10-29-performance/README.md) |
