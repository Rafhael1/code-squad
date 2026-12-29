#!/usr/bin/env bash
# Start one Code squad role with its own agent, model and effort: as an Orca worker inside Orca, and
# anywhere else as a background CLI session, which this script waits for.
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
config="${XDG_CONFIG_HOME:-$HOME/.config}/code-squad" # the user's own settings, all optional

usage() {
  echo "Usage: start.sh <role> --title <text> --brief <file> [--name <new worktree> [--repo <selector>] [--base-branch <ref>] [--setup <policy>] | --worktree <selector>] [--small] [--effort <level>] [--model <id>] [--print] [--connectors] [--new-pr] [--extra-worker] [--replace] [Orca worker-start flags]" >&2
  echo "Roles: $(awk 'NF && !/^#/ {printf "%s ", $1}' "$squad/roles.conf")" >&2
  exit 2
}

need git gh jq
[ "$runtime" = cli ] || need "$orca"

[ $# -gt 0 ] || usage
role="$1"; shift
title="" brief="" set_model="" set_effort="" print=0 has_worktree=0 new_pr=0 extra=0 retry=0 replace=0 use_small=0 connectors=0 name="" worktree="" repo_dir="." base="" orca_only=""
max_workers=4
pass=() create=()
while [ $# -gt 0 ]; do
  case "$1" in
    --title) [ $# -gt 1 ] || usage; title="$2"; shift 2 ;;
    --brief) [ $# -gt 1 ] || usage; brief="$2"; shift 2 ;;
    --model) [ $# -gt 1 ] || usage; set_model="$2"; shift 2 ;;
    --effort) [ $# -gt 1 ] || usage; set_effort="$2"; shift 2 ;;
    --small) use_small=1; shift ;;
    --connectors) connectors=1; shift ;;
    --name) [ $# -gt 1 ] || usage; name="$2"; create+=("$1" "$2"); shift 2 ;;
    --repo) [ $# -gt 1 ] || usage; repo_dir="${2#path:}"; create+=("$1" "$2"); shift 2 ;;
    --base-branch) [ $# -gt 1 ] || usage; base="$2"; create+=("$1" "$2"); shift 2 ;;
    --setup) [ $# -gt 1 ] || usage; orca_only="$1"; create+=("$1" "$2"); shift 2 ;;
    --print) print=1; shift ;;
    --new-pr) new_pr=1; shift ;;
    --extra-worker) extra=1; shift ;;
    --replace) replace=1; shift ;;
    --json) shift ;;
    --retry-of) retry=1; orca_only="$1"; pass+=("$1"); shift ;;
    --worktree) [ $# -gt 1 ] || usage; has_worktree=1; worktree="$2"; pass+=("$1" "$2"); shift 2 ;;
    *) orca_only="${orca_only:-$1}"; pass+=("$1"); shift ;;
  esac
done
if [ "$runtime" = cli ] && [ -n "$orca_only" ]; then
  echo "$orca_only only works in Orca" >&2; usage
fi

row="$(awk -v r="$role" '$1 == r' "$squad/roles.conf")"
[ -n "$row" ] || { echo "Unknown role: $role" >&2; usage; }
if [ -f "$config/roles.conf" ]; then
  mine="$(awk -v r="$role" '$1 == r' "$config/roles.conf")"
  if [ -n "$mine" ]; then
    [ "$(awk 'NF >= 5 && NF <= 6' <<<"$mine" | wc -l)" -eq 1 ] || {
      echo "$config/roles.conf needs one line for $role: role workspace agent model effort [small]" >&2; exit 2; }
    row="$mine"
  fi
fi
[ -n "$title" ] || { echo "Missing --title" >&2; usage; }
[ -s "$brief" ] || { echo "Brief is missing or empty: $brief" >&2; usage; }

read -r _ workspace agent model effort small <<<"$row"
if [ "$use_small" = 1 ]; then
  [ "${small:--}" != - ] || { echo "$role has no small model: leave --small out" >&2; exit 2; }
  model="$small"
fi
model="${set_model:-$model}" effort="${set_effort:-$effort}"

[ "$runtime" = orca ] || need_agent "$agent"

