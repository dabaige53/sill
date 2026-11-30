import assert from "node:assert/strict";
import test from "node:test";
import { createSillRuntime } from "../../server/cloud/http.ts";
import { A, B } from "./helpers/boundary-fixture.ts";
import { cloudFixture } from "./helpers/cloud-fixture.ts";
import { token } from "./helpers/signed-auth.ts";

// @wu-test type=integration | scope=conditional workspace HTTP reads | protects=Prevent conditional reads from bypassing authorization or returning stale state
test("conditional workspace reads retain authorization and return full state when revisions differ", async () => {
	const f = await cloudFixture();
	try {
		const runtime = createSillRuntime(f.config, { clientFactory: f.factory, html: "shell-v1" });
		const read = (revision?: number, authorized = true) =>
			runtime(
				new Request(f.config.appOrigin + "/api/v1/workspace", {
					headers: {
						...(authorized ? { Cookie: "__Host-sill-access=" + token() } : {}),
						...(revision === undefined ? {} : { "X-Sill-Revision": String(revision) }),
					},
				}),
			);
		const first = await read();
		assert.equal(first.status, 200);
		const snapshot = await first.json();
		assert.ok(Array.isArray(snapshot.state.cards));
		const unchanged = await read(snapshot.revision);
		assert.equal(unchanged.status, 200);
		assert.deepEqual(await unchanged.json(), { revision: snapshot.revision, unchanged: true });
		assert.equal((await read(snapshot.revision, false)).status, 401);
		const stale = await read(snapshot.revision + 1);
		assert.equal(stale.status, 200);
		assert.deepEqual(await stale.json(), snapshot);
	} finally {
		await f.close();
	}
});

// @wu-test type=integration | scope=workspace startup | protects=Read identity and cards in one authorized request without keeping revoked permissions
test("workspace session reads bind identity, permissions and conditional data to one owner", async () => {
	const f = await cloudFixture();
	try {
		const runtime = createSillRuntime(f.config, { clientFactory: f.factory });
		const read = (headers: Record<string, string> = {}, authorized = true) =>
			runtime(
				new Request(f.config.appOrigin + "/api/v1/workspace", {
					headers: {
						...(authorized ? { Cookie: "__Host-sill-access=" + token() } : {}),
						"X-Sill-Session": "1",
						...headers,
					},
				}),
			);
		const first = await read();
		assert.equal(first.status, 200);
		assert.equal(first.headers.get("Cache-Control"), "no-store");
		const snapshot = await first.json();
		assert.equal(snapshot.session.userId, A);
		assert.equal(snapshot.session.workspaceRead, true);
		assert.equal(snapshot.session.workspaceWrite, true);
		assert.ok(Array.isArray(snapshot.state.cards));
		const headers = { "X-Sill-Owner": A, "X-Sill-Revision": String(snapshot.revision) };
		const unchanged = await read(headers);
		assert.deepEqual(await unchanged.json(), {
			revision: snapshot.revision,
			unchanged: true,
			session: snapshot.session,
		});
		assert.equal((await read(headers, false)).status, 401);
		assert.equal((await read({ ...headers, "X-Sill-Owner": B })).status, 403);
		await f.db.exec(
			`reset role;update sill_private.caller_grants set scopes=array['content:read'] where owner_id='${A}';`,
		);
		const restricted = await (await read(headers)).json();
		assert.equal(restricted.unchanged, true);
		assert.equal(restricted.session.workspaceWrite, false);
		assert.deepEqual(restricted.session.scopes, ["content:read"]);
		await f.db.exec(`reset role;delete from sill_private.caller_grants where owner_id='${A}';`);
		assert.equal((await read(headers)).status, 403);
	} finally {
		await f.close();
	}
});

// @wu-test type=integration | scope=cloud PWA shell caching | protects=Return an empty 304 for unchanged shell content and refresh changed releases
test("static PWA shell revalidates without downloading unchanged code and changes its tag on release", async () => {
	const f = await cloudFixture();
	try {
		const options = { clientFactory: f.factory, html: "shell-v1" };
		const runtime = createSillRuntime(f.config, options);
		const first = await runtime(new Request(f.config.appOrigin + "/"));
		assert.equal(first.status, 200);
		assert.equal(await first.text(), "shell-v1");
		const tag = first.headers.get("etag");
		assert.ok(tag);
		assert.equal(first.headers.get("cache-control"), "private, no-cache");
		const request = () =>
			new Request(f.config.appOrigin + "/", { headers: { "If-None-Match": tag! } });
		const cached = await runtime(request());
		assert.equal(cached.status, 304);
		assert.equal(await cached.text(), "");
		const updated = await createSillRuntime(f.config, { ...options, html: "shell-v2" })(request());
		assert.equal(updated.status, 200);
		assert.equal(await updated.text(), "shell-v2");
		assert.notEqual(updated.headers.get("etag"), tag);
	} finally {
		await f.close();
	}
});
