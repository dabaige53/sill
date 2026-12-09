import { readdir, readFile } from "node:fs/promises";
import { relative, resolve } from "node:path";
import { fileURLToPath } from "node:url";

export interface AppleLintIssue {
	file: string;
	line: number;
	rule: string;
	message: string;
}

function stripLineComment(line: string): string {
	let inString = false;
	let escaped = false;
	for (let i = 0; i < line.length; i += 1) {
		const ch = line[i];
		if (inString) {
			if (escaped) {
				escaped = false;
			} else if (ch === "\\") {
				escaped = true;
			} else if (ch === '"') {
				inString = false;
			}
			continue;
		}
		if (ch === '"') {
			inString = true;
		} else if (ch === "/" && line[i + 1] === "/") {
			return line.slice(0, i);
		}
	}
	return line;
}

function hasAllowance(lines: string[], index: number, rule: string): boolean {
	const current = lines[index] ?? "";
	const previous = index > 0 ? lines[index - 1] : "";
	const marker = `apple-lint-allow: ${rule}`;
	return current.includes(marker) || previous.includes(marker);
}

/**
 * Static guardrails for AppKit / Core Animation / SwiftUI bridges in `apps/apple/macOS/`.
 * Encodes invariants learned from real macOS scroll-inertia and card-flight regressions.
 */
