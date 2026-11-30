import assert from "node:assert/strict";
import test from "node:test";

// The layout module shares the browser motion engine; provide its read-only media query.
Object.defineProperty(globalThis, "matchMedia", {
	value: () => ({ matches: false }),
	configurable: true,
});
const { columnGeometry } = await import("../../apps/web/interactions/layout.ts");

// @wu-test type=behavior | scope=Feed column layout | protects=Keep readable card columns on a medium desktop
test("a medium desktop preserves readable columns instead of packing the minimum", () => {
	const layout = columnGeometry(1240);
	assert.equal(layout.columns, 3);
	assert.equal(layout.columnWidth, 380);
	assert.equal(layout.inset, 26);
});

// @wu-test type=behavior | scope=Feed column layout | protects=Use available width on compact desktop and phone layouts
test("compact desks grow beyond four columns and a phone keeps its available width", () => {
	const compact = columnGeometry(1640, { min: 240, ideal: 280, max: 320 });
	assert.equal(compact.columns, 5);
	assert.ok(compact.columnWidth >= 300);
	assert.deepEqual(columnGeometry(288, { gap: 16 }), {
		columns: 1,
		columnWidth: 288,
		inset: 0,
	});
});

// @wu-test type=boundary | scope=Feed column layout | protects=Keep columns inside the available width across density settings
test("density breakpoints never overlap or put columns outside the container", () => {
	for (const profile of [
		{ min: 240, ideal: 280, max: 320 },
		{ min: 280, ideal: 340, max: 380 },
		{ min: 340, ideal: 400, max: 440 },
	]) {
		for (const width of [288, 358, 558, 576, 580, 600, 744, 944, 1240, 1640, 2000]) {
			const { columns, columnWidth, inset } = columnGeometry(width, profile);
			assert.ok(columns >= 1);
			assert.ok(inset >= -0.001);
			assert.ok(2 * inset + columns * columnWidth + (columns - 1) * 24 <= width + 0.001);
			if (columns > 1) assert.ok(columnWidth >= profile.min && columnWidth <= profile.max);
		}
	}
});

// @wu-test type=boundary | scope=Feed column breakpoints | protects=Avoid adding a column before readable width is available
test("adding a column requires its ideal reading width, including near the former jump", () => {
	for (const width of [1600, 1610, 1620, 1640]) {
		const result = columnGeometry(width);
		assert.equal(result.columns, 4);
		assert.equal(result.columnWidth, 380);
	}
	// Add a column only when its ideal width and gaps fit.
	for (const count of [5, 6, 7]) {
		const threshold = count * 340 + (count - 1) * 24;
		assert.equal(columnGeometry(threshold - 1).columns, count - 1);
		assert.equal(columnGeometry(threshold).columns, count);
		assert.equal(columnGeometry(threshold).columnWidth, 340);
	}
});

// @wu-test type=behavior | scope=Feed column layout | protects=Keep two usable columns in narrow desktop windows
test("narrow desktop windows retain two usable columns", () => {
	for (const width of [632, 652]) {
		const result = columnGeometry(width, { gap: 20 });
		assert.equal(result.columns, 2);
		assert.ok(result.columnWidth >= 280);
	}
});

// @wu-test type=behavior | scope=Feed fill layout | protects=Fill desktop width while preserving the column count
test("desktop fill uses the whole width without changing the column-count rule", () => {
	for (const windowWidth of [900, 1440, 2200]) {
		const width = windowWidth - 24;
		const layout = columnGeometry(width, { fill: true });
		assert.equal(layout.columns, columnGeometry(width).columns);
		assert.ok(Math.abs(layout.inset) < 0.001);
		assert.ok(
			Math.abs(layout.columns * layout.columnWidth + (layout.columns - 1) * 24 - width) < 0.001,
		);
	}
});

