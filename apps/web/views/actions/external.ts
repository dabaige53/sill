import { copy } from "../../copy.ts";
import { CardTypes } from "../../data/cards.ts";
import { Store } from "../../data/store.ts";
import { agentKey } from "../../services/agent-handoff.ts";
import type { AppController } from "../app.ts";
import type { ActionContext, ActionHandler } from "./types.ts";

function agentHandoff(this: AppController, { id }: ActionContext) {
	void this.handoffCard(id);
}

function join(this: AppController, { id }: ActionContext) {
	const c = Store.card(id);
	if (c?.meeting?.url) void this.openExternal(c, c.meeting.url);
}

function external(this: AppController, { id }: ActionContext) {
	const card = Store.card(id);
	let scope: string;
	try {
		scope = agentKey(id, this.agentScope());
	} catch {
		this.alert(copy("web.agent.disconnected"));
		return;
	}
	void this.openExternal(card).then((opened) => {
		let current = false;
		try {
			current = scope === agentKey(id, this.agentScope());
		} catch {}
		const type = Store.card(id)?.type;
		if (opened && current && type && CardTypes[type]?.readable && !Store.item(id).read) {
			Store.patch(id, { read: true });
			this.refreshCard(id);
		}
	});
}

export const externalActions = {
	"agent-handoff": agentHandoff,
	join: join,
	external: external,
} satisfies Record<string, ActionHandler>;
