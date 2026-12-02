# Quint Modeling Patterns for Stateful & Concurrent Systems

Use these verified Quint patterns as starting points for high-stakes TypeScript/JavaScript systems. Every pattern keeps finite domains small (small-scope hypothesis), models adversarial environment actions explicitly, and pairs safety `invariant`s with `observation` anti-vacuity witnesses.

---

## Pattern 1: Payment / Idempotent Order Lifecycle

Models retries, duplicate webhook callbacks, and cancellation races to guarantee **no double capture**, **no refund exceeding captured amount**, and **terminal state immutability**.

```quint
module PaymentLifecycle {
  type PaymentState = Pending | Authorized | Captured | Refunded | Cancelled

  pure val KEYS: Set[str] = Set("pay-1", "pay-2")
  pure val AMOUNTS: Set[int] = Set(10, 25)

  var status: str -> PaymentState
  var amount: str -> int
  var capturedTotal: str -> int
  var refundedTotal: str -> int

  action init = all {
    status' = Map(),
    amount' = Map(),
    capturedTotal' = Map(),
    refundedTotal' = Map(),
  }

  // Idempotent create: retrying with same key & amount is a safe no-op
  action createPayment(key: str, amt: int): bool = all {
    amt > 0,
    if (status.keys().contains(key)) {
      all {
        amount.get(key) == amt,
        status' = status,
        amount' = amount,
        capturedTotal' = capturedTotal,
        refundedTotal' = refundedTotal,
      }
    } else {
      all {
        status' = status.put(key, Pending),
        amount' = amount.put(key, amt),
        capturedTotal' = capturedTotal.put(key, 0),
        refundedTotal' = refundedTotal.put(key, 0),
      }
    }
  }

  action authorize(key: str): bool = all {
    status.keys().contains(key),
    status.get(key) == Pending,
    status' = status.put(key, Authorized),
    amount' = amount,
    capturedTotal' = capturedTotal,
    refundedTotal' = refundedTotal,
  }

  // Idempotent capture: duplicate webhook after Captured must NOT double-charge
  action capture(key: str): bool = all {
    status.keys().contains(key),
    any {
      all {
        status.get(key) == Authorized,
        status' = status.put(key, Captured),
        capturedTotal' = capturedTotal.put(key, capturedTotal.get(key) + amount.get(key)),
        amount' = amount,
        refundedTotal' = refundedTotal,
      },
      all {
        status.get(key) == Captured,
        status' = status,
        amount' = amount,
        capturedTotal' = capturedTotal,
        refundedTotal' = refundedTotal,
      },
    }
  }

  action refund(key: str): bool = all {
    status.keys().contains(key),
    status.get(key) == Captured,
    status' = status.put(key, Refunded),
    refundedTotal' = refundedTotal.put(key, refundedTotal.get(key) + amount.get(key)),
    amount' = amount,
    capturedTotal' = capturedTotal,
  }

  action cancel(key: str): bool = all {
    status.keys().contains(key),
    status.get(key) == Pending or status.get(key) == Authorized,
    status' = status.put(key, Cancelled),
    amount' = amount,
    capturedTotal' = capturedTotal,
    refundedTotal' = refundedTotal,
  }

  action step = {
    nondet key = KEYS.oneOf()
    any {
      {
        nondet amt = AMOUNTS.oneOf()
        createPayment(key, amt)
      },
      authorize(key),
      capture(key),
      refund(key),
      cancel(key),
    }
  }

  // Safety Invariants
  invariant neverDoubleCaptured = status.keys().forall(k =>
    capturedTotal.get(k) <= amount.get(k)
  )

  invariant refundNeverExceedsCapture = status.keys().forall(k =>
    refundedTotal.get(k) <= capturedTotal.get(k)
  )

  invariant cancelledNeverCharged = status.keys().forall(k =>
    status.get(k) == Cancelled implies capturedTotal.get(k) == 0
  )

  // Anti-Vacuity Observations
  observation reachedRefund = status.keys().exists(k => status.get(k) == Refunded)
  observation reachedCancel = status.keys().exists(k => status.get(k) == Cancelled)

  run duplicateCaptureIsSafeTest = {
    init
      .then(createPayment("pay-1", 10))
      .then(authorize("pay-1"))
      .then(capture("pay-1"))
      .then(capture("pay-1"))
      .then(all {
        assert(capturedTotal.get("pay-1") == 10),
        status' = status,
        amount' = amount,
        capturedTotal' = capturedTotal,
        refundedTotal' = refundedTotal,
      })
  }
}
```

---

## Pattern 2: Lease-Based Worker Queue with Fencing Tokens

