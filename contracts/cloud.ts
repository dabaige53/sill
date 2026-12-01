import { z } from "zod/v4";
import recipes from "../design-system/recipes.json" with { type: "json" };
import { Card, cardTypes, id } from "./card.ts";
import { cardIssues } from "./card-rules.ts";
import { CardState, Preferences } from "./local.ts";

export { id };
export const revision = z.number().int().min(1).max(Number.MAX_SAFE_INTEGER);
const scheduleFields = ["start", "end", "due", "time"] as const;
// Unix milliseconds between 1973 and 2100; seconds or microseconds fall outside.
const unixMilliseconds = (value: number) => value >= 1e11 && value < 4102444800000;
/** Write-only checks on new or changed values, so stored cards keep loading and saving. */
export function writeIssues(
	card: Record<string, unknown>,
	before?: Record<string, unknown> | null,
) {
	const issues: { path: string[]; message: string }[] = [];
	for (const field of scheduleFields) {
		const value = card[field];
		if (typeof value === "number" && value !== before?.[field] && !unixMilliseconds(value))
			issues.push({ path: [field], message: "timestamp_not_unix_milliseconds" });
	}
	if (!before && card.type === "reminder" && card.due === undefined)
		issues.push({ path: ["due"], message: "missing_reminder_due" });
	if (
		Array.isArray(card.tasks) &&
		card.tasks.length > 6 &&
		JSON.stringify(card.tasks) !== JSON.stringify(before?.tasks)
	)
		issues.push({ path: ["tasks"], message: "too_many_tasks_split_cards" });
	return issues;
}
export const cloudState = CardState.extend({
	done: z.boolean().optional(),
	archived: z.boolean().optional(),
	lessLike: z.boolean().optional(),
}).strict();
export const cloudPreferences = Preferences.strict();
const cardBaseline = Card.safeExtend({
	revision: revision.optional(),
	state: cloudState.optional(),
	created_at: z.string().optional(),
	updated_at: z.string().optional(),
	deleted: z.boolean().optional(),
});
const rawCard = Card.refine(
	(value) =>
		![
			"state",
			"revision",
			"created_at",
			"updated_at",
			"deleted",
			"owner_id",
			"change_version",
		].some((key) => Object.hasOwn(value, key)),
	"server_metadata_forbidden",
);
// Facts a source usually provides for each kind; a missing one is a hint, not an error.
const expectedFields: Record<string, string[]> = {
	article: ["body", "url", "authors", "publishedAt", "sources"],
	mail: ["body", "authors", "publishedAt", "sources"],
	media: ["url", "authors", "publishedAt", "duration", "sources"],
	note: ["body", "sources"],
	pr: ["url", "sources"],
	photo: ["publishedAt", "sources"],
	digest: ["body", "related", "sources"],
	suggestion: ["body", "sources"],
	task: ["sources"],
	event: ["sources"],
	reminder: ["sources"],
	file: ["sources"],
};
// Kinds whose title, list or time already carry the conclusion; a summary stays optional.
const summaryOptional = new Set(["task", "reminder", "event"]);
/** Whether an agent-created card must carry summary; quotes and notes whose body fits the face are exempt. */
function summaryRequired(card: Record<string, unknown>) {
	if (summaryOptional.has(String(card.type))) return false;
	if (card.type !== "note") return true;
	if (card.form === "quote") return false;
	const body = typeof card.body === "string" ? card.body.trim() : "";
	return Array.from(body).length > recipes.content.summaryCharacters;
}
/** Agent-created cards need a card-face summary when required; the app's own editor is not bound by this. */
export function agentCardIssues(card: Record<string, unknown>) {
	return !summaryRequired(card) || (typeof card.summary === "string" && card.summary.trim())
		? []
		: [{ path: ["summary"], message: "missing_summary" }];
}
/** Usually expected facts left out of a saved card. */
export function missingFields(card: Record<string, unknown>) {
	return (expectedFields[String(card.type)] || []).filter((field) => {
		const value = card[field];
		return value === undefined || value === "" || (Array.isArray(value) && !value.length);
	});
}
export const workspaceBatch = z
	.object({
		operations: z
			.array(
				z.discriminatedUnion("op", [
					z
						.object({
							op: z.literal("card.upsert"),
							card: rawCard,
							before: cardBaseline.nullable().optional(),
						})
						.strict(),
					z.object({ op: z.literal("card.delete"), id, before: cardBaseline.optional() }).strict(),
					z
						.object({
							op: z.literal("item.patch"),
							id,
							values: cloudState,
							before: cloudState.optional(),
						})
						.strict(),
					z
						.object({
							op: z.literal("preferences.patch"),
							values: cloudPreferences,
							before: cloudPreferences.optional(),
						})
						.strict(),
					z
						.object({ op: z.literal("reading.add"), seconds: z.number().int().min(0).max(86400) })
						.strict(),
				]),
			)
			.min(1)
			.max(5000),
		expectedRevision: z.number().int().min(0).max(Number.MAX_SAFE_INTEGER).optional(),
	})
	.strict()
	.superRefine((batch, context) => {
		batch.operations.forEach((operation, index) => {
			if (operation.op !== "card.upsert") return;
			for (const issue of writeIssues(operation.card, operation.before))
				context.addIssue({
					code: "custom",
					message: issue.message,
					path: ["operations", index, "card", ...issue.path],
				});
		});
	});