// @wu-test type=behavior | scope=Feed card resizing | protects=Release stale card height when column width changes | debt=impl-detail
test("resizing cards releases the height held for content updates", async () => {
	const { JSDOM } = await import("jsdom");
	const { FeedLayout } = await import("../../apps/web/interactions/layout.ts");
	const dom = new JSDOM(
		'<div id="feed-grid"><article class="feed-item" style="width:340px;min-height:229px"></article></div>',
	);
	const previous = Object.fromEntries(
		["window", "document", "getComputedStyle"].map((key) => [
			key,
			Object.getOwnPropertyDescriptor(globalThis, key),
		]),
	);
	for (const [key, value] of Object.entries({
		window: dom.window,
		document: dom.window.document,
		getComputedStyle: dom.window.getComputedStyle.bind(dom.window),
	}))
		Object.defineProperty(globalThis, key, { configurable: true, value });
	try {
		const grid = dom.window.document.querySelector("#feed-grid")!;
		const card = grid.firstElementChild as HTMLElement;
		let width = 340;
		Object.defineProperty(grid, "clientWidth", { get: () => width });
		const layout = Object.create(FeedLayout.prototype);
		layout.container = grid;
		layout.layout();
		assert.equal(card.style.minHeight, "229px", "same-width updates retain their anchor");
		width = 358;
		layout.layout();
		assert.equal(card.style.minHeight, "", "a new width must use the content's new height");
	} finally {
		for (const [key, descriptor] of Object.entries(previous)) {
			if (descriptor) Object.defineProperty(globalThis, key, descriptor);
			else Reflect.deleteProperty(globalThis, key);
		}
		dom.window.close();
	}
});

// @wu-test type=behavior | scope=Phone feed reflow | protects=Keep phone cards positioned correctly after interrupting desktop animation | debt=impl-detail
test("phone reflow lays out immediately and cancels a running desktop FLIP", async () => {
	const { JSDOM } = await import("jsdom");
	const { FeedLayout } = await import("../../apps/web/interactions/layout.ts");
	const { MotionEngine } = await import("../../apps/web/interactions/motion.ts");
	const dom = new JSDOM('<div id="feed-grid"><article class="feed-item"></article></div>');
	const previous = Object.fromEntries(
		["window", "document", "getComputedStyle"].map((key) => [
			key,
			Object.getOwnPropertyDescriptor(globalThis, key),
		]),
	);
	for (const [key, value] of Object.entries({
		window: dom.window,
		document: dom.window.document,
		getComputedStyle: dom.window.getComputedStyle.bind(dom.window),
	}))
		Object.defineProperty(globalThis, key, { configurable: true, value });
	const originalFlip = MotionEngine.flip;
	let flips = 0;
	MotionEngine.flip = () => flips++;
	try {
		const grid = dom.window.document.querySelector("#feed-grid")!;
		const card = grid.firstElementChild as HTMLElement;
		Object.defineProperty(grid, "clientWidth", { value: 358 });
		Object.defineProperty(card, "offsetHeight", { value: 120 });
		const layout = Object.create(FeedLayout.prototype);
		layout.container = grid;
		dom.window.innerWidth = 651;
		layout.layout(true);
		assert.equal(flips, 1, "desktop layout still animates");
		let cancelled = false;
		MotionEngine.layoutAnimations.set(card, { cancel: () => (cancelled = true) });
		dom.window.innerWidth = 650;
		layout.layout(true);
		assert.equal(flips, 1, "phone layout must not start a new FLIP");
		assert.equal(cancelled, true);
		assert.equal(MotionEngine.layoutAnimations.has(card), false);
		assert.equal(card.style.top, "0px");
		assert.equal(card.style.width, "358px");
		assert.equal(grid.style.height, "120px");
	} finally {
		MotionEngine.flip = originalFlip;
		for (const [key, descriptor] of Object.entries(previous)) {
			if (descriptor) Object.defineProperty(globalThis, key, descriptor);
			else Reflect.deleteProperty(globalThis, key);
		}
		dom.window.close();
	}
});

