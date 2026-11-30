import assert from "node:assert/strict";
import { test } from "node:test";
import vm from "node:vm";
import { buildSync } from "esbuild";

const bundle = buildSync({
	entryPoints: ["apps/web/data/store.ts"],
	bundle: true,
	write: false,
	format: "iife",
	platform: "browser",
	globalName: "SillStore",
}).outputFiles[0].text;

function fixture(preview: boolean, entries: [string, string][]) {
	const data = new Map(entries);
	const reads: string[] = [];
	const writes: string[] = [];
	const context = vm.createContext({
		window: { __SILL_PREVIEW__: preview },
		localStorage: {
			getItem(key: string) {
				reads.push(key);
				return data.get(key) ?? null;
			},
			setItem(key: string, value: string) {
				writes.push(key);
				data.set(key, value);
			},
		},
	});
	vm.runInContext(bundle + "\nthis.store = SillStore.Store;", context);
	return { store: context.store, data, reads, writes };
}

const legacySnapshot = JSON.stringify({
	version: 4,
	cards: [{ id: "former-workspace", type: "note", title: "Synthetic prior workspace" }],
	items: { "former-workspace": { note: "Do not migrate" } },
});
const legacyEntries: [string, string][] = [
	["sill-v1", legacySnapshot],
	["sill-live-v1", legacySnapshot],
	["quiet-glass-v1", legacySnapshot],
];

// @wu-test type=boundary | scope=account storage isolation | protects=Keep browser workspace snapshots out of account state and leave their data untouched
test("account memory state neither loads nor overwrites browser workspaces", () => {
	const entries: [string, string][] = [...legacyEntries, ["sill-preview", legacySnapshot]];
	const { store, data, reads, writes } = fixture(false, entries);
	store.load();
	assert.equal(store.state.cards.length, 0);
	store.patch("account-card", { note: "Account state remains in memory" });
	assert.equal(store.item("account-card").note, "Account state remains in memory");
	assert.deepEqual(reads, []);
	assert.deepEqual(writes, []);
	assert.deepEqual([...data], entries);
});

// @wu-test type=boundary | scope=non-browser memory state | protects=Keep isolated memory state usable without window or localStorage
test("memory state loads and saves without browser globals", () => {
	const context = vm.createContext({});
	vm.runInContext(bundle + "\nthis.store = SillStore.Store;", context);
	const store = context.store;
	assert.equal(store.load().cards.length, 0);
	store.patch("memory-card", { note: "Synthetic memory note" });
	assert.equal(store.item("memory-card").note, "Synthetic memory note");
});

// @wu-test type=boundary | scope=synthetic preview storage | protects=Keep preview changes isolated from retired local workspace data
test("synthetic previews use their own fixture state without migrating old workspaces", () => {
	const { store, data, reads, writes } = fixture(true, legacyEntries);
	store.load();
	assert.ok(store.state.cards.length > 0);
	assert.equal(store.card("former-workspace"), undefined);
	store.patch("article-01", { note: "Synthetic preview note" });
	store.load();
	assert.equal(store.item("article-01").note, "Synthetic preview note");
	assert.ok(reads.every((key) => key === "sill-preview"));
	assert.ok(writes.length > 0 && writes.every((key) => key === "sill-preview"));
	for (const [key, value] of legacyEntries) assert.equal(data.get(key), value);
});
