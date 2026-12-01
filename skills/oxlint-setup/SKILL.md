---
name: oxlint-setup
description: Sets up and maintains the standard Bun + oxlint + oxfmt configuration and custom 16-rule JS plugin (layer-boundaries, vendor-boundaries, no-comments, no-barrel-file, no-atom-import, no-base-ui-outside-ui, no-native-primitives, padded-if, no-array-filter-map, no-module-mocking, and more) with presets for product monorepos, library monorepos, and single apps. Use when bootstrapping linting in a repository, enforcing layered architecture boundaries, migrating from ESLint/Prettier to oxlint/oxfmt, or adding custom oxlint rules.
---

# Oxlint Standard Setup

Install and maintain the standard strict `oxlint` + `oxfmt` configuration and custom 16-rule JS plugin (`zstack/*`) bundled in `assets/oxlint/`.

## When to Use

- Bootstrapping linting, formatting, and architecture enforcement in a new TypeScript / Bun repository
- Enforcing 2-level layered architecture (package rings + intra-module layers + vendor boundaries) in product monorepos, library monorepos, or single apps
- Migrating an existing repo from ESLint/Prettier to `bun lint` (`oxlint`) and `bun fmt` (`oxfmt`)
- Adding, auditing, or testing custom JS lint rules in `tooling/oxlint/`

## Bundled Assets

- `assets/.oxlintrc.json` — Strict baseline (`correctness`, `suspicious`, `perf` = `error`) with `typescript`, `unicorn`, `oxc`, `import` (`import/no-cycle`, `import/no-self-import`), and the core `zstack/*` rules.
- `assets/presets/` — Architecture-enforcing `.oxlintrc.json` presets:
  - `product-monorepo.oxlintrc.json` — Package rings (`contracts` ← `db`/`ui`/`capabilities` ← `client-apps`/`server-apps`), backend & frontend module layers (`router` → `service` → `repository` → `db`; `routes` → `components` → `hooks` → `atoms`; pure `domain/`), cross-app & cross-module encapsulation, and vendor boundaries (`@base-ui/react`, `drizzle-orm`, `hono`).
  - `library-monorepo.oxlintrc.json` — Hub-and-spoke package rings (`kernel` ← `adapters` ← `shells`), adapter-to-adapter isolation, `src/internal/**` encapsulation, and `no-barrel-file` configured with `allowPaths: ["packages/*/src/index.ts"]` for public package entrypoints.
  - `single-app.oxlintrc.json` — Single-app layers (`routes` → `components` → `hooks` → `atoms` → `domain`/`lib`, plus isolated `routes/api`) and vendor boundaries.
- `assets/.oxfmtrc.json` — Standard ignore patterns for `bun fmt`.
- `assets/oxlint/` — Complete JS plugin (`plugin.mjs`), shared AST & import-resolution helpers (`shared/`), Bun test harness (`testing/lint.mjs`), and all 16 rules with unit tests (`rules/*.mjs`, `rules/*.test.mjs`):
  - **Architecture & UI:** `layer-boundaries`, `vendor-boundaries`, `no-atom-import`, `no-barrel-file`, `no-base-ui-outside-ui`, `no-native-primitives`
  - **Code hygiene & style:** `no-comments`, `padded-if`, `no-conditional-spread`
  - **Type safety & performance:** `no-array-filter-map`, `no-chained-type-assertions`, `no-reduce-accumulator-copy`, `no-reflect-apply`, `no-reflect-get`, `no-unknown-type-aliases`
  - **Testing discipline:** `no-module-mocking`

## Workflow

Resolve `<skill-dir>` to the directory containing this `SKILL.md`.

### Step 1: Scaffold Config & Plugin

Run `scripts/apply-oxlint.sh` against the target repository (skips existing files unless `--force` is passed). Pick the preset matching the repo shape:

```bash
# Product monorepo (apps/* + packages/* + modules/*)
bash <skill-dir>/scripts/apply-oxlint.sh --repo . --preset product-monorepo

# SDK / library monorepo (packages/core + packages/provider-* / memory-* / etc.)
bash <skill-dir>/scripts/apply-oxlint.sh --repo . --preset library-monorepo

# Single app (src/routes, src/components, src/lib)
bash <skill-dir>/scripts/apply-oxlint.sh --repo . --preset single-app

# Base strict config without preset layer rules
bash <skill-dir>/scripts/apply-oxlint.sh --repo .
```