// @wu-test type=behavior | scope=Live feed resizing | protects=Keep cards at the current width without replaying motion or losing focus
test("live resizing uses the latest width once per frame and preserves the active card", async () => {
	const { JSDOM } = await import("jsdom");
	const { FeedLayout } = await import("../../apps/web/interactions/layout.ts");
	const { MotionEngine } = await import("../../apps/web/interactions/motion.ts");
	const dom = new JSDOM(
		'<div id="feed-grid">' +
			'<article class="feed-item"><input value="draft"></article>'.repeat(4) +
			"</div>",
	);
	const frames = new Map<number, FrameRequestCallback>();
	let frameId = 0;
	let notifyResize: (entries: { contentRect: { width: number } }[]) => void;
	const globals = {
		window: dom.window,
		document: dom.window.document,
		getComputedStyle: dom.window.getComputedStyle.bind(dom.window),
		requestAnimationFrame: (callback: FrameRequestCallback) => {
			frames.set(++frameId, callback);
			return frameId;
		},
		ResizeObserver: class {
			constructor(callback: typeof notifyResize) {
				notifyResize = callback;
			}
			observe() {}
		},
	};
	const previous = Object.fromEntries(
		Object.keys(globals).map((key) => [key, Object.getOwnPropertyDescriptor(globalThis, key)]),
	);
	for (const [key, value] of Object.entries(globals))
		Object.defineProperty(globalThis, key, { configurable: true, value });
	const originalFlip = MotionEngine.flip;
	let flips = 0;
	MotionEngine.flip = () => flips++;
	try {
		const grid = dom.window.document.querySelector("#feed-grid") as HTMLElement;
		const cards = [...grid.children] as HTMLElement[];
		const input = cards[0].querySelector("input")!;
		let width = 1200;
		let measurements = 0;
		Object.defineProperty(grid, "clientWidth", { get: () => width });
		for (const card of cards)
			Object.defineProperty(card, "offsetHeight", {
				get: () => {
					measurements++;
					return 120;
				},
			});
		const layout = new FeedLayout(grid);
		layout.layout();
		input.focus();
		input.setSelectionRange(1, 3);
		let cancelled = false;
		MotionEngine.layoutAnimations.set(cards[0], { cancel: () => (cancelled = true) });
		let fadeCancelled = false;
		MotionEngine.layoutFades.set(cards[0], { cancel: () => (fadeCancelled = true) });
		let unrelatedCancelled = false;
		MotionEngine.contentAnimations.set(input, { cancel: () => (unrelatedCancelled = true) });
		measurements = 0;
		layout.schedule(true);
		for (const nextWidth of [1100, 1000, 900]) {
			width = nextWidth;
			dom.window.innerWidth = nextWidth + 24;
			dom.window.dispatchEvent(new dom.window.Event("resize"));
			notifyResize([{ contentRect: { width } }]);
		}
		layout.schedule(true);
		assert.equal(frames.size, 1, "resize bursts should share one paint");
		const paint = () => {
			const pending = [...frames.values()];
			frames.clear();
			for (const callback of pending) callback(0);
		};
		paint();
		assert.equal(measurements, cards.length, "each card is measured once at the latest width");
		assert.equal(cards[0].style.width, "438px");
		assert.equal(cards[3].style.left, "462px");
		assert.equal(cards[3].style.top, "144px");
		assert.equal(cancelled, true, "the previous layout animation must release the card");
		assert.equal(fadeCancelled, true, "the previous width fade must release the card text");
		assert.equal(unrelatedCancelled, false, "resizing must preserve unrelated feedback");
		assert.equal(flips, 0, "live resizing must not restart movement or content fades");
		notifyResize([{ contentRect: { width } }]);
		assert.equal(frames.size, 0, "the observer must not repeat a completed resize");

		width = 840;
		notifyResize([{ contentRect: { width } }]);
		paint();
		assert.equal(cards[0].style.width, "408px", "embedded container changes also render");
		layout.schedule(true);
		paint();
		assert.equal(flips, cards.length, "ordinary content reordering still animates");
		flips = 0;
		width = 358;
		dom.window.innerWidth = 390;
		dom.window.dispatchEvent(new dom.window.Event("resize"));
		paint();
		assert.equal(cards[3].style.left, "0px");
		assert.equal(cards[3].style.top, "432px");
		assert.equal(flips, 0);
		assert.equal(grid.firstElementChild, cards[0]);
		assert.equal(dom.window.document.activeElement, input);
		assert.equal(input.value, "draft");
		assert.deepEqual([input.selectionStart, input.selectionEnd], [1, 3]);
	} finally {
		MotionEngine.flip = originalFlip;
		for (const [key, descriptor] of Object.entries(previous)) {
			if (descriptor) Object.defineProperty(globalThis, key, descriptor);
			else Reflect.deleteProperty(globalThis, key);
		}
		dom.window.close();
	}
});
