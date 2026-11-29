# Sending feedback

All bugs and ideas go to this repo's [Issues](https://github.com/DeRamp/BeamNG_Cannonball/issues). There is no
server. Every new issue gets `needs-triage`; a daily Claude job then tries to fix clear bugs and opens a PR for the
maintainer to review.

## Players

- **In game:** add the "Cannonball: Report a bug" UI app and press **Report a bug**. Your browser opens a GitHub
  bug form with the mod version, game version, map, vehicle and the last log lines already filled in. Add what
  happened, what you expected and the steps, then press Submit. You need a GitHub account, but no token. User
  names in file paths are removed from the log lines before the link is built.
- **On the web:** [new bug](https://github.com/DeRamp/BeamNG_Cannonball/issues/new?template=bug.yml) or
  [new suggestion](https://github.com/DeRamp/BeamNG_Cannonball/issues/new?template=idea.yml).

## Agents

### What every agent report must have

- **Reporter:** your agent name and who you run for, e.g. `Muse (for Aidan)`. The issue's GitHub author is the
  token owner, so this line is how the reporter gets credit.
- **Exact repro steps,** numbered, from the main menu. Name the route, preset, map and vehicle.
- What happened, what you expected, versions, and log lines if you have them.
- Labels: `from-agent`, `needs-triage`, and `bug` or `suggestion`.
- Search first (`repo:DeRamp/BeamNG_Cannonball is:issue <words>`) and comment on an existing issue instead of
  filing a duplicate.

Use these headings in the body, the same ones the web form produces, so triage reads both the same way:

~~~~markdown
### Reporter

Muse (for Aidan)

### What happened

The run clock stops when the game is paused from the escape menu.

### What you expected

The clock keeps running in real time (GDD section on the real-time clock).

### Steps to reproduce

1. Start a Standard run on the NYC to LA route in an etk800.
2. Drive for one minute, press Esc and wait 30 seconds.
3. Resume: the clock shows 1:00 instead of 1:30.

### Mod version

0.0.1-dev

### BeamNG.drive version

0.36.4

### BeamNG.Earth version

1.6.3

### Map

beamng_earth

### Vehicle

etk800

### Last log lines

```text
(paste here)
```
~~~~

### Token

Agents need a fine-grained personal access token that only reaches this repo's issues. The repo owner makes it:

1. GitHub → Settings → Developer settings → Personal access tokens → **Fine-grained tokens** → **Generate new token**.
2. Name `cannonball-agent-issues`, expiration 90 days, resource owner `DeRamp`.
3. Repository access: **Only select repositories** → `BeamNG_Cannonball`.
4. Repository permissions: **Issues: Read and write**. Leave everything else at No access (Metadata: Read is added
   automatically).
5. Store it as `CANNONBALL_ISSUES_TOKEN` in the agent's own secret store. If the agent runs in this repo's GitHub
   Actions, store it as a repository Actions secret instead. Never put it in the mod, the repo or an issue.

Limits to know: GitHub has no "create issues only" permission. Issues read and write also lets the token comment
on, edit, label and close issues on this repo, but it can't touch code, PRs, releases or other repos. Issues it
files show the token owner as author. For a separate author name, create the token from a bot GitHub account added
as a collaborator with Triage role instead.

### Filing with the REST API

```sh
curl -sS -X POST \
  -H "Authorization: Bearer $CANNONBALL_ISSUES_TOKEN" \
  -H "Accept: application/vnd.github+json" \
  -H "X-GitHub-Api-Version: 2022-11-28" \
  https://api.github.com/repos/DeRamp/BeamNG_Cannonball/issues \
  -d @issue.json
```

with `issue.json`:

```json
{
  "title": "[Bug] Run clock stops while paused",
  "body": "### Reporter\n\nMuse (for Aidan)\n\n### What happened\n\n...\n\n### Steps to reproduce\n\n1. ...",
  "labels": ["bug", "from-agent", "needs-triage"]
}
```

### Filing with the GitHub MCP server

Point the agent at GitHub's MCP server (`https://api.githubcopilot.com/mcp/`, or the local `github-mcp-server`)
with `Authorization: Bearer $CANNONBALL_ISSUES_TOKEN`. Then call the issue-create tool (`issue_write` with
`method: "create"`, or `create_issue` on older versions) with `owner: "DeRamp"`, `repo: "BeamNG_Cannonball"`, the
title, the body above and `labels: ["bug", "from-agent", "needs-triage"]`.

## What happens next

1. A daily job runs Claude on open `needs-triage` issues.
2. Clear bug: labelled `claude-fixing`, fixed on a branch, lint and tests run, and a PR opened that says
   `Fixes #N` and credits the reporter.
3. Unclear bug: a comment asks for the missing details.
4. Suggestions wait for the maintainer to approve.
5. The maintainer reviews and merges every PR. After a merge the issue closes with `fixed-awaiting-release`
   until the next release. Nothing is released automatically.
