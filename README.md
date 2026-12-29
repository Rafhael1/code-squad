<p align="center">
  <picture>
    <source media="(max-width: 640px)" srcset="docs/images/banner-mobile.svg">
    <img src="docs/images/banner.svg" width="100%" alt="Code squad. One request in, one merge-ready pull request out. A musical score where one melody passes from Maestro to forge, breaker and prism, and ends on one PR.">
  </picture>
</p>

<p align="center">
  <a href="https://github.com/Rafhael1/code-squad/actions/workflows/test.yml"><img src="https://github.com/Rafhael1/code-squad/actions/workflows/test.yml/badge.svg" alt="Test status"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/Rafhael1/code-squad?color=0F4C5C" alt="MIT license"></a>
</p>

<p align="center">
  <a href="#install">Install</a> &nbsp;&nbsp; <a href="#use">Use</a> &nbsp;&nbsp; <a href="#three-tracks">Tracks</a> &nbsp;&nbsp; <a href="#the-squad">The&nbsp;squad</a> &nbsp;&nbsp; <a href="#house-rules">House&nbsp;rules</a> &nbsp;&nbsp; <a href="#with-or-without-orca">Orca</a> &nbsp;&nbsp; <a href="#your-settings">Your&nbsp;settings</a>
</p>

Code squad is a skill for Claude Code, in the terminal, the desktop app or your editor. You talk to **Maestro**, the coordinator. It picks who does the work, starts each one as its own session with its own model and effort, checks what comes back and gives you the PR link. **It never merges or deploys without your yes.**

A small fix, from a real run (shortened):

> **You:** /code-squad fix slug(): "Hello,&nbsp; World!" should give "hello-world". No review.
>
> **Maestro:** Small track, Forge alone, no extra reviews.
>
> **Maestro:** slug() is fixed and in a draft PR. Tests pass, and the new regression test failed before the fix. Slugs for titles with punctuation will now differ, so check this if any are stored. Left for you: mark the PR ready and merge it.

## Install

```bash
npx skills add Rafhael1/code-squad -g
```

You need:

- Claude Code, signed in, with its `claude` command available. Every role uses it by default.
- `git`, `jq` and the [GitHub CLI](https://cli.github.com), signed in with `gh auth login`.
- macOS. Linux should work, but only the launcher is tested there. Windows is not supported.

[Orca](https://github.com/stablyai/orca) is optional. See [With or without Orca](#with-or-without-orca).

To update, run `npx skills update code-squad -g`.

## Use

In a Claude Code session, inside your repo, ask for what you want. Maestro answers in your language.

| You want | You type |
| --- | --- |
| A feature | `/code-squad add CSV export to the orders page` |
| A quick fix | `/code-squad fix the login redirect, no review` |
| A Linear ticket done | `/code-squad do ABC-12` |
| Reviews of a branch | `/code-squad review this branch with security-reviewer and breaker` |
| Advice, no code | `Ask atlas whether this should be a queue or a cron job` |

## Three tracks

Maestro sizes each request and tells you which track it picked. Gold marks where you come in.

<p align="center">
  <picture>
    <source media="(max-width: 640px)" srcset="docs/images/tracks-mobile.svg">
    <img src="docs/images/tracks.svg" width="100%" alt="Three staves, one per track. Small, for fixes, copy and config: build, then one PR. Standard, for features: contract, build, one PR. High risk, for auth, billing and games: contract, a pause that waits for your yes, build, one PR.">
  </picture>
</p>

- **Small** uses one engineer on a cheaper model.
- **Standard** starts with a short contract: what the change must do, written before the code.
- **High risk** stops at the contract until you approve it. Cross-system work goes here too.

When a feature needs both an API and screens, `forge` finishes the API first and `prism` builds on it. It is still one PR.

## The squad

`forge` and `prism` are the engineers: only they write production code. The next three are reviewers and run only with your yes. The last two help before there is code.

| Role | Plays | Default model |
| --- | --- | --- |
| `forge` | Backend, APIs, databases, CLIs, infra code, CI, production bugs | Opus 5.6 |
| `prism` | Web pages, components, styling, client state, accessibility | Opus 5.6 |
| `security-reviewer` | Security review of a change or repo | Opus 5.6 |
| `breaker` | Bug hunting in live flows, races and games | Opus 5.6 |
| `design-critic` | Review of a screen | Sonnet 5.6 |
| `atlas` | AWS, Azure and AI architecture, cost, choosing between designs | Opus 5.6 |
| `spec-writer` | A written spec, when you ask for one | Sonnet 5.6 |

On the Small track, `forge` and `prism` use Sonnet 5.6. You can [change any of these](#your-settings).

## House rules

The squad saves tokens first, then time. These rules are its design, so they are not configurable:

- **One request, one PR.** Everything you add while the PR is open goes into it.
- **One engineer at a time,** all in the same worktree. The API is finished before the screens start.
- **Reviewers run in parallel.** The ones you approve start together on the same commit, and their fixes go back in one batch.
- **One session per role.** Fixes go back to the session that already read the code.
- **Extra reviews need your yes.** Maestro recommends one at most, and only when it sees a clear risk.
- **Four roles per request,** unless you approve a fifth.

The [launcher script](skills/code-squad/scripts/start.sh) enforces the limits on worktrees, sessions and roles. Outside Orca it also keeps engineers from running next to anyone else. The rest are instructions to Maestro.

> [!NOTE]
> New worktrees start **without your claude.ai connectors**, because each one costs tokens in every session. The launcher does this with a `.claude/settings.local.json` in the worktree, kept out of git. If a task needs a connector, such as Figma, say so.

## With or without Orca

The squad works the same way in both. Maestro checks where it is and picks.

| | Anywhere | Inside Orca |
| --- | --- | --- |
| A worker is | A background `claude` or `codex` session | An Orca worker you can open and watch |
| Agents | Claude Code and Codex | Any agent Orca offers |
| New worktrees | `~/.local/state/code-squad/worktrees/<repo>/` | Where Orca keeps them |
| Linear | Your Linear connector or MCP server | Orca's Linear commands |

Outside Orca nobody is there to approve a worker's steps, so workers run in Claude Code's `auto` permission mode, or with Codex's automatic review. Permission checks are never turned off, and Maestro tells you what was blocked. Keep the chat open while a worker runs: closing it can stop the worker. When you no longer need a worktree, remove it with `git worktree remove <path>`.

Orca was tested with 1.4.325. Other versions may work.

## Your settings

An update replaces the skill's folder, so never edit it. Put your settings in `~/.config/code-squad/`. Every file is optional, and [examples/config](examples/config) has one of each.

| File | What it does |
| --- | --- |
| `roles.conf` | A role's line here replaces the default for that role only |
| `project-notes.md` | Facts about your projects that Maestro should know. No secrets: agents read it |
| `worker-settings.json` | Claude Code settings added to each new worktree, such as plugins to turn off |
| `kits/<repo>/` | Test setup for `breaker`, used when `<repo>` is the name of the GitHub repo |

You can also just ask: "use Sonnet for forge from now on".

A model from another vendor often makes a good reviewer, because it does not share the blind spots of the one that wrote the code. Outside Orca that means Codex. In Orca, `orca agent models` lists what you have.

## Contributing

Issues and pull requests are welcome. This is a personal project, so there is no promise of support.

Run the tests with `python3 -m unittest discover tests`. The [glossary](GLOSSARY.md) has the terms to use.

## License

[MIT](LICENSE). Made by Rafhael M. L. Freitas. Not affiliated with Orca.
