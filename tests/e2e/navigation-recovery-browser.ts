import assert from "node:assert/strict";
import { chromium } from "playwright";
import { startPreview } from "./helpers/preview-server.ts";
import { runDialogNavigation } from "./navigation-recovery-browser-dialog-navigation.ts";
import { runRecoveryLayout } from "./navigation-recovery-browser-recovery-layout.ts";

const server = await startPreview();
const { origin } = server;
const browser = await chromium.launch({
	headless: true,
	...(process.env.CHROMIUM_PATH ? { executablePath: process.env.CHROMIUM_PATH } : {}),
});
let failed = 0;
// @wu-test type=integration | scope=navigation recovery runner | protects=prevent browser errors from passing silently
async function scenario(name?: any, run?: any, options: any = {}) {
	const context = await browser.newContext({ viewport: { width: 1440, height: 1000 }, ...options }),
		page = await context.newPage();
	page.setDefaultTimeout(6000);
	const errors = [];
	page.on("pageerror", (e?: any) => errors.push(e.message));
	await page.route("**/*", (r?: any) =>
		r.request().url().startsWith(origin) ? r.continue() : r.abort(),
	);
	const applyItem = async (id: string, values: Record<string, unknown>) =>
		page.evaluate(({ id, values }) => __app.withFeedAnchor(() => __store.patch(id, values), true), {
			id,
			values,
		});
	try {
		await page.goto(origin);
		await page.waitForFunction(() => window.__app);
		await run(page, applyItem);
		assert.deepEqual(errors, []);
		console.log(`PASS ${name}`);
	} catch (error) {
		failed++;
		console.error(`FAIL ${name}\n${error.stack}`);
	} finally {
		await context.close();
	}
}
// @wu-test type=behavior | scope=navigation recovery synchronization | protects=prevent navigation checks from depending on fixed animation delays | debt=flaky
const settle = (page?: any) => page.waitForTimeout(600);
const close = async (page?: any) => {
	await page.keyboard.press("Escape");
	await page.waitForFunction(() => !document.querySelector("dialog").open);
};
const open = async (page?: any, id?: any) => {
	await page.locator(`[data-card="${id}"] .card-title-button`).click();
	await settle(page);
};
try {
	await runDialogNavigation({ close, open, scenario });

	await runRecoveryLayout({ close, open, scenario, settle });
} finally {
	await browser.close();
	await server.close();
}
if (failed) throw new Error(`${failed} navigation/recovery scenarios failed`);
