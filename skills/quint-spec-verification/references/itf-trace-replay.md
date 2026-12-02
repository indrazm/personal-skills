# ITF Trace Replay & Model-Based Conformance (TypeScript)

Formal verification of a `.qnt` spec proves the **design** is sound; **ITF trace replay** proves the **production TypeScript/JavaScript implementation** actually conforms to that verified design across hundreds of legal, adversarial, and edge-case state sequences.

---

## 1. ITF JSON Value Encodings (Quint / Apalache ADR-015)

Quint exports traces in the Informal Trace Format (`.itf.json`). Never read raw JSON fields directly as JS primitives without decoding:

| Quint Type | ITF JSON Representation | Decoded TypeScript Value |
| --- | --- | --- |
| `int` | `{"#bigint": "42"}` | `number` (safe int) or `bigint` |
| `bool` / `str` | `true` / `"item-1"` | `boolean` / `string` |
| `Set[T]` | `{"#set": [v1, v2]}` | `Set<T>` (or sorted `T[]`) |
| `K -> V` (`Map`) | `{"#map": [[k1, v1], [k2, v2]]}` | `Record<string, V>` or `Map<K, V>` |
| `(T1, T2)` (`Tuple`) | `{"#tup": [v1, v2]}` | `[T1, T2]` |
| `List[T]` | `[v1, v2]` | `T[]` |
| Record `{ a: T }` | `{"a": v}` | `{ a: T }` |
| Unit variant `Active` | `{"tag": "Active", "value": {"#tup": []}}` | `"Active"` (or `{ tag: "Active" }`) |
| Payload variant `Some(x)` | `{"tag": "Some", "value": x}` | `{ tag: "Some", value: x }` |
| `--mbt` metadata | `"mbt::actionTaken": "allocate"`, `"mbt::nondetPicks": { "id": { "tag": "Some", "value": "item-1" } }` | Action name + unwrapped optional picks |

---

## 2. Generating a Diverse Trace Corpus

Generate traces from multiple sources so replay exercises both broad randomized interleavings and targeted edge cases:

```bash
# 1. Randomized MBT traces (includes mbt::actionTaken & mbt::nondetPicks)
quint run specs/feature.qnt \
  --main=FeatureSpec \
  --mbt \
  --max-samples=2000 \
  --max-steps=25 \
  --n-traces=30 \
  --seed=0x2026 \
  --out-itf=specs/traces/sim_{seq}.itf.json

# 2. Witness traces from `run ...Test` scenarios
quint test specs/feature.qnt \
  --main=FeatureSpec \
  --out-itf=specs/traces/test_{test}_{seq}.itf.json

# 3. Targeted rare-state trace via `quint verify --observation` (optional)
# Note: `quint verify --out-itf` does NOT include `mbt::*` fields; include an
# explicit `var lastAction` in the spec if replaying `quint verify` traces.
quint verify specs/feature.qnt \
  --main=FeatureSpec \
  --observation=reachedFullCapacity \
  --out-itf=specs/traces/obs_full_capacity.itf.json
```

---

## 3. Zero-Dependency TypeScript ITF Decoder (`tests/helpers/itf-decoder.ts`)

```ts
export interface ItfTrace {
  "#meta": {
    format: "ITF";
    source?: string;
    status?: string;
    description?: string;
  };
  vars: string[];
  states: ItfState[];
}

export type ItfState = Record<string, unknown> & {
  "#meta": { index: number };
  "mbt::actionTaken"?: string;
  "mbt::nondetPicks"?: Record<string, unknown>;
};

export function decodeInt(v: unknown): number {
  if (typeof v === "object" && v !== null && "#bigint" in v) {
    const n = Number((v as { "#bigint": string })["#bigint"]);
    if (!Number.isSafeInteger(n)) {
      throw new Error(`ITF #bigint exceeds JS safe integer: ${JSON.stringify(v)}`);
    }
    return n;
  }
  throw new Error(`Expected ITF #bigint, got: ${JSON.stringify(v)}`);
}

