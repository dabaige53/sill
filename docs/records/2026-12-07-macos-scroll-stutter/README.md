# Mac 首页与详情页上下滑动卡顿（1.2.49 复查）

## 问题与状态

状态：已修复待验证（定向单测、Swift 格式检查与文件结构检查已通过；真机录屏与复测待安装新构建后确认）。最近检查：2026-12-08。

用户安装 `Sill 1.2.49`（arm64 internal DMG）后，上下滑动首页卡片流和详情页正文仍然感觉卡顿、不够流畅。

## 环境与触发

- macOS 27.2.1（26B131，Apple Silicon 10 核，24 GB 内存），Sill `1.2.49`，真实账号（36 张可见卡片）。
- 触发：在首页卡片列表上下滑动，以及打开卡片预览 / 全屏阅读后上下滑动。
- 预期：上下滑动平顺跟手、打开长文无明显主线程停顿。
- 实际：追踪显示无业务读写期间进程 CPU 持续偏高，打开卡片后触发一次主线程延迟。

## 定位依据

**应用内性能追踪（已观察）**：用户提供的追踪目录 `~/Library/Logs/Sill/Performance/17993CB2-E7E3-4B3E-AE38-85A6936170AC`（未入库，13.35s，丢弃事件 0）：

- 应用层数据计算耗时极低：`feedRebuild` 4 次最大 0.63ms、`openCard` 3 次最大 0.095ms、`snapshotDiff` 最大 0.40ms、`snapshotApply` 最大 0.11ms。
- 首页纯滚动阶段（0–3.1s，无任何读写或重建事件），Sill 进程自身 CPU 持续占 22.2%–27.5%。
- 打开并滚动详情页阶段（5.3–11.8s），Sill 进程自身 CPU 持续占 31.9%–49.3%，高于首页滚动。
- 第 2 次打开卡片（6.583s `openCard` → 6.621s `viewAppeared`）后在 6.663s 记录到一次 `main_thread_delay: 61.2ms`。

**源码与历史记录对照（已确认）**：结合历史采样记录（[Mac 卡片列表滚动卡顿](../2026-11-03-macos-feed-scroll/README.md)、[Mac 打开长文卡片卡顿](../2026-11-05-macos-long-article-open/README.md)）逐项核对 `1.2.49` 滚动热路径：

1. **首页每滚动一帧仍触发大量 SwiftUI 几何观察**：
   - [FeedView.swift](../../../apps/apple/macOS/Feed/FeedView.swift) 整页 `VStack` 挂着 `.onGeometryChange` 实时写 `reader.feedContentOrigin`，每移动 1px（最高 120Hz）都会触发 SwiftUI 几何回调。
   - [ReaderOverlay.swift](../../../apps/apple/macOS/Reader/ReaderOverlay.swift) `CardGeometrySource` 给全部 36 张卡片都挂了 `.onGeometryChange`，而 `MasonryLayout` 布局阶段本来就已经算出了每张独立卡片的准确 `CGRect`。
   - [RemoteImage.swift](../../../apps/apple/macOS/Design/RemoteImage.swift) 的 `.onGeometryChange` 在图片进入视口或加载完成后仍留在视图树中，滚动时仍需逐帧求值闭包。
   - [RecipeBody.swift](../../../apps/apple/macOS/Feed/RecipeBody.swift) 音视频进度条 `timeline` 仍使用 `GeometryReader`。
2. **滚动事件链路每帧分配与起手第 0 帧漏网**：
   - [Chrome.swift](../../../apps/apple/macOS/Shell/Chrome.swift) 与 [ReaderScroll.swift](../../../apps/apple/macOS/Reader/ReaderScroll.swift) 注册 `NSView.boundsDidChangeNotification` 时传入了 `queue: .main`，每帧都会分配 `BlockOperation` 并经由 `OperationQueue.main` 异步调度，而不是在主线程内联同步处理（`queue: nil`）。
   - `FeedMoving`、顶栏恢复与 `ReaderScroll.tools` 每帧都取消并重新创建 `DispatchWorkItem` 定时器（120–240 次/秒）。
   - 滚轮起手时 `FeedScroll.receive` 没有先调用 `moving.moved()`，导致 AppKit 移动第 1 帧时 `moving.active` 仍为 `false`，悬停命中测试（`HoverResponder`）在每次起手第 1 帧照常遍历全部卡片。
