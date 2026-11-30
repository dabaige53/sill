import assert from "node:assert/strict";
import { mkdir } from "node:fs/promises";
import { chromium } from "playwright";
import { startPreview } from "./helpers/preview-server.ts";

const server = await startPreview();
const { origin } = server;
let browser: any;
const fixture = {
	version: 4,
	cards: [
		{
			id: "note-polish",
			type: "note",
			kind: "capture",
			title: "让想法有处安放",
			body: "先记下来，再慢慢整理。",
			time: Date.now(),
		},
		{
			id: "note-other",
			type: "note",
			kind: "capture",
			title: "留一点阅读的时间",
			body: "卡片保留内容，工具在需要时出现。",
			time: Date.now() - 1000,
		},
	],
	items: {},
	seconds: 0,
	preferences: { onboarded: true, theme: "system", stack: false },
};
try {
	browser = await chromium.launch({
		headless: true,
		...(process.env.CHROMIUM_PATH ? { executablePath: process.env.CHROMIUM_PATH } : {}),
	});
	const page = await browser.newPage({
			viewport: { width: 1200, height: 900 },
			colorScheme: "dark",
		}),
		errors = [];
	page.on("pageerror", (error?: any) => errors.push(error.message));
	await page.addInitScript((state) => {
		localStorage.setItem("sill-preview", JSON.stringify(state));
	}, fixture);
	// @wu-test type=behavior | scope=system appearance | protects=prevent the initial workspace from using the wrong system theme
	await page.goto(origin);
	await page.waitForFunction(() => window.__app);
	assert.equal(
		await page.locator("html").getAttribute("data-theme"),
		"dark",
		"system appearance applies at first render",
	);
	// @wu-test type=behavior | scope=embedded workspace resize | protects=prevent cards from overlapping when their container narrows without a window resize
	// Only the embedded container changes size; no window resize is dispatched.
	await page.locator("#feed-grid").evaluate((e?: any) => (e.style.width = "340px"));
	await page.waitForFunction(
		() => (document.querySelector("#feed-grid") as HTMLElement).dataset.columns === "1",
	);
	const cards = await page
		.locator("#feed-grid > .feed-item")
		.evaluateAll((nodes?: any) =>
			nodes.map((n?: any) => ({ top: n.offsetTop, height: n.offsetHeight, width: n.offsetWidth })),
		);
	assert.ok(
		cards[1].top >= cards[0].top + cards[0].height,
		"container resize does not overlap cards",
	);
	assert.ok(
		cards.every((c?: any) => c.width > 0 && c.width <= 340),
		JSON.stringify(cards),
	);
	await page.locator("#feed-grid").evaluate((e?: any) => (e.style.width = ""));
	// @wu-test type=boundary | scope=keyboard composition | protects=prevent an IME composition keystroke from opening a panel
	await page.evaluate(() =>
		document.dispatchEvent(
			new KeyboardEvent("keydown", { key: "k", ctrlKey: true, isComposing: true, bubbles: true }),
		),
	);
	assert.equal(
		await page.locator("#modal").evaluate((e?: any) => e.open),
		false,
		"IME composition does not trigger a shortcut",
	);
	// @wu-test type=boundary | scope=removed source connections | protects=Keep removed source connection controls out of settings
	// ADR 0033 removes source connections; a stale action must not write a source.
	await page.evaluate(() => __app.openPanel("settings"));
	assert.equal(
		await page
			.locator(
				'[data-action="settings-group"][data-extra="sources"], [data-action="permission-allow"]',
			)
			.count(),
		0,
	);
	// @wu-test type=behavior | scope=desktop search shortcut | protects=prevent closing settings from breaking keyboard access to search
	await page.keyboard.press("Escape");
	await page.waitForFunction(() => !document.querySelector("dialog").open);
	await page.keyboard.press("Control+k");
	assert.equal(
		await page.locator("#home-search").evaluate((e?: any) => e === document.activeElement),
		true,
	);
	await mkdir("tests/artifacts", { recursive: true });
	await page.screenshot({
		path: "tests/artifacts/workspace-polish-dark.png",
		animations: "disabled",
	});
	assert.deepEqual(errors, []);
	console.log("PASS workspace polish: embedded resize, system theme, IME, no source connections");
} finally {
	await browser?.close();
	await server.close();
}