const { id: cardId, ...cardFields } = Card.shape;
export const changes = z
	.object(cardFields)
	.partial()
	.extend({
		title: Card.shape.title.optional(),
		type: z
			.enum(cardTypes)
			.optional()
			.describe(
				"Card kind, not a MIME type or source kind. media uses media=video/podcast; pr requires pullRequest. Choose the kind matching the user's purpose.",
			),
		body: Card.shape.body,
		url: Card.shape.url,
		state: cloudState
			.optional()
			.describe(
				"Personal state, separate from card facts. Partial updates merge keys. progress is reading fraction; playbackPosition is media seconds. Neither means an external action completed.",
			),
	})
	.strict();
export const create = changes.required({ title: true, type: true }).superRefine((card, context) => {
	for (const message of cardIssues({
		...card,
		id: "new",
		type: card.type!,
		title: card.title!,
	}))
		context.addIssue({ code: "custom", message });
	for (const issue of writeIssues(card))
		context.addIssue({ code: "custom", message: issue.message, path: issue.path });
});
export const metadata = z
	.object({
		event_id: id,
		outcome: z.enum(["succeeded", "failed", "unknown"]),
		summary: z.string().max(2000),
	})
	.strict();
export const update = z
	.object({
		expectedRevision: revision,
		changes: changes.optional(),
		metadata: metadata.optional(),
	})
	.strict()
	.superRefine((value, context) => {
		// Only values sent in this update are checked; untouched legacy fields remain valid.
		for (const issue of writeIssues(value.changes ?? {}, {}))
			context.addIssue({
				code: "custom",
				message: issue.message,
				path: ["changes", ...issue.path],
			});
	});
export const event = z
	.object({
		event_id: id,
		card_id: id,
		card_version: revision,
		action: z.enum(["summarize", "complete"]),
		destination_ref: id,
	})
	.strict();
const expected_owner = z
	.string()
	.min(1)
	.max(100)
	.optional()
	.describe(
		"Optional account guard from an authenticated host; grants no permissions. Keep it unchanged when retrying a request.",
	);
export const idempotencyKeyPattern = /^[\w-]{8,128}$/;
const key = z
	.string()
	.regex(idempotencyKeyPattern)
	.describe(
		"New UUID per logical write. Reuse the exact key and arguments only when retrying that same write after checking an unknown result.",
	);
export const toolInputs = {
	sill_getWorkspace: z
		.object({
			expected_owner,
			compact: z
				.boolean()
				.optional()
				.describe(
					"true returns every card without body, chapters or transcript, adding bodyChars. Compact cards are for reading only: never send one as card or before in a write.",
				),
		})
		.strict(),
	sill_applyOperations: z
		.object({ expected_owner, idempotency_key: key, body: workspaceBatch })
		.strict(),
	sill_listContents: z
		.object({
			expected_owner,
			cursor: z.string().min(1).max(2048).optional(),
			since: z.string().min(1).max(2048).optional(),
			limit: z.number().int().min(1).max(100).optional(),
		})
		.strict(),
	sill_searchContents: z
		.object({
			expected_owner,
			query: z
				.string()
				.trim()
				.min(1)
				.max(200)
				.describe(
					"Plain keywords separated by spaces; every keyword must appear, ignoring case. Searches title, summary, body, tags, sources, authors, URL and personal note.",
				),
			limit: z.number().int().min(1).max(50).optional().describe("Results to return, default 20."),
		})
		.strict(),
	sill_getContent: z.object({ id, expected_owner }).strict(),
	sill_getEvent: z.object({ id, expected_owner }).strict(),
	sill_createContent: z.object({ expected_owner, idempotency_key: key, body: create }).strict(),
	sill_updateContent: z.object({ expected_owner, id, idempotency_key: key, body: update }).strict(),
	sill_deleteContent: z
		.object({
			expected_owner,
			id,
			idempotency_key: key,
			body: z.object({ expectedRevision: revision }).strict(),
		})
		.strict(),
	sill_submitEvent: z.object({ expected_owner, idempotency_key: key, body: event }).strict(),
};
const dateTime = z.string().datetime({ offset: true });
export const cloudCard = z
	.object(cardFields)
	.partial()
	.extend({
		id,
		title: Card.shape.title,
		type: z.string().min(1).max(100),
		body: Card.shape.body.unwrap(),
		url: Card.shape.url,
		state: cloudState,
		revision,
		created_at: dateTime,
		updated_at: dateTime,
		deleted: z.boolean(),
	})
	.strict();
