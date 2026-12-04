const maxFilesPerBatch = 255;

export function publicationBatches(files: string[], removed: string[]) {
	const batches: { files: string[]; delete: string[] }[] = [];
	for (let offset = 0; offset < files.length + removed.length; offset += maxFilesPerBatch) {
		const end = offset + maxFilesPerBatch;
		batches.push({
			files: files.slice(offset, end),
			delete: removed.slice(Math.max(0, offset - files.length), Math.max(0, end - files.length)),
		});
	}
	return batches;
}
