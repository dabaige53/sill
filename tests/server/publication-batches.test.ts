import assert from "node:assert/strict";
import test from "node:test";
import { publicationBatches } from "../../design-system/scripts/publication-batches.ts";

// @wu-test type=boundary | scope=design-system/scripts/publication-batches | protects=Fit changed and deleted files into the same publication limit without losing or duplicating paths
test("design publication keeps changes and deletions within the per-batch limit", () => {
	const files = Array.from({ length: 254 }, (_, index) => `project/updated-${index}.html`);
	const removed = ["project/old-a.html", "project/old-b.html"];
	const batches = publicationBatches(files, removed);
	assert.deepEqual(batches, [
		{ files, delete: [removed[0]] },
		{ files: [], delete: [removed[1]] },
	]);
	assert.deepEqual(publicationBatches([], []), []);
});
