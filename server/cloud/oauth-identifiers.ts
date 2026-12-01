// Provider authorization IDs are opaque URL-safe handles, not database UUIDs.
export const isAuthorizationId = (value?: any) =>
	typeof value === "string" && /^[A-Za-z0-9_-]{16,128}$/.test(value);

export const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
