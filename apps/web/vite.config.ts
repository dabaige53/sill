import { readFile } from "node:fs/promises";
import { resolve } from "node:path";
import react from "@vitejs/plugin-react";
import { defineConfig, type Plugin, type UserConfig } from "vite";
import copy from "../../design-system/copy/zh-Hans.json" with { type: "json" };

export const repositoryRoot = resolve(import.meta.dirname, "../..");
const webRoot = resolve(repositoryRoot, "apps/web");
const localApi = "http://127.0.0.1:4318";
const escapeHtml = (value: string) =>
	value.replace(
		/[&<>"']/g,
		(character) =>
			({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[character],
	);

function pageMetadata(cloud: boolean): Plugin {
	return {
		name: "sill-page-metadata",
		configureServer(server) {
			const assets = new Map([
				["/manifest.webmanifest", ["deploy/web-manifest.json", "application/manifest+json"]],
				["/assets/sill-icon.png", ["assets/sill-icon.png", "image/png"]],
			]);
			server.middlewares.use(async (request, response, next) => {
				const asset = assets.get(request.url?.split("?")[0] || "");
				if (!asset) return next();
				try {
					response.setHeader("Content-Type", asset[1]);
					response.setHeader("Cache-Control", "no-cache");
					response.end(await readFile(resolve(repositoryRoot, asset[0])));
				} catch (error) {
					next(error);
				}
			});
		},
		transformIndexHtml: {
			order: "pre",
			async handler(html, context) {
				const paths: string[] = JSON.parse(
					await readFile(resolve(webRoot, "styles/styles.json"), "utf8"),
				);
				const links = paths.map(
					(path) => `<link rel="stylesheet" href="/${path.replace(/^apps\/web\//, "")}">`,
				);
				if (cloud) links.push('<link rel="stylesheet" href="/cloud.css">');
				// Local and cloud pages install alike; only the embedded MCP page strips this block.
				const homeScreen = `<!-- home-screen:start -->
<link rel="icon" type="image/png" sizes="256x256" href="/assets/sill-icon.png"><link rel="manifest" href="/manifest.webmanifest">
<link rel="apple-touch-icon" sizes="256x256" href="/assets/sill-icon.png">
<meta name="mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-title" content="Sill">
<meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">
<!-- home-screen:end -->`;
				return html
					.replace(/\{\{COPY:([^}]+)\}\}/g, (_match, key: string) => {
						if (!Object.hasOwn(copy, key)) throw new Error(`missing_copy:${key}`);
						return escapeHtml(copy[key]);
					})
					.replace(
						"{{TITLE}}",
						escapeHtml(copy[cloud ? "web.pageTitle.cloud" : "web.pageTitle.local"]),
					)
					.replace("</head>", `${homeScreen}\n${links.join("\n")}\n</head>`)
					.replace('src="/index.ts"', `src="/${cloud ? "cloud-entry.ts" : "index.ts"}"`)
					.replace(
						'window.__PAGE__="feed";',
						`window.__PAGE__="feed";${context.server && !cloud ? "window.__QG_LOCAL__=true;window.__QG_RUNTIME__=true;" : ""}`,
					);
			},
		},
	};
}

/** Package Sill's single HTML entry with its generated script and stylesheet. */
function standalonePage(): Plugin {
	return {
		name: "sill-standalone-page",
		apply: "build",
		enforce: "post",
		generateBundle: {
			order: "post",
			handler(_options, bundle) {
				const outputs = Object.values(bundle);
				const page = bundle["index.html"];
				const entry = outputs.find((output) => output.type === "chunk");
				const css = outputs.find((output) => output.fileName.endsWith(".css"));
				if (
					outputs.length !== 3 ||
					page?.type !== "asset" ||
					!entry?.isEntry ||
					css?.type !== "asset"
				)
					this.error("Standalone build requires one HTML page, one script and one stylesheet.");

				const html = String(page.source);
				const scriptTag = `<script type="module" crossorigin src="./${entry.fileName}"></script>`;
				const cssTag = `<link rel="stylesheet" crossorigin href="./${css.fileName}">`;
				if (!html.includes(scriptTag) || !html.includes(cssTag) || !html.includes("</body>"))
					this.error("Standalone build could not find the Vite asset tags or closing body.");

				const script = entry.code.trim().replace(/<(\/script\b|!--)/gi, "\\x3C$1");
				const styles = String(css.source).replace('@charset "UTF-8";', "").trim();
				// The classic script must run after the page marker and optional MCP prelude.
				page.source = html
					.replace(scriptTag, "")
					.replace(cssTag, () => `<style rel="stylesheet" crossorigin>${styles}</style>`)
					.replace("</body>", () => `<script>${script}</script>\n</body>`);
				delete bundle[entry.fileName];
				delete bundle[css.fileName];
			},
		},
	};
}

/**
 * The Web reads contract types, exported JSON Schema and zod-free rules only (code standards §4).
 * One value import from a zod module once inlined all of zod into every page load.
 */
function withoutZod(): Plugin {
	return {
		name: "sill-without-zod",
		apply: "build",
		generateBundle: {
			order: "pre",
			handler(_options, bundle) {
				for (const output of Object.values(bundle))
					if (
						output.type === "chunk" &&
						Object.keys(output.modules).some((id) => /[\\/]node_modules[\\/]zod[\\/]/.test(id))
					)
						throw new Error("web_bundle_includes_zod");
			},
		},
	};
}

export function webConfig({ cloud = false }: { cloud?: boolean } = {}): UserConfig {
	return {
		root: webRoot,
		base: "./",
		publicDir: false,
		plugins: [pageMetadata(cloud), react(), withoutZod(), standalonePage()],
		server: {
			host: "localhost",
			port: 5173,
			strictPort: true,
			allowedHosts: ["localhost"],
			fs: { allow: [repositoryRoot] },
			proxy: {
				"/api/local": {
					target: localApi,
					changeOrigin: true,
					configure(proxy) {
						proxy.on("proxyReq", (request, incoming) => {
							// Only the same-origin development page may forward browser writes.
							if (incoming.headers.origin === "http://localhost:5173")
								request.setHeader("Origin", localApi);
						});
					},
				},
			},
		},
		build: {
			outDir: resolve(repositoryRoot, cloud ? "dist/cloud" : "dist/web"),
			emptyOutDir: false,
			target: "es2022",
			minify: true,
			assetsDir: "",
			assetsInlineLimit: () => true,
			chunkSizeWarningLimit: Number.POSITIVE_INFINITY,
			cssCodeSplit: false,
			// Preserve both standard and WebKit backdrop-filter declarations with CSS variables.
			// The default CSS minifier merges this pair and drops the standard declaration.
			cssMinify: "esbuild",
			modulePreload: false,
			rolldownOptions: { output: { format: "iife", codeSplitting: false } },
		},
	};
}

export default defineConfig(({ mode }) => webConfig({ cloud: mode === "cloud" }));
