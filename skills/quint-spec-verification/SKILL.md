---
name: quint-spec-verification
description: Enforces formal specification and model-based trace verification using Quint (TLA+) before and after implementing stateful, concurrent, or high-stakes TypeScript/JavaScript logic. Use when building state machines, distributed workflows, resource allocators, schedulers, queues, payment/lease lifecycles, or whenever asked to formally verify code or prevent silent logic/race-condition bugs.
---

# Formal Spec & Model-Based Verification (Quint / TLA+)

Separate the **formal specification** from the **implementation**, and prove correctness with deterministic verification tools (`quint typecheck`, `quint test`, `quint run`, `quint verify`, and ITF trace replay) rather than relying on hand-written happy-path unit tests.

## Core Guardrails (Non-Negotiable)

1. **Spec Before Code:** Never write production TypeScript/JavaScript logic for stateful, concurrent, or high-stakes workflows until the `.qnt` specification exists, passes `quint typecheck`, `quint run`, and `quint verify`, and has its safety invariants explicitly approved by the user.
2. **Never Weaken Invariants:** Never delete, loosen, comment out, skip (`--no-invariant`), or add artificial preconditions to an invariant just to make a failing check pass. When verification fails, fix the state transition logic or report the design flaw to the user.
3. **No Self-Graded Unit Tests Only:** Hand-written example tests do not prove absence of race conditions, subtle multi-step interleavings, or state corruption. You MUST generate ITF execution traces from the verified `.qnt` spec and replay them against the real TypeScript/JavaScript implementation.
4. **Prove Non-Vacuity:** A spec whose `step` deadlocks or never enables an action passes safety invariants trivially. Every spec MUST declare `observation` reachability witnesses (verified to fire in `> 0` traces) and at least one concrete `run ...Test` witness scenario.

## When to Use — and When to Skip

Use Quint when bugs arise from **state interleavings, concurrency, retries, timeouts, or multi-step invariants**:

- **Use Quint:** State machines, distributed workflows, resource allocators, schedulers, job queues, lease/lock/fencing protocols, payment/escrow/idempotency lifecycles, outbox/saga orchestration, rate limiters, and concurrent cache/sync protocols.
- **Skip Quint:** Pure UI/styling, stateless data formatting, thin CRUD/glue handlers, external SDK wrappers without local state transitions, and throwaway prototypes. Reach for strict TypeScript types, schema constraints, and targeted tests there instead.

## Workflow: 4 Mandatory Phases

Resolve `<skill-dir>` to the directory containing this `SKILL.md`.

### Phase 1: Draft the Minimal `.qnt` Specification

Create `specs/<feature>.qnt` capturing only the essential state variables, legal state transitions (`action`), adversarial/nondeterministic environment choices (`oneOf()`), safety invariants (`invariant`), and reachability witnesses (`observation` + `run ...Test`).

Read `references/quint-patterns.md` for verified domain templates (allocators, payment/idempotency lifecycles, lease-based worker queues, outbox/duplicate-delivery workflows, and temporal properties).

**Template (`specs/<feature>.qnt`):**

