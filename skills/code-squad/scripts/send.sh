#!/usr/bin/env bash
# Send more work to a role that already has a session in this request.
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

usage() { echo "Usage: send.sh <role> --title <text> --brief <file>" >&2; exit 2; }

[ $# -gt 0 ] || usage
role="$1"; shift
title="" brief=""
while [ $# -gt 0 ]; do
  case "$1" in
    --title) [ $# -gt 1 ] || usage; title="$2"; shift 2 ;;
    --brief) [ $# -gt 1 ] || usage; brief="$2"; shift 2 ;;
    *) echo "Unknown option: $1" >&2; usage ;;
  esac
done
[ -n "$title" ] || { echo "Missing --title" >&2; usage; }
[ -s "$brief" ] || { echo "Brief is missing or empty: $brief" >&2; usage; }
need git gh jq
[ "$runtime" = cli ] || need "$orca"

run="$(find_run)"
[ -n "$run" ] || refuse "Refused: Orca did not say which Run this is." \
  "Send it yourself: orca orchestration send --to dispatch:<id> --subject '<title>' --body-file <file>"
if [ "$runtime" = cli ] && [ -d "$starts/$run" ]; then take_lock; fi
scan
[ -n "$same" ] || refuse "Refused: this request has no $role session. Start one with start.sh."
record="$starts/$run/$same"
IFS=$'\t' read -r _ id agent _ <"$record" || true

if [ "$runtime" = orca ]; then
  exec "$orca" orchestration send --to "dispatch:$id" --subject "$title" --body-file "$brief" --json
fi
need_agent "$agent"
check_turn
[ "$id" != - ] || refuse "Refused: the $role session was lost before it began. Start it again with --replace."
prompt="$(mktemp "${TMPDIR%/}/code-squad-$role.XXXXXX")"
{ printf '%s\n\n' "$title"; cat "$brief"; } >"$prompt"
run_session resume "$record" "$prompt"