This installs:
- `tooling/oxlint/` (plugin, 16 rules, unit tests, shared helpers)
- `.oxlintrc.json` (from the chosen preset)
- `.oxfmtrc.json`

### Step 2: Tailor to Repository Layout

Inspect the target repo's `package.json` workspaces and `tsconfig.json` paths, then adjust `.oxlintrc.json`:

- **Workspace package scope:** Replace `"@repo/*": "packages/*/src"` in `zstack/layer-boundaries` with the repo's actual workspace scope(s) (for example `"@anvia/*"`, `"@aven/*"`, `"@mux/*"`, `"@spaces/*"`).
- **Aliases:** Keep `"@/": "<root>/src/"` for monorepos where each app/package maps `@/*` to its own `src/`, or `"@/": "src/"` for single-app repos.
- **UI primitives override:** Keep UI primitive directories (`packages/ui/src/**`, `src/components/ui/**`) in `overrides` disabling only `zstack/no-native-primitives` rather than putting them in `ignorePatterns` (so correctness, type, and cycle rules still run on UI code).
- **Module convention:** Inside large feature modules (`modules/<name>/`), place pure domain helpers in `modules/<name>/domain/` alongside `router.ts`, `service.ts`, `repository.ts`, `schema.ts`, `types.ts` (backend) or `components/`, `hooks/`, `atoms/` (frontend) so purity rules apply cleanly.
- **Generated files:** Add repo-specific generated paths to `ignorePatterns`.
- **Root `package.json` scripts:**
  ```json
  {
    "scripts": {
      "lint": "bun lint",
      "lint:fix": "bun lint --fix",
      "format": "bun fmt",
      "format:check": "bun fmt --check"
    }
  }
  ```

### Step 3: Verify Rules & Codebase

1. Run the custom rule unit test suite:
   ```bash
   bun test tooling/oxlint
   ```
2. Run the linter and formatter check across the repo:
   ```bash
   bun lint && bun fmt --check
   ```
3. Fix any surfaced violations at the root rather than weakening rules.

## Architecture Rule Reference

### `zstack/layer-boundaries`
Enforces directed dependency graphs and scope encapsulation across static `import`, `export ... from`, and dynamic `import()` edges:
- `aliases`: maps alias prefixes to paths; `<root>` expands to the importing file's owning `apps/<name>` or `packages/<name>` root.
- `packages`: maps workspace package patterns (e.g. `"@repo/*": "packages/*/src"`) to internal repo paths.
- `graphs` (or top-level `layers` shorthand): one or more independent layer graphs checked for every file (e.g. `package-rings` and `module-layers`). Each layer supports `files`, `allow`, `forbid`, and `forbidExternal`.
- `encapsulation`: enforces private paths inside a repeating scope (e.g. `apps/*`, `packages/*` → `src/internal/**`, `**/modules/*` → `repository.ts`/`atoms/**`) with optional `allowFrom` exemptions for composition roots.

### `zstack/vendor-boundaries`
Restricts third-party packages (`packages` globs) to designated wrapper/adapter files (`allowIn` globs) with an optional custom `message`.

### `zstack/no-barrel-file`
Bans re-export-only files by default; accepts `{ "allowPaths": ["packages/*/src/index.ts"] }` for library public entrypoints while keeping internal folders barrel-free.

## Red Flags

- Weakening or disabling rules in `.oxlintrc.json` to silence real violations instead of fixing code
- Putting `packages/ui/src` in `ignorePatterns` instead of relaxing only `zstack/no-native-primitives` via `overrides`
- Leaving `"@repo/*"` unreplaced in `zstack/layer-boundaries` after applying a monorepo preset
- Adding a new custom rule to `tooling/oxlint/rules/` without a co-located `*.test.mjs` file
- Keeping ESLint or Prettier configs alongside `oxlint`/`oxfmt` after migration completes

## Gotchas

- Test files (`**/*.test.ts`, `**/*.test.tsx`, `e2e/**`, `**/testing/**`) intentionally relax `zstack/no-chained-type-assertions`, `zstack/layer-boundaries`, and `zstack/vendor-boundaries` via `overrides` in `.oxlintrc.json`.
- `zstack/no-comments` preserves tool directives (`@ts-*`, `oxlint-disable`, `/// <reference>`).
