#!/usr/bin/env bash
# Detect flaky tests via static flake-smell scanning (--scan) and repeated/parallel stress runs (--runs).
set -euo pipefail

MODE=""
SCAN_PATH="."
STRICT=0
RUNS=10
PARALLEL=1
FAIL_FAST=0
LOG_DIR=""
CMD=()

usage() {
  cat <<'EOF'
Usage:
  find-flaky.sh --scan [path] [--strict]
  find-flaky.sh --runs <N> [--parallel <K>] [--fail-fast] [--log-dir <dir>] -- <test command...>

Modes:
  --scan [path]    Scan test files under [path] (default: .) for common flaky-test smells:
                   sleeps/fixed waits, wall-clock calls, unseeded randomness, hardcoded ports,
                   fixed /tmp paths, Playwright networkidle, and retry masking.
                   Pass --strict to exit 1 if any smell is found.

  --runs <N>       Run the test command N times (default: 10) to reproduce flakes or verify fixes.
                   Use --parallel <K> to run K copies concurrently (exposes races/port collisions).
                   Use --fail-fast to stop after the first failure (sequential mode).
                   Use --log-dir <dir> to keep failure logs in a specific directory.

Examples:
  find-flaky.sh --scan .
  find-flaky.sh --runs 20 -- bun test src/modules/auth/service.test.ts
  find-flaky.sh --runs 16 --parallel 4 -- bun test --randomize src/modules/auth
EOF
}

