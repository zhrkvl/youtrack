---
name: youtrack
description: >
  Read-only JetBrains YouTrack inspector. Use when the user provides a YouTrack issue URL or ID,
  or asks to search issues, read issue descriptions, check comments, view activity history,
  inspect VCS links, or count issues matching a query. Triggers on: YouTrack URLs,
  issue IDs (e.g. ABC-123), search issues in YouTrack, read this ticket, show issue
  description, list comments, issue history, linked commits.
user-invocable: true
---

# YouTrack Issue Reader

Read-only access to YouTrack issues, comments, activity history, and VCS links via the REST API.

---

## Prerequisites

Before making any API call, verify the `YT_TOKEN` and `YT` environment variables are set:

```bash
echo "${YT_TOKEN:?YT_TOKEN is not set. Set it to your YouTrack permanent token: export YT_TOKEN=perm:...}"
echo "${YT:?YT is not set. Set it to your YouTrack base URL: export YT=https://youtrack.example.com}"
```

If missing, tell the user:
> Set your YouTrack permanent token: `export YT_TOKEN=perm:<your-token>`
> Set your YouTrack base URL: `export YT=https://youtrack.example.com`
> (For `*.myjetbrains.com` hosted instances, the URL typically includes `/youtrack`, e.g. `https://org.myjetbrains.com/youtrack`)
> Generate a token at: `https://<your-youtrack-host>/profile.html?tab=account-security`

---

## SAFETY: READ-ONLY ACCESS ONLY

**This skill is strictly read-only.** Follow these rules without exception:

- Only use HTTP **GET** requests (except `issuesGetter/count` which requires POST by design — see Operation 7)
- **NEVER** use PUT, DELETE, or PATCH
- **NEVER** create, update, or delete issues, comments, tags, or any resource
- **NEVER** transition issue states, add watchers, or perform any write operation
- If the user asks for a write operation, decline and explain this skill is read-only

---

## Parsing the Issue URL or ID

Extract `YT` (base URL) and `ISSUE_ID` from user input.

### From a URL
URL: `https://{host}[/youtrack]/issue/{ISSUE_ID}` or `https://{host}[/youtrack]/issues/{ISSUE_ID}`
- `YT` = `https://{host}[/youtrack]` (keep the `/youtrack` path prefix if present)
- `ISSUE_ID` = the readable ID at the end, e.g. `ABC-123`

### From a bare issue ID
Pattern: `[A-Z]+-[0-9]+` (e.g. `ABC-123`, `CLION-12345`)
- Use `$YT` from the environment variable
- `ISSUE_ID` = the provided ID

### Verify the token first (optional but recommended)
```bash
curl -s -H "Authorization: Bearer $YT_TOKEN" -H "Accept: application/json" \
  "$YT/api/users/me?fields=id,login,fullName,email"
```

---

## Standard curl Headers

All REST API calls use these headers:

```bash
-H "Authorization: Bearer $YT_TOKEN" -H "Accept: application/json"
```

Always use `-s` (silent mode). Use `-G --data-urlencode` for GET requests with query parameters to ensure correct URL encoding.

---

## CLI Script (`yt.sh`)

A standalone CLI is available at the same directory as this skill for batch operations. It outputs organized markdown files to `/tmp`.

### Fetch issues (parallel, one file per issue)
```bash
./yt.sh fetch CPP-224 JUNIE-1312
# Creates /tmp/CPP-224.md and /tmp/JUNIE-1312.md
```
Each file contains: metadata table, description, issue links, attachments with URLs, VCS commits, and comments.

### Search issues (parallel, merged into one file)
```bash
./yt.sh search "project: CLion #Unresolved" "project: CLion exception"
# Creates /tmp/yt-search-<TIMESTAMP>.md
```
Fetches top 20 results per query with descriptions (truncated). The `search` keyword is optional — bare queries work too.

**When to use the CLI vs direct API calls:**
- Use `yt.sh fetch` when the user wants full issue details saved to a file, when fetching multiple issues at once, or whenever you want
- Use `yt.sh search` when you want to batch search multiple queries and read them in an organized manner
- Use direct API calls (Operations below) when you need fine-grained control over what to fetch.

