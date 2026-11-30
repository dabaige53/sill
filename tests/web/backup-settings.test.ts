import assert from "node:assert/strict";
import path from "node:path";
import test from "node:test";
import { buildSync } from "esbuild";
import { JSDOM } from "jsdom";
import { installReactBrowserAPIs } from "./react-browser-fixture.ts";

const bundle = buildSync({
	stdin: {
		contents: `import {createElement,act} from 'react';
import {createRoot} from 'react-dom/client';
import {BackupSettings} from './apps/web/interactions/backup-settings.tsx';
export {act};
export function mount(host,api) {
 const root = createRoot(host);
 root.render(createElement(BackupSettings,{api,owner:'synthetic-owner',host:false}));
 return () => root.unmount();
}`,
		resolveDir: path.resolve(import.meta.dirname, "../.."),
	},
	bundle: true,
	write: false,
	format: "iife",
	platform: "browser",
	globalName: "BackupTest",
}).outputFiles[0].text;

function fixture() {
	const dom = new JSDOM('<div id="root"></div>', {
		url: "https://sill.test",
		runScripts: "outside-only",
		pretendToBeVisual: true,
	});
	const window = dom.window as any;
	installReactBrowserAPIs(window);
	window.IS_REACT_ACT_ENVIRONMENT = true;
	window.eval(bundle);
	const document = window.document;
	return { dom, window, document, act: window.BackupTest.act };
}

// @wu-test type=integration | scope=backup target setup | protects=Preserve setup drafts through cancellation and failure, then clear credentials and select the saved target
test("R2 setup retains drafts on cancel and failure, then selects the saved target", async () => {
	const { dom, window, document, act } = fixture();
	let targets: any[] = [];
	let fail = true;
	const requests: any[] = [];
	let close: () => void = () => {};
	const api = async (route: string, options?: any) => {
		if (!options) return { targets, backups: [] };
		assert.equal(route, "/api/v1/backups/targets");
		const body = JSON.parse(options.body);
		requests.push(body);
		if (fail) throw { code: "backup_auth_failed", status: 401 };
		const saved = {
			id: "target-a",
			config: { provider: body.provider, accountId: body.accountId, bucket: body.bucket },
		};
		targets = [saved];
		return saved;
	};
	try {
		await act(async () => {
			close = window.BackupTest.mount(document.querySelector("#root"), api);
		});
		await act(async () => document.querySelector(".backup-add-target").click());
		const form = document.querySelector("form");
		const input = (name: string) => form.elements.namedItem(name);
		input("accountId").value = "a".repeat(32);
		input("bucket").value = "synthetic-bucket";
		input("accessKeyId").value = "synthetic-user";
		input("secretAccessKey").value = "synthetic-secret";
		assert.equal(input("endpoint"), null);
		await act(async () => document.querySelector(".backup-back").click());
		assert.equal(form.hidden, true);
		assert.equal(document.activeElement, document.querySelector(".backup-add-target"));
		await act(async () => document.querySelector(".backup-add-target").click());
		assert.equal(input("bucket").value, "synthetic-bucket");
		const submit = () =>
			form.dispatchEvent(new window.Event("submit", { bubbles: true, cancelable: true }));
		await act(async () => submit());
		assert.equal(form.hidden, false);
		assert.equal(input("secretAccessKey").value, "synthetic-secret");
		assert.match(document.querySelector('[role="status"]').textContent, /验证失败/);
		assert.deepEqual(Object.keys(requests[0]).sort(), [
			"accessKeyId",
			"accountId",
			"bucket",
			"provider",
			"secretAccessKey",
		]);
		fail = false;
		await act(async () => submit());
		assert.equal(form.hidden, true);
		assert.equal(input("secretAccessKey").value, "");
		assert.equal(
			document.querySelector(".backup-target-name").textContent,
			"R2 · synthetic-bucket",
		);
		assert.equal(document.querySelector(".backup-target-row select"), null);
		assert.equal(document.activeElement, document.querySelector(".backup-target-row button"));
		assert.equal(document.querySelector(".backup-create-actions .solid-button").disabled, false);
	} finally {
		await act(async () => close());
		dom.window.close();
	}
});

