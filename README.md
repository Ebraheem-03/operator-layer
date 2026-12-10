# operator-layer

A GitHub template for keeping your Claude Code setup out of the product you build with it. The agents, skills, hooks, a progress ledger and a decision queue all live in this repository, which you keep private. `op attach` links them into a product repo and lists every link in that repo's `.git/info/exclude`, so the product's history and its pull requests never contain them.

It suits work on a codebase you don't own (a client's repo, an open-source project, a team that hasn't adopted AI tooling) or any repo where you want your own setup kept separate and versioned on its own.

```mermaid
flowchart LR
  subgraph O[operator-layer, private]
    L[agents, skills, hooks]
    LG[progress ledger per product]
    Q[decision queue per product]
  end
  subgraph P[product repo]
    C[.claude links, excluded from git]
  end
  L -- op attach --> C
  Q -- op sync --> I[GitHub issues in operator-layer]
  I -- your comment --> Q
```

## What it does

`op attach <product-repo>` creates these links in the product and nothing else:

| In the product | Points to | Purpose |
| --- | --- | --- |
| `.claude/agents/op-triage.md` | `layer/agents/` | reads the ledger and queue, says what to pick up next |
| `.claude/agents/op-reviewer.md` | `layer/agents/` | read-only review of the current diff |
| `.claude/skills/op-ask` | `layer/skills/` | files a question for a human, then moves on |
| `.claude/skills/op-progress` | `layer/skills/` | adds a line to the progress ledger |
| `.claude/skills/op-queue` | `layer/skills/` | shows what's waiting on a human |
| `.claude/settings.local.json` | generated | wires up the three hooks below |

If any of those paths already exists in the product, or is tracked in its history, `op attach` stops before changing anything. It never overwrites your files, and the team's own `.claude/` files sit alongside the links untouched.

The hooks run from this repo:

- SessionStart gives the agent the last eight ledger lines and the decision queue: what's still open, and any answers that came back since the last session (each answer shown once).
- Stop appends a ledger line after every turn with the branch, commit and number of uncommitted files.
- PreToolUse has three jobs. It blocks force-adding the layer's files (`git add -f .claude`, `git add -f .`) and blocks a commit while any of them is staged. It stops agents from answering queue items or editing the queue, the approval list, the hooks or the CLI. And it holds commands that match `products/<name>/needs-approval`: the first try files an approval item and tells the agent to carry on with something else. In a chained command line (`git commit -m x && git push origin main`) only the matching part is held, and the agent is told to run it on its own. After a human approves that exact command, the next identical run goes through once.

The default approval list holds `git push`, `npm`/`pnpm`/`yarn publish`, `gh pr merge`, `gh release create`, `terraform`/`tofu apply` and `destroy`, `kubectl apply` and `delete`, and migrations aimed at production. Edit the file per product.

## Setup

You need git, Claude Code, and jq or python3 for the hooks. `op sync` also needs the GitHub CLI (`gh`).

### On a MacBook

1. Click **Use this template** on GitHub and create the repository as **private**. Its ledger and queue will hold notes about your products.
2. Clone it, for example to `~/operator-layer`.
3. Attach a product:
   ```sh
   ~/operator-layer/bin/op attach ~/code/my-app
   ```
   Run `git status` in `my-app` afterwards; it shows nothing new.
4. Start Claude Code in `my-app` as usual. The session opens with the ledger and queue in its context.
5. To answer from your phone, sign in to the GitHub CLI once (`gh auth login`), then run `op sync my-app` from the operator repo whenever you want the queue mirrored. You can also run it every 15 minutes with cron:
   ```sh
   */15 * * * * cd ~/operator-layer && bin/op sync my-app >/dev/null 2>&1
   ```
6. Commit `products/` in the operator repo now and then. That is the layer's own history.

### On an iPhone

The phone can't run `op` or Claude Code, but it can answer the queue once `op sync` has created issues:

1. Install the GitHub app and turn on notifications for the operator repo.
2. Each open queue item arrives as an issue labelled `op-queue`, titled with the product and item id.
3. For an approval, comment `approve` or `reject` (a reason after the word is fine). For a question, comment the answer.
4. The next `op sync` on the Mac records your answer, closes the issue, and the agent sees it at the start of its next session.

Only comments from the repository owner, members and collaborators count. In a private repo that's you and anyone you invite.

## Commands

```sh
op attach <product-repo> [name]          # name defaults to the folder name
op detach <name>                         # removes the links; keeps the ledger and queue
op status                                # every product: repo, open items, last ledger line
op queue [name]                          # list queue items
op ask <name> <question>                 # file a question yourself
op answer <name> <id> approve|reject|<text>
op note <name> <text>                    # add a ledger line
op sync <name>                           # mirror the queue to GitHub issues and read answers back
```

## Where things live

| Path | Contents |
| --- | --- |
| `bin/op` | the CLI |
| `layer/agents/`, `layer/skills/` | what gets linked into products; add your own with an `op-` prefix |
| `layer/hooks/` | the three hooks and their shared helpers |
| `layer/needs-approval.default` | approval list copied to each new product |
| `products/<name>/` | `ledger.md`, `queue/`, `needs-approval`, and the attach records |

## Tests

```sh
bash tests/run.sh
```

106 checks, run once with jq and once with the python3 fallback: attach and detach (including through a symlinked path, as with macOS temp folders), refusal to overwrite, a clean `git status` after attaching, the commit and force-add blocks, approve-once and reject, a gated command inside a chain or with an output redirect, self-approval attempts, session context, the Stop ledger line, the CLI, and `op sync` against a fake `gh`. CI runs them on Linux, on macOS and on macOS's bash 3.2, along with shellcheck, actionlint and a gitleaks scan.

## Limits

The guard reads commands as text. It keeps an honest agent from slipping the layer into a commit or approving its own request, but a determined one could get round it, so it doesn't replace Claude Code's permission settings.

`.git/info/exclude` only stops files from being picked up; anyone can still add one by name with `-f` outside Claude Code.

Answers given on the phone wait until the next `op sync` on the Mac.

The layer is linked by absolute path, so if you move the operator repo, run `op attach` again for each product.

Live runs with a real Claude session (10 Dec 2026) attached it to a sample repo. `git status` stayed clean. A `git push` was held and filed for approval, and the agent filed its version question with op-ask instead of waiting. After one approval the push went through once, and the pushed commit held only the agent's change. The first two runs found the gaps fixed above: approval keyed on a whole chained command line, then on a `2>&1` redirect. The third run passed every check. It has not yet been used in a long session.

## License

MIT
