import { z } from "zod/v4";
import {
	create,
	event,
	idempotencyKeyPattern,
	revision,
	toolInputs,
	update,
	workspaceBatch,
} from "../../contracts/cloud.ts";
import { body, json } from "./http-response.ts";
import { type SupabaseRepository, serviceError } from "./supabase-repository.ts";

/** Content routes receive an already authenticated and owner-checked repository. */
export async function contentHttp(
	request: Request,
	repository: SupabaseRepository,
	userId?: string,
): Promise<Response> {
	const url = new URL(request.url);
	const path = url.pathname;
	const content = /^\/api\/v1\/contents\/([\w-]{1,100})$/.exec(path),
		eventPath = /^\/api\/v1\/events\/([\w-]{1,100})$/.exec(path);
	if (request.method === "GET") {
		if (path === "/api/v1/workspace") {
			if (url.search) throw serviceError("invalid_request");
			const known = request.headers.get("X-Sill-Revision");
			if (known !== null && !/^(0|[1-9][0-9]*)$/.test(known)) throw serviceError("invalid_request");
			if (known !== null && !Number.isSafeInteger(Number(known)))
				throw serviceError("invalid_request");
			const includeSession = request.headers.get("X-Sill-Session") === "1";
			if (includeSession && !userId) throw serviceError("unauthenticated");
			// Both reads use the same authenticated client and retain their database access checks.
			const [workspace, access] = await Promise.all([
				known === null ? repository.workspace() : repository.workspaceSince(Number(known)),
				includeSession ? repository.session() : null,
			]);
			if (includeSession && !access.workspaceRead) throw serviceError("forbidden");
			return json(
				200,
				includeSession ? { ...workspace, session: { ...access, userId } } : workspace,
			);
		}
		if (path === "/api/v1/contents") {
			const query = z
				.object({
					cursor: z.string().min(1).max(2048).optional(),
					since: z.string().min(1).max(2048).optional(),
					limit: z
						.string()
						.regex(/^(?:[1-9][0-9]?|100)$/)
						.transform(Number)
						.optional(),
				})
				.strict()
				.parse(Object.fromEntries(url.searchParams));
			return json(200, await repository.list(query));
		}
		if (path === "/api/v1/search") {
			const params = z
				.object({
					query: z.string(),
					limit: z
						.string()
						.regex(/^(?:[1-9]|[1-4][0-9]|50)$/)
						.transform(Number)
						.optional(),
				})
				.strict()
				.parse(Object.fromEntries(url.searchParams));
			const { query, limit } = toolInputs.sill_searchContents.parse(params);
			return json(200, await repository.search(query, limit));
		}
		if (url.search) throw serviceError("invalid_request");
		if (content) return json(200, await repository.get(content[1]));
		if (eventPath) return json(200, await repository.getEvent(eventPath[1]));
	}
	const key = request.headers.get("idempotency-key");
	if (path === "/api/v1/workspace/operations" && request.method === "POST") {
		if (url.search || !idempotencyKeyPattern.test(key || "")) throw serviceError("invalid_request");
		return json(
			200,
			await repository.applyOperations(workspaceBatch.parse(await body(request)), key),
		);
	}
	let op: any,
		payload: any,
		resource = null;
	if (request.method === "POST" && path === "/api/v1/contents") {
		op = "create";
		payload = create.parse(await body(request));
	} else if (request.method === "PATCH" && content) {
		op = "update";
		resource = content[1];
		payload = update.parse(await body(request));
	} else if (request.method === "DELETE" && content) {
		op = "delete";
		resource = content[1];
		payload = z
			.object({ expectedRevision: revision })
			.strict()
			.parse(await body(request));
	} else if (request.method === "POST" && path === "/api/v1/events") {
		op = "submit_event";
		payload = event.parse(await body(request));
	}
	if (op) {
		if (!idempotencyKeyPattern.test(key || "")) throw serviceError("invalid_request");
		const result = await repository.write(op, resource, payload, key);
		return json(result.status_code, result.body);
	}
	throw serviceError("not_found");
}