```quint
module FeatureSpec {
  // 1. Constants & Types
  type Status = Idle | Active | Failed | Released
  pure val MAX_CAPACITY: int = 4

  // 2. State Variables
  var statuses: str -> Status
  var allocatedCost: str -> int
  var usedCapacity: int

  // 3. Initial State
  action init = all {
    statuses' = Map(),
    allocatedCost' = Map(),
    usedCapacity' = 0,
  }

  // 4. State Transitions (Guard conditions first, then primed next-state updates)
  action allocate(id: str, cost: int): bool = all {
    cost > 0,
    usedCapacity + cost <= MAX_CAPACITY,
    not(statuses.keys().contains(id)),
    statuses' = statuses.put(id, Active),
    allocatedCost' = allocatedCost.put(id, cost),
    usedCapacity' = usedCapacity + cost,
  }

  action release(id: str): bool = all {
    statuses.keys().contains(id),
    statuses.get(id) == Active,
    statuses' = statuses.put(id, Released),
    allocatedCost' = allocatedCost,
    usedCapacity' = usedCapacity - allocatedCost.get(id),
  }

  action markFailed(id: str): bool = all {
    statuses.keys().contains(id),
    statuses.get(id) == Active,
    statuses' = statuses.put(id, Failed),
    allocatedCost' = allocatedCost,
    usedCapacity' = usedCapacity - allocatedCost.get(id),
  }

  // 5. Step Relation (Nondeterministic interleaving of all actions)
  action step = {
    nondet id = Set("item-1", "item-2", "item-3").oneOf()
    any {
      {
        nondet cost = Set(1, 2).oneOf()
        allocate(id, cost)
      },
      release(id),
      markFailed(id),
    }
  }

  // 6. Safety Invariants (AUDIT TARGETS — auto-checked by `quint run` & `quint verify`)
  invariant noOvercommit = usedCapacity <= MAX_CAPACITY
  invariant noNegativeCapacity = usedCapacity >= 0
  invariant capacityMatchesActive = {
    val activeIds = statuses.keys().filter(id => statuses.get(id) == Active)
    usedCapacity == activeIds.fold(0, (acc, id) => acc + allocatedCost.get(id))
  }

  // 7. Reachability Observations (Anti-Vacuity Witnesses)
  observation reachedFullCapacity = usedCapacity == MAX_CAPACITY
  observation observedRelease = statuses.keys().exists(id => statuses.get(id) == Released)
  observation observedFailure = statuses.keys().exists(id => statuses.get(id) == Failed)

  // 8. Executable Witness Trace (`quint test`)
  run allocateAndReleaseTest = {
    init
      .then(allocate("item-1", 2))
      .then(allocate("item-2", 2))
      .then(release("item-1"))
      .then(all {
        assert(usedCapacity == 2),
        assert(statuses.get("item-1") == Released),
        statuses' = statuses,
        allocatedCost' = allocatedCost,
        usedCapacity' = usedCapacity,
      })
  }
}
```

#### Specification Modeling Rules

- **Keep domains small (small-scope hypothesis):** Use minimal finite sets (`2–3` actors/items, small capacities/deadlines like `3–4`) so Apalache/TLC explores all tricky interleavings without state-space explosion.
- **Explicit frame updates:** Every `action` branch must assign every `var` (using `x' = x` for unchanged variables). Missing a primed assignment fails Quint's effect checker.
- **Model the hostile environment:** Explicitly add actions for duplicate message deliveries, out-of-order arrivals, retries, lease expirations/clock ticks, partial failures, and stale worker completions.
- **Use `pure val` for fixed constants:** Reserve `const` for parameterized modules instantiated via `import M(MAX_CAPACITY = 4).*`.
- **Declare `invariant` and `observation` explicitly:** In Quint, `invariant` definitions are automatically checked by `quint run` and `quint verify`, and `observation` definitions report trace hit rates so unreachable branches are caught immediately.

#### Approval Gate (Required Before Phase 3)

Present to the user:
1. The plain-English statement of every safety invariant (and any temporal/liveness property).
2. The `.qnt` spec and verification results from Phase 2.
3. Explicit confirmation of invariants before implementing production TypeScript/JavaScript.

---

### Phase 2: Verify the Specification (`typecheck` → `test` → `run` → `verify`)

Run the deterministic verification gate script (recommended) or execute each stage explicitly:

```bash
bash <skill-dir>/scripts/verify-quint.sh \
  --main FeatureSpec \
  --max-samples 10000 \
  --max-steps 20 \
  --verify-steps 10 \
  specs/feature.qnt
```

The script enforces all five verification checks in order:

