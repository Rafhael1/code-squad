# Working inside Orca

Only when `env | grep -c '^ORCA_'` is above 0. Here each role is a plain Orca worker. Never create or
use an Orca bot for this.

- Load Orca's own guide once: `orca skills get orchestration` (use `$ORCA_CLI_COMMAND` instead of
  `orca` when it is set). It governs waiting, replies, failures and cleanup. The skill only adds who
  does what.
- `start.sh` returns a receipt at once, not a report. Run it in the foreground, then end your turn:
  Orca wakes you when the worker reports. The worktree for later workers is in the first receipt.
- `send.sh` sends through `orca orchestration send`, which reopens a session that closed.
- Reviewers run together here too: start each approved one, then end your turn. Orca wakes you for
  each report. Wait until all are in before you send fixes. The script does not check this in Orca.
- Flags that `start.sh` does not know go to `orca orchestration worker-start`. From a folder
  workspace, the first engineer also needs `--repo <selector>`.
- Any agent Orca offers can take a role, not only `claude` and `codex`.
- Before the first worker of a new request in this chat, release the sessions you left open for the
  last one: `orca orchestration worker-release --dispatch <id>`.
