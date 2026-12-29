#!/usr/bin/env bash
# Start one Code squad role as an Orca worker with its own agent, model and effort.
set -euo pipefail

squad="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
config="${XDG_CONFIG_HOME:-$HOME/.config}/code-squad" # the user's own settings, all optional
orca="${ORCA_CLI_COMMAND:-orca}"
TMPDIR="${TMPDIR:-/tmp}"

usage() {
  echo "Usage: start.sh <role> --title <text> --brief <file> [--name <new worktree> [--repo <selector>] [--base-branch <ref>] [--setup <policy>] | --worktree <selector>] [--small] [--effort <level>] [--model <id>] [--print] [--connectors] [--new-pr] [--extra-worker] [--replace] [worker-start flags]" >&2
  echo "Roles: $(awk 'NF && !/^#/ {printf "%s ", $1}' "$squad/roles.conf")" >&2
  exit 2
}

for tool in git gh jq "$orca"; do
  command -v "$tool" >/dev/null || { echo "Code squad needs \`$tool\`, which is not installed or not on the PATH." >&2; exit 4; }
done

[ $# -gt 0 ] || usage
role="$1"; shift
title="" brief="" set_model="" set_effort="" print=0 has_worktree=0 new_pr=0 extra=0 retry=0 replace=0 use_small=0 connectors=0 name=""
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
    --repo | --base-branch | --setup) [ $# -gt 1 ] || usage; create+=("$1" "$2"); shift 2 ;;
    --print) print=1; shift ;;
    --new-pr) new_pr=1; shift ;;
    --extra-worker) extra=1; shift ;;
    --replace) replace=1; shift ;;
    --json) shift ;;
    --retry-of) retry=1; pass+=("$1"); shift ;;
    --worktree) has_worktree=1; pass+=("$1"); shift ;;
    *) pass+=("$1"); shift ;;
  esac
done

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

# Limits per request: one worktree (so one PR), one session per role and $max_workers roles. Each
# start leaves a file named <time>-<pid>-<role> with its workspace path and Dispatch ID, in a
# folder per Orca Run. A request ends when
# its PR is merged or closed, or its worktree is gone; "-newpr-" in a file name starts one. With no
# Run to read, the start goes on.
starts="${XDG_STATE_HOME:-$HOME/.local/state}/code-squad/starts"
mark="$(date +%s)-$$-$role"
[ "$new_pr" = 0 ] || mark="$(date +%s)-$$-newpr-$role"
finished() {
  [ -e "$1" ] || return 0
  case "$(cd "$1" && gh pr view --json state --jq .state 2>/dev/null || true)" in
    MERGED | CLOSED) return 0 ;;
  esac
  return 1
}
refuse() { printf '%s\n' "$@" >&2; exit 3; }

run="$("$orca" orchestration worker-list --limit 1 --json 2>/dev/null |
  jq -r '.result.scope | select(.source == "bound") | .run // empty' 2>/dev/null || true)"
if [ -n "$run" ] && [ -d "$starts/$run" ] && [ "$retry" = 0 ] && [ "$new_pr" = 0 ]; then
  # Workers started together take turns, so they cannot pass the limit side by side.
  lock="$starts/$run/.lock"
  for _ in $(seq 60); do mkdir "$lock" 2>/dev/null && break; sleep 1; done
  trap 'rmdir "$lock" 2>/dev/null || true' EXIT
  count=0 request_path="" last="" same="" same_id=""
  while IFS= read -r file; do
    path="" id=""
    IFS=$'\t' read -r path id <"$starts/$run/$file" || true
    if [ "$path" != "$last" ]; then
      last="$path"
      if finished "$path"; then break; fi
    fi
    case "$file" in *-"$role") same="$file" same_id="$id" ;; *) count=$((count + 1)) ;; esac
    case "$file" in *-forge | *-prism) request_path="${request_path:-$path}" ;; esac
    case "$file" in *-newpr-*) break ;; esac
  done < <(ls "$starts/$run" | sort -rn)
  if [ -n "$same" ] && [ "$replace" = 0 ]; then
    refuse "Refused: this request already has a $role, and each role has one session." \
      "Send it the work: orca orchestration send --to dispatch:$same_id --subject '<title>' --body-file <file>" \
      "Only if send says that session is gone: --replace"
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

# A Claude engineer's new worktree is made here, before the worker, so that its sessions start with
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
make_worktree=0
if [ "$has_worktree" = 0 ]; then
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
  printf '# Your task\n\n'
  cat "$brief"
  repo="$(basename "$(git config --get remote.origin.url 2>/dev/null)" .git)"
  if [ "$role" = breaker ] && [ -n "$repo" ] && [ -f "$config/kits/$repo/README.md" ]; then
    printf '\n**Test kit:** `%s`. Read its README.md first.\n' "$config/kits/$repo"
  fi
} >"$spec"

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
