import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { readdir, readFile } from "node:fs/promises";
import { resolve } from "node:path";
import test from "node:test";

const root = resolve(import.meta.dirname, "../..");
// @wu-test type=integration | scope=scripts/build-plugin output | protects=Preserve the original App binding and package only files declared by the plugin
test("Sill packages the existing App binding and plugin manifests", async () => {
	execFileSync(process.execPath, [resolve(root, "scripts/build-plugin.ts")]);
	const dir = resolve(root, "dist/plugin/sill");
	const read = async (p?: any) => JSON.parse(await readFile(resolve(dir, p), "utf8"));
	const manifest = await read("plugin.json"),
		overlay = await read(".codex-plugin/plugin.json");
	assert.equal(manifest.name, "dev-6ad0d805d3e88191a1c8902cf66af046");
	assert.equal(overlay.name, manifest.name);
	assert.equal(overlay.version, manifest.version);
	assert.deepEqual(overlay.interface, manifest.extensions["com.openai"].interface);
	assert.equal(
		Object.values((await read(".app.json")).apps as Record<string, { id: string }>)[0].id,
		"asdk_app_6ad0d805d3e88191a1c8902cf66af046",
	);
	assert.deepEqual((await readdir(dir)).sort(), [".app.json", ".codex-plugin", "plugin.json"]);
	assert.equal(overlay.apps, manifest.extensions["com.openai"].apps);
	assert.equal(overlay.apps, "./.app.json");
	assert.equal(Object.hasOwn(overlay, "skills"), false);
	assert.equal(
		manifest.version,
		JSON.parse(await readFile(resolve(root, "package.json"), "utf8")).version,
	);
});
