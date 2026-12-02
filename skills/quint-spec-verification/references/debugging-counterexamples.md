# Debugging Quint Counterexamples, Type Errors & Verification Timeouts

When `quint typecheck`, `quint run`, or `quint verify` fails or slows down, **never weaken an invariant, comment out a property, or pass `--no-invariant`**. Classify the failure first, reproduce the exact counterexample, and fix the root cause.

---

## Step 1: Classify the Failure (4 Root Causes)

| Cause | Signal | Correct Fix |
| --- | --- | --- |
| **1. Real design flaw / race condition** | `quint run` or `quint verify` prints a finite state sequence ending in an invariant violation where every transition is realistic. | Fix the missing guard or state update in the `.qnt` spec (and document the flaw if it affects product requirements). Never weaken the invariant. |
| **2. Unconstrained / unrealistic environment** | Counterexample takes an impossible shortcut (e.g., `release(id, arbitraryCost)` subtracting a cost different from what `id` allocated). | Fix the action signature or state representation (`allocatedCost: str -> int`) so the spec models the real protocol accurately. |
| **3. Vacuous or deadlocked spec** | `quint run` reports `[ok]` with `Trace length statistics: max=1` or an `observation` hit `0 trace(s)`. | One or more guards in `step` are unsatisfiable, or `init` starts in a deadlocked state. Fix the overly strict guard or missing branch and re-verify `observation` hit rates. |
| **4. Model-checker timeout / state explosion** | `quint verify` hangs or runs out of memory on Apalache or TLC. | Shrink domain bounds, simplify data structures, break symmetry, or switch between `--backend=apalache` and `--backend=tlc`. |

---

## Step 2: Reproduce & Turn Counterexamples into Permanent Tests

1. **Reproduce deterministically with `--seed`:**
   `quint run` always prints `Use --seed=0x... --backend=rust to reproduce.` Re-run with `--verbosity=3` and `--seed=...` to inspect the full step-by-step state diff.
2. **Export the failing trace to ITF:**
   ```bash
   quint run specs/feature.qnt --main=FeatureSpec --seed=0x... --mbt --out-itf=specs/traces/counterexample.itf.json
   ```
3. **Pin the failing interleaving as a `run ...Test` regression:**
   Before fixing the transition logic, write a `run bugRegressionTest` that replays the exact failing action sequence, assert the expected post-fix state, verify it fails before the fix and passes after the fix with `quint test`.

---

## Step 3: Common Quint Compiler & Runtime Errors

### 1. Missing Primed Assignment (Effect Error)
- **Symptom:** Effect checker complains that a `var` is assigned in one branch of `any`/`if` but not another.
- **Fix:** Every branch of an `action` must assign **every** `var` declared in the module. For unchanged variables, write explicit frame assignments (`x' = x`).

### 2. `const X: int = 4` Parse Error
- **Symptom:** Syntax error on `const` with an initializer.
- **Fix:** In Quint, `const` declares an abstract module parameter (`const MAX: int`, instantiated via `import M(MAX = 4).*`). For concrete constants inside a standalone module, use `pure val MAX: int = 4`.

### 3. Redefining Built-in Names (`QNT101`)
- **Symptom:** `Error [QNT101]: Built-in name 'fail' is redefined` (also applies to `all`, `any`, `and`, `or`, `not`, `in`, `set`, `get`, `put`, `keys`, `size`, `assert`, `expect`).
- **Fix:** Rename the action or variable (e.g., `markFailed` instead of `fail`).

### 4. Calling `.values()` on a Map (`QNT404`)
- **Symptom:** `Error [QNT404]: Name 'values' not found`. Quint maps expose `.keys()`, `.get(k)`, `.put(k, v)`, `.set(k, v)`, and `.mapBy(...)`, not `.values()`.
- **Fix:** Quantify over `.keys()`:
  ```quint
  statuses.keys().exists(k => statuses.get(k) == Released)
  statuses.keys().forall(k => balances.get(k) >= 0)
  ```

### 5. Unguarded `m.get(k)` Runtime Error
- **Symptom:** `quint run` aborts with a missing-key runtime error.
- **Fix:** Always guard map lookups with `m.keys().contains(k)` inside `all { ... }` (Quint evaluates conjuncts in order in simulation, and Apalache requires key membership before `get`), or use `if (m.keys().contains(k)) m.get(k) else 0`.

### 6. Calling `oneOf()` on an Empty Set
- **Symptom:** Action unexpectedly disables or fails when `someSet.oneOf()` evaluates on `Set()`.
- **Fix:** Guard with `someSet.size() > 0` before `nondet x = someSet.oneOf()`.

---

## Step 4: Fixing Vacuous Specs (`observation` Hit `0 trace(s)`)

A spec can pass `quint run` and `quint verify` with **zero** errors while testing nothing if `step` is deadlocked.

Check two metrics in every `quint run` output:
1. **`Trace length statistics`:** If `max=1`, `step` was never enabled from `init`. Inspect every guard in every branch of `step`.
2. **`Observations:`:** Every declared `observation` should fire in `> 0` traces. If an observation reports `0 trace(s)`:
   - Write a `run reachObsTest` chaining actions manually with `.then(...)` to pinpoint which transition guard is blocking reachability.
   - Increase `--max-steps` if the target state requires more than 20 steps to reach (or check if your `step` spends too many steps on no-op/stuttering actions).
   - Remove redundant or contradictory guards in transitions.

---

## Step 5: Taming `quint verify` Timeouts & State-Space Explosion

1. **Apply the small-scope hypothesis aggressively:**
   Most concurrency and state-machine bugs appear with `2` workers, `2–3` items/keys, `1–2` message payloads, and `MAX_TIME = 4–6`. Verify exhaustively at small bounds first, then run `quint run --max-samples=50000` at larger bounds via a parameterized module.
2. **Choose the right backend for your spec shape:**
   - `--backend=apalache` (default): Symbolic SMT bounded model checker. Excels at larger integer ranges, symbolic nondeterminism, and `--inductive-invariant` checks up to `--max-steps=10`.
   - `--backend=tlc`: Explicit-state breadth-first model checker. Often dramatically faster for small finite-state protocols with heavy set/map operations and full `--temporal` liveness checks.
3. **Flatten state representations:**
   Replace deeply nested maps/records (`str -> { history: List[{ ts: int, actor: str }] }`) with flat maps or counters (`str -> int`, `Set[str]`). Model-check only state that affects future guards or invariants—omit audit strings, timestamps, or logging fields that do not influence transitions.
4. **Prevent unbounded state growth:**
   In specs with clocks (`clock' = clock + 1`) or sequence numbers, cap `clock < MAX_TIME` in `tick` (or prove an `--inductive-invariant` instead of finite-state enumeration) so TLC's state graph stays finite.
5. **Prove unbounded depth with `--inductive-invariant`:**
   If increasing `--max-steps` past 10–15 gets slow in Apalache, switch to an inductive proof:
   ```bash
   quint verify specs/feature.qnt --main=FeatureSpec --inductive-invariant=inductiveInv
   ```
   When Apalache returns an unreachable counterexample state `s0`, add the missing structural relationship (e.g., `allocatedCost.keys() == statuses.keys()`) to `inductiveInv`—never weaken the original safety `invariant`.
