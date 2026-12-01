import {
  decodeProgressionRecord,
  ELEMENT_FRAGMENT_REQUIREMENT,
  prepareProgressionSettlement,
  PROGRESSION_SCHEMA_VERSION,
} from "./progression-records.ts";
import type { ContentId, Discoveries, ProgressionArchive, RunId, RunIncrement } from "./progression-records.ts";
import { BLUEPRINT_IDS, hasCompleteBlueprints, R2 } from "./r2-config.ts";
import type { BlueprintId } from "./r2-config.ts";

const version = PROGRESSION_SCHEMA_VERSION;
const elementIds: readonly ContentId[] = ["element.gold", "element.wood", "element.water", "element.fire", "element.earth"];
const formIds: readonly ContentId[] = ["form.shotgun", "form.extractor", "form.lookout", "form.gatling", "form.sniper"];
const directUnlockIds: readonly ContentId[] = ["boss.warden", "title.warden", "threat.high"];

export const R2_PROFILE_KEY = "estd.r2.profile.v1";
export const R2_PENDING_PREFIX = "estd.r2.pending.v1.";
export const R2_ARCHIVE_DB = "estd.r2.archive";
export const R2_ARCHIVE_STORE = "state";
export const R2_ARCHIVE_RECORD = "profile";

export type R2ProfileId = `profile.${string}`;
export interface R2Profile {
  readonly schemaVersion: typeof version;
  readonly recordType: "r2-profile";
  readonly profileId: R2ProfileId;
  readonly archive: ProgressionArchive;
  readonly receipts: readonly RunIncrement[];
}

export interface R2PendingSettlement {
  readonly schemaVersion: typeof version;
  readonly recordType: "r2-pending";
  readonly outcome: "success";
  readonly profileId: R2ProfileId;
  readonly history: R2Profile;
  readonly increment: RunIncrement;
}

type DataError = { readonly status: "corrupt" } | { readonly status: "unsupported-version"; readonly version: number };
type Unavailable = { readonly status: "unavailable" };
export type R2ProfileRead = { readonly status: "ok"; readonly profile: R2Profile }
  | { readonly status: "missing" } | DataError | Unavailable;
export type R2ProfileReady = Exclude<R2ProfileRead, { status: "missing" }>
  | { readonly status: "write-failed"; readonly profile: R2Profile }
  | { readonly status: "pending-recovery" };
export type R2PendingDecode = { readonly status: "ok"; readonly packet: R2PendingSettlement } | DataError;
export type R2PendingRead = { readonly status: "ok"; readonly packets: readonly R2PendingSettlement[] }
  | DataError | Unavailable;
export type R2SaveResult =
  | { readonly status: "saved" | "already-saved"; readonly profile: R2Profile; readonly pendingRetained: boolean }
  | { readonly status: "write-failed"; readonly pendingRetained: boolean }
  | { readonly status: "different-profile" | "missing-profile" | "conflict" }
  | DataError | Unavailable;

type StorageAccess = Pick<Storage, "getItem" | "setItem" | "removeItem" | "length" | "key">;
type MainOperation<T> = (source: unknown, put: (bytes: string) => void) => T;
export interface R2ArchivePlatform {
  storage(): StorageAccess;
  transaction<T>(mode: IDBTransactionMode, operation: MainOperation<T>): Promise<T>;
}

function openDatabase(): Promise<IDBDatabase> {
  return new Promise((resolve, reject) => {
    const request = indexedDB.open(R2_ARCHIVE_DB, 1);
    request.onupgradeneeded = () => request.result.createObjectStore(R2_ARCHIVE_STORE);
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error);
  });
}

async function browserTransaction<T>(mode: IDBTransactionMode, operation: MainOperation<T>): Promise<T> {
  const database = await openDatabase();
  try {
    return await new Promise<T>((resolve, reject) => {
      const transaction = database.transaction(R2_ARCHIVE_STORE, mode, mode === "readwrite" ? { durability: "strict" } : undefined);
      const store = transaction.objectStore(R2_ARCHIVE_STORE);
      let result: T;
      let error: unknown;
      transaction.oncomplete = () => resolve(result);
      transaction.onabort = () => reject(error ?? transaction.error ?? new Error("Archive transaction aborted"));
      const current = store.get(R2_ARCHIVE_RECORD);
      current.onsuccess = () => {
        try {
          result = operation(current.result ?? null, (bytes) => { store.put(bytes, R2_ARCHIVE_RECORD); });
        } catch (failure) {
          error = failure;
          transaction.abort();
        }
      };
    });
  } finally {
    database.close();
  }
}

