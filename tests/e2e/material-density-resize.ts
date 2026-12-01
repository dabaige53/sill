import assert from "node:assert/strict";

async function geometry(page: any) {
	return page.locator(".feed-card").evaluateAll((nodes: HTMLElement[]) =>
		nodes.map((node) => {
			const r = node.getBoundingClientRect();
			return { left: r.left, right: r.right, top: r.top, bottom: r.bottom, width: r.width };
		}),
	);
}

// @wu-test type=behavior | scope=card layout geometry | protects=prevent cards from overlapping or overflowing the viewport
export async function noOverflow(page: any, width: number, frame?: any) {
	const boxes = frame?.boxes || (await geometry(page));
	const details = JSON.stringify(frame || { width, boxes });
	assert.ok(
		boxes.every((box: any) => box.left >= 0 && box.right <= width),
		`cards leave the viewport: ${details}`,
	);
	for (let i = 0; i < boxes.length; i++)
		for (let j = i + 1; j < boxes.length; j++) {
			const a = boxes[i],
				b = boxes[j];
			assert.ok(
				a.right <= b.left + 1 ||
					b.right <= a.left + 1 ||
					a.bottom <= b.top + 1 ||
					b.bottom <= a.top + 1,
				`cards overlap: ${details}`,
			);
		}
	assert.ok(
		frame
			? frame.scrollWidth <= frame.innerWidth
			: await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth),
		`horizontal page overflow: ${details}`,
	);
	return boxes;
}

export async function checkLiveWindowResize(page: any) {
	const title = page.locator('[data-card="review-digest"] .card-title-button');
	const held = await title.elementHandle();
	await title.focus();
	await page.evaluate(async () => {
		document.documentElement.dataset.inputModality = "pointer";
		await new Promise<void>((resolve) => requestAnimationFrame(() => resolve()));
		await Promise.all(
			[...document.querySelectorAll(".feed-item")]
				.flatMap((node) => node.getAnimations({ subtree: true }))
				.map((animation) => animation.finished.catch(() => {})),
		);
		// Resize before the preference change's width fade has finished.
		window.__app.setPref("density", "compact");
	});
	for (const width of [1280, 1180, 1060, 940, 780, 1320]) {
		// CDP can return before the browser dispatches resize. Capture the first paint
		// after that event, not a later frame selected by polling for settled geometry.
		await page.evaluate((targetWidth: number) => {
			(window as any).__resizeFrame = new Promise((resolve) => {
				const resized = () => {
					if (innerWidth !== targetWidth) return;
					window.removeEventListener("resize", resized);
					requestAnimationFrame(() => {
						const grid = document.getElementById("feed-grid");
						const cards = [...grid.querySelectorAll<HTMLElement>(".feed-card")];
						resolve({
							requestedWidth: targetWidth,
							innerWidth,
							scrollWidth: document.documentElement.scrollWidth,
							gridWidth: grid.clientWidth,
							observedWidth: window.__app.layout.observedWidth,
							layoutFrame: window.__app.layout.frame,
							boxes: cards.map((node) => {
								const r = node.getBoundingClientRect();
								return {
									id: node.dataset.card,
									left: r.left,
									right: r.right,
									top: r.top,
									bottom: r.bottom,
									width: r.width,
									transform: getComputedStyle(node).transform,
								};
							}),
							pending: cards.flatMap((node) =>
								node
									.getAnimations({ subtree: true })
									.filter((animation) => animation.playState === "running")
									.map((animation) => animation.effect?.getComputedTiming().duration),
							),
						});
					});
				};
				window.addEventListener("resize", resized);
			});
		}, width);
		await page.setViewportSize({ width, height: 900 });
		const frame = await page.evaluate(() => (window as any).__resizeFrame);
		await noOverflow(page, width, frame);
		assert.deepEqual(
			frame.pending,
			[],
			`cards and their text must not chase a resized window: ${JSON.stringify(frame)}`,
		);
		assert.equal(
			await held.evaluate(
				(node: HTMLElement) => node.isConnected && node === document.activeElement,
			),
			true,
			"resizing replaced the active card or moved focus",
		);
	}
	const sizes = await page.evaluate(() => {
		const card = document.querySelector<HTMLElement>('[data-card="review-note"]');
		window.__app.setPref("cardTextSize", "large");
		window.__app.setPref("cardPadding", "roomy");
		const large = card.getBoundingClientRect().height;
		window.__app.setPref("cardTextSize", "small");
		window.__app.setPref("cardPadding", "compact");
		return {
			large,
			small: card.getBoundingClientRect().height,
			retained: card === document.querySelector('[data-card="review-note"]'),
		};
	});
	assert.ok(
		sizes.small < sizes.large,
		"smaller text and padding must shrink the card immediately",
	);
	assert.equal(sizes.retained, true, "layout preferences must retain the card node");
}
