# Indra Zulfi's Agent Skills

My personal collection of reusable skills for AI coding agents—covering the engineering workflows, quality gates, and frontend UI patterns I use day to day.

Built on the [Agent Skills](https://agentskills.io/) specification and installable via [skills.sh](https://skills.sh/).

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

## Installation

Install all skills from this collection:

```bash
npx skills add indrazm/personal-skills
```

Or install a specific skill:

```bash
npx skills add indrazm/personal-skills --skill code-review
```

## Skills in This Collection

### Engineering & Quality

#### `zstack-mode` *(manual invocation only)*

Runs an interactive, gated task loop: asks what task to execute (assumes no backward compatibility unless specified, never asks), applies preferred architecture conventions from `references/code-structure.md`, enforces `code-review` and `changes-verification` via `scripts/zstack_gate.sh` (with optional Antigravity, Codex, Claude Code, OpenCode, Pi, and Git hook templates in `references/hooks-setup.md`), makes atomic commits, and automatically opens a PR via `create-pr` when the repo has a remote (no question; no remote means local commits only). Marked `disable-model-invocation: true` so agents do not auto-invoke it.

**Use when:**

- Explicitly invoked to run tasks through the full review → verify → optional PR loop

#### `code-review`

Performs multi-axis code review across correctness, readability, architecture, security, and performance by delegating to an independent subagent. Includes a detailed review checklist in `references/review-checklist.md`.

**Use when:**

- Reviewing a PR, diff, file, or code snippet
- Evaluating code before merging any change
- Auditing code quality after implementation or refactoring

#### `debugging`

Performs systematic, bird's-eye root-cause debugging instead of patching downstream symptoms across layers.

**Use when:**

- Tests fail or builds break
- Runtime behavior diverges from expectations
- Regressions or unexpected errors appear

#### `test-audit`

Audits, gates, prunes, and stabilizes unit and E2E tests so suites only keep meaningful, deterministic behavioral proof—rejecting on-screen text/copy checks, string change-detector tests, duplicate layer coverage, test-only production seams, and flaky retry/sleep masks. Includes `references/audit-workflow.md`, `references/pruning-campaign.md`, `references/flaky-tests.md`, and `scripts/find-flaky.sh` for flake-smell scanning and repeated/parallel stress verification.

**Use when:**

- Writing, changing, or reviewing unit or E2E tests
- Auditing or pruning low-value, flaky, or change-detector tests from a codebase
- Hunting, reproducing, and root-cause-fixing flaky unit or E2E tests

#### `quint-spec-verification`

Enforces formal specification and model-based trace verification using Quint (TLA+) before and after implementing stateful, concurrent, or high-stakes TypeScript/JavaScript logic—requiring verified `.qnt` specs and user-approved invariants before coding, forbidding invariant weakening, and replaying generated `--mbt` ITF traces against the real implementation. Includes verified modeling templates in `references/quint-patterns.md`, a TypeScript ITF decoder and replay harness in `references/itf-trace-replay.md`, counterexample/timeout triage in `references/debugging-counterexamples.md`, and deterministic verification + trace emission via `scripts/verify-quint.sh`.

**Use when:**

- Building state machines, distributed workflows, resource allocators, schedulers, queues, or payment/lease lifecycles
- Formally verifying concurrency/interleaving invariants with Quint (`quint typecheck`, `quint run`, `quint verify`)
- Generating and replaying ITF execution traces against TypeScript/JavaScript implementations

#### `changes-verification`

Enforces deterministic pre-PR verification by discovering changed files and CI workflows, running change-related tests and locally runnable CI checks via `scripts/verify.sh`, and writing a commit-bound verification receipt enforced by `scripts/pre-push-hook.sh`.

**Use when:**

- Before creating or updating a pull request (mandatory gate for `create-pr`)
- After completing a feature, refactor, or bug fix
- Verifying that a branch is ready for review or CI

#### `create-pr`

Creates pull requests after enforcing a mandatory `changes-verification` gate, verifying branch hygiene and diff size, and writing evidence-backed PR descriptions.

**Use when:**

- Creating or opening a pull request
- Preparing a branch for review and merge

#### `engineering-decision`

Records, updates, and supersedes engineering and architectural decisions in `docs/decision/` as numbered Markdown files (ADRs) with bidirectional lifecycle tracking. Includes `scripts/adr.sh` for deterministic listing/scaffolding and `references/adr-template.md`.

**Use when:**

- Making technical, architectural, data-model, or tooling decisions
- Evaluating trade-offs between engineering approaches
- Superseding, deprecating, or canceling a prior decision

#### `oxlint-setup`

Sets up and maintains the standard Bun + `oxlint` + `oxfmt` configuration and custom 16-rule JS plugin (`zstack/*`) bundled in `assets/oxlint/`—including configurable `layer-boundaries` and `vendor-boundaries` rules plus presets (`product-monorepo`, `library-monorepo`, `single-app`) scaffolded via `scripts/apply-oxlint.sh`.

**Use when:**

- Bootstrapping strict linting, formatting, and layered architecture enforcement in a TypeScript/Bun repo
- Migrating from ESLint/Prettier to `oxlint` and `oxfmt`
- Adding or testing custom JS oxlint rules

#### `optimize-ci` *(manual invocation only)*

Audits the last 150 GitHub Actions runs via `scripts/audit_ci.sh` and optimizes CI pipelines toward sub-1-minute p50 and sub-2-minute p95 PR checks without hiding failures or reducing coverage. Marked `disable-model-invocation: true` so agents do not auto-invoke it.

**Use when:**

- Explicitly invoked to audit and speed up repository CI pipelines

### Frontend & UI

#### `cheap-ui-audit`

Audits frontend components, pages, and screenshots for visual signals that make a UI look cheap or unpolished across layout discipline, micro-consistency, typography, color restraint, and edge-case states, returning prioritized CSS/Tailwind fixes. Includes `references/cheap-ui-signals.md`.

**Use when:**

- Auditing a component, page, or screenshot for visual polish
- Fixing generic, cluttered, or inconsistent Tailwind/CSS styling
- Checking edge-case states (empty, loading, error, overflow, focus)

#### `micro-animation`

Designs and implements UI micro-animations using classical animation principles, direction-aware easing curves (`ease-in`, `ease-out`, `ease-in-out`), motion orchestration, and `prefers-reduced-motion` accessibility. Includes reusable tokens and patterns in `references/easing-and-patterns.md`.

**Use when:**

- Adding hover, focus, press, toggle, or feedback animations to UI controls
- Designing enter, exit, and layout transitions for modals, drawers, menus, or cards
- Auditing or refining frontend motion code

#### `optimistic-ui`

Implements optimistic UI updates for mutations (sending messages, editing items, toggles, image uploads) with stable client IDs/hashes, flicker-free image swaps, and restrained enter-only micro-animations. Includes concrete patterns in `references/patterns.md`.

**Use when:**

- Building chat, messaging, comment, or form mutation flows
- Implementing optimistic image or attachment uploads
- Fixing UI flickers, scroll jumps, or re-triggered animations during reconciliation

### Agent Harness

#### `agent-instruction-audit` *(manual invocation only)*

Audits an Anvia (`@anvia/core`) `Agent` definition, `instructions`, `context`, `skills`, `middlewares`, and runtime options against core operating principles (9-rule rubric in `references/agent-instruction-principles.md`), prompt-caching hygiene, `toolConcurrency`/`maxTurns`, and tool-schema alignment, producing a concise TL;DR scorecard and prioritized gap analysis. Marked `disable-model-invocation: true` so agents do not auto-invoke it.

**Use when:**

- Explicitly invoked to audit or optimize an Anvia `Agent` setup or instruction builder
- Checking prompt-caching hygiene across `instructions`, `skills`, `context`, and `onCompletionRequest` middlewares

#### `agent-tool-audit` *(manual invocation only)*

Audits Anvia (`@anvia/core`) `createTool` definitions, handlers, `outputSchema` shapes, and `onToolOutput` middlewares against plain-text formatting conventions (canonical TypeScript templates in `references/format-examples.md`), metadata separation via `lifecycle`/`observability`/`emitStreamEvent`, line-number anchoring, and truncation guardrails, plus a reusable Anvia-aware invariant guard in `scripts/assert-plain-text-output.js`. Marked `disable-model-invocation: true` so agents do not auto-invoke it.

**Use when:**

- Explicitly invoked to audit existing Anvia tools and `onToolOutput` middlewares for token efficiency and LLM readability
- Verifying return shapes (`string` / `ToolOutput.content` vs. JSON), `handler` migration, `requiresApproval`, and truncation guardrails

## Repository Structure

```text
.
├── LICENSE
├── README.md
├── skills.sh.json
└── skills/
    ├── agent-instruction-audit/
    │   ├── SKILL.md
    │   └── references/
    │       └── agent-instruction-principles.md
    ├── agent-tool-audit/
    │   ├── SKILL.md
    │   ├── references/
    │   │   └── format-examples.md
    │   └── scripts/
    │       └── assert-plain-text-output.js
    ├── changes-verification/
    │   ├── SKILL.md
    │   └── scripts/
    │       ├── pre-push-hook.sh
    │       └── verify.sh
    ├── cheap-ui-audit/
    │   ├── SKILL.md
    │   └── references/
    │       └── cheap-ui-signals.md
    ├── code-review/
    │   ├── SKILL.md
    │   └── references/
    │       └── review-checklist.md
    ├── create-pr/
    │   └── SKILL.md
    ├── debugging/
    │   └── SKILL.md
    ├── engineering-decision/
    │   ├── SKILL.md
    │   ├── references/
    │   │   └── adr-template.md
    │   └── scripts/
    │       └── adr.sh
    ├── micro-animation/
    │   ├── SKILL.md
    │   └── references/
    │       └── easing-and-patterns.md
    ├── optimistic-ui/
    │   ├── SKILL.md
    │   └── references/
    │       └── patterns.md
    ├── optimize-ci/
    │   ├── SKILL.md
    │   └── scripts/
    │       └── audit_ci.sh
    ├── oxlint-setup/
    │   ├── SKILL.md
    │   ├── assets/
    │   │   ├── .oxfmtrc.json
    │   │   ├── .oxlintrc.json
    │   │   ├── oxlint/
    │   │   └── presets/
    │   └── scripts/
    │       └── apply-oxlint.sh
    ├── quint-spec-verification/
    │   ├── SKILL.md
    │   ├── references/
    │   │   ├── debugging-counterexamples.md
    │   │   ├── itf-trace-replay.md
    │   │   └── quint-patterns.md
    │   └── scripts/
    │       └── verify-quint.sh
    ├── test-audit/
    │   ├── SKILL.md
    │   ├── references/
    │   │   ├── audit-workflow.md
    │   │   ├── flaky-tests.md
    │   │   └── pruning-campaign.md
    │   └── scripts/
    │       └── find-flaky.sh
    └── zstack-mode/
        ├── SKILL.md
        ├── references/
        │   ├── code-structure.md
        │   └── hooks-setup.md
        └── scripts/
            └── zstack_gate.sh
```

Each skill directory contains:

- `SKILL.md` — Required YAML frontmatter (`name`, `description`) and instructions for the agent
- `references/` — Optional supporting guides, checklists, and code patterns loaded on demand
- `scripts/` — Optional deterministic helper scripts

## License

[MIT](LICENSE)