---

## Workflow

### For a specific issue URL or ID:
1. Fetch issue details (Operation 1)
2. Show summary, state, assignee, priority, description
3. Proactively offer to show comments or activity history if the issue looks active

### For a search request:
1. Search issues with the user's query (Operation 2)
2. Present as a table with issue ID, summary, status, and updated date
3. Offer to drill into a specific issue

---

## API Operations

### 1. Read an Issue (Full Details)

```bash
curl -s -H "Authorization: Bearer $YT_TOKEN" -H "Accept: application/json" \
  "$YT/api/issues/${ISSUE_ID}?fields=id,idReadable,summary,description,created,updated,reporter(login,fullName),customFields(name,value(name,login,fullName,text))"
```

**Present these fields:**
- Issue ID and summary
- State, priority, assignee (extracted from `customFields` array by `name`)
- Reporter login/fullName
- Created and updated timestamps (Unix ms — convert to human-readable)
- Description (raw markdown text)

**Extracting custom fields:** The `customFields` array contains entries like `{"name": "State", "value": {"name": "Open"}}`. Filter by `name` to get State, Priority, Assignee, etc.

**For just the description (smaller payload):**
```bash
curl -s -H "Authorization: Bearer $YT_TOKEN" -H "Accept: application/json" \
  "$YT/api/issues/${ISSUE_ID}?fields=idReadable,summary,description"
```

### 2. Search Issues

```bash
curl -s -G \
  -H "Authorization: Bearer $YT_TOKEN" -H "Accept: application/json" \
  --data-urlencode "query=${QUERY}" \
  --data-urlencode "fields=idReadable,summary,updated,reporter(login),customFields(name,value(name))" \
  "$YT/api/issues"
```

Example queries:
- `project: ABC #Unresolved sort by: updated desc` — open issues in project ABC
- `for: me #Unresolved` — issues assigned to you
- `tag: {needs review}` — issues with a specific tag
- `created: 2024-01-01 .. Today` — issues created in a date range

**Pagination** (`$top` / `$skip`):
```bash
curl -s -G \
  -H "Authorization: Bearer $YT_TOKEN" -H "Accept: application/json" \
  --data-urlencode "query=${QUERY}" \
  --data-urlencode "fields=idReadable,summary,updated" \
  --data-urlencode '$top=50' \
  --data-urlencode '$skip=0' \
  "$YT/api/issues"
```

Default page size is 10. Use `$top` (max 100 per page) and `$skip` to paginate.

Present results as a table: Issue ID, Summary, State, Updated.

### 3. List Issue Comments

```bash
curl -s -G \
  -H "Authorization: Bearer $YT_TOKEN" -H "Accept: application/json" \
  --data-urlencode "fields=id,created,updated,author(login,fullName),text,pinned,deleted" \
  "$YT/api/issues/${ISSUE_ID}/comments"
```

- Filter out comments where `deleted: true`
- Show pinned comments first
- Convert `created`/`updated` timestamps from Unix ms to readable format
- Show author, timestamp, and comment text

**Read a single comment by ID:**
```bash
curl -s -H "Authorization: Bearer $YT_TOKEN" -H "Accept: application/json" \
  "$YT/api/issues/${ISSUE_ID}/comments/${COMMENT_ID}?fields=id,created,updated,author(login,fullName),text,pinned,deleted"
```

### 4. Read Issue Activity History

The activity log shows field changes, comments added, and other events:

```bash
curl -s -G \
  -H "Authorization: Bearer $YT_TOKEN" -H "Accept: application/json" \
  --data-urlencode "fields=id,timestamp,author(login,fullName),category(id),added(name,text,login),removed(name,text,login),target(id)" \
  --data-urlencode "categories=CommentsCategory,IssueCreatedCategory,CustomFieldCategory,LinkCategory,AttachmentCategory" \
  "$YT/api/issues/${ISSUE_ID}/activities"
```