export function lintAppleSource(file: string, source: string): AppleLintIssue[] {
	const issues: AppleLintIssue[] = [];
	const lines = source.split(/\r?\n/);
	const codeLines = lines.map(stripLineComment);
	const code = codeLines.join("\n");

	// Rule 1: Every nested NSHostingView in macOS app code must opt out of window safeAreaRegions
	// so hidden-titlebar windows never inject a 32pt vertical offset into cards or flight overlays.
	for (let i = 0; i < codeLines.length; i += 1) {
		const match = codeLines[i].match(/\b(?:let|var)\s+(\w+)\s*=\s*NSHostingView\s*\(/);
		if (!match) continue;
		if (hasAllowance(lines, i, "nested-hosting-safe-area")) continue;
		const variable = match[1];
		const windowSlice = codeLines.slice(i, Math.min(codeLines.length, i + 16)).join("\n");
		const safeAreaPattern = new RegExp(`\\b${variable}\\.safeAreaRegions\\s*=\\s*\\[\\s*\\]`);
		if (!safeAreaPattern.test(windowSlice)) {
			issues.push({
				file,
				line: i + 1,
				rule: "nested-hosting-safe-area",
				message: `Nested NSHostingView \`${variable}\` must set \`${variable}.safeAreaRegions = []\` so .hiddenTitleBar windows do not inject a 32pt safe-area offset.`,
			});
		}
	}

	// Rule 2: Files animating CALayer "position" must match AppKit (0,0) anchorPoint math instead
	// of mixing center-point (.midX/.midY) deltas or leaving standalone CALayers at (0.5,0.5).
	if (/keyPath:\s*"position"/.test(code)) {
		for (let i = 0; i < codeLines.length; i += 1) {
			const line = codeLines[i];
			if (/\.(?:midX|midY)\b/.test(line) && !hasAllowance(lines, i, "calayer-anchor-position")) {
				issues.push({
					file,
					line: i + 1,
					rule: "calayer-anchor-position",
					message:
						'Do not compute Core Animation "position" offsets from `.midX`/`.midY`; use `layerPosition(for:anchorPoint:)` so NSView (0,0) and CALayer anchorPoints stay aligned.',
				});
			}
			const layerMatch = line.match(/\b(?:let|var)\s+(\w+)\s*=\s*CALayer\s*\(\s*\)/);
			if (layerMatch && !hasAllowance(lines, i, "calayer-anchor-position")) {
				const layerName = layerMatch[1];
				const anchorPattern = new RegExp(
					`\\b${layerName}\\.anchorPoint\\s*=\\s*(?:CGPoint)?\\.zero\\b`,
				);
				if (!anchorPattern.test(code)) {
					issues.push({
						file,
						line: i + 1,
						rule: "calayer-anchor-position",
						message: `Standalone CALayer \`${layerName}\` in a position-animated host must set \`${layerName}.anchorPoint = .zero\` to match AppKit NSView backing layers.`,
					});
				}
			}
		}
	}

	// Rule 3: Custom NSScrollViews in macOS app code must preserve native trackpad momentum and
	// vertical elasticity (never disable vertical scrolling via `hasVerticalScroller = false`).
	const definesScrollView = /\bclass\s+\w+\s*:\s*NSScrollView\b|\bNSScrollView\s*\(/.test(code);
	if (definesScrollView) {
		for (let i = 0; i < codeLines.length; i += 1) {
			if (
				/\.hasVerticalScroller\s*=\s*false\b/.test(codeLines[i]) &&
				!hasAllowance(lines, i, "scrollview-momentum")
			) {
				issues.push({
					file,
					line: i + 1,
					rule: "scrollview-momentum",
					message:
						"Do not set `hasVerticalScroller = false` on a vertical NSScrollView (disables AppKit vertical elasticity/momentum); keep `hasVerticalScroller = true` with an overlay `HiddenScroller`.",
				});
			}
		}
		if (
			!/\.verticalScrollElasticity\s*=\s*\.allowed\b/.test(code) &&
			!lines.some((line) => line.includes("apple-lint-allow: scrollview-momentum"))
		) {
			issues.push({
				file,
				line: 1,
				rule: "scrollview-momentum",
				message:
					"Custom NSScrollView must explicitly set `verticalScrollElasticity = .allowed` so momentum and edge rubber-banding stay enabled.",
			});
		}
		if (
			!/\.scrollerStyle\s*=\s*\.overlay\b/.test(code) &&
			!lines.some((line) => line.includes("apple-lint-allow: scrollview-momentum"))
		) {
			issues.push({
				file,
				line: 1,
				rule: "scrollview-momentum",
				message:
					"Custom NSScrollView must set `scrollerStyle = .overlay` so the vertical scroller never reserves horizontal gutter space.",
			});
		}
	}

	// Rule 4: Flight host views in ReaderOverlay.swift must override `hitTest(_` so closing flight
	// overlays pass clicks straight through to the feed underneath.
	if (file.endsWith("ReaderOverlay.swift") && /\bclass\s+HostView\s*:\s*NSView\b/.test(code)) {
		if (!/\boverride\s+func\s+hitTest\s*\(/.test(code)) {
			issues.push({
				file,
				line: 1,
				rule: "flight-hit-test-passthrough",
				message:
					"`CardFlightHost.HostView` must override `hitTest(_:)` to pass clicks through immediately when closing begins.",
			});
		}
	}

	// Rule 5: Non-contiguous MarkdownNSTextView must gate decoration caching on `fullLayoutComplete`
	// so pre-settlement Y coordinates are never frozen onto code blocks or quote bars.
	if (file.endsWith("MarkdownText.swift") && /allowsNonContiguousLayout\s*=\s*true/.test(code)) {
		const cachesUnconditionally =
			/\bresolvedDecorations\s*\[\s*index\s*\]\s*=\s*resolved\b/.test(code) &&
			!/if\s+fullLayoutComplete\s*\{\s*resolvedDecorations\s*\[\s*index\s*\]\s*=\s*resolved\s*\}/.test(
				code,
			);
		if (cachesUnconditionally) {
			issues.push({
				file,
				line: 1,
				rule: "markdown-decoration-cache",
				message:
					"Under `allowsNonContiguousLayout = true`, gate `resolvedDecorations[index] = resolved` on `fullLayoutComplete` so estimated pre-settlement code-box rects are never cached.",
			});
		}
	}

	return issues;
}

async function collectSwiftFiles(directory: string, out: string[]): Promise<void> {
	for (const entry of await readdir(directory, { withFileTypes: true })) {
		if (entry.name.startsWith(".")) continue;
		const full = resolve(directory, entry.name);
		if (entry.isDirectory()) await collectSwiftFiles(full, out);
		else if (entry.name.endsWith(".swift")) out.push(full);
	}
}

export async function runAppleLint(rootDir: string): Promise<AppleLintIssue[]> {
	const files: string[] = [];
	await collectSwiftFiles(resolve(rootDir, "apps/apple/macOS"), files);
	files.sort();
	const issues: AppleLintIssue[] = [];
	for (const full of files) {
		const rel = relative(rootDir, full).replaceAll("\\", "/");
		const source = await readFile(full, "utf8");
		issues.push(...lintAppleSource(rel, source));
	}
	return issues;
}

const isEntrypoint =
	process.argv[1] != null && resolve(process.argv[1]) === resolve(fileURLToPath(import.meta.url));

if (isEntrypoint) {
	const root = resolve(import.meta.dirname, "..");
	const issues = await runAppleLint(root);
	if (issues.length > 0) {
		for (const issue of issues) {
			console.error(`${issue.file}:${issue.line}: [${issue.rule}] ${issue.message}`);
		}
		process.exit(1);
	}
	console.log("Apple AppKit/Core Animation lint passed.");
}