3. **详情页滚动每帧触发 120Hz SwiftUI `@Observable` 更新与缺少悬停暂停**：
   - [ReaderScroll.swift](../../../apps/apple/macOS/Reader/ReaderScroll.swift) 每帧写入 `@Observable` 属性 `motion.progress`（即便预览模式根本不渲染进度条），导致每帧触发 SwiftUI 视图图事务。
   - [PreviewSheet.swift](../../../apps/apple/macOS/Reader/PreviewSheet.swift) 滚动期间没有对 `ReaderContent` 暂停悬停命中测试；全屏模式仍挂着内容高度 `.onGeometryChange`；[DetailRows.swift](../../../apps/apple/macOS/Reader/DetailRows.swift) `firstRow()` 仍使用 `GeometryReader`。
4. **`MarkdownNSTextView` 打开重复排版与滚动瓦片重算**：
   - [MarkdownText.swift](../../../apps/apple/macOS/Reader/MarkdownText.swift) 将 `outline` 放进 `Signature`，预览与全屏切换时会整篇重建 `NSAttributedString`；打开时 `updateNSView`、`sizeThatFits`、`layout()`、`viewDidMoveToWindow()` 多次触发 `ensureLayout` 与标题坐标上报（对应追踪里 `openCard` 后的 61.2ms 主线程延迟）。
   - `drawBackground(in:)` 在滚动绘制每块瓦片时都遍历全文全部 `decorations`，逐个调用 `NSLayoutManager.glyphRange` 和 `boundingRect`。
   - `drawsBackground = false` 使整块长文 `NSTextView` 非不透明，无法走 AppKit 不透明瓦片合成快路径；且未关闭尺规、字板、拼写和语法检查等无关子系统。

**未确认项**：本次未使用 Instruments Time Profiler 挂载用户真机进程，窗口合成层（WindowServer 对 `TopBar` 材质与 Liquid Glass 的 GPU 实时模糊）在当前机器上的具体占比尚未单独采样。

## 处理情况

已修改源码：

- **首页零滚动几何观察与按需坐标**：移除 [FeedView.swift](../../../apps/apple/macOS/Feed/FeedView.swift) 整页 `VStack` 的 `.onGeometryChange`，改为在 [Chrome.swift](../../../apps/apple/macOS/Shell/Chrome.swift) `FeedScroll.contentOriginInWindow()` 中按需换算坐标并由 [Reader.swift](../../../apps/apple/macOS/Model/Reader.swift) 仅在打开/关闭卡片时查询；[MasonryLayout.swift](../../../apps/apple/macOS/Feed/MasonryLayout.swift) 在布局完成后直接回报独立卡片 `CGRect`，移除独立卡片的 `.onGeometryChange`（仅展开的 `OpenStack` 保留测量）；[RemoteImage.swift](../../../apps/apple/macOS/Design/RemoteImage.swift) 进入视口或加载后卸载 `.onGeometryChange`；[CardTile.swift](../../../apps/apple/macOS/Feed/CardTile.swift) 未选中时不挂载空选框层；[RecipeBody.swift](../../../apps/apple/macOS/Feed/RecipeBody.swift) `timeline` 改用 `scaleEffect` 去掉 `GeometryReader`。
- **滚动通知内联、定时器合并与起手第 0 帧静音**：[Chrome.swift](../../../apps/apple/macOS/Shell/Chrome.swift) 与 [ReaderScroll.swift](../../../apps/apple/macOS/Reader/ReaderScroll.swift) 将 `boundsDidChangeNotification` 改为 `queue: nil`；`FeedMoving`、顶栏恢复与工具栏恢复改为单一定时器截止时间合并；`FeedScroll.receive` 与 `ReaderScroll.receive` 在垂直滚轮事件到达时先调用 `moving.moved()`。
- **详情页进度条直驱 `CALayer` 与悬停暂停**：[ReaderScroll.swift](../../../apps/apple/macOS/Reader/ReaderScroll.swift) 将 `ReaderMotion.progress` 标为 `@ObservationIgnored`，通过回调直推 [ReaderPage.swift](../../../apps/apple/macOS/Reader/ReaderPage.swift) 的 `CALayer` 进度条（禁用隐式动画，0 SwiftUI 重绘）；[PreviewSheet.swift](../../../apps/apple/macOS/Reader/PreviewSheet.swift) 接入 `RestingHover`，全屏模式卸载高度 `.onGeometryChange`；[DetailRows.swift](../../../apps/apple/macOS/Reader/DetailRows.swift) 用 `onGeometryChange` 替换 `GeometryReader`；[ReaderOverlay.swift](../../../apps/apple/macOS/Reader/ReaderOverlay.swift) 全屏静止后跳过冗余底色层且保持视图身份不变。
- **`MarkdownNSTextView` 不透明瓦片与装饰缓存**：[MarkdownText.swift](../../../apps/apple/macOS/Reader/MarkdownText.swift) 从 `Signature` 移除 `outline`；关闭无关编辑器子系统并启用不透明背景（同步深浅色外观）；按 `(内容版本, 宽度)` 缓存装饰矩形，使 `drawBackground(in:)` 滚动时零 `NSLayoutManager` 查询；对 `reportHeadingOffsets()` 做 `(版本, 宽度, 文档高度)` 去重。