/** A compact search result: enough to choose a card, without its body. */
export const searchHit = z
	.object({
		id,
		type: z.string().min(1).max(100),
		title: Card.shape.title,
		summary: z.string().max(300),
		snippet: z.string().max(300).optional(),
		url: Card.shape.url,
		sources: Card.shape.sources,
		tags: Card.shape.tags,
		publishedAt: z.string().optional(),
		start: Card.shape.start,
		end: Card.shape.end,
		due: Card.shape.due,
		archived: z.boolean(),
		revision,
		created_at: dateTime,
		updated_at: dateTime,
	})
	.strict();
export const searchPage = z
	.object({ items: z.array(searchHit), total: z.number().int().nonnegative() })
	.strict();
export const workspaceSnapshot = z
	.object({
		revision: z.number().int().nonnegative(),
		state: z
			.object({
				cards: z.array(cloudCard),
				items: z.record(id, cloudState),
				preferences: cloudPreferences,
				seconds: z.number().min(0).max(1e7),
			})
			.strict(),
	})
	.strict();
/** The whole workspace without long text, for agents that only need to find and count cards. */
export const workspaceIndex = z
	.object({
		revision: workspaceSnapshot.shape.revision,
		compact: z.literal(true),
		state: z
			.object({
				...workspaceSnapshot.shape.state.shape,
				cards: z.array(
					cloudCard
						.omit({ body: true, chapters: true, transcript: true })
						.extend({ bodyChars: z.number().int().nonnegative() }),
				),
			})
			.strict(),
	})
	.strict();
export const cloudSchemas = {
	Workspace: workspaceSnapshot,
	WorkspaceIndex: workspaceIndex,
	WorkspaceRead: z.union([workspaceSnapshot, workspaceIndex]),
	WorkspaceBatch: workspaceBatch,
	ID: id,
	Revision: revision,
	CreateCard: create,
	Changes: changes,
	ResultMetadata: metadata,
	UpdateCard: update,
	DeleteCard: z.object({ expectedRevision: revision }).strict(),
	Card: cloudCard,
	SearchPage: searchPage,
	SearchContents: toolInputs.sill_searchContents,
	CardPage: z
		.object({
			items: z.array(cloudCard),
			next_cursor: z.string().nullable(),
			sync_cursor: z.string().nullable(),
		})
		.strict(),
	ListCards: toolInputs.sill_listContents,
	SubmitEvent: event,
	Event: event.extend({
		delivery: z.enum(["queued", "accepted", "failed", "unknown"]),
		outcome: z.enum(["pending", "succeeded", "failed", "unknown"]),
		created_at: dateTime,
		updated_at: dateTime,
		result_revision: revision.nullable(),
		summary: z.string().max(2000),
	}),
	Error: z
		.object({
			error: z
				.object({
					code: z.enum([
						"invalid_request",
						"unauthenticated",
						"forbidden",
						"not_found",
						"revision_conflict",
						"idempotency_conflict",
						"cursor_expired",
						"rate_limited",
						"backup_auth_failed",
						"backup_unknown",
						"backup_provider_retired",
						"unavailable",
					]),
					message: z.string(),
					request_id: id,
					current_revision: revision.optional(),
					retry_after_seconds: z.number().int().nonnegative().optional(),
					issues: z
						.array(z.object({ path: z.string(), message: z.string().max(300) }).strict())
						.max(20)
						.optional()
						.describe("Rejected input paths and reasons; present only for invalid_request."),
				})
				.strict(),
		})
		.strict(),
	Health: z.object({ status: z.literal("ready"), contract: z.literal("sill-v1-draft1") }).strict(),
};
