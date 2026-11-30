import assert from "node:assert/strict";
import test from "node:test";
import { backupSetup } from "../../contracts/backup.ts";
import { backupProvider } from "../../server/cloud/backup-providers.ts";
import { BackupRuntime } from "../../server/cloud/backup-runtime.ts";
import { backupDigest } from "../../server/cloud/backup-service.ts";
import { backupEncryptionKey, sealBackupSecret } from "../../server/cloud/backup-vault.ts";

const owner = "11111111-1111-4111-8111-111111111111",
	targetId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";

// @wu-test type=boundary | scope=WebDAV retirement | protects=Keep legacy records visible while rejecting operations before credentials, network requests or writes
test("retired WebDAV records remain visible and cannot configure, connect, upload or restore", async () => {
	const id = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
	const legacy = {
		id: targetId,
		config: { provider: "webdav", endpoint: "https://dav.jianguoyun.com/dav/Sill" },
	};
	const listing = {
		targets: [legacy],
		backups: [{ id, targetId, status: "ready", createdAt: "2026-10-01T00:00:00Z" }],
	};
	const original = structuredClone(listing);
	const repo: any = {
		rpc: async (_name: string, { op }: any) => {
			if (op === "list") return listing;
			if (op === "target") return legacy;
			if (op === "read") return { id, target_id: targetId };
			if (op === "by_key" || op === "restore_status") return null;
			assert.fail(`Unexpected database operation: ${op}`);
		},
	};
	const runtime = new BackupRuntime(owner, repo, {}, () => {
		assert.fail("Retired providers must not access credentials or the network");
	});
	const result = await runtime.list();
	assert.deepEqual(result.targets, [{ ...legacy, retired: true }]);
	assert.deepEqual(result.backups, [{ ...listing.backups[0], retired: true }]);
	assert.deepEqual(listing, original);
	const setup = { ...legacy.config, username: "synthetic", password: "test-only" };
	assert.equal(backupSetup.safeParse(setup).success, false);
	await assert.rejects(runtime.save(setup), { code: "backup_provider_retired", status: 410 });
	for (const provider of ["r2", "webdav", "unsupported"]) {
		await assert.rejects(
			runtime.save({
				id: targetId,
				provider,
				accountId: "a".repeat(32),
				bucket: "synthetic-bucket",
				accessKeyId: "synthetic",
				secretAccessKey: "test-only",
			}),
			{ code: "backup_provider_retired", status: 410 },
		);
	}
	for (const action of [
		() => runtime.checkTarget(targetId),
		() => runtime.create(targetId, "synthetic-create-key"),
		() => runtime.read(id),
		() => runtime.preview(id),
		() =>
			runtime.restore({
				backupId: id,
				expectedRevision: 0,
				digest: "a".repeat(64),
				confirmed: true,
				idempotencyKey: "synthetic-restore-key",
			}),
	]) {
		await assert.rejects(action(), { code: "backup_provider_retired", status: 410 });
	}
	assert.deepEqual(listing, original);
});
// @wu-test type=integration | scope=server/cloud/backup-providers R2 | protects=Send signed backup writes to the configured bucket without redirects
test("R2 signs S3 requests with configured bucket and no retrying transport", async () => {
	const calls: any[] = [];
	const provider = backupProvider(
		{ provider: "r2", accountId: "a".repeat(32), bucket: "synthetic-bucket" },
		{ accessKeyId: "synthetic", secretAccessKey: "test-only" },
		owner,
		async (url, init) => {
			calls.push({ url: String(url), init });
			return new Response(init?.method === "GET" ? "snapshot" : "");
		},
	);
	await provider.check();
	await provider.write("backup-id", null, "snapshot");
	assert.equal(await provider.read("backup-id", null), "snapshot");
	const call = calls[1];
	assert.equal(calls[0].init.method, "HEAD");
	assert.equal(calls[2].init.method, "GET");
	assert.ok(
		call.url.startsWith(
			"https://" + "a".repeat(32) + ".r2.cloudflarestorage.com/synthetic-bucket/",
		),
	);
	for (const request of calls) {
		assert.match(request.init.headers.get("authorization"), /^AWS4-HMAC-SHA256 /);
		assert.equal(request.init.redirect, "error");
	}
	assert.equal(call.init.headers.get("if-none-match"), "*");
	assert.equal(call.init.body, "snapshot");
});
// @wu-test type=integration | scope=server/cloud/backup-runtime | protects=Prevent duplicate uploads after unknown results and reject corrupted restores
test("unknown upload is verified using same reserved object; corrupt bytes never restore", async () => {
	const key = "a".repeat(64),
		id = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
	const sealed = await sealBackupSecret(
		await backupEncryptionKey(key),
		owner,
		targetId,
		JSON.stringify({ accessKeyId: "synthetic", secretAccessKey: "private-test" }),
	);
	const content = JSON.stringify({
		format: "sill-workspace",
		version: 1,
		owner,
		createdAt: new Date().toISOString(),
		workspace: { revision: 1, state: { cards: [], items: {}, preferences: {}, seconds: 4 } },
	});
	let row: any = null,
		remote: string | null = null,
		writes = 0,
		restores = 0;
	const repo: any = {
		workspace: async () => ({
			revision: 2,
			state: { cards: [], items: {}, preferences: {}, seconds: 5 },
		}),
		rpc: async (_name: string, { op, p }: any) => {
			if (op === "target")
				return {
					config: { provider: "r2", accountId: "a".repeat(32), bucket: "synthetic-bucket" },
					sealed,
				};
			if (op === "by_key") return row;
			if (op === "reserve") {
				row = {
					id,
					target_id: targetId,
					content,
					digest: await backupDigest(content),
					status: "pending",
					remote_id: null,
				};
				return row;
			}
			if (op === "read") return row;
			if (op === "ready") {
				row.status = "ready";
				return row;
			}
			if (op === "restore_status") return null;
			if (op === "restore") {
				restores++;
				return { restored: true };
			}
			throw Error(op);
		},
	};
	const runtime = new BackupRuntime(owner, repo, { backupEncryptionKey: key }, () => ({
		allocate: async () => null,
		check: async () => {},
		read: async () => remote,
		write: async (_id, _remote, text) => {
			writes++;
			remote = text;
			throw Error("connection lost after upload");
		},
	}));
	await assert.rejects(runtime.create(targetId, "synthetic-create-key"), /backup_unknown/);
	const result = await runtime.create(targetId, "synthetic-create-key");
	assert.equal(result.status, "ready");
	assert.equal(writes, 1);
	const preview = await runtime.preview(id);
	remote = content + " ";
	await assert.rejects(
		runtime.restore({
			backupId: id,
			digest: preview.digest,
			expectedRevision: 2,
			confirmed: true,
			idempotencyKey: "synthetic-restore-key",
		}),
		/revision_conflict/,
	);
	assert.equal(restores, 0);
	remote = null;
	row.status = "pending";
	const denied = new BackupRuntime(owner, repo, { backupEncryptionKey: key }, () => ({
		allocate: async () => null,
		check: async () => {},
		read: async () => null,
		write: async () => {
			throw Object.assign(new Error("backup_auth_failed"), {
				code: "backup_auth_failed",
				status: 403,
			});
		},
	}));
	await assert.rejects(denied.create(targetId, "synthetic-create-key"), /backup_auth_failed/);
});