## 验证与后续

- 定向测试：`swift test --package-path apps/apple --filter "MotionFlowTests|WorkspaceTests"` 通过（`MotionFlowTests` 与 `WorkspaceTests` 共 40 项，含新增的 `readerScrollPushesProgressToLayerCallbackAndPausesHover`、`readerCardFrameUsesOnDemandFeedOriginProvider`）。
- 静态与结构检查：修改涉及的 15 个 Swift 文件通过 `swift format lint --strict`；仓库通过 `npm run files:check`。
- 未覆盖范围：未执行完整测试套件，未在真机安装新 DMG 实测滚动帧率与 CPU。

## 1.2.50 真机录屏复查与动画修复（2026-12-07）

安装 `1.2.50` 后的 60fps 真机录屏（21.98s，临时抽帧分析未入库）发现 4 处过渡动画与封面闪烁问题：

1. **打开/关闭飞行期间 `MarkdownNSTextView` 白色正文溢出卡片框**：`MarkdownNSTextView` 为 AppKit `NSView`，不受 SwiftUI `.clipShape` / `.opacity` 裁切控制；在 `1.2.50` 开启 `drawsBackground = true` 后，缩回卡片时实心白底正文直接探出卡片压在邻居卡片上。
2. **放大/缩小交接时封面图闪纯灰**：[ReaderContent.swift](../../../apps/apple/macOS/Reader/ReaderContent.swift) 的 `articleCover` 及外层 `if page` 分支在切换全屏时销毁并重建 `RemoteImage`，且 [RemoteImageLoader.swift](../../../apps/apple/macOS/Design/RemoteImageLoader.swift) 缺少按 URL 同步读取已解码缓存的入口。
3. **带目录文章放大首帧左侧标题裁切、缩小时横向跳变**：全屏出现右侧目录后正文整体左移 142pt，[ReaderOverlay.swift](../../../apps/apple/macOS/Reader/ReaderOverlay.swift) `CardFlightSurface` 未做水平过渡补偿。
4. **全屏直接关闭回落时露出左白边并裁掉标题左半边**：全屏页关闭时正文淡出过慢，窗口缩至卡片宽度时把左侧全屏留白裁进卡片。

处理情况：

- [ReaderScroll.swift](../../../apps/apple/macOS/Reader/ReaderScroll.swift) 增加 `updateFlightClip(_:)`，在飞行动画期间直接给 `NSScrollView` 的 `CALayer` 设置与 `CardFlightSurface` 同步的硬件 `mask`（无 1 帧滞后）和 `alphaValue`，静止后移除 `mask` 保持滚动零开销；`ReaderScrollProbe` 在窗口已挂载时同步连接。
- [ReaderOverlay.swift](../../../apps/apple/macOS/Reader/ReaderOverlay.swift) 与 [PreviewSheet.swift](../../../apps/apple/macOS/Reader/PreviewSheet.swift) 接入飞行裁切同步、带目录文章放大缩小的 `outlineShift` 水平插值补偿，以及全屏直接关闭时提前淡出正文。
- [ReaderContent.swift](../../../apps/apple/macOS/Reader/ReaderContent.swift) 将 `articleCover` 与其边距合并为单一视图分支以保留 `RemoteImage` 身份；[RemoteImageLoader.swift](../../../apps/apple/macOS/Design/RemoteImageLoader.swift) 与 [RemoteImage.swift](../../../apps/apple/macOS/Design/RemoteImage.swift) 为允许缓存（非 `no-store`）的图片增加同步首帧兜底（含封面分辨率回退，退出账号同步清空）。
- 补充回归测试 `MotionFlowTests.readerScrollClipsAppKitLayerOnlyDuringFlight` 与 `RemoteImageLoaderTests.synchronousCacheReturnsCoverFallbackForReadingSizeAndRespectsNoStore`。
- 下一步：用户确认后发布 `v1.2.51` 新 DMG 在真机复验过渡动画与滚动手感。

## 2026-12-08 深度架构优化（滑动与打开流畅性）

源码复查 `1.2.53` 热路径发现仍存在多处导致首页滑动掉帧、开卡/放大停顿及全屏滚动偏重的结构性瓶颈：

