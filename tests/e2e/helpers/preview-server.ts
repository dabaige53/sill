import { readFile } from "node:fs/promises";
import { createServer } from "node:http";
import type { AddressInfo } from "node:net";

/** Serve the synthetic UI build without a workspace API or access to account data. */
export async function startPreview() {
	const html = await readFile(new URL("../../../dist/web/index.html", import.meta.url));
	const server = createServer((request, response) => {
		const path = request.url?.split("?")[0];
		if (path !== "/" && path !== "/index.html") {
			response.writeHead(404).end();
			return;
		}
		response.writeHead(200, {
			"Content-Type": "text/html; charset=utf-8",
			"Cache-Control": "no-store",
		});
		response.end(html);
	});
	await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", resolve));
	return {
		origin: `http://127.0.0.1:${(server.address() as AddressInfo).port}`,
		close: () =>
			new Promise<void>((resolve, reject) =>
				server.close((error) => (error ? reject(error) : resolve())),
			),
	};
}
