export const PROGRESSION_SCHEMA_VERSION = 1 as const;
export const ELEMENT_FRAGMENT_REQUIREMENT = 4;

export type ContentId = `${string}.${string}`;
export type RunId = `run.${string}`;

type VersionedRecord = { readonly schemaVersion: typeof PROGRESSION_SCHEMA_VERSION };

export interface Discoveries {
  readonly blueprintIds: readonly ContentId[];
  readonly elementFragments: readonly { readonly elementId: ContentId; readonly count: number }[];
  readonly cardPoolEligibilityIds: readonly ContentId[];
  readonly unlockedContentIds: readonly ContentId[];
}

export interface PermanentProfile extends VersionedRecord {
  readonly recordType: "permanent-profile";
  readonly progress: Discoveries;
}

/** Archivable discoveries for one run. Live weapons, terrain and spending belong to the future run state. */
export interface RunIncrement extends VersionedRecord {
  readonly recordType: "run-increment";
  readonly runId: RunId;
  readonly discovered: Discoveries;
}

export type SettlementRecord = VersionedRecord & {
  readonly recordType: "settlement";
  readonly runId: RunId;
} & (
  | { readonly outcome: "success"; readonly archiveCommitted: true }
  | { readonly outcome: "failure"; readonly archiveCommitted: false }
);

/** Persist profile and finalized run IDs in one atomic write. */
export interface ProgressionArchive extends VersionedRecord {
  readonly recordType: "archive";
  readonly profile: PermanentProfile;
  readonly settlements: readonly SettlementRecord[];
}

export type ProgressionRecord = PermanentProfile | RunIncrement | SettlementRecord | ProgressionArchive;

/** A platform adapter supplies atomic replacement and surfaces I/O errors to its caller. */
export interface ProgressionStorage {
  read(): Promise<string | null>;
  compareAndSwap(expected: string | null, replacement: string): Promise<"written" | "conflict">;
}

export type ProgressionDecode =
  | { readonly status: "ok"; readonly record: ProgressionRecord }
  | { readonly status: "missing" }
  | { readonly status: "corrupt" }
  | { readonly status: "unsupported-version"; readonly version: number };

type JsonObject = Record<string, unknown>;

const namespaceId = /^[a-z][a-z0-9_-]*\.[a-z0-9][a-z0-9_.-]*$/;
const isObject = (value: unknown): value is JsonObject => value !== null && typeof value === "object" && !Array.isArray(value);
const isContentId = (value: unknown): value is ContentId => typeof value === "string" && namespaceId.test(value);
const isRunId = (value: unknown): value is RunId => isContentId(value) && value.startsWith("run.");

function hasKeys(value: JsonObject, ...keys: string[]): boolean {
  return Object.keys(value).length === keys.length && keys.every((key) => Object.hasOwn(value, key));
}

function isIdList(value: unknown): boolean {
  return Array.isArray(value) && value.every(isContentId) && new Set(value).size === value.length;
}

function isDiscoveries(value: unknown): boolean {
  if (!isObject(value) || !hasKeys(value, "blueprintIds", "elementFragments", "cardPoolEligibilityIds", "unlockedContentIds")
    || !isIdList(value.blueprintIds) || !isIdList(value.cardPoolEligibilityIds) || !isIdList(value.unlockedContentIds)
    || !Array.isArray(value.elementFragments)) return false;

  const ids = new Set<ContentId>();
  for (const fragment of value.elementFragments) {
    if (!isObject(fragment) || !hasKeys(fragment, "elementId", "count") || !isContentId(fragment.elementId)
      || typeof fragment.count !== "number" || !Number.isSafeInteger(fragment.count) || fragment.count < 0
      || ids.has(fragment.elementId)) return false;
    ids.add(fragment.elementId);
  }
  return true;
}