export function decodeBigInt(v: unknown): bigint {
  if (typeof v === "object" && v !== null && "#bigint" in v) {
    return BigInt((v as { "#bigint": string })["#bigint"]);
  }
  throw new Error(`Expected ITF #bigint, got: ${JSON.stringify(v)}`);
}

export function decodeMap<V>(
  v: unknown,
  decodeValue: (raw: unknown) => V,
): Record<string, V> {
  if (typeof v !== "object" || v === null || !("#map" in v)) {
    throw new Error(`Expected ITF #map, got: ${JSON.stringify(v)}`);
  }
  const entries = (v as { "#map": [string, unknown][] })["#map"];
  const result: Record<string, V> = {};
  for (const [k, rawVal] of entries) {
    result[k] = decodeValue(rawVal);
  }
  return result;
}

export function decodeSet<T>(
  v: unknown,
  decodeItem: (raw: unknown) => T,
): T[] {
  if (typeof v !== "object" || v === null || !("#set" in v)) {
    throw new Error(`Expected ITF #set, got: ${JSON.stringify(v)}`);
  }
  return (v as { "#set": unknown[] })["#set"].map(decodeItem);
}

export function decodeEnumTag<T extends string>(v: unknown): T {
  if (typeof v === "object" && v !== null && "tag" in v) {
    return (v as { tag: T }).tag;
  }
  throw new Error(`Expected ITF sum-type variant, got: ${JSON.stringify(v)}`);
}

export function decodeOption<T>(
  v: unknown,
  decodeSome: (raw: unknown) => T,
): T | undefined {
  if (typeof v !== "object" || v === null || !("tag" in v)) {
    throw new Error(`Expected ITF Option variant, got: ${JSON.stringify(v)}`);
  }
  const opt = v as { tag: "Some" | "None"; value: unknown };
  return opt.tag === "Some" ? decodeSome(opt.value) : undefined;
}
```

---

## 4. Model-Based Trace Replay Harness (`tests/feature.trace.test.ts`)

Replay every generated `.itf.json` file against the **real production implementation** (never a mock or re-implementation). Works identically with `vitest`, `bun:test`, `jest`, or `node:test`.

```ts
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest"; // or "bun:test"
import { CapacityAllocator, type Status } from "../src/capacity-allocator";
import {
  decodeEnumTag,
  decodeInt,
  decodeMap,
  decodeOption,
  type ItfState,
  type ItfTrace,
} from "./helpers/itf-decoder";

interface ExpectedState {
  statuses: Record<string, Status>;
  allocatedCost: Record<string, number>;
  usedCapacity: number;
}

function decodeExpectedState(state: ItfState): ExpectedState {
  return {
    statuses: decodeMap(state.statuses, (v) => decodeEnumTag<Status>(v)),
    allocatedCost: decodeMap(state.allocatedCost, decodeInt),
    usedCapacity: decodeInt(state.usedCapacity),
  };
}

function assertProductionInvariants(
  sut: CapacityAllocator,
  maxCapacity: number,
): void {
  const snap = sut.snapshot();
  expect(snap.usedCapacity).toBeGreaterThanOrEqual(0);
  expect(snap.usedCapacity).toBeLessThanOrEqual(maxCapacity);

  const activeSum = Object.entries(snap.statuses)
    .filter(([, status]) => status === "Active")
    .reduce((acc, [id]) => acc + snap.allocatedCost[id], 0);
  expect(snap.usedCapacity).toBe(activeSum);
}

