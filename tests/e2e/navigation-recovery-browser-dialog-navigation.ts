import assert from "node:assert/strict";

export async function runDialogNavigation({
	close,
	open,
	scenario,
}: {
	close: any;
	open: any;
	scenario: any;
}) {
	// @wu-test type=behavior | scope=detail dismissal during update | protects=prevent a delayed update from reopening a dismissed detail | debt=flaky
	await scenario(
		"Update arriving during phone dismissal cannot revive the sheet",
		async (page?: any) => {
			await open(page, "article-01");
			await page.evaluate(() => {
				(document.querySelector('[aria-label="关闭预览"]') as HTMLButtonElement).click();
				__app.withFeedAnchor(
					() => __store.patch("article-01", { note: "关闭过程中的合成更新" }),
					true,
				);
			});
			await page.waitForFunction(
				() =>
					!document.querySelector("dialog").open &&
					__store.item("article-01").note === "关闭过程中的合成更新",
			);

			assert.equal(await page.evaluate(() => document.documentElement.style.overflow), "");
			assert.equal(await page.evaluate(() => location.hash), "#feed");
		},
		{ viewport: { width: 390, height: 844 } },
	);
	// @wu-test type=behavior | scope=detail state during feed update | protects=prevent background feed updates from losing detail scroll or keyboard focus | debt=impl-detail,flaky
	await scenario(
		"Background feed updates preserve preview scroll, focus and continued scrolling",
		async (page?: any, applyItem?: any) => {
			await open(page, "article-01");
			await page.evaluate(() => {
				(window as Window & { originalScroll?: Element }).originalScroll =
					document.querySelector(".sheet-scroll");
				document.querySelector(".sheet-scroll").scrollTop = 160;
				(document.querySelector("[data-action=bookmark]") as HTMLElement).focus();
			});
			await applyItem("note-01", { note: "无关更新" });
			await page.waitForFunction(() => __store.item("note-01").note === "无关更新");
			assert.equal(
				await page.evaluate(
					() =>
						document.querySelector(".sheet-scroll") ===
						(window as Window & { originalScroll?: Element }).originalScroll,
				),
				true,
			);
			assert.equal(
				await page.evaluate(() => (document.activeElement as HTMLElement).dataset.action),
				"bookmark",
			);
			assert.ok((await page.locator(".sheet-scroll").evaluate((n?: any) => n.scrollTop)) > 100);
			await page.locator(".sheet-scroll").evaluate((n?: any) => {
				n.scrollTop = 200;
				n.dispatchEvent(new Event("scroll"));
			});
			assert.ok(
				await page.locator(".preview-sheet").evaluate((n?: any) => n.classList.contains("is-full")),
			);
		},
		{ viewport: { width: 390, height: 844 } },
	);
	// @wu-test type=behavior | scope=keyboard task and preferences | protects=prevent keyboard actions from losing focus or changing the wrong preference | debt=flaky
	await scenario(
		"Keyboard task and preference changes retain focus; radio arrows and shortcut opt-out work",
		async (page?: any) => {
			await open(page, "task-01");
			const task = page.locator("#modal [data-action=task][data-extra=t2]");
			await task.focus();
			const before = await task.getAttribute("aria-checked");
			await page.keyboard.press("Space");
			assert.notEqual(await task.getAttribute("aria-checked"), before);
			assert.equal(
				await page.evaluate(() => (document.activeElement as HTMLElement).dataset.extra),
				"t2",
			);
			await page.keyboard.press("Tab");
			assert.equal(
				await page.evaluate(() => (document.activeElement as HTMLElement).dataset.extra),
				"t3",
			);
			await close(page);
			const settings = page.locator("#account");
			await settings.waitFor({ state: "visible" });
			await settings.focus();
			await page.keyboard.press("Enter");
			const preference = page.getByRole("switch", { name: "读过的卡片慢慢变淡", exact: true });
			await page.locator("[data-action=settings-group][data-extra=desk]").click();
			await preference.waitFor();
			await preference.focus();
			const previous = await preference.getAttribute("aria-checked");
			await page.keyboard.press("Space");
			assert.notEqual(await preference.getAttribute("aria-checked"), previous);
			assert.equal(
				await page.evaluate(() => (document.activeElement as HTMLElement).dataset.id),
				"fadeRead",
			);
			assert.equal(
				await page.evaluate(() => __store.pref("fadeRead")),
				(await preference.getAttribute("aria-checked")) === "true",
			);
			await page.locator("[data-action=settings-group][data-extra=look]").focus();
			await page.keyboard.press("Enter");
			const radios = page.getByRole("radiogroup", { name: "主题" });
			await radios.locator('[tabindex="0"]').focus();
			await page.keyboard.press("ArrowRight");
			assert.equal(await page.evaluate(() => __store.pref("theme")), "light");
			assert.equal(await radios.locator('[tabindex="0"]').count(), 1);
			await page.locator("[data-action=settings-group][data-extra=keys]").click();
			await page.getByRole("switch", { name: "单键快捷键 N / R / T" }).click();
			await close(page);
			await page.keyboard.press("n");
			assert.equal(await page.locator("#modal").evaluate((n?: any) => n.open), false);
			await page.keyboard.press("Control+k");
			assert.equal(
				await page.locator("#home-search").evaluate((n) => n === document.activeElement),
				true,
			);
		},
	);
}
