import foundation from "../../../design-system/tokens/foundation.json" with { type: "json" };
import tokens from "../../../design-system/tokens.json" with { type: "json" };
import { panelMotion } from "./motion-panels.ts";
import { cancelMotion, dim, isPlaying, move, type Playback, play } from "./motion-playback.ts";
import { resizeSheet } from "./motion-sheet.ts";

export { cardTransform } from "./motion-panels.ts";

// Stylesheet tokens are fixed for the page. Reading the root's computed style on every
// animation start forces a style recalc right after DOM writes; read each token once.
const stylesheetTokens = new Map<string, string>();
function tokenValue(name: string) {
	const root = document.documentElement;
	const inline = root.style.getPropertyValue(`--${name}`).trim();
	if (inline) return inline;
	let value = stylesheetTokens.get(name);
	if (value === undefined) {
		value = getComputedStyle(root).getPropertyValue(`--${name}`).trim();
		// Before the stylesheet applies the value is empty; read it again next time.
		if (value) stylesheetTokens.set(name, value);
	}
	return value;
}

const MotionEngine: Record<string, any> = {
	...panelMotion,
	resizeSheet,
	detailTransitions: new WeakMap(),
	panelTasks: new WeakMap(),
	layoutAnimations: new WeakMap(),
	layoutFades: new WeakMap(),
	visibilityAnimations: new WeakMap(),
	contentAnimations: new WeakMap(),
	layerFades: new WeakMap(),
	loops: new WeakMap(),
	menuAnimations: new WeakMap(),
	exits: new Map(),
	time(name: string) {
		const value =
			tokenValue(name) ||
			tokens.timing.tokens.find((token) => token.name === name)?.value ||
			"220ms";
		return parseFloat(value) * (value.endsWith("s") && !value.endsWith("ms") ? 1000 : 1);
	},
	curve(name = "ease") {
		return (
			tokenValue(name) ||
			tokens.timing.tokens.find((token) => token.name === name)?.value ||
			"cubic-bezier(0.23,1,0.32,1)"
		);
	},
	get keyboard() {
		return document.documentElement.dataset.inputModality === "keyboard";
	},
	animate(el?: HTMLElement, keyframes?: any[], options: any = {}): Playback | null {
		if (!el || this.keyboard) return null;
		return play(el, keyframes, {
			duration: this.time("base"),
			easing: this.curve(),
			...options,
		});
	},
	cancel: cancelMotion,
	playing: isPlaying,
	dim,
	move(el: HTMLElement, destination = "", direct = false, options?: Parameters<typeof move>[3]) {
		return move(el, destination, direct || this.keyboard, options);
	},
	loading(el: HTMLElement | null, busy: boolean, duration = 800) {
		if (!el) return;
		this.loops.get(el)?.cancel();
		this.loops.delete(el);
		if (!busy) return;
		// A request still needs progress feedback when it starts from the keyboard.
		const animation = play(el, [{ transform: "rotate(0deg)" }, { transform: "rotate(360deg)" }], {
			duration,
			easing: "linear",
			repeat: Infinity,
		});
		this.loops.set(el, animation);
	},
	/** Loaded content (covers, the first desk, new search hits) settles in on the reveal timing. */
	arrive(el?: HTMLElement, opacity: string | number = 1) {
		return this.animate(el, [{ opacity: 0 }, { opacity }], {
			duration: this.time("dur-reveal"),
			easing: this.curve("ease-reveal"),
		});
	},
	/** A loading placeholder breathes slowly until real content replaces it. */
	breathe(el: HTMLElement) {
		if (this.loops.has(el)) return;
		const animation = play(el, [{ opacity: 1 }, { opacity: 0.55 }, { opacity: 1 }], {
			duration: 1600,
			easing: "ease-in-out",
			repeat: Infinity,
		});
		this.loops.set(el, animation);
	},
	/** Capture before changing CSS state, then let Motion bridge only visual properties. */
	change(
		el: HTMLElement,
		update: () => void,
		duration = this.time("base"),
		timing: { easing?: string; spring?: "card" } = {},
		// Glass reads a blank backdrop under a fading ancestor, then snaps when the fade ends.
		// A bar holding glass fades these layers on its timing and keeps its own opacity at 1.
		layers: HTMLElement[] = [],
	) {
		const before = getComputedStyle(el);
		const from = { opacity: before.opacity, transform: before.transform };
		const fades = layers.map((layer) => [layer, getComputedStyle(layer).opacity] as const);
		this.cancel(el);
		// Only the fade this bar started; a layer may run its own motion meanwhile.
		for (const layer of layers) this.layerFades.get(layer)?.cancel();
		update();
		if (
			!timing.easing &&
			!timing.spring &&
			el.id === "home-top" &&
			matchMedia("(min-width: 651px)").matches
		) {
			duration = this.time(el.classList.contains("is-tucked") ? "dur-tuck" : "dur-open");
		}
		const after = getComputedStyle(el);
		const to = { opacity: after.opacity, transform: after.transform };
		const visibility = after.visibility;
		if (this.keyboard) return null;
		for (const [layer, opacity] of fades) {
			const target = getComputedStyle(layer).opacity;
			if (target !== opacity)
				this.layerFades.set(
					layer,
					this.animate(layer, [{ opacity }, { opacity: target }], { duration, ...timing }),
				);
		}
		// A constant opacity animation still creates a compositing boundary for glass
		// descendants. Animate only properties that change so their backdrop stays live.
		const keys = (Object.keys(from) as (keyof typeof from)[]).filter(
			(key) => from[key] !== to[key],
		);
		if (!keys.length) {
			el.style.visibility = "";
			return null;
		}
		el.style.visibility = "visible";
		const animation = this.animate(
			el,
			[from, to].map((frame) => Object.fromEntries(keys.map((key) => [key, frame[key]]))),
			{ duration, ...timing },
		);
		const finish = () => {
			if (this.contentAnimations.get(el) === animation) el.style.visibility = "";
		};
		this.contentAnimations.set(el, animation);
		if (animation) animation.finished.then(finish, () => {});
		else el.style.visibility = visibility;
		return animation;
	},
	// @design button-feedback
	bind() {
		let pressed: HTMLElement[] = [];
		let target: HTMLElement | null = null;
		let targetRect: DOMRect | null = null;
		let pointer = -1;
		const release = () => {
			for (const el of pressed) {
				const from = getComputedStyle(el).transform;
				this.cancel(el);
				this.animate(el, [{ transform: from }, { transform: "scale(1)" }], {
					duration: this.time("dur-press"),
				});
			}
			pressed = [];
			target = null;
			targetRect = null;
			pointer = -1;
		};
		document.addEventListener("pointerdown", (event: PointerEvent) => {
			if (event.button !== 0 || !event.isPrimary) return;
			document.documentElement.dataset.inputModality = "pointer";
			release();
			target = (event.target as Element).closest<HTMLElement>(
				".icon-button,.solid-button,.soft-button,.text-button,.text-link,.pill.primary,.pill.soft,.check-item,.reminder-check,.tag-pill button,.nav-tab,#pull-ring,#account.home-account",
			);
			if (
				!target ||
				target.matches(":disabled,[aria-disabled=true]") ||
				target.closest("[inert]")
			) {
				target = null;
				return;
			}
			targetRect = target.getBoundingClientRect();
			pointer = event.pointerId;
			pressed = [target.querySelector<HTMLElement>(".nav-icon,.check-dot") || target];
			if (target.matches(".nav-tab")) {
				const nav = target.parentElement;
				const index = [...nav.querySelectorAll(".nav-tab")].indexOf(target);
				const duplicate = nav.querySelectorAll<HTMLElement>(".nav-lens-tab .nav-icon")[index];
				if (duplicate) pressed.push(duplicate);
			}
			for (const el of pressed) {
				const from = getComputedStyle(el).transform;
				this.cancel(el);
				this.animate(
					el,
					[{ transform: from }, { transform: `scale(${tokens.motion.pressScale})` }],
					{
						duration: this.time("dur-press"),
						fill: "forwards",
					},
				);
			}
		});
		document.addEventListener("pointermove", (event: PointerEvent) => {
			if (!target || !targetRect || event.pointerId !== pointer) return;
			if (
				event.clientX < targetRect.left ||
				event.clientX > targetRect.right ||
				event.clientY < targetRect.top ||
				event.clientY > targetRect.bottom
			)
				release();
		});
		const finish = (event: PointerEvent) => {
			if (event.pointerId === pointer) release();
		};
		document.addEventListener("pointerup", finish);
		document.addEventListener("pointercancel", finish);
		window.addEventListener("blur", release);
	},
	popover(el: HTMLElement, visible: boolean) {
		const previous = this.menuAnimations.get(el);
		if (previous?.visible === visible || (!previous && el.hidden === !visible)) return;
		const style = getComputedStyle(el);
		const from = el.hidden
			? { opacity: 0, transform: "translateY(-4px) scale(.95)" }
			: { opacity: style.opacity, transform: style.transform };
		previous?.animation?.cancel();
		el.hidden = false;
		el.inert = !visible;
		const state = { visible, animation: null as Playback | null };
		this.menuAnimations.set(el, state);
		state.animation = this.animate(
			el,
			[
				from,
				visible
					? { opacity: 1, transform: "none" }
					: {
							opacity: 0,
							transform: `translateY(-2px) scale(${foundation.motion.webInteraction.menuExitScale})`,
						},
			],
			{
				duration: visible
					? foundation.motion.webInteraction.menuOpen
					: foundation.motion.webInteraction.menuClose,
			},
		);
		const finish = () => {
			if (this.menuAnimations.get(el) !== state) return;
			el.hidden = !visible;
			state.animation = null;
		};
		if (state.animation) state.animation.finished.then(finish, () => {});
		else finish();
	},
	pulses: new WeakMap<HTMLElement, Playback>(),
	/** The AI box as a drop target: it grows while a card is carried and rings keep spreading out. */
	dropTarget(el: HTMLElement | null, state: "idle" | "carrying" | "ready") {
		if (!el) return;
		const drop = tokens.motion.aiDrop;
		const scale = state === "ready" ? drop.readyScale : state === "carrying" ? drop.scale : 1;
		const from = getComputedStyle(el).transform;
		this.animate(
			el,
			[{ transform: from === "none" ? "scale(1)" : from }, { transform: `scale(${scale})` }],
			{
				spring: true,
				fill: "forwards",
			},
		);
		let ring = el.querySelector<HTMLElement>(":scope > .ai-dock-pulse");
		if (state === "idle") {
			this.pulses.get(el)?.cancel();
			this.pulses.delete(el);
			ring?.remove();
			return;
		}
		if (ring) return;
		ring = document.createElement("span");
		ring.className = "ai-dock-pulse";
		ring.setAttribute("aria-hidden", "true");
		el.prepend(ring);
		this.pulses.set(
			el,
			play(
				ring,
				[
					{ transform: "scale(1)", opacity: drop.opacity },
					{ transform: "scale(1.045, 1.46)", opacity: 0 },
				],
				{ duration: drop.duration, easing: this.curve(), repeat: Infinity },
			),
		);
	},
	/** Absolute rail notices fade without moving the navigation or leaving clickable ghosts. */
	visibility(el: HTMLElement, visible: boolean) {
		if (!el) return;
		const previous = this.visibilityAnimations.get(el);
		if (this.keyboard) {
			previous?.animation?.cancel();
			this.visibilityAnimations.delete(el);
			el.inert = !visible;
			el.hidden = !visible;
			return;
		}
		if (previous?.visible === visible || (!previous && el.hidden === !visible)) return;
		const style = getComputedStyle(el);
		const opacity = el.hidden ? 0 : Number.parseFloat(style?.opacity || "1");
		const transform = el.hidden ? "translateY(4px)" : style?.transform || "none";
		previous?.animation?.cancel();
		el.inert = !visible;
		el.hidden = false;
		const state = { visible, animation: null as Playback | null };
		this.visibilityAnimations.set(el, state);
		const finish = () => {
			if (this.visibilityAnimations.get(el) !== state) return;
			el.hidden = !visible;
			state.animation = null;
		};
		state.animation = this.animate(
			el,
			[
				{ opacity, transform },
				{ opacity: visible ? 1 : 0, transform: visible ? "none" : "translateY(4px)" },
			],
			{ duration: this.time(visible ? "base" : "dur-tuck") },
		);
		if (state.animation) state.animation.finished.then(finish, finish);
		else finish();
	},
	enter(el?: any, delay: any = 0) {
		return this.animate(
			el,
			[
				{ opacity: 0, transform: "translateY(10px)" },
				{ opacity: 1, transform: "translateY(0)" },
			],
			{ duration: this.time("dur-open"), delay, fill: "backwards" },
		);
	},
	fade(el?: any) {
		if (!el) return;
		const previous = this.contentAnimations.get(el);
		const opacity = previous ? getComputedStyle(el).opacity : 0;
		previous?.cancel();
		const animation = this.animate(el, [{ opacity }, { opacity: 1 }], {
			duration: this.time("fast"),
		});
		this.contentAnimations.set(el, animation);
		const clear = () => {
			if (this.contentAnimations.get(el) === animation) this.contentAnimations.delete(el);
		};
		if (animation) animation.finished.then(clear, clear);
		else clear();
		return animation;
	},
	resize(el: HTMLElement, _before: number) {
		return this.fade(el);
	},

	// Retain the removed surface only for its exit; it has no live controls or identity.
	cancelExit(key: string) {
		this.exits.get(key)?.remove();
		this.exits.delete(key);
	},
	retire(el: HTMLElement, rect: DOMRect, key: string) {
		this.cancelExit(key);
		if (rect.bottom <= 0 || rect.top >= innerHeight) return;
		this.cancel(el, true);
		const layer = document.createElement("div");
		layer.className = "motion-exit";
		layer.inert = true;
		layer.setAttribute("aria-hidden", "true");
		layer.style.cssText = `position:fixed;left:${rect.left}px;top:${rect.top}px;width:${rect.width}px;height:${rect.height}px;pointer-events:none;z-index:2`;
		for (const node of [el, ...el.querySelectorAll("*")]) {
			for (const attr of ["id", "data-card", "data-stack", "data-action", "autofocus"])
				node.removeAttribute(attr);
		}
		el.style.cssText = `position:relative;left:0;top:0;width:${rect.width}px;margin:0`;
		layer.append(el);
		document.body.append(layer);
		this.exits.set(key, layer);
		const animation = this.animate(layer, [{ opacity: 1 }, { opacity: 0 }], {
			duration: this.time("fast"),
		});
		const remove = () => {
			layer.remove();
			if (this.exits.get(key) === layer) this.exits.delete(key);
		};
		if (animation) animation.finished.then(remove, remove);
		else remove();
	},
	// New cards drop in from above: the one motion for arrivals.
	drop(el?: any, delay: any = 0) {
		return this.animate(
			el,
			[
				{ opacity: 0, transform: "translateY(-10px)" },
				{ opacity: 1, transform: "translateY(0)" },
			],
			{ duration: this.time("base"), delay, fill: "backwards" },
		);
	},
	flip(el?: any, oldRect?: any, newRect?: any) {
		this.layoutAnimations.get(el)?.cancel();
		this.layoutAnimations.delete(el);
		if (window.innerWidth <= 650) return;
		const now = newRect || el.getBoundingClientRect();
		// Skip offscreen cards: animating unseen elements burns frames during resize and filter.
		const vh = window.innerHeight || 0;
		if (vh > 0 && oldRect.bottom <= 0 && now.bottom <= 0) return;
		if (vh > 0 && oldRect.top >= vh && now.top >= vh) return;
		const x = oldRect.left - now.left,
			y = oldRect.top - now.top;
		if (Math.abs(x) + Math.abs(y) > 1)
			this.layoutAnimations.set(
				el,
				this.animate(
					el,
					[{ transform: `translate(${x}px,${y}px)` }, { transform: "translate(0,0)" }],
					{ duration: this.time("layout") },
				),
			);
	},
};

export { MotionEngine };