const browserPlatform: R2ArchivePlatform = {
  storage: () => localStorage,
  transaction: browserTransaction,
};

function jsonObject(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function readJson(source: string): unknown {
  try {
    return JSON.parse(source) as unknown;
  } catch {
    return undefined;
  }
}

function dataError(value: unknown, ...fields: string[]): DataError | undefined {
  if (!jsonObject(value) || typeof value.schemaVersion !== "number"
    || !Number.isSafeInteger(value.schemaVersion) || value.schemaVersion < 1) return { status: "corrupt" };
  if (value.schemaVersion !== version) return { status: "unsupported-version", version: value.schemaVersion };
  if (Object.keys(value).length !== fields.length + 1 || fields.some((field) => !Object.hasOwn(value, field))) {
    return { status: "corrupt" };
  }
}

function validProfileId(value: unknown): value is R2ProfileId {
  return typeof value === "string" && /^profile\.[a-z0-9][a-z0-9_-]{0,95}$/.test(value);
}

function supportedDiscovery(progress: Discoveries): boolean {
  return progress.blueprintIds.every((id) => BLUEPRINT_IDS.some((known) => known === id))
    && progress.elementFragments.every(({ elementId, count }) =>
      elementIds.includes(elementId) && count <= ELEMENT_FRAGMENT_REQUIREMENT);
}

function validIncrement(discovered: Discoveries): boolean {
  return supportedDiscovery(discovered)
    && discovered.elementFragments.every(({ count }) => count > 0)
    && discovered.cardPoolEligibilityIds.every((id) => formIds.includes(id))
    && discovered.unlockedContentIds.every((id) => directUnlockIds.includes(id));
}

function permanentProgress(progress: Discoveries): Discoveries {
  const elementFragments = progress.elementFragments.map(({ elementId, count }) => ({
    elementId, count: Math.min(count, ELEMENT_FRAGMENT_REQUIREMENT),
  }));
  const qualifiedElements = elementFragments.filter(({ count }) => count === ELEMENT_FRAGMENT_REQUIREMENT)
    .map(({ elementId }) => elementId);
  const forms = progress.cardPoolEligibilityIds.filter((id) => formIds.includes(id));
  const unlocked = progress.unlockedContentIds.filter((id) => directUnlockIds.includes(id));
  if (hasCompleteBlueprints(progress.blueprintIds)) unlocked.push(R2.smg.id);
  return {
    ...progress,
    elementFragments,
    cardPoolEligibilityIds: [...forms, ...qualifiedElements].sort(),
    unlockedContentIds: unlocked.sort(),
  };
}

function readIncrement(value: unknown) {
  return decodeProgressionRecord(JSON.stringify(value) ?? "null");
}

function validateProfile(value: unknown): R2ProfileRead {
  const error = dataError(value, "recordType", "profileId", "archive", "receipts");
  if (error) return error;
  if (!jsonObject(value) || value.recordType !== "r2-profile" || !validProfileId(value.profileId)
    || !Array.isArray(value.receipts)) return { status: "corrupt" };

  const envelope = decodeProgressionRecord(JSON.stringify(value.archive));
  if (envelope.status === "unsupported-version") return envelope;
  if (envelope.status !== "ok" || envelope.record.recordType !== "archive") return { status: "corrupt" };
  const archive = envelope.record;
  const progress = archive.profile.progress;
  const derived = permanentProgress(progress);
  if (!supportedDiscovery(progress)
    || !sameIds(progress.cardPoolEligibilityIds, derived.cardPoolEligibilityIds)
    || !sameIds(progress.unlockedContentIds, derived.unlockedContentIds)) {
    return { status: "corrupt" };
  }

  const committed = new Set(archive.settlements.filter(({ outcome }) => outcome === "success").map(({ runId }) => runId));
  const receipts: RunIncrement[] = [];
  const receiptedFragments = new Map<ContentId, number>();
  for (const candidate of value.receipts) {
    const receipt = readIncrement(candidate);
    if (receipt.status === "unsupported-version") return receipt;
    if (receipt.status !== "ok" || receipt.record.recordType !== "run-increment" || !committed.delete(receipt.record.runId)) {
      return { status: "corrupt" };
    }
    const discovered = receipt.record.discovered;
    if (!validIncrement(discovered)
      || discovered.blueprintIds.some((id) => !progress.blueprintIds.includes(id))
      || discovered.cardPoolEligibilityIds.some((id) => !progress.cardPoolEligibilityIds.includes(id))
      || discovered.unlockedContentIds.some((id) => !progress.unlockedContentIds.includes(id))) {
      return { status: "corrupt" };
    }
    for (const { elementId, count } of discovered.elementFragments) {
      const total = (receiptedFragments.get(elementId) ?? 0) + count;
      receiptedFragments.set(elementId, Math.min(total, ELEMENT_FRAGMENT_REQUIREMENT));
    }
    receipts.push(receipt.record);
  }
  const savedFragments = new Map(progress.elementFragments.map(({ elementId, count }) => [elementId, count]));
  if (committed.size || archive.settlements.length !== receipts.length
    || [...receiptedFragments].some(([elementId, count]) => (savedFragments.get(elementId) ?? 0) < count)) {
    return { status: "corrupt" };
  }
  return { status: "ok", profile: { schemaVersion: version, recordType: "r2-profile", profileId: value.profileId, archive, receipts } };
}

export function decodeR2Profile(source: string | null): R2ProfileRead {
  return source === null ? { status: "missing" } : validateProfile(readJson(source));
}

export function decodeR2Pending(source: string): R2PendingDecode {
  const candidate = readJson(source);
  const error = dataError(candidate, "recordType", "outcome", "profileId", "history", "increment");
  if (error) return error;
  if (!jsonObject(candidate) || candidate.recordType !== "r2-pending" || candidate.outcome !== "success") {
    return { status: "corrupt" };
  }
  const history = validateProfile(candidate.history);
  if (history.status === "unsupported-version") return history;
  const increment = readIncrement(candidate.increment);
  if (increment.status === "unsupported-version") return increment;
  if (history.status !== "ok" || candidate.profileId !== history.profile.profileId
    || increment.status !== "ok" || increment.record.recordType !== "run-increment"
    || !validIncrement(increment.record.discovered)) {
    return { status: "corrupt" };
  }
  const run = increment.record;
  if (history.profile.receipts.some(({ runId }) => runId === run.runId)) return { status: "corrupt" };
  return { status: "ok", packet: freezeData({
    schemaVersion: version, recordType: "r2-pending", outcome: "success",
    profileId: history.profile.profileId, history: history.profile, increment: run,
  }) };
}

function freezeData<T>(value: T): T {
  if (value !== null && typeof value === "object") {
    for (const child of Object.values(value)) freezeData(child);
    Object.freeze(value);
  }
  return value;
}

function blankDiscoveries(blueprintIds: readonly BlueprintId[] = []): Discoveries {
  return { blueprintIds: [...new Set(blueprintIds)].sort(), elementFragments: [],
    cardPoolEligibilityIds: [], unlockedContentIds: [] };
}

function newProfile(): R2Profile {
  return {
    schemaVersion: version, recordType: "r2-profile", profileId: `profile.${crypto.randomUUID()}`,
    archive: { schemaVersion: version, recordType: "archive", profile: {
      schemaVersion: version, recordType: "permanent-profile", progress: blankDiscoveries(),
    }, settlements: [] },
    receipts: [],
  };
}

export function createR2RunId(): RunId {
  return `run.${crypto.randomUUID()}`;
}

export function makeR2Settlement(profile: R2Profile, runId: RunId, blueprintIds: readonly BlueprintId[]): R2PendingSettlement {
  return makeFullSettlement(profile, runId, blankDiscoveries(blueprintIds));
}

export function makeFullSettlement(profile: R2Profile, runId: RunId, discovered: Discoveries): R2PendingSettlement {
  return freezeData({
    schemaVersion: version, recordType: "r2-pending", outcome: "success", profileId: profile.profileId,
    history: structuredClone(profile), increment: {
      schemaVersion: version, recordType: "run-increment", runId, discovered: structuredClone(discovered),
    },
  });
}

function sameIds(a: readonly string[], b: readonly string[]): boolean {
  return a.length === b.length && a.every((id) => b.includes(id));
}

function sameDiscovery(a: RunIncrement, b: RunIncrement): boolean {
  const left = a.discovered;
  const right = b.discovered;
  return a.runId === b.runId && sameIds(left.blueprintIds, right.blueprintIds)
    && sameIds(left.cardPoolEligibilityIds, right.cardPoolEligibilityIds)
    && sameIds(left.unlockedContentIds, right.unlockedContentIds)
    && left.elementFragments.length === right.elementFragments.length
    && left.elementFragments.every(({ elementId, count }) =>
      right.elementFragments.some((fragment) => fragment.elementId === elementId && fragment.count === count));
}

function currentProfile(source: unknown, platform: R2ArchivePlatform): R2ProfileRead {
  if (source === null) return decodeR2Profile(platform.storage().getItem(R2_PROFILE_KEY));
  return typeof source === "string" ? decodeR2Profile(source) : { status: "corrupt" };
}

export async function readR2Profile(platform: R2ArchivePlatform = browserPlatform): Promise<R2ProfileRead> {
  try {
    return await platform.transaction("readonly", (source) => currentProfile(source, platform));
  } catch {
    return { status: "unavailable" };
  }
}

function pendingKey(packet: R2PendingSettlement): string {
  return R2_PENDING_PREFIX + packet.increment.runId;
}

function listPending(storage: StorageAccess): R2PendingRead {
  const packets: R2PendingSettlement[] = [];
  for (let index = 0; index < storage.length; index += 1) {
    const key = storage.key(index);
    if (!key?.startsWith(R2_PENDING_PREFIX)) continue;
    const value = storage.getItem(key);
    if (value === null) continue;
    const result = decodeR2Pending(value);
    if (result.status !== "ok") return result;
    if (key !== pendingKey(result.packet)) return { status: "corrupt" };
    packets.push(result.packet);
  }
  return { status: "ok", packets };
}

function isApplied(profile: R2Profile, packet: R2PendingSettlement): boolean {
  return profile.profileId === packet.profileId && profile.receipts.some((receipt) => sameDiscovery(receipt, packet.increment));
}

/** Copy the browser's durable records without sweeping pending transactions. */
export async function exportPortableProfile(platform: R2ArchivePlatform = browserPlatform) {
  return platform.transaction("readonly", (source) => {
    const current = currentProfile(source, platform);
    const pending = listPending(platform.storage());
    if (current.status !== "ok" || pending.status !== "ok") {
      throw new Error("无法读取完整档案，原数据已保留。");
    }
    return {
      schemaVersion: 1 as const,
      recordType: "estd-web-profile-export" as const,
      profile: current.profile,
      pending: pending.packets,
    };
  });
}

export async function readR2Pending(platform: R2ArchivePlatform = browserPlatform): Promise<R2PendingRead> {
  try {
    const storage = platform.storage();
    const pending = listPending(storage);
    if (pending.status !== "ok") return pending;
    const current = await readR2Profile(platform);
    if (current.status !== "ok") return pending;
    const packets = pending.packets.filter((packet) => {
      if (!isApplied(current.profile, packet)) return true;
      cleanPending(storage, packet);
      return false;
    });
    return { status: "ok", packets };
  } catch {
    return { status: "unavailable" };
  }
}

function writePending(storage: StorageAccess | undefined, source: string | null, packet: R2PendingSettlement): boolean {
  if (!storage) return false;
  if (source !== null) return true;
  try {
    const key = pendingKey(packet);
    const bytes = JSON.stringify(packet);
    storage.setItem(key, bytes);
    return storage.getItem(key) === bytes;
  } catch {
    return false;
  }
}

function cleanPending(storage: StorageAccess | undefined, packet: R2PendingSettlement): boolean {
  if (!storage) return false;
  try {
    const key = pendingKey(packet);
    const source = storage.getItem(key);
    if (source === null) return false;
    const existing = decodeR2Pending(source);
    if (existing.status === "ok" && existing.packet.profileId === packet.profileId
      && sameDiscovery(existing.packet.increment, packet.increment)) storage.removeItem(key);
    return storage.getItem(key) !== null;
  } catch {
    return true;
  }
}

export async function ensureR2Profile(platform: R2ArchivePlatform = browserPlatform): Promise<R2ProfileReady> {
  let attempted: R2Profile | undefined;
  try {
    return await platform.transaction<R2ProfileReady>("readwrite", (source, put) => {
      const current = currentProfile(source, platform);
      if (current.status === "ok") {
        if (source !== null) return current;
        // Migrate only a valid legacy profile, preserving the original bytes and profile identity.
        attempted = current.profile;
      } else {
        if (current.status !== "missing") return current;
        const pending = listPending(platform.storage());
        if (pending.status !== "ok") return pending;
        if (pending.packets.length) return { status: "pending-recovery" };
        attempted = newProfile();
      }
      put(JSON.stringify(attempted));
      return { status: "ok", profile: attempted };
    });
  } catch {
    return attempted ? { status: "write-failed", profile: attempted } : { status: "unavailable" };
  }
}

type SaveWrite = { attempted: boolean; pendingRetained: boolean; storage?: StorageAccess };

export async function saveR2Settlement(packet: R2PendingSettlement, { allowCreate = false } = {},
  platform: R2ArchivePlatform = browserPlatform): Promise<R2SaveResult> {
  const validated = decodeR2Pending(JSON.stringify(packet));
  if (validated.status !== "ok") return validated;
  const write: SaveWrite = { attempted: false, pendingRetained: false };
  try {
    const result = await platform.transaction<R2SaveResult>("readwrite", (source, put) =>
      saveInTransaction(source, put, platform, validated.packet, allowCreate, write));
    // The receipt and entitlement are authoritative only after the readwrite transaction completes.
    if (result.status === "saved" || result.status === "already-saved") {
      return { ...result, pendingRetained: cleanPending(write.storage, validated.packet) };
    }
    return result;
  } catch {
    return write.attempted ? { status: "write-failed", pendingRetained: write.pendingRetained } : { status: "unavailable" };
  }
}

function saveInTransaction(source: unknown, put: (bytes: string) => void, platform: R2ArchivePlatform,
  packet: R2PendingSettlement, allowCreate: boolean, write: SaveWrite): R2SaveResult {
  const current = currentProfile(source, platform);
  if (current.status !== "ok" && current.status !== "missing") return current;
  if (current.status === "missing" && !allowCreate) return { status: "missing-profile" };
  const base = current.status === "ok" ? current.profile : packet.history;
  if (base.profileId !== packet.profileId) return { status: "different-profile" };

  let previous: string | null = null;
  try {
    const storage = platform.storage();
    previous = storage.getItem(pendingKey(packet));
    write.storage = storage;
  } catch {
    // Local storage can be denied independently of the main archive.
  }

  const recorded = base.receipts.find(({ runId }) => runId === packet.increment.runId);
  if (recorded) {
    if (!sameDiscovery(recorded, packet.increment)) return { status: "conflict" };
    if (source === null) {
      write.attempted = true;
      write.pendingRetained = previous !== null;
      put(JSON.stringify(base));
    }
    return { status: "already-saved", profile: base, pendingRetained: false };
  }

  if (previous !== null) {
    const decoded = decodeR2Pending(previous);
    if (decoded.status !== "ok") return decoded;
    if (decoded.packet.profileId !== packet.profileId || !sameDiscovery(decoded.packet.increment, packet.increment)) {
      return { status: "conflict" };
    }
  }
  const prepared = prepareProgressionSettlement(base.archive, packet.increment, "success");
  if (prepared.status !== "prepared") return { status: "conflict" };
  const progress = permanentProgress(prepared.archive.profile.progress);
  const profile: R2Profile = {
    ...base,
    archive: { ...prepared.archive, profile: { ...prepared.archive.profile, progress } },
    receipts: [...base.receipts, packet.increment],
  };
  write.pendingRetained = writePending(write.storage, previous, packet);
  write.attempted = true;
  put(JSON.stringify(profile));
  return { status: "saved", profile, pendingRetained: false };
}
