# Finding & Fixing Flaky Tests

Use this workflow when hunting intermittent test failures, triaging CI flakes, or hardening an unstable unit or E2E suite. Apply it together with the Authoring Gate and Retention Bar in `SKILL.md`.

## Golden Rules

1. **Never mask flakiness:** Do NOT add retries (`retries: 3`, `jest.retryTimes`), inflate timeouts, insert `sleep` / `waitForTimeout`, or skip tests to make CI green. Retries hide bugs and slow down every failure.
2. **Audit value before polishing:** Before investing time fixing a flaky test, check it against the Authoring Gate in `SKILL.md`. If the test is a junk change-detector or duplicate contract with no meaningful protection, **delete it** instead of stabilizing noise.
3. **Check production code first:** Intermittent failures frequently expose real concurrency races, missing `await`s, non-deterministic SQL queries, or leaked listeners in production code. Rule out a product bug before changing the test.
4. **Reproduce before fixing; stress-verify after fixing:** Every fix must move from an observed failure rate (or concrete deterministic root cause) to **100% pass rate** under repeated stress runs.

---

## Step 1: Discover Flaky Candidates

Use all three signals—don't rely on guesswork:

1. **CI history (highest signal):** Look for tests that fail inconsistently across commits or pass on re-run (e.g., `gh run list --status failure`, job retry logs, Playwright flaky report).
2. **Static flake-smell scan:** Run `scripts/find-flaky.sh --scan <path>` to surface common flake vectors across test files:
   - Hardcoded sleeps and fixed waits (`sleep`, `Bun.sleep`, `setTimeout`, `waitForTimeout`)
   - Wall-clock / timezone coupling (`Date.now()`, `new Date()`, `performance.now()`)
   - Unseeded randomness (`Math.random()`)
   - Hardcoded ports (`localhost:3000`, `127.0.0.1:8080`) or fixed `/tmp/...` paths
   - Playwright `networkidle` waits and retry-masking configs (`retries: N`, `test.flaky`)
3. **Stress reproduction:** Run suspect tests repeatedly, in randomized order, and under parallel contention:

```bash
# Repeat a suspect test 20 times sequentially
bash <skill-dir>/scripts/find-flaky.sh --runs 20 -- bun test path/to/file.test.ts

# Expose order dependence (use your runner's shuffle flag)
bash <skill-dir>/scripts/find-flaky.sh --runs 10 -- bun test --randomize path/to/file.test.ts

# Expose timing races, port collisions, and shared-state contention under CPU load
bash <skill-dir>/scripts/find-flaky.sh --runs 16 --parallel 4 -- bun test path/to/file.test.ts
```

Classify the outcome:
- **0/N passed:** Deterministic failure (not flaky)—debug normally.
- **1..N-1/N passed:** Confirmed flake—inspect the saved failure logs in the reported log directory.
- **N/N passed despite CI flakes:** Increase contention (`--parallel 4`), run the full sibling directory with `--randomize` to catch cross-file leakage, or match CI's environment (timezone `TZ=UTC`, slower CPU, cold cache).

---

## Step 2: Diagnose Root Cause & Apply the Exact Fix

Read the saved failure log alongside both the test file and the production code under test, then map to the root cause:

| Root Cause | Typical Symptom | Wrong "Fix" (Reject) | Root Fix |
| --- | --- | --- | --- |
| **Async race / arbitrary sleep** | Passes locally, fails under CI CPU load; uses `sleep` / `waitForTimeout` / unawaited promises | Increase sleep or timeout | Await the real promise, event, or state transition. Use condition polling (`expect.poll`), Playwright web-first assertions (`await expect(el).toBeVisible()`), and register `waitForResponse` *before* clicking. |
| **Shared mutable state / order dependence** | Passes alone, fails in full suite or `--randomize` | Run suite serially forever | Isolate state per test: fresh DB/schema/transaction, unique `mkdtempSync` directory, restore `process.env` and mocks in `afterEach`, eliminate module-level mutable fixtures. |
| **Wall-clock / timezone / timer coupling** | Fails near midnight, month boundaries, DST, or on slow CI ticks (`elapsed < 10ms`) | Loosen assertion margin wildly | Inject a clock/timestamp parameter (preferred) or use deterministic fake timers restored in `afterEach`. Normalize dates to explicit UTC/ISO values. |
| **Port or filesystem collision** | Fails under `--parallel` with `EADDRINUSE`, `ENOENT`, or corrupted files | Disable parallel execution | Bind ephemeral port `0` (read `server.port` dynamically) and allocate per-test `mkdtempSync` temp dirs cleaned up in `finally`/`afterEach`. |
| **Non-deterministic ordering** | Array order flips between runs (SQL without `ORDER BY`, `Promise.all` race, map/fs traversal) | Sort the test output when order is a product contract | If order is part of the contract, fix production code (add deterministic `ORDER BY` / tie-breaker). If order is intentionally unspecified, assert set/unordered containment. |
| **Unseeded randomness** | Fails 1 in 50 runs on edge-case inputs (duplicate keys, special chars, boundary numbers) | Re-run until green | Replace with explicit deterministic fixtures covering the edge cases, or seed the generator and log the seed on failure. |
| **Leaked handles / open servers / timers** | Test passes, then a later test hangs, errors on closed DB, or receives stale events | Add `process.exit(0)` or raise suite timeout | Track and tear down every server, socket, child process, interval, and `AbortController` in `afterEach` / `finally`. |
| **External network / env coupling** | Fails offline, on rate limits, or across developer machines/OSes | Add retry wrapper | Replace live third-party calls with a local loopback stub server or deterministic boundary fake; avoid reading host git/locale/home config. |

### Production Bug Check

If the flake comes from a real production bug (for example: a race condition in React state reconciliation, missing `await` before returning a response, missing `ORDER BY`, or a leaked background job):
- Fix the **production owner**, not the test.
- Keep the regression test deterministic so it reliably catches the bug if reintroduced.

---

## Step 3: Verify Stability & Report

1. **Stress-verify the fix** with the exact reproduction command that failed before:
   - Unit / integration tests: **>= 20/20** consecutive passes (plus `--parallel 4` and `--randomize` when applicable).
   - E2E tests: **>= 5/5** (or **>= 10/10** for previously frequent flakes) consecutive passes with retries disabled (`--retries=0`).
2. **Run the owning suite and sibling suites** to confirm cleanup/isolation did not break adjacent tests.
3. **Remove any temporary retry masks** (`retries`, `test.flaky`, inflated timeouts) that were hiding the flake.
4. **Report concisely:**
   - Test path and name
   - Before-fix failure rate and failure mode (e.g., `3/20 failed with EADDRINUSE`)
   - Root cause (production bug vs. test defect) and minimal fix applied
   - Post-fix stress verification result (e.g., `20/20 passed`, `16/16 passed under --parallel 4`)