1. **Static hygiene & anti-vacuity scan:** Rejects specs with zero declared invariants (unless `--invariants` is explicitly supplied) or missing `init`/`step`.
2. **Type & effect checking (`quint typecheck`):** Validates types, pure vs. action vs. temporal modes, and complete primed variable assignments.
3. **Witness tests (`quint test`):** Runs every `run ...Test` scenario to confirm expected happy-path and edge-case sequences are reachable.
4. **Randomized simulation (`quint run`):** Explores thousands of randomized traces (`--max-samples=10000 --max-steps=20`), checking all invariants and verifying every declared `observation` fires in at least 1 trace (`0 trace(s)` fails the gate).
5. **Bounded model checking (`quint verify`):** Uses Apalache (`--backend=apalache`, default) or TLC (`--backend=tlc`) to symbolically/exhaustively check all reachable states up to `--max-steps=10`. For unbounded safety proofs, also check `--inductive-invariant`; for liveness properties ("eventually released", "no starvation"), check `--temporal`.

#### Falsification Sanity Check

Before trusting a green spec, mentally (or via a temporary mutation) break one critical guard (e.g., remove `usedCapacity + cost <= MAX_CAPACITY` or allow double-release) and confirm `quint run` / `quint verify` produces a concrete counterexample. Revert the mutation immediately.

#### Handling Verification Failures

When `quint run` or `quint verify` reports a violation or timeout, read `references/debugging-counterexamples.md` to replay the counterexample trace and classify the root cause:
- **Real design flaw / missing guard:** Fix the transition guard or state model — never weaken the invariant.
- **Vacuous / deadlocked spec (`observation` hit 0 times):** Fix overly strict guards or missing `step` branches.
- **Model-checker timeout / state explosion:** Shrink domain bounds, eliminate symmetric duplicates, or switch between `--backend=apalache` and `--backend=tlc`.

---

### Phase 3: Implement Production TypeScript/JavaScript Against the Spec

Only after Phase 2 passes and the user approves the invariants:

1. **Isolate the stateful core:** Keep state transitions in a clean TypeScript module/class/reducer decoupled from network, database, or wall-clock I/O (inject clock/storage/transport ports when needed) so the exact production transition code is directly drivable by ITF traces.
2. **Mirror spec structure 1-to-1:**
   - Map Quint sum types (`type Status = Idle | Active | Failed | Released`) to strict discriminated unions (`type Status = "Idle" | "Active" | "Failed" | "Released"`).
   - Map every Quint `action` to a named transition method/command with identical preconditions (guards) and atomic state updates.
   - Use exact integer arithmetic (`number` with `Number.isSafeInteger` checks or `bigint` for financial/high-precision counters) matching the spec's integer semantics.
3. **Fail closed on guard violations:** Reject illegal transitions explicitly (typed error result or thrown domain error) without mutating state.
4. **Mirror critical invariants as runtime assertions:** Enforce high-blast-radius invariants (e.g., `usedCapacity >= 0 && usedCapacity <= maxCapacity`) at transition boundaries in production so unexpected runtime corruption fails loudly instead of silently.

---

### Phase 4: Generate ITF Traces & Replay Against Production Code

Never stop at hand-written example unit tests. Prove the real TypeScript implementation conforms to the verified `.qnt` spec using **Model-Based Testing (MBT) via ITF trace replay**.

Read `references/itf-trace-replay.md` for the complete ITF JSON decoder, TypeScript trace replay harness, and CI integration patterns.

#### Step 4a: Generate Verified ITF Traces

Generate a diverse corpus of traces with `--mbt` enabled (which embeds `mbt::actionTaken` and `mbt::nondetPicks` into every state) plus targeted witness traces:

```bash
# 1. Generate 25 diverse randomized traces directly via verify-quint.sh:
bash <skill-dir>/scripts/verify-quint.sh \
  --main FeatureSpec \
  --emit-traces specs/traces \
  --n-traces 25 \
  --seed 0x12345 \
  specs/feature.qnt

# 2. Or directly via quint CLI:
quint run specs/feature.qnt \
  --main=FeatureSpec \
  --mbt \
  --max-samples=1000 \
  --max-steps=20 \
  --n-traces=25 \
  --seed=0x12345 \
  --out-itf=specs/traces/feature_{seq}.itf.json

# 3. Export targeted witness traces from `run ...Test` scenarios:
quint test specs/feature.qnt \
  --main=FeatureSpec \
  --out-itf=specs/traces/test_{test}_{seq}.itf.json
```