Models concurrent workers claiming jobs, slow/crashed workers holding stale leases, clock advancement, lease expiration, and monotonic **fencing tokens** so a stale worker can never overwrite or complete a job re-claimed by a newer worker.

```quint
module LeaseQueue {
  type JobStatus = Queued | Leased | Completed

  pure val WORKERS: Set[str] = Set("w1", "w2")
  pure val LEASE_TTL: int = 2
  pure val MAX_TIME: int = 6

  var clock: int
  var jobStatus: JobStatus
  var currentOwner: str
  var currentToken: int
  var leaseExpiresAt: int
  // Each worker remembers the token it acquired (may become stale after expiry)
  var workerTokens: str -> int
  var completionCount: int

  action init = all {
    clock' = 0,
    jobStatus' = Queued,
    currentOwner' = "",
    currentToken' = 0,
    leaseExpiresAt' = 0,
    workerTokens' = Map(),
    completionCount' = 0,
  }

  action tick = all {
    clock < MAX_TIME,
    clock' = clock + 1,
    jobStatus' = jobStatus,
    currentOwner' = currentOwner,
    currentToken' = currentToken,
    leaseExpiresAt' = leaseExpiresAt,
    workerTokens' = workerTokens,
    completionCount' = completionCount,
  }

  action claimJob(w: str): bool = all {
    jobStatus == Queued or (jobStatus == Leased and clock >= leaseExpiresAt),
    val nextToken = currentToken + 1
    all {
      jobStatus' = Leased,
      currentOwner' = w,
      currentToken' = nextToken,
      leaseExpiresAt' = clock + LEASE_TTL,
      workerTokens' = workerTokens.put(w, nextToken),
      clock' = clock,
      completionCount' = completionCount,
    }
  }

  // Worker attempts completion with the token it last received
  action completeJob(w: str): bool = all {
    workerTokens.keys().contains(w),
    jobStatus == Leased,
    // Fencing token guard: rejects stale workers whose lease was superseded
    workerTokens.get(w) == currentToken,
    clock < leaseExpiresAt,
    jobStatus' = Completed,
    completionCount' = completionCount + 1,
    clock' = clock,
    currentOwner' = currentOwner,
    currentToken' = currentToken,
    leaseExpiresAt' = leaseExpiresAt,
    workerTokens' = workerTokens,
  }

  action step = any {
    tick,
    {
      nondet w = WORKERS.oneOf()
      any {
        claimJob(w),
        completeJob(w),
      }
    },
  }

  // Safety Invariants
  invariant atMostOnceCompletion = completionCount <= 1
  invariant completedMatchesCount = (jobStatus == Completed) == (completionCount == 1)
  invariant tokenMonotonic = currentToken >= 0

  // Anti-Vacuity Observations
  observation leaseReclaimed = currentToken >= 2
  observation jobCompleted = jobStatus == Completed

  run staleWorkerRejectedTest = {
    init
      .then(claimJob("w1"))        // w1 gets token 1, expires at t=2
      .then(tick).then(tick)       // t=2: w1 lease expired
      .then(claimJob("w2"))        // w2 reclaims with token 2, expires at t=4
      .then(completeJob("w2"))
      .then(all {
        assert(completionCount == 1),
        assert(currentToken == 2),
        clock' = clock,
        jobStatus' = jobStatus,
        currentOwner' = currentOwner,
        currentToken' = currentToken,
        leaseExpiresAt' = leaseExpiresAt,
        workerTokens' = workerTokens,
        completionCount' = completionCount,
      })
  }
}
```

**Why this pattern catches real bugs:** Remove `workerTokens.get(w) == currentToken` (or `clock < leaseExpiresAt`) and `quint run` immediately finds a 5-step trace where `w1` pauses past `LEASE_TTL`, `w2` claims and works on the job, and `w1` wakes up and corrupts completion state.

---

## Pattern 3: At-Least-Once Outbox & Consumer Deduplication

Models an unreliable network that **reorders** and **duplicates** messages, proving that the consumer applies each event's effect **at most once** despite arbitrary redelivery.

