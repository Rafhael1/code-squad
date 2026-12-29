# Shared by start.sh and send.sh: where workers run, what each request already has, and how a worker
# runs outside Orca.
# shellcheck shell=bash
# The scripts that source this set `role` and `run`, and read the variables set here.
# shellcheck disable=SC2034,SC2154

squad="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
orca="${ORCA_CLI_COMMAND:-orca}"
TMPDIR="${TMPDIR:-/tmp}"
state="${XDG_STATE_HOME:-$HOME/.local/state}/code-squad"
starts="$state/starts"

# Inside Orca, workers are Orca workers. Anywhere else each one is a background `claude` or `codex`
# session that these scripts start, resume and wait for.
if [ -n "${!ORCA_*}" ]; then runtime=orca; else runtime=cli; fi

refuse() { printf '%s\n' "$@" >&2; exit 3; }

need() {
  local tool
  for tool in "$@"; do
    command -v "$tool" >/dev/null || { echo "Code squad needs \`$tool\`, which is not installed or not on the PATH." >&2; exit 4; }
  done
}

need_agent() {
  case "$1" in
    claude | codex) need "$1" ;;
    *) echo "Outside Orca, roles run on claude or codex, and $role is set to $1. Tell the user: change its line in ~/.config/code-squad/roles.conf, or work in Orca." >&2; exit 4 ;;
  esac
}

# The folder name for this chat's requests: the Orca Run, the Claude Code session, or the repo.
find_run() {
  if [ "$runtime" = orca ]; then
    "$orca" orchestration worker-list --limit 1 --json 2>/dev/null |
      jq -r '.result.scope | select(.source == "bound") | .run // empty' 2>/dev/null || true
  elif [ -n "${CLAUDE_CODE_SESSION_ID:-}" ]; then
    echo "chat-$CLAUDE_CODE_SESSION_ID"
  else
    echo "repo-$( (git rev-parse --path-format=absolute --git-common-dir 2>/dev/null || pwd) | cksum | cut -d' ' -f1)"
  fi
}

finished() {
  [ -e "$1" ] || return 0
  case "$(cd "$1" && gh pr view --json state --jq .state 2>/dev/null || true)" in
    MERGED | CLOSED) return 0 ;;
  esac
  return 1
}

# Read the open request, newest start first. Each start leaves a file named <time>-<pid>-<role> with
# its workspace path and session (outside Orca, also agent, model and effort). A request ends when its
# PR is merged or closed, or its worktree is gone; "-newpr-" in a file name starts one.
# Sets: same (this role's file), count (other roles), request_path (the engineers' worktree).
scan() {
  local file path last=""
  same="" count=0 request_path=""
  [ -d "$starts/$run" ] || return 0
  while IFS= read -r file; do
    path=""
    IFS=$'\t' read -r path _ <"$starts/$run/$file" || true
    if [ "$path" != "$last" ]; then
      last="$path"
      if finished "$path"; then break; fi
    fi
    case "$file" in *-"$role") same="${same:-$file}" ;; *) count=$((count + 1)) ;; esac
    case "$file" in *-forge | *-prism) request_path="${request_path:-$path}" ;; esac
    case "$file" in *-newpr-*) break ;; esac
  done < <(ls "$starts/$run" | sort -rn)
}

# Scripts started together take turns, so they cannot pass a limit side by side.
lock=""
take_lock() {
  lock="$starts/$run/.lock"
  for _ in $(seq 60); do mkdir "$lock" 2>/dev/null && break; sleep 1; done
}
drop_lock() { [ -z "$lock" ] || rmdir "$lock" 2>/dev/null || true; lock=""; }
trap drop_lock EXIT

is_reviewer() { case "$1" in security-reviewer | breaker | design-critic) return 0 ;; esac; return 1; }

