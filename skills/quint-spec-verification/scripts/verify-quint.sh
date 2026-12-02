#!/usr/bin/env bash
# Deterministic Quint formal specification verification & ITF trace generation gate.
# Enforces static hygiene, `quint typecheck`, `quint test`, `quint run` (with
# anti-vacuity observation & deadlock checks), `quint verify` (Apalache/TLC),
# and optional `--mbt` ITF trace emission.
set -euo pipefail

MAIN_MODULE=""
INVARIANTS_RAW=""
INDUCTIVE_INVARIANT=""
TEMPORAL_PROPS=""
MAX_SAMPLES=10000
MAX_STEPS=20
VERIFY_STEPS=10
BACKEND="apalache"
SEED=""
EMIT_TRACES_DIR=""
N_TRACES=20
SKIP_TESTS=0
SKIP_VERIFY=0
ALLOW_ZERO_OBSERVATIONS=0
TARGETS=()

usage() {
  cat <<'EOF'
Usage:
  verify-quint.sh [options] <file-or-dir>...

Options:
  --main <module>                 Main Quint module name (default: last module in file)
  --invariants <names>            Comma- or space-separated invariant names (if using `val` instead of `invariant`)
  --inductive-invariant <name>    Inductive invariant to check via `quint verify`
  --temporal <names>              Comma-separated temporal properties for `quint verify`
  --max-samples <n>               Max simulation samples for `quint run` (default: 10000)
  --max-steps <n>                 Max steps per trace for `quint run` (default: 20)
  --verify-steps <n>              Max bounded steps for `quint verify` (default: 10)
  --backend <apalache|tlc>        Backend for `quint verify` (default: apalache)
  --seed <seed>                   Deterministic seed for `quint run` and trace emission
  --emit-traces <dir>             After verification passes, emit `--mbt` ITF traces into <dir>
  --n-traces <n>                  Number of ITF traces to emit with --emit-traces (default: 20)
  --skip-tests                    Skip `quint test` even if `run ...Test` exists
  --skip-verify                   Skip `quint verify` (simulation only; NOT sufficient for final sign-off)
  --allow-zero-observations       Do not fail if a declared `observation` hits 0 traces
  -h, --help                      Show this help message

Examples:
  verify-quint.sh --main FeatureSpec specs/feature.qnt
  verify-quint.sh --main FeatureSpec --backend tlc --emit-traces specs/traces --n-traces 25 specs/feature.qnt
  verify-quint.sh specs/
EOF
}

require_arg() {
  if (( $# < 2 )) || [[ -z "$2" ]]; then
    echo "Error: $1 requires a value." >&2
    exit 1
  fi
}

while (( $# > 0 )); do
  case "$1" in
    --main)
      require_arg "$1" "${2:-}"
      MAIN_MODULE="$2"
      shift 2
      ;;
    --invariants)
      require_arg "$1" "${2:-}"
      INVARIANTS_RAW="$2"
      shift 2
      ;;
    --inductive-invariant)
      require_arg "$1" "${2:-}"
      INDUCTIVE_INVARIANT="$2"
      shift 2
      ;;
    --temporal)
      require_arg "$1" "${2:-}"
      TEMPORAL_PROPS="$2"
      shift 2
      ;;
    --max-samples)
      require_arg "$1" "${2:-}"
      MAX_SAMPLES="$2"
      shift 2
      ;;
    --max-steps)
      require_arg "$1" "${2:-}"
      MAX_STEPS="$2"
      shift 2
      ;;
    --verify-steps)
      require_arg "$1" "${2:-}"
      VERIFY_STEPS="$2"
      shift 2
      ;;
    --backend)
      require_arg "$1" "${2:-}"
      case "$2" in
        apalache|tlc) BACKEND="$2" ;;
        *) echo "Error: --backend must be 'apalache' or 'tlc' (got '$2')." >&2; exit 1 ;;
      esac
      shift 2
      ;;
    --seed)
      require_arg "$1" "${2:-}"
      SEED="$2"
      shift 2
      ;;
    --emit-traces)
      require_arg "$1" "${2:-}"
      EMIT_TRACES_DIR="$2"
      shift 2
      ;;
    --n-traces)
      require_arg "$1" "${2:-}"
      N_TRACES="$2"
      shift 2
      ;;
    --skip-tests)
      SKIP_TESTS=1
      shift
      ;;
    --skip-verify)
      SKIP_VERIFY=1
      shift
      ;;
    --allow-zero-observations)
      ALLOW_ZERO_OBSERVATIONS=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -*)
      echo "Error: unknown option '$1'." >&2
      usage >&2
      exit 1
      ;;
    *)
      TARGETS+=("$1")
      shift
      ;;
  esac