1. **壳层观察连锁与顶栏/底栏几何回流**：[DesktopView.swift](../../../apps/apple/macOS/Shell/DesktopView.swift) 顶层直接读取 `reader.shown`、`panels.kind`、`shell.menu`、`shell.searchFrame`、`drag`、`ai`、`selection` 及多项 `.onChange`，且 [SearchField.swift](../../../apps/apple/macOS/Shell/SearchField.swift) 与 [AIDock.swift](../../../apps/apple/macOS/Shell/AIDock.swift) 在顶栏/底栏随滚动收起动画期间持续通过 `.onGeometryChange` 写回全局坐标，导致滚动收起或开/关卡片时整棵 `DesktopView` 与 `FeedView` 反复重建；[Chrome.swift](../../../apps/apple/macOS/Shell/Chrome.swift) `FeedScroll.scrolled` 残留了每帧 `restWork?.cancel(); restWork = nil`，使顶栏收起期间仍按 120Hz 重建定时器。
2. **瀑布流全量重测与卡片离屏渲染**：[MasonryLayout.swift](../../../apps/apple/macOS/Feed/MasonryLayout.swift) `updateCache` 每次子视图或状态变化都清空 `measuredHeights`，触发全部卡片重跑 `sizeThatFits`；[CardTile.swift](../../../apps/apple/macOS/Feed/CardTile.swift) 与 [Shadow.swift](../../../apps/apple/macOS/Design/Shadow.swift) 对单张卡片链式叠加两层 `.shadow()` 触发离屏阴影光栅化，且每卡挂载独立 Combine `didResignActiveNotification` 订阅；[FeedRefresh.swift](../../../apps/apple/macOS/Model/FeedRefresh.swift) 与 [ReaderScroll.swift](../../../apps/apple/macOS/Reader/ReaderScroll.swift) `FinishRing` 在空闲态仍保持玻璃/浮层阴影挂载；[Icon.swift](../../../apps/apple/macOS/Design/Icon.swift) 每次求值重复计算贝塞尔 `boundingRect`。
3. **开卡与放大同步阻塞及 120Hz 飞行重算**：[MarkdownText.swift](../../../apps/apple/macOS/Reader/MarkdownText.swift) 每次打开/缩放都同步重建整篇 `NSAttributedString`（未用 `beginEditing`、无字体/段落池化、无缓存）并在 `measureHeight` 与首帧 `drawBackground` 同步触发整篇 `NSLayoutManager.ensureLayout` 和全量装饰解析；[PreviewSheet.swift](../../../apps/apple/macOS/Reader/PreviewSheet.swift) 即使长文必满预览高度仍等待隐藏几何回传后才起飞；[ReaderOverlay.swift](../../../apps/apple/macOS/Reader/ReaderOverlay.swift) `CardFlightSurface` 在 120Hz 飞行期每帧重算 `CardTransitionFace`、四层阴影及 `.onChange` 事务；全屏阅读稳定后底层首页与顶栏材质仍在后台参与合成。

处理情况：

