import tokens from "../../../design-system/tokens.json" with { type: "json" };
import { carryCapsule, returnFace } from "./card-transition.ts";
import { detailNavigationMotion } from "./motion-detail-navigation.ts";
import type { Playback } from "./motion-playback.ts";

// Snapshots share the product stylesheet, including pseudo-elements, without copying
// computed styles for every paragraph. Shadow DOM keeps their IDs and controls isolated.
const detailStyles = new WeakMap<
	Document,
	{ count: number; text: string; sheet?: CSSStyleSheet }
>();
function styleDetailSnapshot(shadow: ShadowRoot) {
	const doc = shadow.ownerDocument;
	let cached = detailStyles.get(doc);
	if (!cached || cached.count !== doc.styleSheets.length) {
		const text = [...doc.styleSheets]
			.filter((sheet) => !sheet.disabled)
			.flatMap((sheet) => [...sheet.cssRules].map((rule) => rule.cssText))
			.join("\n");
		cached = { count: doc.styleSheets.length, text };
		if ("adoptedStyleSheets" in shadow && "replaceSync" in CSSStyleSheet.prototype) {
			cached.sheet = new CSSStyleSheet();
			cached.sheet.replaceSync(text);
		}
		detailStyles.set(doc, cached);
	}
	if (cached.sheet) shadow.adoptedStyleSheets = [cached.sheet];
	else {
		const style = doc.createElement("style");
		style.textContent = cached.text;
		shadow.append(style);
	}
}

/** Center-origin FLIP: final layout stays fixed while the surface travels from/to its card. */
export function cardTransform(
	source: Pick<DOMRect, "left" | "top" | "width" | "height">,
	target: Pick<DOMRect, "left" | "top" | "width" | "height">,
) {
	return `translate(${source.left + source.width / 2 - target.left - target.width / 2}px,${source.top + source.height / 2 - target.top - target.height / 2}px) scale(${source.width / target.width},${source.height / target.height})`;
}

