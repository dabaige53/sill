import { defaultAppearance } from "../../../contracts/appearance.ts";
import type { Card } from "../../../contracts/card.ts";
import type { CardState, State } from "../../../contracts/local.ts";
import { FeedPolicy } from "../services/feed-policy.ts";
import { parseCard } from "./card-validation.ts";
import { demoBase, FreshCards, SeedCards, SeedItems } from "./cards.ts";

/** Reuse contract fields while excluding its unknown extension-key signature. */
export type Preferences = Required<{
	[K in keyof State["preferences"] as string extends K
		? never
		: K extends "reduceMotion" | "reduceTransparency"
			? never
			: K]: State["preferences"][K];
}>;
export type CardItem = CardState &
	Required<
		Pick<
			CardState,
			| "seen"
			| "read"
			| "bookmarked"
			| "later"
			| "progress"
			| "note"
			| "snoozedUntil"
			| "dismissed"
			| "reminderDone"
			| "lastReminderKey"
			| "lastNotifiedAt"
			| "readAt"
			| "restoredAt"
		>
	>;
type StoreState = {
	cards: Card[];
	items: Record<string, CardState>;
	seconds: number;
	demoStartedAt: number;
	freshIds: string[];
	preferences: Preferences;
	storageAvailable: boolean;
};
/** Only the explicit synthetic preview reads browser-local fixture state. */
type PreviewState = Partial<StoreState> & {
	version?: number;
};

type Snapshot = Omit<StoreState, "storageAvailable"> & { version: number } & Record<
		string,
		unknown
	>;
type Stats = { read: number; saved: number; done: number; overdue: Card[] };
interface CardStore {
	key: string;
	state: StoreState;
	fresh(): StoreState;
	sanitizeItem(input?: Record<string, unknown>): CardItem;
	load(): StoreState;
	item(id?: string): CardItem;
	card(id?: string): Card;
	patch(id?: string, values?: CardState): void;
	patchMany(ids?: string[], values?: CardState): void;
	pref<K extends string>(key?: K): State["preferences"][K];
	setPref<K extends keyof Preferences, V extends Preferences[K] | string>(
		key?: K,
		value?: V & (V extends Preferences[K] ? unknown : string extends V ? unknown : never),
	): void;
	tags(card?: Card): string[];
	setTags(id?: string, tags?: string[]): void;
	tasks(card?: Card): { id: string; text: string; done: boolean }[];
	insert(cards?: unknown[]): number;
	remove(ids?: Iterable<string>): void;
	serialized(): Snapshot;
	bytes(): number;
	save(): void;
	stats(since?: number): Stats;
}

/** Defaults are shared by account memory state and synthetic previews. */
const DefaultPreferences: Preferences = {
	...defaultAppearance,
	singleKeyShortcuts: true,
	sort: "priority",
	stack: true,
	fadeRead: true,
	archiveAfter: "7d",
	floatTimely: true,
	collapseOnFinish: true,
	newHint: "away",
	theme: "system",
	density: "standard",
	aiLocal: true,
	onboarded: true,
	hiddenActions: [],
};
const DefaultItem: CardItem = {
	seen: false,
	read: false,
	bookmarked: false,
	later: false,
	progress: 0,
	note: "",
	snoozedUntil: 0,
	dismissed: false,
	reminderDone: false,
	lastReminderKey: "",
	lastNotifiedAt: 0,
	readAt: 0,
	restoredAt: 0,
};
const initializedItems = new WeakSet<CardState>();
let indexedCardsRef: Card[] | null = null;
let indexedCardsLength = -1;
const cardIndex = new Map<string, Card>();

function syncCardIndex(cards: Card[]) {
	if (indexedCardsRef === cards && indexedCardsLength === cards.length) return;
	cardIndex.clear();
	for (const card of cards) if (!cardIndex.has(card.id)) cardIndex.set(card.id, card);
	indexedCardsRef = cards;
	indexedCardsLength = cards.length;
}

