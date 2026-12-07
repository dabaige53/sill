# Mac 首页与详情页上下滑动卡顿（1.2.49 复查）

## 问题与状态

状态：已修复待验证（定向单测、Swift 格式检查与文件结构检查已通过；真机录屏与复测待安装新构建后确认）。最近检查：2026-12-07。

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
