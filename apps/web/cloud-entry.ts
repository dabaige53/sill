import { createElement } from "react";
import { confirmCloud, discardWorkspace, logoutCloud, refreshWorkspace } from "./cloud-compose.ts";
import {
	accountView,
	adoptWorkspace,
	clearCloud,
	cloudApi,
	cloudConnection,
	endBoot,
	loadCloud,
	syncStatus,
	workspaceState,
} from "./cloud-workspace.ts";
import { copy } from "./copy.ts";
import { Store } from "./data/store.ts";
import { MotionEngine } from "./interactions/motion.ts";
import { agentFailure } from "./services/agent-handoff.ts";
import { CloudSync } from "./services/cloud-sync.ts";
import { AppController } from "./views/app.ts";
import { CloudBoot, CloudSettings, CloudWelcome } from "./views/cloud-views.tsx";

/* Cloud build: cards stay in memory; browser login uses server-set HttpOnly cookies. */
// Invitation/legacy implicit fragments are never accepted as app sessions.
if (/(?:access_token|refresh_token|error_description)=/.test(location.hash))
	history.replaceState(null, "", location.pathname);
Store.load = function () {
	this.state = this.fresh();
	this.state.preferences.onboarded = true;
	this.state.preferences.theme = document.documentElement.dataset.themePreference || "system";
	return this.state;
};
Store.save = () => {};
const Cloud: Record<string, any> = {
	user: null,
	records: new Map<any, any>(),
	epoch: 0,
	writeVersion: 0,
	loading: false,
	connectionError: false,
	// The first session check has not answered yet; see endBoot().
	booting: true,
	bootVisible: false,
};
const callbackFailed = new URL(location.href).searchParams.has("login_error");
if (callbackFailed) history.replaceState(null, "", location.pathname + location.hash);
function cloudWelcome() {
	return createElement(CloudWelcome, {
		user: !!Cloud.user,
		host: !!window.__SILL_HOST__,
		connectionError: Cloud.connectionError,
		callbackFailed,
	});
}
const app = new AppController();
app.agentScope = () => {
	if (!Cloud.user) throw agentFailure("account_unavailable", copy("web.agent.disconnected"));
	return { kind: "cloud", owner: Cloud.user };
};
app.readAgentCard = async (id, scope) => {
	if (scope.kind !== "cloud" || scope.owner !== Cloud.user)
		throw agentFailure("account_changed", copy("web.agent.accountChanged"));
	const card = await cloudApi("/api/v1/contents/" + encodeURIComponent(id), {
		headers: { "X-Sill-Owner": scope.owner },
	});
	if (scope.owner !== Cloud.user || (card.owner_id && card.owner_id !== scope.owner))
		throw agentFailure("account_changed", copy("web.agent.accountChanged"));
	return card;
};
const originalDeskView = app.deskView.bind(app);
app.deskView = () => {
	if (!Cloud.user && Cloud.booting && !window.__SILL_HOST__)
		return createElement(CloudBoot, { visible: Cloud.bootVisible });
	if (!Cloud.user || !Store.state.cards.length) return cloudWelcome();
	return originalDeskView();
};
app.init();
const sync = new CloudSync({
	snapshot: workspaceState,
	adopt: adoptWorkspace,
	owner: () => Cloud.user,
	request: (body, key, owner) => {
		Cloud.writeVersion++;
		return cloudApi("/api/v1/workspace/operations", {
			method: "POST",
			headers: { "Idempotency-Key": key, "X-Sill-Owner": owner },
			body: JSON.stringify(body),
		});
	},
	canSave: () =>
		!!Cloud.user && !Cloud.discarding && (!Cloud.scopes || Cloud.scopes.includes("content:write")),
	status: syncStatus,
	failure: (error) => {
		if (error.status === 401 || error.status === 403) {
			sync.suspended = true;
			clearCloud({ retainPending: true });
			if (!Cloud.refreshFeedback) app.alert(error.message);
		}
	},
});
Store.save = () => {
	if (
		Cloud.user &&
		!Cloud.discarding &&
		!sync.suspended &&
		(!Cloud.scopes || Cloud.scopes.includes("content:write"))
	)
		sync.capture();
};
const persistentPatch = Store.patch.bind(Store);
Store.patch = (id: any, values: any) => {
	if (
		Cloud.user &&
		!Cloud.discarding &&
		!sync.suspended &&
		(!Cloud.scopes || Cloud.scopes.includes("content:write"))
	)
		persistentPatch(id, values);
};
const messages: Record<string, any> = {
	invalid_request: copy("web.agent.invalidRequest"),
	cursor_expired: copy("web.agent.cursorExpired"),
	rate_limited: copy("web.cloudentry.040740f33308"),
	unauthenticated: copy("web.cloudentry.18b4f39557c3"),
	forbidden: copy("web.cloudentry.09bd4dab7584"),
	revision_conflict: copy("web.cloudentry.b942f016ffdc"),
	idempotency_conflict: copy("web.cloudentry.7780180e644e"),
	not_found: copy("web.cloudentry.118d8bd2ba6f"),
	unavailable: copy("web.cloudentry.e88edcc61c1f"),
};
const originalAction = app.action.bind(app);
app.action = (name?: any, id?: any, ...args: any[]) => {
	if (name === "capture" || name === "capture-save") return;
	if (name === "sync-retry") {
		refreshWorkspace();
		return;
	}
	if (name === "refresh") {
		app.gestures.refresh();
		return;
	}
	const writes = [
		"less-like",
		"bookmark",
		"later",
		"task",
		"save-note",
		"snooze",
		"dismiss-reminder",
		"complete-reminder",
		"restore-reminder",
		"clear-confirm",
		"selected-bookmark",
		"selected-later",
		"selected-tag",
		"archive-all",
		"restore-card",
		"never-show",
		"toggle-read",
		"pref",
		"pref-toggle",
	];
	if (
		writes.includes(name) &&
		(!Cloud.user ||
			sync.suspended ||
			Cloud.discarding ||
			(Cloud.scopes &&
				!Cloud.scopes.includes(name === "clear-confirm" ? "content:delete" : "content:write")))
	) {
		app.alert(messages.forbidden);
		return;
	}
	if (name === "sync-export") {
		app.download(
			"sill-draft.json",
			JSON.stringify({ state: sync.baseline, pending: sync.pending }, null, 2),
			"application/json",
		);
		return;
	}
	if (name === "clear-all") {
		confirmCloud(
			copy("web.cloud.clear"),
			copy("web.cloud.clearDetail"),
			copy("web.cloud.clear"),
			() => app.action("clear-confirm"),
			() => app.openPanel("settings"),
		);
		return;
	}
	if (name === "sync-discard-confirm") {
		discardWorkspace();
		app.closeNative();
		return;
	}
	if (name === "less-like") {
		const before = !!Store.item(id).lessLike;
		Store.patch(id, { lessLike: !before });
		app.closeNative();
		app.withFeedAnchor(() => {}, true);
		return;
	}
	return originalAction(name, id, ...args);
};
app.cloudSavedAccount = true;
for (const section of ["data", "backup"] as const)
	Object.defineProperty(
		app,
		section === "data" ? "cloudSettingsContent" : "cloudBackupSettingsContent",
		{
			get: () => {
				const owner = Cloud.user;
				return createElement(CloudSettings, {
					section,
					user: !!owner,
					host: !!window.__SILL_HOST__,
					backupOwner: owner,
					backupApi: async (path, options = {}) => {
						if (!owner || owner !== Cloud.user)
							throw agentFailure("account_changed", copy("web.agent.accountChanged"));
						if (options.method === "POST") {
							await sync.flush();
							if (sync.pending.length || Cloud.discarding)
								throw agentFailure("save_pending", copy("web.cloudentry.30298242da3c"));
							Cloud.writeVersion++;
						}
						const value = await cloudApi(path, {
							...options,
							headers: { ...options.headers, "X-Sill-Owner": owner },
						});
						if (owner !== Cloud.user)
							throw agentFailure("account_changed", copy("web.agent.accountChanged"));
						return value;
					},
					onBackupRestore: async () => {
						if (Cloud.loadPromise) await Cloud.loadPromise;
						if (owner !== Cloud.user || !(await loadCloud()))
							throw Object.assign(new Error("backup_refresh_failed"), {
								code: "backup_refresh_failed",
								status: 503,
							});
					},
				});
			},
		},
	);