while (( $# > 0 )); do
  case "$1" in
    --scan)
      MODE="scan"
      shift
      if (( $# > 0 )) && [[ "$1" != --* ]]; then
        SCAN_PATH="$1"
        shift
      fi
      ;;
    --strict)
      STRICT=1
      shift
      ;;
    --runs)
      [[ $# -ge 2 ]] || { echo "Error: --runs requires a positive integer." >&2; exit 2; }
      MODE="runs"
      RUNS="$2"
      shift 2
      ;;
    --parallel)
      [[ $# -ge 2 ]] || { echo "Error: --parallel requires a positive integer." >&2; exit 2; }
      PARALLEL="$2"
      shift 2
      ;;
    --fail-fast)
      FAIL_FAST=1
      shift
      ;;
    --log-dir)
      [[ $# -ge 2 ]] || { echo "Error: --log-dir requires a directory path." >&2; exit 2; }
      LOG_DIR="$2"
      shift 2
      ;;
    --)
      shift
      CMD=("$@")
      break
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Error: unknown option '$1'." >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [[ -z "$MODE" ]]; then
  usage >&2
  exit 2
fi

run_scan() {
  if [[ ! -e "$SCAN_PATH" ]]; then
    echo "Error: scan path does not exist: $SCAN_PATH" >&2
    exit 2
  fi

  local test_files=()
  if [[ -f "$SCAN_PATH" ]]; then
    test_files=("$SCAN_PATH")
  else
    while IFS= read -r file; do
      test_files+=("$file")
    done < <(
      find "$SCAN_PATH" \
        \( -name node_modules -o -name .git -o -name dist -o -name build -o -name coverage -o -name target -o -name .next -o -name .turbo \) -prune -o \
        -type f \( \
          -name '*.test.*' -o -name '*.spec.*' -o \
          -path '*/e2e/*' -o -path '*/__tests__/*' \
        \) -print | sort
    )
  fi

  if (( ${#test_files[@]} == 0 )); then
    echo "No test files found under: $SCAN_PATH"
    exit 0
  fi

  local total_hits=0
  local has_rg=0
  if command -v rg >/dev/null 2>&1; then
    has_rg=1
  fi

  scan_category() {
    local label="$1"
    local pattern="$2"
    local exclude="${3:-}"
    local output=""

    if (( has_rg == 1 )); then
      output="$(rg -n -H -e "$pattern" "${test_files[@]}" 2>/dev/null || true)"
    else
      output="$(grep -nH -E "$pattern" "${test_files[@]}" 2>/dev/null || true)"
    fi

    if [[ -n "$exclude" && -n "$output" ]]; then
      output="$(printf '%s\n' "$output" | grep -v -E "$exclude" || true)"
    fi

    if [[ -n "$output" ]]; then
      local count
      count="$(printf '%s\n' "$output" | wc -l | tr -d ' ')"
      total_hits=$((total_hits + count))
      echo "=== $label ($count) ==="
      printf '%s\n' "$output" | head -n 40
      if (( count > 40 )); then
        echo "... ($((count - 40)) more matches omitted)"
      fi
      echo ""
    fi
  }

  echo "Scanning ${#test_files[@]} test file(s) under: $SCAN_PATH"
  echo ""

  scan_category "SLEEP_OR_FIXED_WAIT" 'waitForTimeout\s*\(|Bun\.sleep\s*\(|\bsleep\s*\(|setTimeout\s*\(' 'clearTimeout'
  scan_category "WALL_CLOCK_COUPLING" 'Date\.now\s*\(|new Date\s*\(\s*\)|performance\.now\s*\('
  scan_category "UNSEEDED_RANDOM" 'Math\.random\s*\('
  scan_category "NETWORK_IDLE_WAIT" 'networkidle'
  scan_category "HARDCODED_PORT" '(localhost|127\.0\.0\.1):[1-9][0-9]{2,4}|\bport\s*:\s*[1-9][0-9]{2,4}\b'
  scan_category "FIXED_TMP_PATH" '["'\''`]/tmp/[a-zA-Z0-9._/-]+' 'mkdtemp'
  scan_category "RETRY_MASKING" '\.retry\s*\(|jest\.retryTimes\s*\(|test\.flaky\b|\bretries\s*:\s*[1-9]'

  echo "Summary: $total_hits potential flake smell(s) across ${#test_files[@]} test file(s)."

  if (( STRICT == 1 && total_hits > 0 )); then
    exit 1
  fi
}

run_stress() {
  if ! [[ "$RUNS" =~ ^[1-9][0-9]*$ ]]; then
    echo "Error: --runs must be a positive integer (got '$RUNS')." >&2
    exit 2
  fi
  if ! [[ "$PARALLEL" =~ ^[1-9][0-9]*$ ]]; then
    echo "Error: --parallel must be a positive integer (got '$PARALLEL')." >&2
    exit 2
  fi
  if (( ${#CMD[@]} == 0 )); then
    echo "Error: missing test command after '--'." >&2
    usage >&2
    exit 2
  fi

  local created_tmp=0
  if [[ -z "$LOG_DIR" ]]; then
    LOG_DIR="$(mktemp -d "${TMPDIR:-/tmp}/flaky-runs-XXXXXX")"
    created_tmp=1
  else
    mkdir -p "$LOG_DIR"
  fi

  local status_dir="$LOG_DIR/.status"
  mkdir -p "$status_dir"

  echo "Running ${RUNS}x (parallel=${PARALLEL}): ${CMD[*]}"

  run_one() {
    local idx="$1"
    local log_file="$LOG_DIR/run-${idx}.log"
    local status_file="$status_dir/${idx}"
    if "${CMD[@]}" >"$log_file" 2>&1; then
      echo "PASS" >"$status_file"
      rm -f "$log_file"
    else
      local code=$?
      echo "FAIL:$code" >"$status_file"
    fi
  }

  local executed=0
  if (( PARALLEL == 1 )); then
    for (( i = 1; i <= RUNS; i++ )); do
      executed=$((executed + 1))
      run_one "$i"
      if [[ "$(cat "$status_dir/$i")" != "PASS" ]]; then
        echo "  run $i/$RUNS: FAIL (log: $LOG_DIR/run-${i}.log)"
        if (( FAIL_FAST == 1 )); then
          break
        fi
      fi
    done
  else
    local active=0
    local pids=()
    for (( i = 1; i <= RUNS; i++ )); do
      executed=$((executed + 1))
      run_one "$i" &
      pids+=($!)
      active=$((active + 1))
      if (( active >= PARALLEL )); then
        wait "${pids[0]}" || true
        pids=("${pids[@]:1}")
        active=$((active - 1))
      fi
    done
    for pid in "${pids[@]}"; do
      wait "$pid" || true
    done
  fi

  local passed=0
  local failed=0
  local failed_runs=()
  for (( i = 1; i <= executed; i++ )); do
    local result
    result="$(cat "$status_dir/$i" 2>/dev/null || echo "FAIL:unknown")"
    if [[ "$result" == "PASS" ]]; then
      passed=$((passed + 1))
    else
      failed=$((failed + 1))
      failed_runs+=("$i")
    fi
  done

  rm -rf "$status_dir"

  local pct
  pct="$(awk -v f="$failed" -v n="$executed" 'BEGIN { printf "%.1f", (n > 0 ? (f * 100.0) / n : 0) }')"

  echo ""
  if (( failed == 0 )); then
    echo "STABLE: $passed/$executed passed (0.0% failure rate)."
    if (( created_tmp == 1 )); then
      rm -rf "$LOG_DIR"
    fi
    exit 0
  elif (( passed == 0 )); then
    echo "CONSISTENTLY FAILING: 0/$executed passed ($pct% failure rate — deterministic failure, not flaky)."
    echo "Failure logs: $LOG_DIR/run-${failed_runs[0]}.log (and $((failed - 1)) more)"
    exit 1
  else
    echo "FLAKY: $passed/$executed passed, $failed/$executed failed ($pct% failure rate)."
    echo "Failed run IDs: ${failed_runs[*]}"
    echo "Failure logs saved in: $LOG_DIR"
    exit 1
  fi
}

case "$MODE" in
  scan) run_scan ;;
  runs) run_stress ;;
esac