- **壳层观察隔离与空闲浮层卸载**：拆分 [DesktopView.swift](../../../apps/apple/macOS/Shell/DesktopView.swift) 顶层观察作用域（`DesktopFeedHost`、`DesktopBackdropGate`、`DesktopBottomRail`、`DesktopObservers` 等）；仅在聚焦/拖拽/展开态挂载 [SearchField.swift](../../../apps/apple/macOS/Shell/SearchField.swift) 与 [AIDock.swift](../../../apps/apple/macOS/Shell/AIDock.swift) 全局几何监听；修复 [Chrome.swift](../../../apps/apple/macOS/Shell/Chrome.swift) `restWork` 合并逻辑；空闲时卸载 [FeedRefresh.swift](../../../apps/apple/macOS/Model/FeedRefresh.swift) 玻璃球与 [ReaderScroll.swift](../../../apps/apple/macOS/Reader/ReaderScroll.swift) `FinishRing`；新增 `Reader.coversWindow` 在全屏阅读落稳后跳过底层首页与顶栏模糊合成，并在缩小/关闭首帧同步恢复。
- **瀑布流按版本缓存与卡片渲染提速**：[MasonryLayout.swift](../../../apps/apple/macOS/Feed/MasonryLayout.swift) 引入 `FeedItemVersion` 按卡缓存高度，状态变更与图片加载不再全量重测；[Shadow.swift](../../../apps/apple/macOS/Design/Shadow.swift) 提供兄弟层解析阴影 `AnalyticRoundedSurface` 消除链式离屏阴影；[CardTile.swift](../../../apps/apple/macOS/Feed/CardTile.swift) 合并 `didResignActiveNotification` 为 `PointerRouter` 单例监听；[Icon.swift](../../../apps/apple/macOS/Design/Icon.swift) 预计算 `bounds` 并为单层图标走单 `Shape` 快路径；移除 [FeedView.swift](../../../apps/apple/macOS/Feed/FeedView.swift) `StackTile` 的 `.onGeometryChange`、[CardBodies.swift](../../../apps/apple/macOS/Feed/CardBodies.swift) `PhotoGrid` 的 `GeometryReader` 及 `CardHead`/`MetaRow` 的 `AnyView`。
- **开卡零停顿与长文非阻塞排版**：[MarkdownText.swift](../../../apps/apple/macOS/Reader/MarkdownText.swift) 新增 `MarkdownTextCache`（退出登录自动清空）、O(1) `Signature`、`beginEditing` + 字体/段落样式池化、长文首屏前缀即时排版 + 4ms 分片渐进排版、以及按可见区域二分查找的惰性装饰缓存；[PreviewSheet.swift](../../../apps/apple/macOS/Reader/PreviewSheet.swift) 长文预览首帧直接起飞并在滚动期暂停高度 `.onGeometryChange`；[DetailRows.swift](../../../apps/apple/macOS/Reader/DetailRows.swift) 首行测高一次后卸载并在全屏停用；[ReaderOverlay.swift](../../../apps/apple/macOS/Reader/ReaderOverlay.swift) 对 `CardTransitionFace` 做 `Equatable` + `.drawingGroup()` GPU 纹理缓存、飞行期改用单层插值解析阴影并移除 120Hz `.onChange`；[ReaderScroll.swift](../../../apps/apple/macOS/Reader/ReaderScroll.swift) 批量写入目录偏移、改用 O(1)+二分查找更新当前章节并节流进度写回；[Workspace.swift](../../../apps/apple/macOS/Model/Workspace.swift) 维护 `remindableOrder` 避免每秒扫描全部卡片。

验证结果：

- 定向测试：`swift test --package-path apps/apple --filter "MotionFlowTests|WorkspaceTests|AppearanceTests"` 全部通过（`AppearanceTests`、`MotionFlowTests`、`WorkspaceTests` 49 项 + `CloudWorkspaceTests` 17 项，含新增的 `readerCoversWindowOnlyWhenFullscreenIsSettled`、`readerScrollEnsuresLayoutOnOutlineClickAndTracksActiveHeading`、`markdownTextViewMeasuresLongDocumentProgressivelyAndCachesExactHeight`）。
- 静态与结构检查：本次修改的全部 24 个 Swift 文件通过 `swift format lint --strict`；仓库通过 `npm run files:check`。
- 未验证范围：未运行完整测试套件，未在真机安装新 DMG 进行 120fps 录屏与 Time Profiler 实测。

## 2026-12-09 真机 Time Profiler 采样与硬件合成重构（1.2.54 复查）

### 定位依据（真机采样已证实）

使用 `xctrace record --template 'Time Profiler' --attach <pid> --time-limit 25s` 直接挂载运行中的 `Sill 1.2.54`（`build 1796716372`，macOS 27.2.1，真实账号），采集到 24.2s、5,234ms 主线程 1ms 调用栈样本（临时 `.trace` 文件位于会话临时目录，未入库）：

1. **首页上下滑动（`t=0..5s`，主线程 1,424ms，出现单次 209ms 连续冻结及 7 次 43–65ms 掉帧）**：
   - **CPU 文字位图重绘（占 209ms 冻结中的 139ms = 67%，滚动期合计 43.3%）**：`CA::Layer::display_if_needed` → `CGDrawingLayer.draw` → `ResolvedStyledText.StringDrawing.draw` → `NSCoreTypesetter` + `CoreNLP::MeCabSubTokenizer` + `CoreGraphics::A8_mark_constmask`。多张卡片滑入视口时，数十个 SwiftUI `Text` 图层在主线程同步做软件字形光栅化。
   - **SwiftUI `ScrollView` 每帧属性图写脏（`ScrollViewCommitMutation` 185ms + 下游 `AG::Graph` / `DisplayList.ViewUpdater` 203ms = 27.2%）**：`HostingScrollView.scrollViewDidScroll` → `ScrollViewCommitMutation.apply()` → `AG::Graph::propagate_dirty`，配合 `.safeAreaBar` 导致滚动期间持续遍历非懒加载瀑布流视图图。
   - **每卡 `.pointerStyle(.link)` 与 `.onHover` 跟踪区重算（滚动期 155ms，全过程 789ms = 15.1%）**：`displayCycleUpdateStructuralRegions` → `_NSTrackingAreaAKManager` → `cursorUpdate:` + `MultiViewResponder.containsGlobalPoints`，不受 `RestingHover` 的 `allowsHitTesting(false)` 静音。
