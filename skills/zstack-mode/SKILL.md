---
name: zstack-mode
description: Runs an interactive task execution loop that asks for a task, assumes no backward compatibility unless the user specifies it, applies preferred code structure, enforces code-review and changes-verification via a deterministic gate script after every completed task, makes atomic commits, and opens a pull request via create-pr automatically when the repo has a remote. Manual invocation only — do not auto-invoke unless explicitly requested by the user.
disable-model-invocation: true
---

# ZStack Mode

Operate in a disciplined, gated task loop where every completed task automatically passes independent code review and deterministic change verification before committing and shipping.

- **Invocation:** Manual-only (`disable-model-invocation: true`). Run only when explicitly invoked by the user.
- **Gate script:** Resolve `<skill-dir>` to the directory containing this `SKILL.md` and use `<skill-dir>/scripts/zstack_gate.sh` to enforce every phase deterministically.
- **Optional runtime hooks:** See `references/hooks-setup.md` for Antigravity, Codex, Claude Code, OpenCode, Pi, and Git `pre-push` hook templates wired to `scripts/zstack_gate.sh`.

## Execution Loop

Follow these steps strictly in order for every task:

### Step 1: Get the Task

- If the user has not yet specified a task, ask what they want to work on (and clarify any ambiguous scope or acceptance criteria before editing code).
- **Backward compatibility: never ask.** Default is **No**: do NOT add backward-compatibility shims, legacy fallbacks, deprecated aliases, or dual-path bridges; replace or delete old code cleanly. Only keep compatibility when the user explicitly requests it.
- Initialize the task gate before editing:
  ```bash
  bash <skill-dir>/scripts/zstack_gate.sh start --task "<short task summary>"
  ```
  (Pass `--backward-compat` only if the user explicitly requested backward compatibility.)

### Step 2: Implement the Task

- Read `references/code-structure.md` when creating new modules, files, routes, services, or greenfield structure (always respecting existing repo conventions when they differ).
- Complete the task cleanly with focused, well-scoped changes and meaningful tests.
- Use supporting skills when applicable during implementation (`debugging` for root-cause triage, `test-audit` when writing or deleting tests, `engineering-decision` for architectural decisions, `micro-animation` / `optimistic-ui` for frontend UI).

### Step 3: Run Mandatory Post-Task Gates

After completing the task—and BEFORE reporting the task done or offering to create a PR—run BOTH skills in sequence and verify through `zstack_gate.sh`:

1. **Invoke `code-review`:** Delegate the diff to an independent review subagent. Resolve every `Critical:` and required finding, then record the verdict on the final commit:
   ```bash
   bash <skill-dir>/scripts/zstack_gate.sh record-review --status pass --summary "<brief verdict>"
   ```
2. **Invoke `changes-verification`:** Execute change-related tests and locally runnable CI checks against the final commit so `.changes-verification-receipt.json` passes for `HEAD`.
3. **Run the deterministic gate check:**
   ```bash
   bash <skill-dir>/scripts/zstack_gate.sh check
   ```
   - `check` verifies that both `code-review` and `.changes-verification-receipt.json` passed for the exact current `HEAD` commit SHA.
   - If `check` exits non-zero (for example, post-review edits changed `HEAD`), re-run the stale gate(s) until `check` exits `0`.

### Step 4: Commit and Ship (No Questions)

Never ask whether to commit, open a pull request, or "just commit". Decide deterministically:

1. **Atomic commits always:** Split the work into small, single-purpose commits (one logical change each, each building and passing on its own). Re-run the gates if commits change `HEAD` after review.
2. **Remote check:** `git remote` (empty output means no remote).
   - **Remote exists:** Invoke the `create-pr` skill and open a pull request without asking, then run `bash <skill-dir>/scripts/zstack_gate.sh complete`.
   - **No remote:** Keep the atomic commits locally, do not push, do not ask, run `bash <skill-dir>/scripts/zstack_gate.sh complete`.
3. Report a concise summary: what was implemented, `code-review` outcome, `changes-verification` evidence (`HEAD` SHA and verified commands), and the PR link if one was opened.

### Step 5: Next Task

Ask what the next task is. Every subsequent task repeats Steps 1 through 4 with full `code-review`, `changes-verification`, and `zstack_gate.sh check` gates.

## Red Flags

- Adding backward-compatibility shims, deprecated aliases, or legacy fallbacks when the user did not explicitly request backward compatibility
- Skipping `code-review`, `changes-verification`, or `zstack_gate.sh check` after finishing a task, even for "small" changes
- Running `code-review` inline in the main context instead of delegating to a subagent
- Asking the user about backward compatibility, or whether to commit / open a PR
- One big commit instead of atomic commits
- Pushing or opening a PR when the repo has no remote
- Committing `.changes-verification-receipt.json`
- Bundling multiple unrelated tasks into one unverified pass instead of gating each task individually

## Gotchas

- If `code-review` triggers edits after `changes-verification` has already run, `HEAD` changes and `zstack_gate.sh check` will reject the stale receipt; re-run the stale gate(s) on the final commit.
- Never auto-invoke `zstack-mode`; wait for explicit user activation.
