import assert from "node:assert/strict";
import { test } from "node:test";
import { lintAppleSource } from "../../scripts/check-apple.ts";

// @wu-test type=boundary | scope=scripts/check-apple.ts nested-hosting-safe-area rule | protects=Catches nested NSHostingViews missing safeAreaRegions=[] that cause 32pt hidden-titlebar card close jumps
test("lint flags nested NSHostingView without safeAreaRegions = [] and accepts cleared ones", () => {
	const bad = `
		let hosting = NSHostingView(rootView: content)
		hosting.sizingOptions = []
		hosting.wantsLayer = true
	`;
	const badIssues = lintAppleSource("apps/apple/macOS/Feed/FeedView.swift", bad);
	assert.equal(badIssues.length, 1);
	assert.equal(badIssues[0].rule, "nested-hosting-safe-area");

	const good = `
		let hosting = NSHostingView(rootView: content)
		hosting.sizingOptions = []
		hosting.safeAreaRegions = []
		hosting.wantsLayer = true
	`;
	assert.deepEqual(lintAppleSource("apps/apple/macOS/Feed/FeedView.swift", good), []);
});

// @wu-test type=boundary | scope=scripts/check-apple.ts calayer-anchor-position rule | protects=Catches .midX/.midY position deltas and standalone CALayer missing anchorPoint=.zero that split flight boxes
test("lint flags center-point position math and standalone CALayer without anchorPoint = .zero", () => {
	const bad = `
		let shadowLayer = CALayer()
		let deltaPos = CGPoint(x: old.midX - to.midX, y: old.midY - to.midY)
		layer.add(makeAdditiveSpring(keyPath: "position", delta: deltaPos), forKey: nil)
	`;
	const rules = lintAppleSource("apps/apple/macOS/Reader/ReaderOverlay.swift", bad).map(
		(issue) => issue.rule,
	);
	assert.deepEqual(rules, ["calayer-anchor-position", "calayer-anchor-position"]);

	const good = `
		let shadowLayer = CALayer()
		shadowLayer.anchorPoint = .zero
		let oldPos = CardFlightSurface.layerPosition(for: old, anchorPoint: .zero)
		layer.add(makeAdditiveSpring(keyPath: "position", delta: oldPos), forKey: nil)
	`;
	assert.deepEqual(lintAppleSource("apps/apple/macOS/Reader/ReaderOverlay.swift", good), []);
});

// @wu-test type=boundary | scope=scripts/check-apple.ts scrollview-momentum rule | protects=Catches NSScrollView configs that disable vertical scroller or elasticity and kill trackpad momentum
test("lint flags NSScrollView with hasVerticalScroller = false or missing allowed elasticity", () => {
	const bad = `
		final class ContainerScrollView: NSScrollView {}
		scrollView.hasVerticalScroller = false
	`;
	const badRules = lintAppleSource("apps/apple/macOS/Feed/FeedView.swift", bad).map(
		(issue) => issue.rule,
	);
	assert.equal(badRules.filter((r) => r === "scrollview-momentum").length, 3);

	const good = `
		final class ContainerScrollView: NSScrollView {}
		scrollView.scrollerStyle = .overlay
		scrollView.hasVerticalScroller = true
		scrollView.verticalScrollElasticity = .allowed
	`;
	assert.deepEqual(lintAppleSource("apps/apple/macOS/Feed/FeedView.swift", good), []);
});

// @wu-test type=boundary | scope=scripts/check-apple.ts flight-hit-test-passthrough rule | protects=Ensures CardFlightHost.HostView keeps hitTest override so closing overlays pass clicks to feed
test("lint requires HostView in ReaderOverlay.swift to override hitTest", () => {
	const bad = `
		final class HostView: NSView {
			override var isFlipped: Bool { true }
		}
	`;
	const badIssues = lintAppleSource("apps/apple/macOS/Reader/ReaderOverlay.swift", bad);
	assert.equal(badIssues.length, 1);
	assert.equal(badIssues[0].rule, "flight-hit-test-passthrough");

	const good = `
		final class HostView: NSView {
			override func hitTest(_ point: NSPoint) -> NSView? { nil }
		}
	`;
	assert.deepEqual(lintAppleSource("apps/apple/macOS/Reader/ReaderOverlay.swift", good), []);
});

// @wu-test type=boundary | scope=scripts/check-apple.ts markdown-decoration-cache rule | protects=Prevents caching non-contiguous estimated decoration rects before fullLayoutComplete settles
test("lint flags unconditional resolvedDecorations caching under allowsNonContiguousLayout", () => {
	const bad = `
		layoutManager.allowsNonContiguousLayout = true
		resolvedDecorations[index] = resolved
	`;
	const badIssues = lintAppleSource("apps/apple/macOS/Reader/MarkdownText.swift", bad);
	assert.equal(badIssues.length, 1);
	assert.equal(badIssues[0].rule, "markdown-decoration-cache");

	const good = `
		layoutManager.allowsNonContiguousLayout = true
		if fullLayoutComplete { resolvedDecorations[index] = resolved }
	`;
	assert.deepEqual(lintAppleSource("apps/apple/macOS/Reader/MarkdownText.swift", good), []);
});