const Store: CardStore = {
	key: "sill-preview",
	state: {} as StoreState,
	fresh(this: CardStore): StoreState {
		return {
			cards: [],
			items: {},
			seconds: 0,
			demoStartedAt: demoBase,
			freshIds: [],
			preferences: { ...DefaultPreferences },
			storageAvailable: true,
		};
	},
	sanitizeItem(this: CardStore, x?: Record<string, unknown>): CardItem {
		const timestamp = (n?: unknown) =>
			Number.isFinite(n) && (n as number) > 0 && (n as number) < 8.64e15 ? (n as number) : 0;
		const item: CardItem = {
			seen: !!x.seen,
			read: !!x.read,
			archived: !!x.archived,
			bookmarked: !!x.bookmarked,
			later: !!x.later,
			progress: Math.max(0, Math.min(1, Number(x.progress) || 0)),
			note: typeof x.note === "string" ? x.note.slice(0, 4000) : "",
			taskDone: Array.isArray(x.taskDone)
				? x.taskDone.filter((s: unknown) => typeof s === "string")
				: undefined,
			addedAt: timestamp(x.addedAt),
			snoozedUntil: timestamp(x.snoozedUntil),
			dismissed: !!x.dismissed,
			reminderDone: !!x.reminderDone,
			lastReminderKey: typeof x.lastReminderKey === "string" ? x.lastReminderKey.slice(0, 200) : "",
			lastNotifiedAt: timestamp(x.lastNotifiedAt),
			readAt: timestamp(x.readAt),
			restoredAt: timestamp(x.restoredAt),
		};
		initializedItems.add(item);
		return item;
	},
	load(this: CardStore): StoreState {
		this.state = this.fresh();
		if (typeof window === "undefined" || !window.__SILL_PREVIEW__) return this.state;
		let raw: PreviewState = null;
		try {
			raw = JSON.parse(localStorage.getItem(this.key) || "null");
		} catch {
			this.state.storageAvailable = false;
		}
		const valid =
			raw &&
			raw.version === 4 &&
			raw.items &&
			typeof raw.items === "object" &&
			!Array.isArray(raw.items);
		if (valid) {
			if (Number.isFinite(raw.demoStartedAt) && raw.demoStartedAt > 0)
				this.state.demoStartedAt = raw.demoStartedAt;
			this.state.freshIds = Array.isArray(raw.freshIds)
				? [...new Set<string>(raw.freshIds.filter((id) => FreshCards.some((c) => c.id === id)))]
				: [];
			this.state.seconds = Math.max(0, Math.min(1e7, Number(raw.seconds) || 0));
			const prefs = raw.preferences && typeof raw.preferences === "object" ? raw.preferences : {};
			for (const key of Object.keys(DefaultPreferences) as (keyof Preferences)[])
				if (prefs[key] !== undefined && typeof prefs[key] === typeof DefaultPreferences[key])
					(this.state.preferences as Record<string, unknown>)[key] = prefs[key];
			if (!FeedPolicy.sorts.includes(this.state.preferences.sort))
				this.state.preferences.sort = "priority";
		}
		const offset = this.state.demoStartedAt - demoBase;
		const shift = (card?: Card) => {
			for (const key of ["time", "start", "end", "due"] as const)
				if (Number.isFinite(card[key])) card[key] += offset;
			return card;
		};
		this.state.cards = [
			...this.state.freshIds.map((id) => FreshCards.find((c) => c.id === id)),
			...SeedCards,
		].map((c) =>
			shift({
				...c,
				tasks: c.tasks?.map((t) => ({ ...t })),
				files: c.files?.map((f) => ({ ...f })),
			}),
		);
		if (valid && Array.isArray(raw.cards)) this.state.cards = raw.cards;
		const items = valid
			? raw.items
			: Object.fromEntries(
					Object.entries(SeedItems).map(([id, x]) => [
						id,
						{ ...x, readAt: x.readAt ? x.readAt + offset : 0 },
					]),
				);
		for (const c of this.state.cards) {
			const x = items[c.id];
			if (!x || typeof x !== "object" || Array.isArray(x)) continue;
			this.state.items[c.id] = this.sanitizeItem(x);
			if (this.state.freshIds.includes(c.id) && this.state.items[c.id].addedAt)
				c.time = this.state.items[c.id].addedAt;
		}
		this.save(); // Persist the demo clock even when there has been no interaction yet.
		return this.state;
	},
	item(this: CardStore, id?: string): CardItem {
		const existing = this.state.items[id];
		if (existing && initializedItems.has(existing)) return existing as CardItem;
		const item: CardItem = existing ? { ...DefaultItem, ...existing } : { ...DefaultItem };
		initializedItems.add(item);
		this.state.items[id] = item;
		return item;
	},
	card(this: CardStore, id?: string): Card {
		const cards = this.state.cards;
		if (!cards) return undefined;
		syncCardIndex(cards);
		return cardIndex.get(id);
	},
	patch(this: CardStore, id?: string, values?: CardState) {
		const item = this.item(id);
		if (values.read && !item.read && !values.readAt) values = { ...values, readAt: Date.now() };
		Object.assign(item, values);
		this.save();
	},
	patchMany(this: CardStore, ids: string[] = [], values?: CardState) {
		if (!ids.length) return;
		const now = Date.now();
		for (const id of ids) {
			const item = this.item(id);
			const next =
				values.read && !item.read && !values.readAt ? { ...values, readAt: now } : values;
			Object.assign(item, next);
		}
		this.save();
	},
	pref<K extends string>(this: CardStore, key?: K): State["preferences"][K] {
		return (
			(this.state.preferences as State["preferences"])?.[key] ??
			(DefaultPreferences as State["preferences"])[key]
		);
	},
	setPref<K extends keyof Preferences, V extends Preferences[K] | string>(
		this: CardStore,
		key?: K,
		value?: V & (V extends Preferences[K] ? unknown : string extends V ? unknown : never),
	) {
		this.state.preferences[key] = value as Preferences[K];
		this.save();
	},
	tags(this: CardStore, c?: Card): string[] {
		return [...(c.tags || [])];
	},
	/** Tags are card facts; the sync diff saves the whole card against its baseline. */
	setTags(this: CardStore, id?: string, tags?: string[]) {
		const index = this.state.cards.findIndex((c) => c.id === id);
		if (index < 0) return;
		const { tags: _old, ...card } = this.state.cards[index];
		const updated = tags.length ? { ...card, tags } : card;
		this.state.cards[index] = updated;
		if (indexedCardsRef === this.state.cards) cardIndex.set(id, updated);
		this.save();
	},
	tasks(this: CardStore, c?: Card): { id: string; text: string; done: boolean }[] {
		const done = this.item(c.id).taskDone;
		return (c.tasks || []).map((t) => ({ ...t, done: !!done?.includes(t.id) }));
	},
	insert(this: CardStore, cards?: unknown[]) {
		cards = cards.map((card) => parseCard(card as Card));
		const known = new Set<string>(this.state.cards.map((c) => c.id));
		const additions = (cards as Card[]).filter((c) => {
			if (known.has(c.id)) return false;
			known.add(c.id);
			return true;
		});
		this.state.cards = [...additions, ...this.state.cards];
		for (const c of additions) this.item(c.id).addedAt = c.time;
		this.state.freshIds = this.state.cards
			.filter((c) => FreshCards.some((f) => f.id === c.id))
			.map((c) => c.id);
		this.save();
		return additions.length;
	},
	remove(this: CardStore, ids?: Iterable<string>) {
		const set = new Set<string>(ids);
		this.state.cards = this.state.cards.filter((c) => !set.has(c.id));
		for (const id of set) delete this.state.items[id];
		this.save();
	},
	serialized(
		this: CardStore,
	): Omit<StoreState, "storageAvailable"> & { version: number } & Record<string, unknown> {
		return {
			version: 4,
			cards: this.state.cards,
			items: this.state.items,
			seconds: this.state.seconds,
			demoStartedAt: this.state.demoStartedAt,
			freshIds: this.state.freshIds,
			preferences: this.state.preferences,
		};
	},
	bytes(this: CardStore) {
		try {
			return new Blob([JSON.stringify(this.serialized())]).size;
		} catch {
			return 0;
		}
	},
	save(this: CardStore) {
		if (typeof window === "undefined" || !window.__SILL_PREVIEW__) return;
		try {
			localStorage.setItem(this.key, JSON.stringify(this.serialized()));
		} catch {
			this.state.storageAvailable = false;
		}
	},
	stats(
		this: CardStore,
		since = 0,
	): { read: number; saved: number; done: number; overdue: Card[] } {
		const items = this.state.items,
			cards = this.state.cards;
		return {
			read: cards.filter((c) => items[c.id]?.read && (items[c.id].readAt || Date.now()) >= since)
				.length,
			saved: cards.filter((c) => items[c.id]?.bookmarked).length,
			done: cards.filter((c) => c.type === "task" && this.tasks(c).every((t) => t.done)).length,
			overdue: cards.filter(
				(c) =>
					c.type === "task" && c.due && c.due < Date.now() && !this.tasks(c).every((t) => t.done),
			),
		};
	},
};

export { Store };