app.refresh = refreshWorkspace;
document.addEventListener("click", async (e?: any) => {
	const target = e.target.closest("button");
	if (!target) return;
	if (target.id === "cloud-confirm") {
		const action = Cloud.confirmAction;
		Cloud.confirmAction = null;
		app.panelReturn = null;
		target.disabled = true;
		if (action) await action();
		return;
	}
	if (target.id === "cloud-logout") {
		if (window.__SILL_HOST__) {
			try {
				await window.__SILL_HOST__.manageAccess();
			} catch (error) {
				app.alert(error.message || copy("web.agent.linkUnknown"));
			}
			return;
		}
		if (sync.pending.length) {
			confirmCloud(
				copy("web.cloudentry.2c31c713d7a9"),
				copy("web.cloudentry.c255fa10f746"),
				copy("web.cloudentry.3ab8cc15939f"),
				logoutCloud,
				() => app.openPanel("settings"),
			);
			return;
		}
		await logoutCloud();
	}
	if (target.id === "cloud-logout-all") {
		confirmCloud(
			copy("auth.logoutAllConfirm"),
			copy(sync.pending.length ? "auth.logoutAllDrafts" : "auth.logoutAllDetail"),
			copy("auth.logoutAll"),
			() => logoutCloud("global"),
			() => app.openPanel("settings"),
		);
	}
});
// A sign-out in another tab clears the shared cookies. Pending light actions stay recoverable.
if (!window.__SILL_HOST__)
	try {
		new BroadcastChannel("sill-auth").onmessage = (event) => {
			if (event.data !== "signed-out" || !Cloud.user) return;
			if (sync.pending.length) void loadCloud({ quiet: true });
			else location.assign("/auth/login");
		};
	} catch {}