#### Step 4b: Replay Every Trace Against the Real Implementation

Write a trace-conformance test suite (e.g., `tests/<feature>.trace.test.ts`) that loads every `.itf.json` file and for each step `i = 1 .. states.length - 1`:

1. **Decode ITF values accurately:** Convert `{"#bigint": "..."}`, `{"#map": [...]}`, `{"#set": [...]}`, `{"#tup": [...]}`, and sum-type variants `{"tag": "...", "value": ...}` into native TypeScript values.
2. **Dispatch the real action:** Read `state["mbt::actionTaken"]` and `state["mbt::nondetPicks"]` (or an explicit `lastAction` spec variable) and invoke the corresponding production TypeScript method — never a test double or re-implementation.
3. **Assert full state equivalence:** Project the production instance's state into the same shape as the spec (`projectState(sut)`) and assert deep equality against decoded `states[i]`.
4. **Assert all invariants at every step:** Re-check every safety invariant on the production state after every single replayed transition.
5. **Test guard rejections (negative conformance):** In addition to replaying legal trace steps, assert that invoking actions when their spec guards are false (e.g., double release, over-capacity allocation, stale fencing token) is rejected and leaves production state completely unchanged.

#### Step 4c: Keep Spec and Implementation Synchronized

Whenever requirements or code change:
1. Update `specs/<feature>.qnt` first.
2. Re-run `scripts/verify-quint.sh` (including `quint verify`).
3. Regenerate ITF traces and re-run the TypeScript trace-conformance suite.

## Red Flags

- Writing stateful/concurrent TypeScript code first and "backfilling" a `.qnt` spec afterward (or skipping the spec altogether)
- Deleting, loosening, or gating an invariant to make `quint run` or `quint verify` pass
- Passing `--no-invariant` to `quint run` or `quint verify`
- Treating `quint run` alone as a proof without running `quint verify` (bounded/symbolic or exhaustive model checking)
- Shipping a spec whose `observation` hits `0 trace(s)` (vacuous pass due to deadlocked `step` or unsatisfiable guards)
- Writing only hand-crafted happy-path unit tests instead of replaying generated ITF traces against the real implementation
- Replaying ITF traces against a mock/stubbed state machine instead of the actual production TypeScript code
- Ignoring `{"#bigint": ...}` / `{"#map": ...}` ITF encodings or skipping full state projection checks during replay

## Gotchas

- **Default module name:** Without `--main`, Quint infers the module name from the filename; always pass `--main <ModuleName>` explicitly in scripts and CI.
- **`const` vs. `pure val`:** In Quint, `const X: int` declares an abstract module parameter (cannot have `= 4`); use `pure val X: int = 4` for concrete constants inside a standalone module.
- **Map key lookup safety:** Calling `m.get(k)` when `k` is not in `m.keys()` is a runtime evaluation error; always guard with `m.keys().contains(k)` first (or use `m.getOrElse(k, default)` when available).
- **ITF integers are `#bigint` objects:** Every Quint `int` serializes in ITF JSON as `{"#bigint": "42"}`, never as a raw JSON number. Always decode ITF values through a dedicated decoder (see `references/itf-trace-replay.md`).
- **`--mbt` nondet picks capture all `nondet` bindings in scope:** In `step`, if `nondet cost = ...` is declared above `any { allocate(id, cost), release(id) }`, `mbt::nondetPicks` includes `cost` even on `release` steps — scope `nondet` bindings inside each branch or ignore unused fields in the replayer dispatch.
- **Apalache first-run download & Java:** `quint verify --backend=apalache` requires Java and auto-downloads Apalache on first run (or connects to `--server-endpoint`). For small finite-state specs where explicit state enumeration is faster, `--backend=tlc` is an alternative.
