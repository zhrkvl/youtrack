# youtrack skill

Read-only Claude Code skill for inspecting JetBrains YouTrack issues.

## What it does

Lets you read issue details, search issues, view comments, activity history, VCS links, attachments, and count issues matching a query — all via natural language.

Includes a CLI script (`yt.sh`) for batch-fetching issues or running multiple searches in parallel, outputting organized Markdown files.

## Installation

```bash
git clone https://github.com/zhrkvl/youtrack.git ~/.claude/skills/youtrack
```

## Setup

Set these environment variables (e.g. in your `~/.claude/CLAUDE.md`):

```
export YT_TOKEN=perm:<your-youtrack-permanent-token>
export YT=https://youtrack.example.com
```

Generate a token at: `https://<your-youtrack-host>/profile.html?tab=account-security`

For `*.myjetbrains.com` hosted instances, include `/youtrack` in the URL:
`https://org.myjetbrains.com/youtrack`

## Usage

Paste a YouTrack issue URL:

```
https://youtrack.jetbrains.com/issue/CPP-12345
```

Use a bare issue ID:

```
show me CPP-12345
```

Search issues:

```
search YouTrack for unresolved CLion issues
```

### CLI

```bash
# Fetch full issue details to /tmp
./yt.sh fetch CPP-224 JUNIE-1312

# Search issues (parallel queries, merged output)
./yt.sh search "project: CLion #Unresolved" "project: CLion exception"
```

## Limitations

- **Read-only** — no creating, updating, or deleting issues
- Requires a valid YouTrack permanent token