function applyTraceStep(sut: CapacityAllocator, state: ItfState): void {
  const action = state["mbt::actionTaken"];
  const picks = state["mbt::nondetPicks"] ?? {};
  const id = decodeOption(picks.id, (v) => String(v));
  const cost = decodeOption(picks.cost, decodeInt);

  switch (action) {
    case "allocate":
      if (id === undefined || cost === undefined) {
        throw new Error(`Missing allocate args in trace state ${state["#meta"].index}`);
      }
      sut.allocate(id, cost);
      return;
    case "release":
      if (id === undefined) {
        throw new Error(`Missing release id in trace state ${state["#meta"].index}`);
      }
      sut.release(id);
      return;
    case "markFailed":
      if (id === undefined) {
        throw new Error(`Missing markFailed id in trace state ${state["#meta"].index}`);
      }
      sut.markFailed(id);
      return;
    default:
      throw new Error(`Unhandled Quint action in trace replay: ${String(action)}`);
  }
}

const TRACE_DIR = join(process.cwd(), "specs/traces");
const traceFiles = readdirSync(TRACE_DIR)
  .filter((f) => f.endsWith(".itf.json") && f.startsWith("sim_"))
  .sort();

describe("CapacityAllocator ITF trace conformance", () => {
  it("has generated ITF traces to replay", () => {
    expect(traceFiles.length).toBeGreaterThan(0);
  });

  for (const file of traceFiles) {
    it(`conforms to verified Quint trace: ${file}`, () => {
      const trace: ItfTrace = JSON.parse(readFileSync(join(TRACE_DIR, file), "utf8"));
      const MAX_CAPACITY = 4;
      const sut = new CapacityAllocator(MAX_CAPACITY);

      // Step 0: assert initial state matches spec init
      expect(sut.snapshot()).toEqual(decodeExpectedState(trace.states[0]));
      assertProductionInvariants(sut, MAX_CAPACITY);

      // Steps 1..N: replay exact action sequence and verify full state + invariants
      for (let i = 1; i < trace.states.length; i++) {
        const state = trace.states[i];
        applyTraceStep(sut, state);
        expect(sut.snapshot()).toEqual(decodeExpectedState(state));
        assertProductionInvariants(sut, MAX_CAPACITY);
      }
    });
  }

  it("rejects illegal transitions without mutating state (negative conformance)", () => {
    const sut = new CapacityAllocator(4);
    sut.allocate("item-1", 3);
    const beforeOvercommit = sut.snapshot();

    expect(() => sut.allocate("item-2", 2)).toThrow();
    expect(sut.snapshot()).toEqual(beforeOvercommit);

    sut.release("item-1");
    const afterRelease = sut.snapshot();

    // Double release must fail closed and leave state intact
    expect(() => sut.release("item-1")).toThrow();
    expect(sut.snapshot()).toEqual(afterRelease);
  });
});
```

---

## 5. Replaying Traces Without `--mbt` (Explicit `lastAction` Pattern)

`quint run --mbt` automatically injects `mbt::actionTaken` and `mbt::nondetPicks`. However, `quint verify --out-itf` and `quint test --out-itf` only serialize declared `var`s. If you want a single uniform replay format across `run`, `test`, and `verify`:

1. Add a sum type and variable to your `.qnt` spec:
   ```quint
   type LastAction =
     | Init
     | Allocate({ id: str, cost: int })
     | Release(str)
     | MarkFailed(str)

   var lastAction: LastAction
   ```
2. Set `lastAction' = ...` in `init` and every action.
3. Dispatch in TypeScript by switching on `state.lastAction.tag` and reading `state.lastAction.value`.

---

## 6. Preventing Spec–Code Drift in CI

- Commit `specs/<feature>.qnt` and a deterministic `--seed` trace-generation command in `package.json` (e.g., `"verify:specs"` and `"test:traces"`).
- In CI, run `verify-quint.sh` (or `quint typecheck` + `quint run` + `quint verify`), regenerate traces into a temp/output folder, and execute the TypeScript trace-replay test suite against the fresh traces so stale committed traces can never mask drift.
- Never allow an empty `specs/traces/` directory to silently pass—always assert `traceFiles.length > 0`.
