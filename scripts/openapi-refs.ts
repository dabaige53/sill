export const normalizeRefs = (value: unknown): any =>
	Array.isArray(value)
		? value.map(normalizeRefs)
		: value && typeof value === "object"
			? Object.fromEntries(
					Object.entries(value).map(([key, entry]: any) => [
						key,
						key === "$ref"
							? String(entry).replace("#/components/schemas/", "#/$defs/")
							: normalizeRefs(entry),
					]),
				)
			: value;
