# Code squad

An unofficial [Orca](https://github.com/stablyai/orca) skill that turns one software request into one merge-ready pull request.

You talk to **Maestro**, the coordinator. It picks who does the work, starts each one as an Orca worker with its own model and effort, checks what comes back and gives you the PR link. It never merges or deploys without your yes.

| Role | Does |
| --- | --- |
| `forge` | Backend, APIs, databases, CLIs, infra code, CI, production bugs |
| `prism` | Web pages, components, styling, client state, accessibility |
| `spec-writer` | A written spec, when you ask for one |
| `atlas` | AWS, Azure and AI architecture, cost, choosing between designs |
| `breaker` | Bug hunting in live flows, races and games |
| `security-reviewer` | Security review of a change or repo |
| `design-critic` | Review of a screen |

## Install

You need:

- [Orca](https://github.com/stablyai/orca), with its `orca` command available. Tested with 1.4.325. Other versions may work.
- Claude Code, signed in. Every role uses it by default.
- `git`, `jq` and the [GitHub CLI](https://cli.github.com), signed in with `gh auth login`.
- macOS. Linux should work, but only the launcher is tested there. Windows is not supported.

```bash
npx skills add Rafhael1/code-squad -g
```

To update:

```bash
npx skills update code-squad -g
```

## Use

In an Orca session, inside your repo, ask for what you want:

- `/code-squad add CSV export to the orders page`
- `/code-squad fix the login redirect, no review`
- `/code-squad do ABC-12` (a Linear ticket, optional)
- `Ask atlas whether this should be a queue or a cron job`

Maestro answers in your language. It picks one of three tracks: **Small** for fixes and small changes, on a cheaper model, **Standard** for features, and **High risk** for things like auth and billing, where you approve the API contract before the build.

## How it works, on purpose

The squad saves tokens first, then time. These rules are not configurable:

- **One request, one PR.** Everything you add while the PR is open goes into it.
- **One worker at a time,** all in the same worktree. The API is finished before the screens start.
- **One session per role.** Fixes go back to the session that already read the code.
- **Extra reviews need your yes.** Maestro recommends one at most, and only when it sees a clear risk.
- **Four roles per request,** unless you approve a fifth.

The [launcher script](skills/code-squad/scripts/start.sh) enforces the limits on worktrees, sessions and roles. The rest are instructions to Maestro.

New worktrees start **without your claude.ai connectors**, because each one costs tokens in every session. The launcher does this with a `.claude/settings.local.json` in the worktree, kept out of git. If a task needs a connector, such as Figma, say so.

## Your settings

An update replaces the skill's folder, so never edit it. Put your settings in `~/.config/code-squad/`. Every file is optional, and [examples/config](examples/config) has one of each.

| File | What it does |
| --- | --- |
| `roles.conf` | A role's line here replaces the default for that role only |
| `project-notes.md` | Facts about your projects that Maestro should know. No secrets: agents read it |
| `worker-settings.json` | Claude Code settings added to each new worktree, such as plugins to turn off |
| `kits/<repo>/` | Test setup for `breaker`, used when `<repo>` is the name of the GitHub repo |

You can also just ask: "use Sonnet for forge from now on".

A model from another vendor often makes a good reviewer, because it does not share the blind spots of the one that wrote the code. `orca agent models` lists what you have.

## Contributing

Issues and pull requests are welcome. This is a personal project, so there is no promise of support.

Run the tests with `python3 -m unittest discover tests`. The [glossary](GLOSSARY.md) has the terms to use.

## License

[MIT](LICENSE). Made by Rafhael M. L. Freitas. Not affiliated with Orca.