done

if (( ${#TARGETS[@]} == 0 )); then
  echo "Error: specify at least one .qnt file or directory." >&2
  usage >&2
  exit 1
fi

if ! command -v quint >/dev/null 2>&1; then
  echo "Error: 'quint' CLI not found on PATH." >&2
  echo "Install Quint via: npm i -g @informalsystems/quint" >&2
  exit 1
fi

# Collect .qnt files
QNT_FILES=()
for target in "${TARGETS[@]}"; do
  if [[ -d "$target" ]]; then
    while IFS= read -r f; do
      [[ -n "$f" ]] || continue
      QNT_FILES+=("$f")
    done < <(find "$target" -type f -name '*.qnt' | sort)
  elif [[ -f "$target" ]]; then
    if [[ "$target" != *.qnt ]]; then
      echo "Error: expected a .qnt file, got '$target'." >&2
      exit 1
    fi
    QNT_FILES+=("$target")
  else
    echo "Error: target not found: $target" >&2
    exit 1
  fi
done

if (( ${#QNT_FILES[@]} == 0 )); then
  echo "Error: no .qnt files found in targets." >&2
  exit 1
fi

if (( ${#QNT_FILES[@]} > 1 )) && [[ -n "$MAIN_MODULE" ]]; then
  echo "Error: --main cannot be used when verifying multiple .qnt files at once." >&2
  exit 1
fi

# Parse --invariants into an array (supporting comma or space separation)
INVARIANT_ARGS=()
if [[ -n "$INVARIANTS_RAW" ]]; then
  CLEAN_INVS="${INVARIANTS_RAW//,/ }"
  for inv_name in $CLEAN_INVS; do
    [[ -n "$inv_name" ]] && INVARIANT_ARGS+=("$inv_name")
  done
fi

# Strip // and /* */ comments from a .qnt file so static checks ignore prose in comments.
strip_comments() {
  awk '
    BEGIN { in_block = 0 }
    {
      line = $0
      out = ""
      i = 1
      n = length(line)
      while (i <= n) {
        c2 = substr(line, i, 2)
        if (in_block) {
          if (c2 == "*/") {
            in_block = 0
            i += 2
          } else {
            i += 1
          }
        } else if (c2 == "/*") {
          in_block = 1
          i += 2
        } else if (c2 == "//") {
          break
        } else {
          out = out substr(line, i, 1)
          i += 1
        }
      }
      print out
    }
  ' "$1"
}

detect_last_module() {
  strip_comments "$1" | awk '
    /^[[:space:]]*module[[:space:]]+[A-Za-z_][A-Za-z0-9_]*/ {
      sub(/^[[:space:]]*module[[:space:]]+/, "")
      sub(/[^A-Za-z0-9_].*$/, "")
      mod = $0
    }
    END { print mod }
  '
}

has_pattern() {
  local file="$1"
  local regex="$2"
  strip_comments "$file" | grep -Eq "$regex"
}

TOTAL_STAGES=5
if [[ -n "$EMIT_TRACES_DIR" ]]; then
  TOTAL_STAGES=6
fi

echo "[1/${TOTAL_STAGES}] Static hygiene & anti-vacuity scan (${#QNT_FILES[@]} .qnt file(s))..."
RUNNABLE_FILES=()
RUNNABLE_MODULES=()

for f in "${QNT_FILES[@]}"; do
  mod="$MAIN_MODULE"
  if [[ -z "$mod" ]]; then
    mod="$(detect_last_module "$f")"
  fi
  if [[ -z "$mod" ]]; then
    echo "FAILED: $f does not declare any Quint module." >&2
    exit 1
  fi

  has_init=0
  has_step=0
  has_import=0
  has_pattern "$f" '(^|[^A-Za-z0-9_])action[[:space:]]+init([^A-Za-z0-9_]|$)' && has_init=1 || true
  has_pattern "$f" '(^|[^A-Za-z0-9_])action[[:space:]]+step([^A-Za-z0-9_]|$)' && has_step=1 || true
  has_pattern "$f" '^[[:space:]]*import[[:space:]]+' && has_import=1 || true

  if (( has_init == 1 && has_step == 1 )) || (( has_import == 1 )); then
    has_inv=0
    has_pattern "$f" '^[[:space:]]*invariant[[:space:]]+[A-Za-z_][A-Za-z0-9_]*' && has_inv=1 || true
    if (( has_inv == 0 && ${#INVARIANT_ARGS[@]} == 0 && has_import == 0 )); then
      echo "FAILED: $f declares no 'invariant' definitions and --invariants was not provided." >&2
      echo "Declare at least one 'invariant <name> = ...' (or pass --invariants) to prevent vacuous passes." >&2
      exit 1
    fi
    if ! has_pattern "$f" '^[[:space:]]*observation[[:space:]]+[A-Za-z_][A-Za-z0-9_]*' && (( has_import == 0 )); then
      echo "WARN: $f declares no 'observation' definitions. Add reachability observations to guard against vacuous/deadlocked specs." >&2
    fi
    RUNNABLE_FILES+=("$f")
    RUNNABLE_MODULES+=("$mod")
  else
    echo "INFO: $f has no init/step pair (treated as library/helper module; typecheck only)."
  fi
done

if (( ${#RUNNABLE_FILES[@]} == 0 )); then
  echo "FAILED: No runnable Quint specifications (with action init and action step) found." >&2
  exit 1
fi
echo "OK: Static hygiene scan passed (${#RUNNABLE_FILES[@]} runnable spec(s))."

echo "[2/${TOTAL_STAGES}] Running quint typecheck..."
for f in "${QNT_FILES[@]}"; do
  echo "  -> quint typecheck $f"
  quint typecheck "$f"
done
echo "OK: quint typecheck passed."

if (( SKIP_TESTS == 0 )); then
  echo "[3/${TOTAL_STAGES}] Running quint test (witness & regression runs)..."
  RAN_ANY_TEST=0
  for i in "${!RUNNABLE_FILES[@]}"; do
    f="${RUNNABLE_FILES[$i]}"
    mod="${RUNNABLE_MODULES[$i]}"
    if has_pattern "$f" '^[[:space:]]*run[[:space:]]+[A-Za-z_][A-Za-z0-9_]*Test([^A-Za-z0-9_]|$)'; then
      RAN_ANY_TEST=1
      echo "  -> quint test $f --main=$mod"
      quint test "$f" --main="$mod"
    fi
  done
  if (( RAN_ANY_TEST == 0 )); then
    echo "INFO: No 'run ...Test' witness definitions found (consider adding at least one concrete witness run)."
  else
    echo "OK: quint test passed."
  fi
else
  echo "[3/${TOTAL_STAGES}] Skipping quint test (--skip-tests)."
fi

echo "[4/${TOTAL_STAGES}] Running quint run simulation (samples=${MAX_SAMPLES}, max-steps=${MAX_STEPS})..."
for i in "${!RUNNABLE_FILES[@]}"; do
  f="${RUNNABLE_FILES[$i]}"
  mod="${RUNNABLE_MODULES[$i]}"

  RUN_CMD=(quint run "$f" --main="$mod" --max-samples="$MAX_SAMPLES" --max-steps="$MAX_STEPS")
  if [[ -n "$SEED" ]]; then
    RUN_CMD+=(--seed="$SEED")
  fi
  if (( ${#INVARIANT_ARGS[@]} > 0 )); then
    RUN_CMD+=(--invariants "${INVARIANT_ARGS[@]}")
  fi

  echo "  -> ${RUN_CMD[*]}"
  RUN_OUT="$("${RUN_CMD[@]}" 2>&1)" || {
    printf '%s\n' "$RUN_OUT" >&2
    echo "FAILED: quint run detected an invariant violation or error in $f ($mod)." >&2
    exit 1
  }

  # Reject vacuous 0-invariant runs
  if ! printf '%s\n' "$RUN_OUT" | grep -Eq 'Checked invariants:[[:space:]]*[^[:space:]]+'; then
    printf '%s\n' "$RUN_OUT" >&2
    echo "FAILED: quint run checked 0 invariants in $f ($mod). Declare 'invariant' definitions or pass --invariants." >&2
    exit 1
  fi

  # Reject deadlocked specs where no step ever executed (max=1 means only init state)
  if printf '%s\n' "$RUN_OUT" | grep -Eq 'Trace length statistics:[[:space:]]*max=1([^0-9]|$)'; then
    printf '%s\n' "$RUN_OUT" >&2
    echo "FAILED: Deadlocked spec in $f ($mod) — trace length max=1 (step was never enabled from init)." >&2
    exit 1
  fi

  # Anti-vacuity check on declared observations
  if (( ALLOW_ZERO_OBSERVATIONS == 0 )); then
    ZERO_OBS="$(printf '%s\n' "$RUN_OUT" | grep -E 'was observed in 0 trace\(s\)' || true)"
    if [[ -n "$ZERO_OBS" ]]; then
      printf '%s\n' "$RUN_OUT" >&2
      echo "FAILED: Vacuous/unreachable observation(s) detected in $f ($mod):" >&2
      printf '%s\n' "$ZERO_OBS" >&2
      exit 1
    fi
  fi

  printf '%s\n' "$RUN_OUT" | grep -E '^\[ok\]|Checked invariants:|Trace length statistics:|was observed in' || true
done
echo "OK: quint run simulation & anti-vacuity checks passed."

if (( SKIP_VERIFY == 0 )); then
  echo "[5/${TOTAL_STAGES}] Running quint verify (backend=${BACKEND}, max-steps=${VERIFY_STEPS})..."
  for i in "${!RUNNABLE_FILES[@]}"; do
    f="${RUNNABLE_FILES[$i]}"
    mod="${RUNNABLE_MODULES[$i]}"

    VERIFY_CMD=(quint verify "$f" --main="$mod" --backend="$BACKEND" --max-steps="$VERIFY_STEPS")
    if (( ${#INVARIANT_ARGS[@]} > 0 )); then
      VERIFY_CMD+=(--invariants "${INVARIANT_ARGS[@]}")
    fi
    if [[ -n "$INDUCTIVE_INVARIANT" ]]; then
      VERIFY_CMD+=(--inductive-invariant="$INDUCTIVE_INVARIANT")
    fi
    if [[ -n "$TEMPORAL_PROPS" ]]; then
      VERIFY_CMD+=(--temporal="$TEMPORAL_PROPS")
    fi

    echo "  -> ${VERIFY_CMD[*]}"
    "${VERIFY_CMD[@]}"
  done
  echo "OK: quint verify passed."
else
  echo "[5/${TOTAL_STAGES}] SKIPPED quint verify (--skip-verify). Note: simulation alone is NOT final formal verification." >&2
fi

if [[ -n "$EMIT_TRACES_DIR" ]]; then
  echo "[6/${TOTAL_STAGES}] Generating --mbt ITF traces into ${EMIT_TRACES_DIR} (n-traces=${N_TRACES})..."
  mkdir -p "$EMIT_TRACES_DIR"
  for i in "${!RUNNABLE_FILES[@]}"; do
    f="${RUNNABLE_FILES[$i]}"
    mod="${RUNNABLE_MODULES[$i]}"
    OUT_PATTERN="${EMIT_TRACES_DIR}/${mod}_{seq}.itf.json"

    TRACE_CMD=(
      quint run "$f"
      --main="$mod"
      --mbt
      --max-samples="$MAX_SAMPLES"
      --max-steps="$MAX_STEPS"
      --n-traces="$N_TRACES"
      --out-itf="$OUT_PATTERN"
    )
    if [[ -n "$SEED" ]]; then
      TRACE_CMD+=(--seed="$SEED")
    fi
    if (( ${#INVARIANT_ARGS[@]} > 0 )); then
      TRACE_CMD+=(--invariants "${INVARIANT_ARGS[@]}")
    fi

    echo "  -> ${TRACE_CMD[*]}"
    "${TRACE_CMD[@]}"

    GENERATED_COUNT="$(find "$EMIT_TRACES_DIR" -maxdepth 1 -type f -name "${mod}_*.itf.json" | wc -l | tr -d ' ')"
    if (( GENERATED_COUNT == 0 )); then
      echo "FAILED: No ITF trace files were generated for $mod in $EMIT_TRACES_DIR." >&2
      exit 1
    fi
    echo "OK: Generated ${GENERATED_COUNT} ITF trace file(s) for ${mod} in ${EMIT_TRACES_DIR}."
  done
fi

echo "PASSED: Quint specification verification succeeded."