# Limits per request: one worktree (so one PR), one session per role and $max_workers roles. lib.sh
# says how a request is tracked. In Orca, with no Run to read, the start goes on.
mark="$(date +%s)-$$-$role"
[ "$new_pr" = 0 ] || mark="$(date +%s)-$$-newpr-$role"
same=""
run="$(find_run)"
[ "$runtime" = orca ] || [ "$print" = 1 ] || mkdir -p "$starts/$run"
if [ -n "$run" ] && [ -d "$starts/$run" ]; then take_lock; fi
[ "$runtime" = orca ] || check_turn
if [ -n "$run" ] && [ "$retry" = 0 ] && [ "$new_pr" = 0 ]; then
  scan
  if [ -n "$same" ] && [ "$replace" = 0 ]; then
    refuse "Refused: this request already has a $role, and each role has one session." \
      "Send it the work: $squad/scripts/send.sh $role --title '<title>' --brief <file>" \
      "Only if send.sh says that session is gone: --replace"
  fi
  if [ "$workspace" = new-child ] && [ "$has_worktree" = 0 ] && [ -n "$request_path" ]; then
    refuse "Refused: this request already has a worktree, and one request is one PR." \
      "Work there: --worktree 'path:$request_path'" \
      "Only if the user asked for a separate PR, or for another repo: --new-pr"
  fi
  if [ "$count" -ge "$max_workers" ] && [ "$extra" = 0 ]; then
    refuse "Refused: this request already has its $max_workers roles." \
      "Leave this role out, and say so in the report." \
      "Only after the user says yes to one more: --extra-worker"
  fi
fi

# A Claude engineer's new worktree is made before the worker, so that its sessions start with
# worker-settings.json: no claude.ai connectors, plus whatever the user's own file sets. Every later
# worker in that worktree gets the same. The file stays out of git and out of the main checkout.
trim() {
  local file="$1/.claude/settings.local.json" main exclude mine="$config/worker-settings.json"
  [ ! -e "$file" ] || return 0
  main="$(dirname "$(git -C "$1" rev-parse --path-format=absolute --git-common-dir)")/.claude/settings.local.json"
  [ -f "$main" ] || main=/dev/null
  [ -f "$mine" ] || mine=/dev/null
  exclude="$(git -C "$1" rev-parse --path-format=absolute --git-path info/exclude)"
  mkdir -p "$1/.claude" "$(dirname "$exclude")" &&
    { grep -qxF .claude/settings.local.json "$exclude" 2>/dev/null || echo .claude/settings.local.json >>"$exclude"; } &&
    jq -s 'reduce .[] as $s ({}; . * $s)' "$main" "$squad/worker-settings.json" "$mine" >"$file" ||
    { rm -f "$file"; return 1; }
}

# Outside Orca: a new branch from the remote's default branch, in a worktree away from the repo.
add_worktree() {
  local repo_root
  repo_root="$(dirname "$(git -C "$repo_dir" rev-parse --path-format=absolute --git-common-dir)")"
  path="$state/worktrees/$(basename "$repo_root")/$name"
  if [ -z "$base" ]; then
    GIT_TERMINAL_PROMPT=0 git -C "$repo_dir" fetch -q origin 2>/dev/null || true
    base="$(git -C "$repo_dir" symbolic-ref -q --short refs/remotes/origin/HEAD || echo HEAD)"
  fi
  git -C "$repo_dir" worktree add -q --no-track -b "$name" "$path" "$base" >&2
}

make_worktree=0
if [ "$runtime" = cli ]; then
  if [ "$has_worktree" = 0 ] && [ "$workspace" = new-child ]; then
    [ -n "$name" ] || { echo "Missing --name for the new worktree" >&2; usage; }
    make_worktree=1 path="<new worktree $name>"
  else
    path="${worktree#path:}"
    case "$path" in "" | current) path="$(git rev-parse --show-toplevel 2>/dev/null || pwd)" ;; esac
    [ -d "$path" ] || { echo "No such worktree: $path" >&2; usage; }
  fi
elif [ "$has_worktree" = 0 ]; then
  if [ "$workspace" = new-child ] && [ "$agent" = claude ] && [ "$connectors" = 0 ] && [ "$retry" = 0 ]; then
    [ -n "$name" ] || { echo "Missing --name for the new worktree" >&2; usage; }
    make_worktree=1
  else
    pass+=(--worktree "$workspace" ${create[@]+"${create[@]}"})
  fi