**Activity categories (use as needed):**
- `CommentsCategory` — comment added/edited/deleted
- `IssueCreatedCategory` — issue creation event
- `CustomFieldCategory` — field changes (state, priority, assignee, etc.)
- `LinkCategory` — issue links added/removed
- `AttachmentCategory` — attachments added/removed
- `TagsCategory` — tags added/removed

Present as a timeline: timestamp, author, what changed (added → removed).

### 5. List VCS Commits Linked to an Issue

```bash
curl -s -G \
  -H "Authorization: Bearer $YT_TOKEN" -H "Accept: application/json" \
  --data-urlencode "fields=id,date,version,text,urls,author(login,fullName),processors(name),state" \
  "$YT/api/issues/${ISSUE_ID}/vcsChanges"
```

Present: commit hash (from `version`, truncated to 8 chars), date, author, commit message (`text`), URL links (`urls`), and processor name (e.g. git server).

**Read a single VCS change by ID:**
```bash
curl -s -H "Authorization: Bearer $YT_TOKEN" -H "Accept: application/json" \
  "$YT/api/issues/${ISSUE_ID}/vcsChanges/${CHANGE_ID}?fields=id,date,version,text,urls,author(login),processors(name),state"
```

### 6. List Issue Links (Related Issues)

```bash
curl -s -G \
  -H "Authorization: Bearer $YT_TOKEN" -H "Accept: application/json" \
  --data-urlencode "fields=id,direction,linkType(name,sourceToTarget,targetToSource),issues(idReadable,summary)" \
  "$YT/api/issues/${ISSUE_ID}/links"
```

Present grouped by link type (e.g. "duplicates", "depends on", "subtask of"). Show linked issue IDs and summaries.

### 7. Count Issues Matching a Query

> **Note:** This operation requires POST despite being read-only — it is a query endpoint, not a mutation.

```bash
curl -s -X POST \
  -H "Authorization: Bearer $YT_TOKEN" \
  -H "Accept: application/json" \
  -H "Content-Type: application/json" \
  -d "{\"query\":\"${QUERY}\"}" \
  "$YT/api/issuesGetter/count?fields=count"
```

Returns `{"count": N}`. The count may be approximate for very large result sets (YouTrack may return `-1` until the count is computed — retry once if that happens).

### 8. Get Issue Attachments

```bash
curl -s -G \
  -H "Authorization: Bearer $YT_TOKEN" -H "Accept: application/json" \
  --data-urlencode "fields=id,name,size,mimeType,created,author(login),url" \
  "$YT/api/issues/${ISSUE_ID}/attachments"
```

Present: filename, size, MIME type, author, created date, and direct URL. For images, note the URL so the user can open it in a browser.

---

## Formatting Guidelines

- **Never dump raw JSON.** Always extract relevant fields and present in readable format.
- Use **markdown tables** for search results and comment lists.
- Use **bullet lists** for issue details and activity entries.
- Convert Unix millisecond timestamps to human-readable format (e.g. `2024-01-15 14:32`).
- Truncate commit SHAs to 8 characters.
- For long descriptions, show the first ~20 lines and offer to show more.
- When showing custom fields, only show fields that have non-null values.

---

## Pagination

YouTrack defaults to 10 items per page for issues. To handle large result sets:

- Use `$top=N` (max 100) and `$skip=M` to paginate issue search results
- For comments and activities, all items are returned by default (no pagination needed for typical issues)
- If the response array length equals `$top`, there are likely more items — fetch the next page

---

## Error Handling

| HTTP Status | Meaning | Action |
|-------------|---------|--------|
| 401 | Invalid or expired token | Tell user to check `YT_TOKEN` — permanent tokens start with `perm:` |
| 403 | Insufficient permissions | The issue or project may not be accessible with this token |
| 404 | Issue/resource not found | Verify the issue ID and that `YT` base URL is correct |
| 400 | Bad request | Check query syntax or field names |
| Connection error | Server unreachable | Check if the YouTrack instance URL is correct and accessible |

**Common mistake:** For `*.myjetbrains.com` hosted instances, the API path is `https://org.myjetbrains.com/youtrack/api/...` — the `/youtrack` prefix is part of the base URL.
