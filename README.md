<p align="center">
  <img src="docs/images/banner.svg" width="100%" alt="Code squad. One request in, one merge-ready pull request out. A musical score where one melody passes from Maestro to forge, breaker and prism, and ends on one PR.">
</p>

<p align="center">
  <a href="https://github.com/Rafhael1/code-squad/actions/workflows/test.yml"><img src="https://github.com/Rafhael1/code-squad/actions/workflows/test.yml/badge.svg" alt="Test status"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/Rafhael1/code-squad?color=0F4C5C" alt="MIT license"></a>
  <a href="https://github.com/stablyai/orca"><img src="https://img.shields.io/badge/runs_in-Orca-0F4C5C" alt="Runs in Orca"></a>
</p>

<p align="center">
  <a href="#install">Install</a> &nbsp;&nbsp; <a href="#use">Use</a> &nbsp;&nbsp; <a href="#the-squad">The squad</a> &nbsp;&nbsp; <a href="#house-rules">House rules</a> &nbsp;&nbsp; <a href="#your-settings">Your settings</a>
</p>

Code squad is a skill for [Orca](https://github.com/stablyai/orca). You talk to **Maestro**, the coordinator. It picks who does the work, starts each one as an Orca worker with its own model and effort, checks what comes back and gives you the PR link. It never merges or deploys without your yes.

```bash
npx skills add Rafhael1/code-squad -g
```

A small fix, from a real run (shortened):

> **You:** /code-squad fix slug(): "Hello,&nbsp; World!" should give "hello-world". No review.
>
> **Maestro:** Small track, Forge alone, no extra reviews.
>
> **Maestro:** slug() is fixed and in a draft PR. Tests pass, and the new regression test failed before the fix. Slugs for titles with punctuation will now differ, so check this if any are stored. Left for you: mark the PR ready and merge it.

## How a request flows

```mermaid
flowchart LR
    you([You]) -->|request| maestro[Maestro]
    maestro --> forge[forge<br>API and contract]
    forge --> review{{Review<br>only with your yes}}
    review --> prism[prism<br>screens]
    prism --> pr([One PR])
    pr -->|you merge| done([Done])
```

This is a full-stack feature. Most requests need fewer steps. Maestro picks one of three tracks:

| Track | For | What changes |
| --- | --- | --- |
| **Small** | Fixes, copy, config, small changes | One engineer on a cheaper model |
| **Standard** | Features | The engineer writes a short contract, then builds |
| **High risk** | Auth, billing, cross-system work, games | You approve the contract before the build |

## The squad

| Role | Plays | Default model |
| --- | --- | --- |
| `forge` | Backend, APIs, databases, CLIs, infra code, CI, production bugs | Opus 5.6 |
| `prism` | Web pages, components, styling, client state, accessibility | Opus 5.6 |
| `spec-writer` | A written spec, when you ask for one | Sonnet 5.6 |
| `atlas` | AWS, Azure and AI architecture, cost, choosing between designs | Opus 5.6 |
| `breaker` | Bug hunting in live flows, races and games | Opus 5.6 |
| `security-reviewer` | Security review of a change or repo | Opus 5.6 |
| `design-critic` | Review of a screen | Sonnet 5.6 |

On the Small track, `forge` and `prism` use Sonnet 5.6. You can [change any of these](#your-settings).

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

Maestro answers in your language.

## House rules

The squad saves tokens first, then time. These rules are its design, so they are not configurable:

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