window.addEventListener("beforeunload", (e?: any) => {
	if (sync.pending.length) {
		e.preventDefault();
		e.returnValue = "";
	}
});
document.addEventListener("visibilitychange", () => {
	if (!document.hidden && Cloud.user) loadCloud();
});
window.addEventListener("online", () => loadCloud());
accountView();
// Short checks show nothing; a slow one shows placeholders, never a login prompt.
const bootTimer = window.setTimeout(() => {
	if (!Cloud.booting || Cloud.user || window.__SILL_HOST__) return;
	Cloud.bootVisible = true;
	app.renderCurrent(false);
}, MotionEngine.time("delay-loading"));
if (!window.__SILL_HOST__) app.grid.setAttribute("aria-busy", "true");
void loadCloud({ initial: true }).finally(() => {
	clearTimeout(bootTimer);
	// A redirect to login keeps the placeholders until the page leaves.
	if (!Cloud.redirecting && endBoot()) app.renderCurrent(false);
});
setInterval(() => {
	if (!document.hidden && Cloud.user && !sync.failed) void loadCloud();
}, 5000);

export {
	accountView,
	app,
	Cloud,
	callbackFailed,
	clearCloud,
	cloudApi,
	cloudConnection,
	cloudWelcome,
	confirmCloud,
	loadCloud,
	logoutCloud,
	messages,
	originalAction,
	originalDeskView,
	sync,
};