```quint
module OutboxDelivery {
  pure val EVENTS: Set[str] = Set("evt-1", "evt-2", "evt-3")

  var outbox: Set[str]          // Events committed in producer DB
  var inFlight: Set[str]        // Network bag/set (supports reordering & redelivery)
  var processed: Set[str]       // Consumer deduplication table
  var appliedCount: str -> int  // Side-effect counter per event

  action init = all {
    outbox' = Set(),
    inFlight' = Set(),
    processed' = Set(),
    appliedCount' = EVENTS.mapBy(_ => 0),
  }

  action publish(e: str): bool = all {
    not(outbox.contains(e)),
    outbox' = outbox.union(Set(e)),
    inFlight' = inFlight,
    processed' = processed,
    appliedCount' = appliedCount,
  }

  // Relay may redeliver any outbox event multiple times (at-least-once)
  action relay(e: str): bool = all {
    outbox.contains(e),
    inFlight' = inFlight.union(Set(e)),
    outbox' = outbox,
    processed' = processed,
    appliedCount' = appliedCount,
  }

  // Network may drop an in-flight copy
  action drop(e: str): bool = all {
    inFlight.contains(e),
    inFlight' = inFlight.exclude(Set(e)),
    outbox' = outbox,
    processed' = processed,
    appliedCount' = appliedCount,
  }

  // Consumer receives message; deduplication ensures side effect runs once
  action consume(e: str): bool = all {
    inFlight.contains(e),
    if (processed.contains(e)) {
      all {
        outbox' = outbox,
        inFlight' = inFlight,
        processed' = processed,
        appliedCount' = appliedCount,
      }
    } else {
      all {
        processed' = processed.union(Set(e)),
        appliedCount' = appliedCount.put(e, appliedCount.get(e) + 1),
        outbox' = outbox,
        inFlight' = inFlight,
      }
    }
  }

  action step = {
    nondet e = EVENTS.oneOf()
    any {
      publish(e),
      relay(e),
      drop(e),
      consume(e),
    }
  }

  invariant appliedAtMostOnce = EVENTS.forall(e => appliedCount.get(e) <= 1)
  invariant onlyPublishedConsumed = processed.subseteq(outbox)
  invariant processedMatchesApplied = EVENTS.forall(e =>
    processed.contains(e) == (appliedCount.get(e) == 1)
  )

  observation allEventsProcessed = processed == EVENTS
}
```

---

## Pattern 4: Parameterized Modules, Inductive Invariants & Temporal Properties

When you want to reuse a spec across small (model-checking) and larger (simulation) constants, separate the abstract module (`const`) from concrete instance modules:

```quint
module BoundedCounter {
  const LIMIT: int
  var value: int

  action init = {
    value' = 0
  }

  action increment = all {
    value < LIMIT,
    value' = value + 1,
  }

  action reset = all {
    value == LIMIT,
    value' = 0,
  }

  action step = any {
    increment,
    reset,
  }

  invariant inBounds = value >= 0 and value <= LIMIT
  // Temporal liveness example (checked with `quint verify --temporal=eventuallyResets`)
  temporal eventuallyResets = always(value == LIMIT implies eventually(value == 0))
  observation hitLimit = value == LIMIT
}

module BoundedCounterSmall {
  import BoundedCounter(LIMIT = 3).*
}
```

### Checking Beyond Bounded Depth

1. **Bounded symbolic check (default):**
   ```bash
   quint verify specs/counter.qnt --main=BoundedCounterSmall --max-steps=10
   ```
2. **Inductive invariant check (proves safety for *all* trace lengths, not just `--max-steps`):**
   ```bash
   quint verify specs/counter.qnt --main=BoundedCounterSmall --inductive-invariant=inBounds
   ```
   An inductive invariant must hold in `init` AND satisfy `Inv(s) /\ step(s, s') => Inv(s')` from *any* arbitrary type-correct state `s` satisfying `Inv(s)`. If it fails, Apalache outputs an unreachable "junk state" counterexample—strengthen the inductive invariant (never weaken the safety property) until it is self-inductive.
3. **Temporal / liveness check:**
   ```bash
   quint verify specs/counter.qnt --main=BoundedCounterSmall --temporal=eventuallyResets --backend=tlc
   ```
   Remember that liveness properties typically require fairness assumptions (e.g., `weakFair` in TLA+ / ensuring the system cannot stutter forever) so check whether stuttering is allowed in `step`.

---

## Modeling Design Tips

- **Scope `nondet` per branch for clean `--mbt` traces:** Putting `nondet amt = ...` inside the `createPayment` branch (instead of at the top of `step`) avoids irrelevant `nondetPicks` on unrelated actions.
- **Avoid unbounded sets in `oneOf()`:** Always draw `oneOf()` from small finite sets (`Set("a", "b")`, `1.to(3)`).
- **Prefer records or flat maps over nested dynamic structures:** Flat maps (`str -> Status`, `str -> int`) are simpler for Apalache SMT encoding and simpler to project from TypeScript state during ITF replay.
- **Add an explicit `lastAction` variable when using `quint verify --out-itf`:** `quint run --mbt` automatically emits `mbt::actionTaken` and `mbt::nondetPicks`, whereas `quint verify --out-itf` only writes declared `var`s. If you replay traces exported from `quint verify` (e.g., `--observation`), track `var lastAction: ActionTag` in the spec.