2. **打开 / 关闭卡片与详情切换（`t=5..19s`，主线程 3,642ms，出现 8 次 52–108ms 连续主线程冻结）**：
   - **`CardFlightSurface: AnimatableModifier` 120Hz 主线程布局与重算（`NSHostingView.layout()` / `ViewGraph.render` 占 49.2%，`AttributeGraph` 占 24.6%）**：每帧改动 `.frame`、`.clipShape`、动态 `.shadow` 与 `NSScrollView.layer.mask`，同时触发 `HeadDiscs` / `ReaderToolbar` 的 Liquid Glass（`GlassEffectResolvedMaterial`、`FlexCoreInteractionModifier`）逐帧重算。
   - **开/关瞬间全桌面焦点与无障碍树递归遍历（234ms + `Reader.closeAll()` 同步 `GraphHost.flushTransactions` 40ms）**：`DesktopBackdropGate` 翻转整棵桌面的 `.accessibilityHidden` 与 `.allowsHitTesting`，叠加 `LayerView.onAppear` 无条件写 `@FocusState`，触发 `NSHostingView.updateFocusStore()` → `AccessibilityNode.updateFocusResponder()` → `MultiViewResponder.visit` 递归遍历全部卡片。

### 处理情况

- **卡片内容 GPU 纹理化**：[CardTile.swift](../../../apps/apple/macOS/Feed/CardTile.swift) `CardFace` 内层 `CardBody` 增加 `.drawingGroup()`（置于边框与兄弟解析阴影内部，悬停不重绘纹理），将文字与图标渲染从 CPU `CGDrawingLayer` 迁移至 Metal RenderBox (`RBLayer`)。
- **单点指针与手型光标路由**：[CardState.swift](../../../apps/apple/macOS/Model/CardState.swift) 增加 `hovered`；移除全部卡片上的 `.onHover`、`.modifier(HandCursor())` 和 `MasonryLayout` 上的 `RestingHover`，改为由 [CardTile.swift](../../../apps/apple/macOS/Feed/CardTile.swift) `PointerRouter` 单一监听 `.mouseMoved`/`.rightMouseDown` 结合 [Chrome.swift](../../../apps/apple/macOS/Shell/Chrome.swift) `FeedScroll.contentPoint` 和 `MasonryLayout` 已缓存的 `cardFrames` 做静止态 O(1) 命中与手型光标管理。
- **首页原生 `NSScrollView` 宿主**：[FeedView.swift](../../../apps/apple/macOS/Feed/FeedView.swift) 以 `NativeFeedScrollView` 替换 SwiftUI `ScrollView`，并由 [MasonryLayout.swift](../../../apps/apple/macOS/Feed/MasonryLayout.swift) `onHeight` 驱动 `documentView` 尺寸；[DesktopView.swift](../../../apps/apple/macOS/Shell/DesktopView.swift) 统一使用 `DesktopTopBar` 叠层，切断 `HostingScrollView.scrollViewDidScroll` → `ScrollViewCommitMutation` 每帧属性图同步。
- **消除开/关全树焦点与无障碍遍历**：[DesktopView.swift](../../../apps/apple/macOS/Shell/DesktopView.swift) `DesktopBackdropGate` 仅在 VoiceOver 开启时切换 `.accessibilityHidden`，移除与 `ReaderBackdrop` / `PanelOverlay` 重复的 `.allowsHitTesting`；[ReaderOverlay.swift](../../../apps/apple/macOS/Reader/ReaderOverlay.swift) `LayerView` 仅在 `Keyboard.focusVisible` 时主动聚焦。
- **Core Animation 硬件弹簧飞行宿主**：[ReaderOverlay.swift](../../../apps/apple/macOS/Reader/ReaderOverlay.swift)、[PreviewSheet.swift](../../../apps/apple/macOS/Reader/PreviewSheet.swift) 与 [Reader.swift](../../../apps/apple/macOS/Model/Reader.swift) 将 `CardFlightSurface` 从 120Hz `AnimatableModifier` 重构为 `CardFlightHost`（`CASpringAnimation` 直接驱动 `bounds`/`position`/`cornerRadius`/`shadow`/`opacity`，以原生 `masksToBounds` 硬件裁切 `NSScrollView`，并按需读取 `CALayer.presentation()` 与校验 token 完成回调）。

### 验证与后续