else
  pass+=(${create[@]+"${create[@]}"})
fi

spec="$(mktemp "${TMPDIR%/}/code-squad-$role.XXXXXX")"
{
  printf '%s\n\n' "$title"
  cat "$squad/roles/$role.md"; echo
  cat "$squad/roles/_shared.md"; echo
  if [ "$runtime" = cli ]; then
    cat <<'REPORT'
# How to report

Nobody watches this session. Your last message is all Maestro gets, so make it the full report your
role asks for. To ask something, finish what does not depend on it, then end with the question: the
answer comes as your next message. Do not end while a command you need still runs in the background.
If a permission blocks a step, do not work around it: say what was blocked.

REPORT
  fi
  printf '# Your task\n\n'
  cat "$brief"
  repo="$(basename "$(git config --get remote.origin.url 2>/dev/null)" .git)"
  if [ "$role" = breaker ] && [ -n "$repo" ] && [ -f "$config/kits/$repo/README.md" ]; then
    printf '\n**Test kit:** `%s`. Read its README.md first.\n' "$config/kits/$repo"
  fi
} >"$spec"

if [ "$runtime" = cli ]; then
  if [ "$print" = 1 ]; then
    echo "$role on $agent $model ($effort) in $path"; echo; cat "$spec"
    exit 0
  fi
  if [ "$make_worktree" = 1 ]; then
    add_worktree
    if [ "$agent" = claude ] && [ "$connectors" = 0 ]; then
      trim "$path" || echo "Could not write worker-settings.json into $path; the worker starts with everything" >&2
    fi
  fi
  if [ "$agent" = claude ]; then id="$(uuidgen 2>/dev/null || cat /proc/sys/kernel/random/uuid)"; else id=-; fi
  record="$starts/$run/${same:-$mark}"
  printf '%s\t%s\t%s\t%s\t%s\n' "$path" "$(tr '[:upper:]' '[:lower:]' <<<"$id")" "$agent" "$model" "$effort" >"$record"
  code=0
  run_session start "$record" "$spec" || code=$?
  exit "$code"
fi

make=("$orca" worktree create --environment local ${create[@]+"${create[@]}"} --json)
if [ "$make_worktree" = 1 ]; then
  if [ "$print" = 1 ]; then
    printf '%q ' "${make[@]}"; echo
    path="<new worktree>"
  else
    made="$("${make[@]}")" || { code=$?; printf '%s\n' "$made"; exit "$code"; }
    path="$(jq -r '.result.worktree.path // empty' <<<"$made")"
    [ -d "$path" ] || { printf '%s\n' "$made"; echo "Orca gave no path for the new worktree" >&2; exit 1; }
    trim "$path" || echo "Could not write worker-settings.json into $path; the worker starts with everything" >&2
  fi
  pass+=(--worktree "path:$path" --keep-open)
fi

cmd=("$orca" orchestration worker-start --environment local
  --task-title "$role: $title" --spec-file "$spec"
  --agent "$agent" --model "$model" --effort "$effort" ${pass[@]+"${pass[@]}"} --json)

if [ "$print" = 1 ]; then
  printf '%q ' "${cmd[@]}"; echo; echo; cat "$spec"
  exit 0
fi
echo "Starting $role on $agent $model ($effort). Spec: $spec" >&2
receipt="$("${cmd[@]}")" || {
  code=$?
  printf '%s\n' "$receipt"
  [ "$make_worktree" = 0 ] || echo "The new worktree exists. To start again: --worktree 'path:$path' instead of --name" >&2
  exit "$code"
}
printf '%s\n' "$receipt"
if [ "$retry" = 0 ]; then
  IFS=$'\t' read -r run path id < <(jq -r '.result | [.runId, (.workspace | sub("^[^:]*::"; "")), .dispatchId] | @tsv' <<<"$receipt" 2>/dev/null) || true
  if [ -n "${run:-}" ] && [ -n "${path:-}" ]; then
    mkdir -p "$starts/$run" && printf '%s\t%s\n' "$path" "${id:-}" >"$starts/$run/${same:-$mark}" || true
  fi
fi