function decodeRecord(candidate: unknown): ProgressionDecode {
  const corrupt = { status: "corrupt" } as const;
  if (!isObject(candidate) || !Object.hasOwn(candidate, "schemaVersion") || typeof candidate.schemaVersion !== "number"
    || !Number.isSafeInteger(candidate.schemaVersion) || candidate.schemaVersion < 1) return corrupt;
  if (candidate.schemaVersion !== PROGRESSION_SCHEMA_VERSION) {
    return { status: "unsupported-version", version: candidate.schemaVersion };
  }

  switch (candidate.recordType) {
    case "permanent-profile":
      if (hasKeys(candidate, "schemaVersion", "recordType", "progress") && isDiscoveries(candidate.progress)) {
        return { status: "ok", record: candidate as unknown as PermanentProfile };
      }
      break;
    case "run-increment":
      if (hasKeys(candidate, "schemaVersion", "recordType", "runId", "discovered")
        && isRunId(candidate.runId) && isDiscoveries(candidate.discovered)) {
        return { status: "ok", record: candidate as unknown as RunIncrement };
      }
      break;
    case "settlement":
      if (hasKeys(candidate, "schemaVersion", "recordType", "runId", "outcome", "archiveCommitted") && isRunId(candidate.runId)
        && ((candidate.outcome === "success" && candidate.archiveCommitted === true)
          || (candidate.outcome === "failure" && candidate.archiveCommitted === false))) {
        return { status: "ok", record: candidate as unknown as SettlementRecord };
      }
      break;
    case "archive": {
      if (!hasKeys(candidate, "schemaVersion", "recordType", "profile", "settlements") || !Array.isArray(candidate.settlements)
        || !isObject(candidate.profile) || candidate.profile.recordType !== "permanent-profile") break;
      const profile = decodeRecord(candidate.profile);
      if (profile.status !== "ok") return profile;
      const runIds = new Set<RunId>();
      for (const value of candidate.settlements) {
        if (!isObject(value) || value.recordType !== "settlement") return corrupt;
        const settlement = decodeRecord(value);
        if (settlement.status !== "ok") return settlement;
        const record = settlement.record;
        if (record.recordType !== "settlement" || runIds.has(record.runId)) return corrupt;
        runIds.add(record.runId);
      }
      return { status: "ok", record: candidate as unknown as ProgressionArchive };
    }
  }
  return corrupt;
}

export function decodeProgressionRecord(source: string | null): ProgressionDecode {
  if (source === null) return { status: "missing" };
  let candidate: unknown;
  try {
    candidate = JSON.parse(source);
  } catch {
    return { status: "corrupt" };
  }
  return decodeRecord(candidate);
}

function union(a: readonly ContentId[], b: readonly ContentId[]): ContentId[] {
  return [...new Set([...a, ...b])].sort();
}

function mergeDiscoveries(saved: Discoveries, added: Discoveries): Discoveries | undefined {
  const counts = new Map(saved.elementFragments.map(({ elementId, count }) => [elementId, count]));
  for (const { elementId, count } of added.elementFragments) {
    const total = (counts.get(elementId) ?? 0) + count;
    if (!Number.isSafeInteger(total)) return;
    counts.set(elementId, total);
  }
  return {
    blueprintIds: union(saved.blueprintIds, added.blueprintIds),
    elementFragments: [...counts.keys()].sort().map((elementId) => ({ elementId, count: counts.get(elementId)! })),
    cardPoolEligibilityIds: union(saved.cardPoolEligibilityIds, added.cardPoolEligibilityIds),
    unlockedContentIds: union(saved.unlockedContentIds, added.unlockedContentIds),
  };
}

export type ProgressionSettlement =
  | { readonly status: "prepared"; readonly archive: ProgressionArchive }
  | { readonly status: "already-settled" | "outcome-conflict" | "fragment-overflow" };

export function prepareProgressionSettlement(archive: ProgressionArchive, run: RunIncrement,
  outcome: SettlementRecord["outcome"]): ProgressionSettlement {
  const previous = archive.settlements.find(({ runId }) => runId === run.runId);
  if (previous) return { status: previous.outcome === outcome ? "already-settled" : "outcome-conflict" };

  let profile = archive.profile;
  if (outcome === "success") {
    const progress = mergeDiscoveries(profile.progress, run.discovered);
    if (!progress) return { status: "fragment-overflow" };
    profile = { ...profile, progress };
  }

  const header = { schemaVersion: PROGRESSION_SCHEMA_VERSION, recordType: "settlement", runId: run.runId } as const;
  const record: SettlementRecord = outcome === "success"
    ? { ...header, outcome, archiveCommitted: true }
    : { ...header, outcome, archiveCommitted: false };
  return { status: "prepared", archive: { ...archive, profile, settlements: [...archive.settlements, record] } };
}