- 定向测试：`swift test --package-path apps/apple --filter "MotionFlowTests|WorkspaceTests|AppearanceTests"` 通过（`AppearanceTests`、`MotionFlowTests`、`WorkspaceTests` 共 51 项，含新增的 `readerLiveSurfaceProviderAndFlightCompletionsRespectTokens` 与 `feedMovingNotifiesScrollCallbackForPointerRouter`）。
- 静态与结构检查：本次修改的全部 10 个 Swift 文件通过 `swift format lint --strict`；仓库通过 `npm run files:check`。
- 未验证范围：未运行完整测试套件，尚未打包安装新构建在真机窗口复测 `Time Profiler` 与视觉体验（尤其核对 `CardFlightHost` 阴影偏移方向、全屏直接关闭流畅度、以及卡片 `.drawingGroup()` 在深浅色与任务勾选下的清晰度）。

## 2026-12-09 `1.2.55` 真机录屏复查（性能确认 + 开关双框错位修复）

- **真机确认**：安装 `Sill 1.2.55` 后，用户反馈首页上下滑动与打开/关闭性能已恢复流畅。
- **发现并定位的画面问题**：60fps 真机录屏（5.86s，未入库）显示打开和关闭飞行期间阴影层与内容框裂成两个错位白色矩形（打开首帧内容框向左上偏半个宽高差，关闭首帧向右下偏半个宽高差）。根因是 AppKit 托管 `NSView` 图层（`clipView.layer`、`contentView.layer`）默认 `anchorPoint` 为 `(0, 0)`（`position` 对应左上角），而纯 `CALayer`（`shadowLayer`）默认 `anchorPoint` 为 `(0.5, 0.5)`（`position` 对应中心点），此前两边共用中心点差值做叠加弹簧。
- **处理与验证**：在 [ReaderOverlay.swift](../../../apps/apple/macOS/Reader/ReaderOverlay.swift) 将 `shadowLayer.anchorPoint` 统一为 `.zero`，并新增 `CardFlightSurface.layerPosition(for:anchorPoint:)` 统一按图层实际 `anchorPoint` 计算 `clipView`、`shadowLayer` 与缩放期 `contentView` 位移；在 [MotionFlowTests.swift](../../../apps/apple/DesktopTests/MotionFlowTests.swift) 新增 `cardFlightLayerPositionMatchesAnchorPoint`；`MotionFlowTests` 28 项与 `swift format lint --strict`、`npm run files:check` 通过。待发布新包后真机复验开关动画贴合度。

## 2026-12-09 `1.2.56` 真机复查（关闭 32pt 跳动、滑动惯性丢失与静态 Lint 防护）

- **真机反馈**：安装 `Sill 1.2.56` 后，双框错位已消除，但关闭卡片仍有落点跳动，且信息流上下滑动缺乏惯性、松手即停。
- **定位根因**：
  1. **关闭落点 32pt 偏移与短列表居中**：`NativeFeedScrollView` 与 `CardFlightHost` 内嵌的 `NSHostingView` 未设置 `safeAreaRegions = []` 与 `.ignoresSafeArea()`，在 `.windowStyle(.hiddenTitleBar)`（`.fullSizeContentView`）窗口下实测会继承 32pt 顶部标题栏安全区，导致信息流卡片实际渲染位置比 `MasonryLayout` 上报的 `cardFrames` 低 32pt（全屏详情关闭首帧内容也会随安全区突降 32pt 上跳；短列表缺少 `maxHeight: .infinity` 时还会在 `NSHostingView` 内垂直居中）。此外，首次在关闭阶段懒创建 `faceView` 时默认 `opacity = 1` 会立即弹出。
  2. **上下滑动无惯性**：`NativeFeedScrollView` 设置了 `hasVerticalScroller = false` 且 `verticalScrollElasticity` 保持 `.automatic`，导致 AppKit 关闭垂直滚动条基础设施与弹性回弹（`.automatic` 在无垂直滚动条时退化为 `.none`），截断触控板/鼠标惯性滑动。
