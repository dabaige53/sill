import type { ReactNode } from "react";
import type { Card } from "../../../contracts/card.ts";
import tokens from "../../../design-system/tokens.json" with { type: "json" };
import { sillWordmark } from "../atoms/wordmark.ts";
import { copy } from "../copy.ts";
import { cardSearchText } from "../data/card-source.ts";
import { Store } from "../data/store.ts";
import { MotionEngine } from "../interactions/motion.ts";
import { PanelViews as Panels } from "../interactions/panels-components.tsx";
import { FeedPolicy } from "../services/feed-policy.ts";
import type { AppController } from "./app.ts";
import { settleReadColors } from "./card-state-feedback.ts";
import { feedView } from "./feed.tsx";
import {
	HomeHashList,
	HomeKinds,
	HomeSearchMarks,
	homeCardOptions,
	homeHashOptions,
	selectedHomeChoice,
} from "./home-search.tsx";
import { renderSearchList } from "./home-search-list.ts";
import { syncSearchClear, syncSearchHighlight } from "./home-search-motion.ts";
import { renderView } from "./react-renderer.ts";

export const appFeedMethods = {
	refreshFeedOrder(this: AppController) {
		this.feedOrder = null;
		this.feedNow = Date.now();
		this.withFeedAnchor(() => {});
	},
	shelfOf(this: AppController, c?: Card): "desk" | "read" {
		return FeedPolicy.shelf(c, Store.item(c.id), this.feedNow, Store.pref("archiveAfter"));
	},
	shelved(this: AppController, which?: string) {
		return Store.state.cards.filter(
			(c?: Card) => this.shelfOf(c) === which && FeedPolicy.visible(c, Store.item(c.id)),
		);
	},
	matches(this: AppController, c?: Card, q?: string) {
		return cardSearchText(c, Store.item(c.id).note).includes(q.toLocaleLowerCase());
	},
	/** Text to match, without a trailing # condition that is still being typed. */
	searchText(this: AppController, q = "") {
		return q.replace(/#[^\s#]*$/, "").trim();
	},
	/** The # fragment at the end of the query, or null when none is being typed. */
	searchHash(this: AppController, q = "") {
		const m = q.match(/#([^\s#]*)$/);
		return m ? m[1] : null;
	},
	searchAll(this: AppController, q?: string) {
		const f = this.searchFilter;
		q = this.searchText(q);
		if (!q?.trim() && f.type === "all" && f.status === "all" && !f.tag)
			return { desk: [], shelved: [] };
		const all = this.orderedCards().filter((c?: Card) => {
			const state = Store.item(c.id);
			return (
				(!q || this.matches(c, q)) &&
				(f.type === "all" || c.type === f.type) &&
				(!f.tag || Store.tags(c).includes(f.tag)) &&
				(f.status === "all" ||
					(f.status === "unread" && !state.read) ||
					(f.status === "saved" && state.bookmarked) ||
					(f.status === "later" && state.later))
			);
		});
		return {
			desk: all.filter((c?: Card) => this.shelfOf(c) === "desk"),
			shelved: all.filter((c?: Card) => this.shelfOf(c) !== "desk"),
		};
	},
	/** Search and suggestions keep the same stable order as home. */
	searchSuggestions(this: AppController): Card[] {
		const f = this.searchFilter;
		const open = !this.searchText(f.query) && f.type === "all" && f.status === "all" && !f.tag;
		const cards = open
			? this.orderedCards().filter((c: Card) => this.shelfOf(c) === "desk")
			: Object.values(this.searchAll(f.query)).flat();
		return cards.slice(0, tokens.motion.searchChoice.suggestions);
	},
	filtering(this: AppController) {
		const f = this.filter;
		return (
			f.type !== "all" ||
			f.status !== "all" ||
			(f.kind || "all") !== "all" ||
			(f.mark || "all") !== "all" ||
			!!f.tag ||
			!!f.query
		);
	},
	orderedCards(this: AppController): Card[] {
		// Keep one order across saves, pagination and filter changes until an explicit refresh.
		if (!this.feedOrder || this.feedOrderSort !== this.sort) {
			this.feedOrder = new Map();
			this.feedOrderSort = this.sort;
		}
		const cards = Store.state.cards;
		let hasArrivals = false;
		for (const card of cards) {
			if (!this.feedOrder.has(card.id)) {
				hasArrivals = true;
				break;
			}
		}
		if (hasArrivals) {
			const ranked = FeedPolicy.sort(cards, this.sort, Store.state.items, this.feedNow);
			const arrivals = ranked.filter((card) => !this.feedOrder.has(card.id));
			// The first pass ranks everything; later arrivals go above the cards already in place.
			if (arrivals.length) {
				let top = this.feedOrder.size ? Math.min(...this.feedOrder.values()) : arrivals.length;
				for (const card of arrivals.reverse()) this.feedOrder.set(card.id, --top);
			}
		}
		return cards.slice().sort((a, b) => this.feedOrder.get(a.id) - this.feedOrder.get(b.id));
	},
	/** `anyKind` ignores the type chip, to learn which types still have results. */
	filtered(this: AppController, anyKind = false): Card[] {
		const f = this.filter,
			q = this.searchText(f.query),
			kind = f.kind || "all",
			mark = f.mark || "all";
		const statusOnly = ["snoozed", "dismissed", "done"].includes(f.status);
		// Cards waiting behind the new-content pill stay out until the reader brings them in.
		const waiting = new Set(
			Store.pref("newHint") === "off" ? [] : this.pendingCards.map((c: Card) => c.id),
		);
		return this.orderedCards().filter((c?: Card) => {
			if (waiting.has(c.id)) return false;
			const s = Store.item(c.id);
			// Searching reaches every shelf; browsing shows only the desk.
			if (!q && !statusOnly && this.shelfOf(c) !== "desk") return false;
			return (
				FeedPolicy.visible(c, s, f.status) &&
				(f.type === "all" ||
					c.type === f.type ||
					(f.type === "todo" && ["task", "reminder"].includes(c.type))) &&
				(statusOnly ||
					f.status === "all" ||
					(f.status === "unread" && !s.read) ||
					(f.status === "read" && s.read) ||
					(f.status === "saved" && s.bookmarked) ||
					(f.status === "later" && s.later)) &&
				(anyKind || kind === "all" || c.type === kind) &&
				(mark === "all" ||
					(mark === "unread" && !s.read) ||
					(mark === "saved" && s.bookmarked) ||
					(mark === "later" && s.later)) &&
				(!f.tag || Store.tags(c).includes(f.tag)) &&
				(!q || this.matches(c, q))
			);
		});
	},
	deskView(this: AppController, heldId = "", taskPreviewOrder: string[] = []): ReactNode {
		return feedView(this, heldId, taskPreviewOrder);
	},
	renderCurrent(this: AppController, animate = false) {
		const stage = this.bootStage();
		const heights = new Map(
			[...this.grid.querySelectorAll<HTMLElement>("[data-card]")].map((n) => [
				n.dataset.card,
				n.getBoundingClientRect().height,
			]),
		);
		const focused = this.grid.contains(document.activeElement as HTMLElement)
			? (document.activeElement as HTMLElement as HTMLElement)
			: null;
		const previousCard = focused?.closest<HTMLElement>("[data-card]"),
			focusedCardId = previousCard?.dataset.card;
		const taskPreviewOrder =
			previousCard?.dataset.taskPreviewLocked ||
			(focused?.dataset.action === "task" && focused.matches(":focus-visible"))
				? [...previousCard.querySelectorAll<HTMLElement>('.checklist [data-action="task"]')].map(
						(node) => node.dataset.extra,
					)
				: [];
		// An anchored reflow may temporarily need extra room below the final row.
		this.grid.style.removeProperty("min-height");
		document.body.dataset.view = this.mode;
		renderView(this.grid, this.deskView(focusedCardId, taskPreviewOrder));
		// Placeholders breathe; the placeholders and then the first cards arrive with one fade.
		for (const shell of this.grid.querySelectorAll<HTMLElement>(".feed-skeleton"))
			MotionEngine.breathe(shell);
		const next = this.bootStage();
		if (stage !== "ready" && next !== stage && next !== "boot") MotionEngine.arrive(this.grid);
		const focusedCard = focusedCardId
			? this.grid.querySelector<HTMLElement>(`[data-card="${CSS.escape(focusedCardId)}"]`)
			: null;
		if (focusedCard && taskPreviewOrder.length) {
			focusedCard.dataset.taskPreviewLocked = "true";
			const held = focusedCard;
			held.addEventListener(
				"focusout",
				() =>
					window.setTimeout(() => {
						if (held.isConnected && !held.contains(document.activeElement))
							this.refreshCard(focusedCardId);
					}, 0),
				{ once: true },
			);
		}
		for (const n of this.grid.querySelectorAll<HTMLElement>("[data-card]")) {
			n.style.minHeight =
				this.preserveFeed && heights.has(n.dataset.card) ? `${heights.get(n.dataset.card)}px` : "";
		}
		this.revealImages(this.grid);
		this.layout.layout(false);
		this.restoreStacks();
		this.updateSelection();
		this.updateFilterIndicator();
		if (focusedCard) {
			// Loading the next page must keep the same control, even when it is offscreen.
			const target =
				focused === previousCard
					? focusedCard
					: [...focusedCard.querySelectorAll<HTMLElement>("[data-action]")].find(
							(node?: HTMLElement) =>
								node.dataset.action === focused.dataset.action &&
								node.dataset.id === focused.dataset.id &&
								node.dataset.extra === focused.dataset.extra,
						);
			target?.focus({ preventScroll: true });
		}
		// Only the first screen enters; cards below the fold are simply there when scrolled to.
		if (animate)
			[...this.grid.children]
				.filter((n?: HTMLElement) => n.getBoundingClientRect().top < innerHeight)
				.forEach((n?: HTMLElement, i?: number) => {
					MotionEngine.enter(n, i < 10 ? i * MotionEngine.time("stagger") : 0);
				});
	},
	/** Launch: an empty desk ("boot"), card placeholders ("skeleton"), then the real desk. */
	bootStage(this: AppController) {
		if (this.grid.querySelector(".feed-skeleton")) return "skeleton";
		return this.grid.querySelector(".feed-boot") ? "boot" : "ready";
	},
	/** Cached covers show at once; a newly loaded one on screen, first screen included, fades in. */
	revealImages(this: AppController, root?: ParentNode) {
		root.querySelectorAll<HTMLImageElement>("img.card-image").forEach((img) => {
			const src = img.src;
			// React retains the image node across updates. Replace its pending callback instead of
			// accumulating load listeners every time a card changes before its image has arrived.
			img.onload = null;
			if (this.loadedImages.has(src)) {
				img.classList.add("is-loaded");
				return;
			}
			img.classList.remove("is-loaded");
			const done = () => {
				if (!img.isConnected || img.src !== src || !img.naturalWidth) return;
				img.onload = null;
				if (this.loadedImages.has(src)) {
					img.classList.add("is-loaded");
					return;
				}
				this.loadedImages.add(src);
				img.classList.add("is-loaded");
				// A cover whose card (or desk) is still coming in arrives with it, not as a second blink.
				// One that loads off screen or under a card drawer shows at once: opening the first card
				// shrinks the page, lazy covers below start loading, and their fades blinked the cards there.
				const card = img.closest<HTMLElement>("[data-card]");
				const box = img.getBoundingClientRect();
				const inView =
					box.bottom >= 0 &&
					box.top < window.innerHeight &&
					!document.body.classList.contains("is-drawer-scaled");
				if (
					inView &&
					(!card || !(MotionEngine.playing(card) || MotionEngine.playing(card.parentElement)))
				)
					MotionEngine.arrive(img, getComputedStyle(img).opacity);
				// Cover frames reserve their size before the request starts; decoding only changes
				// opacity. Do not measure and reposition the entire feed for each finished image.
			};
			if (img.complete && img.naturalWidth) requestAnimationFrame(done);
			else img.onload = done;
		});
	},
	refreshCard(this: AppController, id?: string, preserve = true) {
		const active = document.activeElement as HTMLElement;
		const search = this.searchBackground || (this.modalKind === "search" ? this.dialog : null);
		const results = search?.querySelector<HTMLElement>("#search-results");
		if (results && Store.card(id)) {
			const scroll = results.scrollTop;
			const focused = results.contains(active);
			renderView(results, Panels.searchResults(this));
			results.scrollTop = scroll;
			for (const card of results.querySelectorAll<HTMLElement>("[data-card]"))
				this.markSelectionCard(card, this.searchSelected);
			if (focused) {
				const next = [...results.querySelectorAll<HTMLElement>("[data-action]")].find(
					(node) =>
						node.dataset.action === active.dataset.action &&
						node.dataset.id === active.dataset.id &&
						node.dataset.extra === active.dataset.extra,
				);
				next?.focus({ preventScroll: true });
				this.searchFocus = next;
			}
			this.revealImages(results);
		}
		const oldY = scrollY;
		this.preserveFeed = preserve;
		try {
			settleReadColors(this.grid, () => this.renderCurrent(false));
		} finally {
			this.preserveFeed = false;
		}
		for (const card of this.grid.querySelectorAll<HTMLElement>("[data-card]"))
			this.markSelectionCard(card, this.homeSelected);

		if (scrollY !== oldY) window.scrollTo({ top: oldY, behavior: "instant" });
	},
	updateFilterIndicator(this: AppController) {
		const tab = this.homeTab();
		document
			.getElementById("dock")
			.classList.toggle("filter-active", this.filtering() && !tab && !this.desktop());
		document.querySelectorAll<HTMLElement>(".home-tab").forEach((n) => {
			n.setAttribute("aria-pressed", String(n.dataset.extra === (tab || "")));
		});
		this.syncHomeSearch();
	},
	/** Desktop windows (wider than 650px) use the top-bar search and the bottom AI box (ADR 0049). */
	desktop(this: AppController) {
		return matchMedia("(min-width: 651px)").matches;
	},
	/** Focus reveals search suggestions without resizing the field. */
	openHomeSearch(this: AppController, open: boolean) {
		const field = document.getElementById("home-search-field");
		if (!field) return;
		if (!open && !field.classList.contains("is-open")) return;
		field.classList.remove("suggestion-engaged");
		field.classList.toggle("is-open", open);
		if (open) {
			const selected = selectedHomeChoice(this.filter);
			this.homeHashIndex = Math.max(
				0,
				this.homeHashOptions().findIndex((option) => option.extra === selected),
			);
		}
		this.syncHomeHash();
	},
	/** The chosen tab is a token in the top-bar search; home filter and search share one state. */
	syncHomeSearch(this: AppController) {
		const field = document.getElementById("home-search-field");
		if (!field) return;
		const tab = this.homeTab() || "all";
		const labels: Record<string, string> = {
			unread: copy("web.unread"),
			todo: copy("web.home.todo"),
			later: copy("web.later"),
			saved: copy("web.bookmark"),
		};
		const token = document.getElementById("home-search-token");
		const input = document.getElementById("home-search") as HTMLInputElement;
		const label = labels[tab];
		const scopeLabel = label || copy("web.all");
		document
			.getElementById("home-menu-toggle")
			?.setAttribute("aria-label", `${copy("web.home.filterMenu")}：${scopeLabel}`);
		const marked = this.filter.mark !== "all" || !!this.filter.tag;
		token.hidden = !label;
		token.textContent = label || "";
		token.setAttribute("aria-label", label ? `${copy("web.home.removeTab")} ${label}` : "");
		input.placeholder = label
			? `${copy("web.home.searchInPrefix")}${label}${copy("web.home.searchInSuffix")}`
			: marked
				? ""
				: copy("web.home.searchPlaceholder");
		if (document.activeElement !== input && input.value !== this.filter.query)
			input.value = this.filter.query;
		const marks = document.getElementById("home-search-marks");
		if (marks) renderView(marks, HomeSearchMarks({ filter: this.filter }));
		this.syncHomeHash();
		this.syncHomeKinds();
		field.classList.toggle("has-token", !!label || marked);
		field.classList.toggle("has-text", !!this.filter.query);
		syncSearchClear(field, !!this.filter.query);
		document.querySelectorAll<HTMLElement>(".home-menu-item").forEach((n) => {
			n.setAttribute("aria-checked", String(n.dataset.extra === tab));
		});
	},
	/** Typing suggests the cards the field finds; # suggests statuses and tags instead. */
	homeHashOptions(this: AppController) {
		const input = document.getElementById("home-search") as HTMLInputElement | null;
		const frag = this.searchHash(this.filter.query);
		const field = document.getElementById("home-search-field");
		if (!input || !field?.classList.contains("is-open")) return [];
		if (frag !== null)
			return homeHashOptions(frag, this.homeTabFilter(this.homeTab() || "all").status);
		return homeCardOptions(this.filtered());
	},
	syncHomeHash(this: AppController, scroll = false) {
		const slot = document.getElementById("home-hash-slot");
		if (!slot) return;
		const options = this.homeHashOptions();
		const field = document.getElementById("home-search-field");
		const open =
			!!field?.classList.contains("is-open") && (!!options.length || !!this.filter.query.trim());
		const needle = this.searchHash(this.filter.query) ?? this.searchText(this.filter.query);
		this.homeHashIndex = Math.min(this.homeHashIndex, Math.max(0, options.length - 1));
		const list = renderSearchList(
			slot,
			open,
			HomeHashList({
				options,
				active: this.homeHashIndex,
				selected: selectedHomeChoice(this.filter),
				needle,
				onHighlight: (index) => {
					this.homeHashIndex = index;
					document.getElementById("home-search-field")?.classList.add("suggestion-engaged");
					this.syncHomeHash();
				},
			}),
		);
		const input = document.getElementById("home-search");
		input?.setAttribute("aria-expanded", String(open));
		if (options.length)
			input?.setAttribute("aria-activedescendant", `home-option-${this.homeHashIndex}`);
		else input?.removeAttribute("aria-activedescendant");
		if (list)
			syncSearchHighlight(
				list,
				JSON.stringify(options.map((option) => option.extra)),
				this.homeHashIndex,
				scroll,
			);
	},
	/** Type chips appear under the top bar only while there is text to search. */
	syncHomeKinds(this: AppController) {
		const row = document.getElementById("home-kinds");
		if (!row) return;
		const text = this.searchText(this.filter.query);
		row.hidden = !text;
		if (!text) return;
		const kinds = new Set(this.filtered(true).map((c) => c.type));
		renderView(row, HomeKinds({ kinds, active: this.filter.kind }));
	},
	homeTopHTML(this: AppController) {
		const tabs = [
			["all", copy("web.all")],
			["unread", copy("web.unread")],
			["todo", copy("web.home.todo")],
			["later", copy("web.later")],
			["saved", copy("web.bookmark")],
		];
		return `<header id="home-top" class="home-top"><div class="home-heading"><button type="button" class="home-mark" data-action="top" aria-label="${copy("web.home.top")}">${sillWordmark}</button><button type="button" class="home-account" id="account" data-action="nav" data-extra="settings" aria-label="${copy("web.nav.settings")}"><span class="account-wrap">${this.accountRing()}</span></button></div><div class="home-tabs" role="group" aria-label="${copy("web.home.tabs")}">${tabs.map(([key, label]) => `<button type="button" class="home-tab" data-action="home-tab" data-extra="${key}" aria-pressed="${key === "all"}">${label}</button>`).join("")}</div></header>`;
	},
	homeTabFilter(this: AppController, key: string) {
		return (
			{
				all: { type: "all", status: "all" },
				unread: { type: "all", status: "unread" },
				todo: { type: "todo", status: "all" },
				later: { type: "all", status: "later" },
				saved: { type: "all", status: "saved" },
			} as Record<string, { type: string; status: string }>
		)[key];
	},
	homeTab(this: AppController) {
		const f = this.filter;
		return (
			["all", "unread", "todo", "later", "saved"].find((key) => {
				const t = this.homeTabFilter(key);
				return t.type === f.type && t.status === f.status;
			}) || ""
		);
	},
};
