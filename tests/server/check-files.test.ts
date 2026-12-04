import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import { copyFileSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import test from "node:test";

const repository = join(import.meta.dirname, "../..");

// @wu-test type=integration | scope=scripts/check-files | protects=Reject malformed migration names and cross-app side-effect imports in the CI file check
test("the file check rejects malformed migrations and cross-app side-effect imports", () => {
	const root = mkdtempSync(join(tmpdir(), "sill-files-check-"));
	const git = (...args: string[]) =>
		execFileSync("git", ["-c", "core.hooksPath=/dev/null", ...args], { cwd: root });
	const file = (path: string, contents?: string) => {
		const destination = join(root, path);
		mkdirSync(dirname(destination), { recursive: true });
		if (contents === undefined) copyFileSync(join(repository, path), destination);
		else writeFileSync(destination, contents);
	};
	const check = () =>
		spawnSync(process.execPath, ["scripts/check-files.ts"], { cwd: root, encoding: "utf8" });
	try {
		git("init", "-q");
		for (const path of [
			".gitignore",
			"design-system/copy.ts",
			"design-system/copy/zh-Hans.json",
			"scripts/check-files.ts",
		]) {
			file(path);
		}
		for (const path of [
			"AGENTS.md",
			"README.md",
			".github/pull_request_template.md",
			"docs/README.md",
			"docs/adr/README.md",
			"docs/records/README.md",
			"docs/records/errors.md",
			"docs/records/CHANGELOG.md",
			"scripts/README.md",
			"tests/README.md",
		]) {
			file(path, "");
		}
		file("supabase/migrations/20261204000000_card_example.sql", "select 1;\n");
		file("apps/web/allowed.ts", 'import "./example.ts";\n');
		git("add", ".");
		const passing = check();
		assert.equal(passing.status, 0, passing.stderr);

		file("supabase/migrations/1.2.3_card_example.sql", "select 1;\n");
		file("apps/web/forbidden.ts", 'import "../../server/cloud/startup.ts";\n');
		git("add", ".");
		const failing = check();
		assert.equal(failing.status, 1);
		assert.match(failing.stderr, /supabase\/migrations\/1\.2\.3_card_example\.sql/);
		assert.match(failing.stderr, /apps\/web\/forbidden\.ts.*server\/cloud\/startup\.ts/);
	} finally {
		rmSync(root, { recursive: true, force: true });
	}
});