# Outside Orca: reviewers may run side by side, every other role runs alone.
check_turn() {
  local file other
  for file in "$starts/$run/.running"/*; do
    [ -f "$file" ] || continue
    other="$(basename "$file")"
    kill -0 "$(cat "$file")" 2>/dev/null || { rm -f "$file"; continue; }
    if [ "$other" != "$role" ] && is_reviewer "$role" && is_reviewer "$other"; then continue; fi
    refuse "Refused: $other is still running. Only reviewers run side by side." "Wait for its report, then run this again."
  done
}

# run_session <start|resume> <record file> <prompt file>: runs one turn of a worker outside Orca,
# waits for it and prints its report. The caller holds the lock.
run_session() {
  local how="$1" record="$2" prompt="$3" path id agent model effort log child code=0 failed=0 text denied running git_dir
  IFS=$'\t' read -r path id agent model effort <"$record"
  log="$(mktemp "${TMPDIR%/}/code-squad-$role-log.XXXXXX")"
  local cmd=()
  if [ "$agent" = claude ]; then
    cmd=(claude -p --output-format json --permission-mode auto --model "$model" --effort "$effort")
    if [ "$how" = start ]; then cmd+=(--session-id "$id"); else cmd+=(--resume "$id"); fi
  else
    # A commit in a linked worktree writes to the main checkout's .git and to the worktree's own
    # folder inside it. Codex's sandbox needs both named.
    cmd=(codex exec --approve-for-me -C "$path")
    # Engineers push and open the PR, and Codex's sandbox has no network by default.
    is_reviewer "$role" || cmd+=(-c sandbox_workspace_write.network_access=true)
    while IFS= read -r git_dir; do cmd+=(--add-dir "$git_dir"); done < <(
      git -C "$path" rev-parse --path-format=absolute --git-common-dir --git-dir 2>/dev/null)
    [ "$how" = start ] || cmd+=(resume)
    cmd+=(--json -m "$model" --effort "$effort" -o "$log.last")
    [ "$how" = start ] || cmd+=("$id")
    cmd+=(-)
  fi

  running="$starts/$run/.running/$role"
  mkdir -p "$(dirname "$running")"
  (cd "$path" && exec "${cmd[@]}" <"$prompt" >"$log" 2>"$log.err") &
  child=$!
  echo "$child" >"$running"
  trap 'kill "$child" 2>/dev/null || true' TERM INT HUP
  drop_lock
  echo "$role is running on $agent $model ($effort) in $path. Log: $log" >&2
  wait "$child" || code=$?
  # A signal ends `wait` early: let the worker close first, so its session can be resumed.
  while kill -0 "$child" 2>/dev/null; do sleep 0.1; done
  trap - TERM INT HUP
  rm -f "$running"

  if [ "$agent" = claude ]; then
    text="$(jq -rs 'flatten | last | .result // empty' "$log" 2>/dev/null || true)"
    denied="$(jq -rs 'flatten | last | .permission_denials[]? | "- \(.tool_name): \(.tool_input | tojson | .[:300])"' "$log" 2>/dev/null || true)"
    [ "$(jq -rs 'flatten | last | .is_error' "$log" 2>/dev/null || true)" = false ] || failed=1
  else
    text="$(cat "$log.last" 2>/dev/null || true)" denied=""
    [ "$id" != - ] || id="$(jq -rR 'fromjson? | select(.type == "thread.started") | .thread_id' "$log" | head -n 1)"
    printf '%s\t%s\t%s\t%s\t%s\n' "$path" "${id:--}" "$agent" "$model" "$effort" >"$record"
  fi
  if [ "$code" != 0 ] || [ -z "$text" ]; then failed=1; fi

  printf 'role: %s\nworktree: path:%s\nsession: %s %s\n' "$role" "$path" "$agent" "${id:--}"
  if [ "$failed" = 0 ]; then echo "status: finished"; else echo "status: failed (exit $code)"; fi
  [ -z "$denied" ] || printf '\nBlocked by permissions, so not done unless the report says otherwise:\n%s\n' "$denied"
  printf '\n%s\n' "$text"
  [ "$failed" = 0 ] || { tail -n 20 "$log.err"; [ -n "$text" ] || tail -c 2000 "$log"; }
  return "$failed"
}