export const panelMotion: Record<string, any> = {
	...detailNavigationMotion,
	panelAnimations: new WeakMap(),
	matchedSources: new WeakMap(),
	matchSource(dialog: HTMLElement, source: HTMLElement | null) {
		this.releaseSource(dialog);
		if (!source || this.keyboard || matchMedia("(max-width:650px)").matches) return;
		this.matchedSources.set(dialog, { source, visibility: source.style.visibility });
		source.style.visibility = "hidden";
	},
	returnSource(dialog: HTMLElement) {
		const state = this.matchedSources.get(dialog);
		if (!state?.source.isConnected) return null;
		state.source.style.visibility = state.visibility;
		return this.animate(state.source, [{ opacity: 0 }, { opacity: 1 }], {
			...tokens.motion.cardHandoff,
		});
	},
	releaseSource(dialog: HTMLElement) {
		const state = this.matchedSources.get(dialog);
		if (state) state.source.style.visibility = state.visibility;
		this.matchedSources.delete(dialog);
	},
	cardTransform,
	carryCapsule,
	prepareReturn(dialog: HTMLElement, sheet: HTMLElement) {
		const source = this.matchedSources.get(dialog)?.source as HTMLElement | undefined;
		if (!source?.isConnected) return null;
		const sourceRect = source.getBoundingClientRect(),
			targetRect = sheet.getBoundingClientRect();
		const face = returnFace(source, sheet);
		if (!face) return null;
		// Morph the shrinking sheet's own background, shadow and inverse-scaled corner radius to
		// match the target card (including gray shadowless read cards) so no white rim or corners
		// peek around `face` during the landing frames.
		const sx = sourceRect.width / targetRect.width,
			sy = sourceRect.height / targetRect.height;
		const sourceStyle = getComputedStyle(source),
			sheetStyle = getComputedStyle(sheet);
		const cardRadius = parseFloat(sourceStyle.borderRadius) || 0;
		const endRadius = cardRadius > 0 ? `${cardRadius / sx}px / ${cardRadius / sy}px` : "0px";
		const startRadius = sheetStyle.borderRadius || "0px";
		sheet.dataset.returningCard = "";
		const surfaceAnimation = this.animate(
			sheet,
			[
				{
					backgroundColor: sheetStyle.backgroundColor,
					borderRadius: startRadius,
					boxShadow: sheetStyle.boxShadow,
				},
				{
					backgroundColor: sourceStyle.backgroundColor,
					borderRadius: endRadius,
					boxShadow: sourceStyle.boxShadow,
				},
			],
			{
				duration: tokens.motion.cardReturn.duration,
				easing: "ease-out",
				fill: "forwards",
			},
		);
		const animation = this.animate(face, [{ opacity: 0 }, { opacity: 1 }], {
			...tokens.motion.cardContentReturn,
			fill: "forwards",
		});
		const finished = Promise.all([
			surfaceAnimation?.finished || Promise.resolve(),
			animation?.finished || Promise.resolve(),
		]);
		finished.catch(() => {});
		return {
			finished,
			cancel() {
				surfaceAnimation?.cancel();
				animation?.cancel();
				delete sheet.dataset.returningCard;
				face.remove();
			},
			complete() {
				surfaceAnimation?.complete();
				animation?.complete();
			},
		};
	},
	detailTools(el: HTMLElement): HTMLElement[] {
		return [...el.querySelectorAll<HTMLElement>(".float-bar, .sheet-head-tools, .reader-head")];
	},
	revealDetail(el: HTMLElement, delay: number, rise = false): Playback | null {
		const inert = el.inert;
		el.inert = true;
		// Resizing: the new layout rises into place with the opening frame instead of popping in.
		const animation = this.animate(
			el,
			rise
				? [
						{ opacity: 0.72, transform: `translateY(${tokens.motion.expandedContentY}px)` },
						{ opacity: 1, transform: "none" },
					]
				: [{ opacity: 0 }, { opacity: 1 }],
			{
				duration: rise ? tokens.motion.expandedContentFade : tokens.motion.detailFade,
				delay,
				fill: "backwards",
			},
		);
		if (!animation) {
			el.inert = inert;
			return null;
		}
		let active = true;
		animation.finished.then(
			() => {
				if (active) el.inert = inert;
			},
			() => {},
		);
		return {
			finished: animation.finished,
			cancel: () => {
				active = false;
				animation.cancel();
				el.inert = inert;
			},
			complete: () => {
				animation.complete();
				el.inert = inert;
			},
		};
	},
	detailEntry(el: HTMLElement) {
		return this.detailTools(el).map((tool: HTMLElement) => this.revealDetail(tool, 0));
	},
	phoneSheet(el?: any) {
		return (
			el.classList.contains("preview") &&
			matchMedia("(max-width:650px)").matches &&
			!!el.querySelector(".preview-sheet")
		);
	},
	surface(dialog?: any) {
		return dialog.classList.contains("reader")
			? dialog
			: dialog.querySelector(".preview-sheet") || dialog;
	},
	cancelPanel(el?: any) {
		this.contentAnimations.get(el)?.cancel();
		this.contentAnimations.get(this.surface(el))?.cancel();
		const tasks = this.panelTasks.get(el);
		if (tasks) {
			cancelAnimationFrame(tasks.frame);
			clearTimeout(tasks.timer);
			tasks.restore?.();
			this.panelTasks.delete(el);
		}
		(this.panelAnimations.get(el) || []).forEach((animation?: any) => {
			animation?.cancel();
		});
		this.panelAnimations.delete(el);
	},
	/** Keep the original CSS in an inert, isolated snapshot; sample only surface geometry. */
	captureDetail(dialog: HTMLElement, targetId?: string) {
		if (this.keyboard) return null;
		const leaving = this.detailTransitions.get(dialog);
		const resume =
			leaving?.id === targetId && targetId
				? {
						opacity: getComputedStyle(leaving.face).opacity,
						transform: getComputedStyle(leaving.face).transform,
					}
				: undefined;
		const face = document.createElement("div");
		const shadow = face.attachShadow({ mode: "open" });
		styleDetailSnapshot(shadow);
		const root = document.createElement("div");
		for (const attribute of [...dialog.attributes])
			root.setAttribute(attribute.name, attribute.value);
		for (const child of [...dialog.childNodes]) root.append(child.cloneNode(true));
		for (const node of root.querySelectorAll("[data-detail-face]")) node.remove();
		shadow.append(root);
		const drawn = getComputedStyle(dialog);
		Object.assign(root.style, {
			position: "absolute",
			inset: "0",
			width: "100%",
			height: "100%",
			maxWidth: "none",
			maxHeight: "none",
			margin: "0",
			padding: drawn.padding,
			border: drawn.border,
			background: drawn.background,
			boxShadow: drawn.boxShadow,
			borderRadius: drawn.borderRadius,
			overflow: drawn.overflow,
			color: drawn.color,
			font: drawn.font,
			opacity: "1",
			transform: "none",
			translate: "none",
		});
		const originals = [...dialog.children].filter((node) => !node.hasAttribute("data-detail-face"));
		for (let i = 0; i < originals.length; i++) {
			const style = getComputedStyle(originals[i]);
			Object.assign((root.children[i] as HTMLElement).style, {
				opacity: style.opacity,
				transform: style.transform,
			});
		}
		const scrolls: [HTMLElement, number, number][] = [];
		const scrollSelector = "#reader-scroll, .sheet-scroll";
		const copies = root.querySelectorAll<HTMLElement>(scrollSelector);
		for (const [i, node] of [...dialog.querySelectorAll<HTMLElement>(scrollSelector)].entries()) {
			scrolls.push([copies[i], node.scrollTop, node.scrollLeft]);
		}
		// Detached clones do not run effects; strip sources before mounting so embeds cannot load.
		const media = dialog.querySelectorAll<HTMLElement>("iframe, audio, video, source");
		root.querySelectorAll("iframe, audio, video, source").forEach((node, i) => {
			const still = document.createElement("div");
			still.style.cssText = (node as HTMLElement).style.cssText;
			Object.assign(still.style, {
				width: `${media[i].offsetWidth}px`,
				height: `${media[i].offsetHeight}px`,
			});
			node.replaceWith(still);
		});
		const rect = dialog.getBoundingClientRect();
		const matrix = drawn.transform
			.match(/^matrix\(([^)]+)\)$/)?.[1]
			.split(",")
			.map(Number);
		const width = dialog.offsetWidth || rect.width,
			height = dialog.offsetHeight || rect.height;
		const [originX, originY] = drawn.transformOrigin.split(" ").map(parseFloat);
		const left =
			rect.left -
			(matrix ? (Number.isFinite(originX) ? originX : width / 2) * (1 - matrix[0]) + matrix[4] : 0);
		const top =
			rect.top -
			(matrix
				? (Number.isFinite(originY) ? originY : height / 2) * (1 - matrix[3]) + matrix[5]
				: 0);
		Object.assign(face.style, {
			position: "fixed",
			left: `${left}px`,
			top: `${top}px`,
			right: "auto",
			bottom: "auto",
			width: `${width}px`,
			height: `${height}px`,
			margin: "0",
			transform: drawn.transform,
			transformOrigin: drawn.transformOrigin,
			opacity: drawn.opacity,
			translate: "none",
			pointerEvents: "none",
		});
		face.inert = true;
		face.setAttribute("aria-hidden", "true");
		face.setAttribute("data-detail-face", "");
		return { face, scrolls, phone: this.phoneSheet(dialog), resume };
	},
	/** Wait until dialog sizing and focus settle; keep its first frame hidden until Motion owns it. */
	queuePanel(
		el: HTMLElement,
		origin?: DOMRect | null,
		resume?: { opacity: string; transform: string },
	) {
		this.cancelPanel(el);
		if (el.hasAttribute("data-phone-drawer") || this.keyboard) return;
		const sheet = this.surface(el);
		const opacity = sheet.style.opacity;
		const desktop = !matchMedia("(max-width:650px)").matches;
		const tools = desktop
			? this.detailTools(el).map((tool: HTMLElement) => [tool, tool.style.opacity] as const)
			: [];
		for (const [tool] of tools) tool.style.opacity = "0";
		const resizing = el.dataset.readerResize === "true";
		// A phone sheet waits off screen for this frame; so does its dim.
		const phone = this.phoneSheet(el) && !resume && !resizing;
		// A desktop detail growing out of its card brings its dim with it, not one frame ahead.
		const growing = !phone && !resume && !resizing && !!origin?.width && desktop;
		const settings = desktop && !resume && !resizing && !!el.querySelector(".settings-sheet");
		if (phone || growing || settings) this.dim(el, 0);
		// A reader growing out of its preview keeps the preview's dim until it covers the screen.
		if (resizing && el.classList.contains("reader")) el.dataset.readerGrowing = "";
		const restore = (keepVisual = false) => {
			sheet.style.opacity = opacity;
			for (const [tool, value] of tools) tool.style.opacity = value;
			if (phone || ((growing || settings) && !keepVisual)) this.dim(el, null);
			delete el.dataset.readerGrowing;
		};
		// During preview <-> fullscreen resize, keep the surface opaque so there is no 1-frame flash.
		if (!resizing) sheet.style.opacity = resume?.opacity || "0";
		const task = { frame: 0, restore };
		this.panelTasks.set(el, task);
		task.frame = requestAnimationFrame(() => {
			if (this.panelTasks.get(el) !== task) return;
			this.panelTasks.delete(el);
			restore(true);
			if ((el as HTMLDialogElement).open) this.openPanel(el, origin, resume);
		});
	},
	openPanel(el?: any, origin?: DOMRect | null, resume?: { opacity: string; transform: string }) {
		this.cancelPanel(el);
		const sheet = this.surface(el),
			bar = el.querySelector(
				":scope > .phone-drawer > .float-bar, :scope > .float-bar, .reader .float-bar",
			);
		if (el.dataset.readerResize === "true" && origin) {
			delete el.dataset.readerResize;
			const target = sheet.getBoundingClientRect();
			if (!target.width || !target.height) return;
			const from = cardTransform(origin, target);
			// New content hands over during travel instead of waiting for a second phase.
			const carried = this.carryCapsule(el, sheet, from, "none", true);
			// Expanding: the full page is clipped to the preview's frame and the frame opens, so the
			// text never scales (Mac the same). Shrinking keeps the surface flight to the smaller sheet.
			const expanding = origin.width < target.width;
			const inset = (top: number, right: number, bottom: number, left: number, radius: string) =>
				`inset(${top}px ${right}px ${bottom}px ${left}px round ${radius})`;
			const animation = expanding
				? this.animate(
						sheet,
						[
							{
								opacity: 1,
								clipPath: inset(
									origin.top - target.top,
									target.right - origin.right,
									target.bottom - origin.bottom,
									origin.left - target.left,
									getComputedStyle(el).getPropertyValue("--sheet-radius").trim() || "0px",
								),
							},
							{ opacity: 1, clipPath: inset(0, 0, 0, 0, "0px") },
						],
						{ duration: this.time("dur-open"), spring: "expanded" },
					)
				: this.animate(
						sheet,
						[
							{ opacity: 1, transform: from },
							{ opacity: 1, transform: "translate(0px,0px) scale(1,1)" },
						],
						{ duration: this.time("dur-open"), spring: "expanded" },
					);
			if (el.classList.contains("reader")) el.dataset.readerGrowing = "";
			const cleanup = () => {
				delete el.dataset.readerGrowing;
			};
			const body = sheet.querySelector(".preview-body, .reader-body") as HTMLElement | null;
			const outline = sheet.querySelector(".reader-outline") as HTMLElement | null;
			this.panelAnimations.set(el, [
				animation,
				carried,
				// No wait: an empty frame reads as a white flash.
				...(body ? [this.revealDetail(body, 0, true)] : []),
				...(outline ? [this.revealDetail(outline, 0, true)] : []),
				...this.detailEntry(el),
				{ cancel: cleanup, complete: cleanup },
			]);
			if (animation) animation.finished.then(cleanup, () => {});
			else cleanup();
			return;
		}
		if (resume) {
			const carried =
				origin && !matchMedia("(max-width:650px)").matches
					? this.carryCapsule(el, sheet, resume.transform, "none", true)
					: null;
			this.panelAnimations.set(el, [
				this.animate(sheet, [resume, { opacity: 1, transform: "none" }], {
					duration: this.time("dur-open"),
					spring: origin && !matchMedia("(max-width:650px)").matches ? "card" : false,
				}),
				carried,
				...(!matchMedia("(max-width:650px)").matches
					? this.detailEntry(el)
					: bar
						? [this.enter(bar)]
						: []),
			]);
			return;
		}
		if (this.phoneSheet(el)) {
			sheet.classList.remove("is-off", "is-drag");
			// The sheet rises opaque, like the drag that closes it; the dim arrives with it.
			if (!this.keyboard) {
				this.dim(el, 0);
				this.dim(el, 1, this.time("dur-sheet"));
			}
			const animation = this.animate(
				sheet,
				[{ transform: "translateY(100%)" }, { transform: "translateY(0)" }],
				{ duration: this.time("dur-sheet"), easing: this.curve("ease-sheet") },
			);
			this.panelAnimations.set(el, [animation, ...(bar ? [this.enter(bar)] : [])]);
			return;
		}
		if (origin?.width && origin.height && !matchMedia("(max-width:650px)").matches) {
			const destination = sheet.getBoundingClientRect();
			if (destination.width && destination.height) {
				const carried = this.carryCapsule(
					el,
					sheet,
					cardTransform(origin, destination),
					"none",
					true,
				);
				const animation = this.animate(
					sheet,
					[
						{ opacity: 1, transform: cardTransform(origin, destination) },
						{ opacity: 1, transform: "translate(0px,0px) scale(1,1)" },
					],
					{ duration: this.time("dur-open"), spring: "card" },
				);
				// The dim follows the card on the same spring, as it does when the card returns.
				this.dim(el, 1, this.time("dur-open"), true);
				const body = sheet.querySelector(".preview-body, .reader-body") as HTMLElement | null;
				this.panelAnimations.set(el, [
					animation,
					carried,
					...(body ? [this.revealDetail(body, tokens.motion.detailContentDelay)] : []),
					...this.detailEntry(el),
				]);
				return;
			}
		}
		// Without a source, fade the surface in and retain the same tool sequence.
		if (el.querySelector(".settings-sheet") && !this.keyboard) {
			this.dim(el, 0);
			this.dim(el, 1, this.time("dur-open"));
		} else this.dim(el, null);
		const animations = [this.enter(sheet)];
		if (!matchMedia("(max-width:650px)").matches && el.matches(".preview, .reader"))
			animations.push(...this.detailEntry(el));
		else if (bar && bar !== sheet) animations.push(this.enter(bar));
		this.panelAnimations.set(el, animations);
	},
};