// @wu-test type=integration | scope=backup target connection settings | protects=Keep existing target identity and separate its credential draft from a new target
test("connection settings preserve target identity and keep drafts separate from adding a location", async () => {
	const { dom, window, document, act } = fixture();
	const target = {
		id: "target-a",
		config: { provider: "r2", accountId: "a".repeat(32), bucket: "synthetic-bucket" },
	};
	let submitted: any;
	let close: () => void = () => {};
	const api = async (_route: string, options?: any) => {
		if (!options) return { targets: [target], backups: [] };
		submitted = JSON.parse(options.body);
		return target;
	};
	try {
		await act(async () => {
			close = window.BackupTest.mount(document.querySelector("#root"), api);
		});
		await act(async () => document.querySelector(".backup-target-row button").click());
		const form = document.querySelector("form");
		assert.equal(form.elements.accountId.value, target.config.accountId);
		assert.equal(form.elements.accountId.readOnly, true);
		assert.equal(form.elements.bucket.readOnly, true);
		form.elements.accessKeyId.value = "synthetic-user";
		form.elements.secretAccessKey.value = "synthetic-secret";
		await act(async () => document.querySelector(".backup-back").click());
		await act(async () => document.querySelector(".backup-add-another").click());
		assert.equal(form.elements.accountId.value, "");
		assert.equal(form.elements.secretAccessKey.value, "");
		await act(async () => document.querySelector(".backup-back").click());
		await act(async () => document.querySelector(".backup-target-row button").click());
		assert.equal(form.elements.secretAccessKey.value, "synthetic-secret");
		await act(async () =>
			form.dispatchEvent(new window.Event("submit", { bubbles: true, cancelable: true })),
		);
		assert.equal(submitted.id, target.id);
		assert.equal(submitted.accountId, target.config.accountId);
		assert.equal(submitted.bucket, target.config.bucket);
		assert.equal(submitted.provider, "r2");
		assert.equal(form.hidden, true);
	} finally {
		await act(async () => close());
		dom.window.close();
	}
});

// @wu-test type=behavior | scope=retired backup locations | protects=Keep legacy records visible without allowing retired operations or hiding R2 setup
test("retired WebDAV history remains visible with disabled actions and R2 setup available", async () => {
	const { dom, window, document, act } = fixture();
	let close: () => void = () => {};
	let mutations = 0;
	const api = async (_route: string, options?: any) => {
		if (options) mutations++;
		return {
			targets: [
				{
					id: "legacy",
					config: { provider: "webdav", endpoint: "https://legacy.sill.test/backup" },
					retired: true,
				},
			],
			backups: [
				{
					id: "old-backup",
					targetId: "legacy",
					status: "ready",
					createdAt: "2026-10-01T00:00:00Z",
					retired: true,
				},
			],
		};
	};
	try {
		await act(async () => {
			close = window.BackupTest.mount(document.querySelector("#root"), api);
		});
		assert.match(document.querySelector(".backup-retired-targets").textContent, /WebDAV 已停用/);
		assert.match(
			document.querySelector(".backup-retired-targets").textContent,
			/https:\/\/legacy.sill.test\/backup/,
		);
		const buttons = [...document.querySelectorAll(".backup-record button")];
		assert.equal(buttons.length, 3);
		assert.ok(buttons.every((button: any) => button.disabled));
		await act(async () => {
			for (const button of buttons) button.click();
		});
		assert.equal(mutations, 0);
		assert.equal(document.querySelector(".backup-create-actions .solid-button").disabled, true);
		await act(async () => document.querySelector(".backup-add-target").click());
		const form = document.querySelector("form");
		assert.equal(form.hidden, false);
		assert.ok(form.elements.accountId);
		assert.equal(form.elements.endpoint, undefined);
	} finally {
		await act(async () => close());
		dom.window.close();
	}
});