- **处理与防复发 Lint**：
  - [FeedView.swift](../../../apps/apple/macOS/Feed/FeedView.swift)：`FeedHostedContent` 增加 `maxHeight: .infinity` 与 `.ignoresSafeArea()`，`NSHostingView` 设置 `safeAreaRegions = []`；`NativeFeedScrollView.makeScrollView()` 改为 `hasVerticalScroller = true`、`scrollerStyle = .overlay`、`verticalScroller = HiddenScroller()`（`alphaValue` 恒为 0、不绘制、不拦截点击、在 `layout()` 中维持 `.overlay` 不占宽度）、`verticalScrollElasticity = .allowed`、`horizontalScrollElasticity = .none`、`usesPredominantAxisScrolling = true`、`scrollsDynamically = true`。
  - [ReaderOverlay.swift](../../../apps/apple/macOS/Reader/ReaderOverlay.swift)：`contentHosting` 与 `faceView` 均设 `safeAreaRegions = []`，对应 SwiftUI 内容加 `.ignoresSafeArea()`，`CardTransitionFace` 固定 `sourceSize` 顶左对齐，懒创建 `faceView` 初始 `layer?.opacity = 0`。
  - [check-apple.ts](../../../scripts/check-apple.ts) 与 [format.ts](../../../scripts/format.ts)：新增 4 条 macOS 静态检查规则（`nested-hosting-safe-area`、`calayer-anchor-position`、`scrollview-momentum`、`flight-hit-test-passthrough`），接入 `npm run lint:apple`（同步在 GitHub Actions `macos.yml` 与本地 `npm run lint` 执行）。
- **验证**：`npm run lint:apple`、`node --import tsx --test tests/apple/check-apple.test.ts`（4 项）、`swift test --package-path apps/apple --filter "MotionFlowTests"`（30 项，含新增的 `nativeFeedScrollViewPreservesVerticalMomentumWithInvisibleOverlayScroller` 与 `nestedHostingViewWithClearedSafeAreaRegionsHasZeroTitlebarOffset`）、改动 TypeScript 文件 Biome 检查与 `tsc` 核对（零错误，仅本地未安装 `playwright` 导致 `tests/e2e` 未全量类型检查）、`npm run files:check` 全部通过。待提交并发布后在真机验证。

## 2026-12-09 `1.2.57` 真机复查（代码块底色错位、卡片流滚动速度设计与大力下拉加速修复）

- **真机反馈**：
  1. 长文章阅读中，代码块灰色圆角底色向下错位半行并覆盖下方普通段落；
  2. 信息流上下滑动偏快、缺乏面向卡片浏览的速度与减速设计；
  3. 顶部大力下拉刷新时会猛然加速下冲。
- **根因与修复**：
  1. **底色错位**（[MarkdownText.swift](../../../apps/apple/macOS/Reader/MarkdownText.swift)）：长文章在 `allowsNonContiguousLayout` 渐进排版未完成时，`resolveDecoration` 将预估 Y 坐标永久写入 `resolvedDecorations`，排版完成后既未清缓存也未触发重绘（预览模式命中高度缓存时甚至未启动渐进排版）。现改为仅在 `fullLayoutComplete == true` 后缓存，排版完成或宽高变化时清空缓存并触发 `needsDisplay`，同时用 `lineUsedVerticalSpan` 紧贴行片段 `usedRect` 计算 `.codeBox`/`.quoteBar`，避免段前后间距溢出；并在 [check-apple.ts](../../../scripts/check-apple.ts) 新增第 5 条规则 `markdown-decoration-cache`。
  2. **滑动速度与阻尼设计**（[FeedView.swift](../../../apps/apple/macOS/Feed/FeedView.swift)）：新增 `FeedScrollPacing` 与 120Hz `CADisplayLink` 滚动调度——手指按住触控板在常规阅读速度（≤1400 pt/s）保持 1:1 跟手、超快猛扫柔和压缩上限；松手惯性阶段通过双曲上限（2100 pt/s）+ 卡片桌面阻尼（`exp(-elapsed * 1.6)`）避免一划飞过二三十张卡；普通滚轮输入接入 120Hz 指数衰减惯性（`0.991/ms`）且反向立即换向；底部保留 Apple 橡皮筋回弹，双指轻触立即刹车。
  3. **大力下拉加速**（[FeedRefresh.swift](../../../apps/apple/macOS/Model/FeedRefresh.swift)、[Chrome.swift](../../../apps/apple/macOS/Shell/Chrome.swift)、[FeedView.swift](../../../apps/apple/macOS/Feed/FeedView.swift)）：下拉释放后由 `FeedRefresh.absorbingMomentum` 持续吸收本轮残留惯性事件，拉动期间不因斜向帧漏给底层滚动视图，释放回弹取消向下的负初速度过冲；`FeedClipView` 在 AppKit 层强制钳位 `y >= 0`，保证顶部只有 `FeedRefresh` 一个控制者。
- **验证**：`npm run lint:apple`、`node --import tsx --test tests/apple/check-apple.test.ts`（5 项）、`swift test --package-path apps/apple --filter "MotionFlowTests|DesktopInteractionTests"`（39 项）、`npm run files:check` 全部通过。待提交并发布新包后在真机复测手感。
