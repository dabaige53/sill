import { createElement } from "react";
import { app, Cloud, sync } from "./cloud-entry.ts";
import {
	accountView,
	adoptWorkspace,
	clearCloud,
	cloudApi,
	cloudConnection,
	loadCloud,
	syncStatus,
} from "./cloud-workspace.ts";
import { copy } from "./copy.ts";
import { PanelViews as Panels } from "./interactions/panels-components.tsx";
import { ConfirmActions } from "./views/cloud-views.tsx";
export async function refreshWorkspace({ feedback = "default" } = {}) {
	const quiet = feedback === "pull";
	if (Cloud.refreshFeedback) return false;
	Cloud.refreshFeedback = quiet;
	if (quiet) cloudConnection();
	try {
		if (sync.suspended && !(await loadCloud({ quiet }))) return false;
		if (sync.pending.length) {
			await sync.flush();
			if (sync.pending.length) return false;
		}
		const loaded = await loadCloud({ quiet });
		if (loaded) app.refreshFeedOrder();
		return loaded;
	} finally {
		Cloud.refreshFeedback = false;
	}
}
export async function discardWorkspace() {
	if (sync.busy || Cloud.discarding) return;
	const epoch = Cloud.epoch,
		version = Cloud.writeVersion;
	Cloud.discarding = true;
	try {
		const session = await cloudApi("/auth/session");
		const value = await cloudApi("/api/v1/workspace", {
			headers: { "X-Sill-Owner": session.userId },
		});
		if (epoch !== Cloud.epoch || version !== Cloud.writeVersion || sync.busy) return;
		sync.reset();
		Cloud.user = session.userId;
		Cloud.displayName = session.name || session.email || "";
		Cloud.scopes = session.scopes;
		adoptWorkspace(value);
		syncStatus();
		accountView();
	} catch (error) {
		app.toast(error.message);
	} finally {
		Cloud.discarding = false;
	}
}
export function confirmCloud(title?: any, detail?: any, label?: any, action?: any, back?: any) {
	if (Cloud.discarding) return;
	Cloud.confirmAction = action;
	app.panelReturn = () => {
		Cloud.confirmAction = null;
		back();
	};
	app.swapPanel(
		Panels.confirm(title, detail, createElement(ConfirmActions, { label, id: "cloud-confirm" })),
		"confirm",
		"panel narrow",
	);
}
export async function logoutCloud(scope: "local" | "global" = "local") {
	try {
		const result = await cloudApi("/auth/logout", {
			method: "POST",
			...(scope === "global" && { body: JSON.stringify({ scope }) }),
		});
		clearCloud();
		if (!window.__SILL_HOST__) {
			// Other tabs of this browser share the cleared cookies; let them leave too.
			try {
				const channel = new BroadcastChannel("sill-auth");
				channel.postMessage("signed-out");
				channel.close();
			} catch {}
			location.assign("/auth/login");
			return;
		}
		app.toast(
			result.revoked ? copy("web.cloudentry.d0b8f27a7116") : copy("web.cloudentry.33d70a6c7e59"),
		);
	} catch (error) {
		app.openPanel("settings");
		app.toast(error.message);
	}
}
