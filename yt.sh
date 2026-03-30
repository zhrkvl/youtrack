#!/usr/bin/env bash
set -uo pipefail

# ---------------------------------------------------------------------------
# YouTrack CLI — fetch issue details or search issues into markdown files
# Usage:
#   ./yt.sh fetch ISSUE-1 [ISSUE-2 ...]
#   ./yt.sh search "query1" ["query2" ...]
#   ./yt.sh "query1" ["query2" ...]          # search is the default
# ---------------------------------------------------------------------------

# --- Environment validation ------------------------------------------------

if [[ -z "${YT_TOKEN:-}" ]]; then
  echo "Error: YT_TOKEN is not set." >&2
  echo "  export YT_TOKEN=perm:<your-token>" >&2
  echo "  Generate at: https://<host>/profile.html?tab=account-security" >&2
  exit 1
fi
if [[ -z "${YT:-}" ]]; then
  echo "Error: YT is not set." >&2
  echo "  export YT=https://youtrack.example.com" >&2
  exit 1
fi

# Strip trailing slash from YT
YT="${YT%/}"

# --- Helpers ---------------------------------------------------------------

yt_get() {
  local url="$1"
  shift
  local response http_code body

  response=$(curl -s -w "\n%{http_code}" \
    -H "Authorization: Bearer $YT_TOKEN" \
    -H "Accept: application/json" \
    "$@" "$url")

  http_code=$(echo "$response" | tail -1)
  body=$(echo "$response" | sed '$d')

  if [[ "$http_code" -ge 400 ]]; then
    echo "Error: HTTP $http_code from $url" >&2
    case "$http_code" in
      401) echo "  Invalid or expired token. Check YT_TOKEN." >&2 ;;
      403) echo "  Insufficient permissions." >&2 ;;
      404) echo "  Resource not found. Verify issue ID and YT URL." >&2 ;;
      400) echo "  Bad request. Check query syntax." >&2 ;;
    esac
    return 1
  fi
  printf '%s' "$body"
}

# --- fetch -----------------------------------------------------------------

fetch_issue() {
  local id="$1"
  local outfile="/tmp/${id}.md"

  echo "  Fetching $id ..."

  local issue_json comments_json vcs_json links_json attachments_json

  issue_json=$(yt_get "$YT/api/issues/${id}" \
    -G --data-urlencode "fields=id,idReadable,summary,description,created,updated,reporter(login,fullName),customFields(name,value(name,login,fullName,text))") \
    || { echo "  FAILED: $id" >&2; return 1; }

  comments_json=$(yt_get "$YT/api/issues/${id}/comments" \
    -G --data-urlencode "fields=id,created,updated,author(login,fullName),text,pinned,deleted") \
    || comments_json="[]"

  vcs_json=$(yt_get "$YT/api/issues/${id}/vcsChanges" \
    -G --data-urlencode "fields=id,date,version,text,urls,author(login,fullName),processors(name),state") \
    || vcs_json="[]"

  links_json=$(yt_get "$YT/api/issues/${id}/links" \
    -G --data-urlencode "fields=id,direction,linkType(name,sourceToTarget,targetToSource),issues(idReadable,summary)") \
    || links_json="[]"

  attachments_json=$(yt_get "$YT/api/issues/${id}/attachments" \
    -G --data-urlencode "fields=id,name,size,mimeType,created,author(login),url") \
    || attachments_json="[]"

  # Assemble markdown
  {
    # Header
    local summary
    summary=$(printf '%s' "$issue_json" | jq -r '.summary // "No summary"')
    echo "# ${id}: ${summary}"
    echo ""
    echo "[Open in YouTrack](${YT}/issue/${id})"
    echo ""

    # Metadata table
    echo "## Metadata"
    echo ""
    printf '%s' "$issue_json" | jq -r --arg yt "$YT" '
      def cf(name): .customFields[] | select(.name == name) | .value;
      def cf_name(name):
        (try (cf(name) |
          if type == "array" then [.[].name] | join(", ")
          elif type == "object" then .name
          else tostring end
        ) catch null) // "—";
      def cf_user(name):
        (try (cf(name) |
          if type == "array" then [.[] | (.fullName // .login // .name)] | join(", ")
          elif type == "object" then (.fullName // .login // .name)
          else tostring end
        ) catch null) // "—";
      def ts: if . == null or . == 0 then "—" else (. / 1000 | floor | strftime("%Y-%m-%d %H:%M UTC")) end;
      "| Field | Value |",
      "|-------|-------|",
      "| **State** | \(cf_name("State")) |",
      "| **Priority** | \(cf_name("Priority")) |",
      "| **Type** | \(cf_name("Type")) |",
      "| **Assignee** | \(cf_user("Assignee")) |",
      "| **Reporter** | \(.reporter.fullName // .reporter.login // "—") |",
      "| **Created** | \(.created | ts) |",
      "| **Updated** | \(.updated | ts) |"
    '
    echo ""

    # Other custom fields (non-null, beyond standard ones)
    printf '%s' "$issue_json" | jq -r '
      [.customFields[] |
        select(.name != "State" and .name != "Priority" and .name != "Type" and .name != "Assignee") |
        select(.value != null) |
        {name: .name, val: (
          if (.value | type) == "array" then
            [.value[] | (.name // .text // .fullName // .login // tostring)] | join(", ")
          elif (.value | type) == "object" then
            (.value.name // .value.text // .value.fullName // .value.login // (.value | tostring))
          else
            (.value | tostring)
          end
        )} | select(.val != "" and .val != "null" and .val != "{}")
      ] | if length > 0 then
        "### Other Fields\n",
        (.[] | "- **\(.name)**: \(.val)"),
        ""
      else empty end
    '

    # Description
    echo "## Description"
    echo ""
    printf '%s' "$issue_json" | jq -r '.description // "*No description provided.*"'
    echo ""

    # Issue Links
    printf '%s' "$links_json" | jq -r '
      [.[] | select((.issues // []) | length > 0)] |
      if length > 0 then
        "\n## Issue Links\n",
        (.[] |
          .direction as $dir |
          .linkType as $lt |
          .issues[] |
          if $dir == "OUTWARD" or $dir == "BOTH" then
            "- \($lt.sourceToTarget // $lt.name): **\(.idReadable)** — \(.summary)"
          else
            "- \($lt.targetToSource // $lt.name): **\(.idReadable)** — \(.summary)"
          end
        ),
        ""
      else empty end
    '

    # Attachments
    printf '%s' "$attachments_json" | jq -r --arg yt "$YT" '
      if length > 0 then
        "\n## Attachments\n",
        (.[] |
          .url as $raw_url |
          (if ($raw_url // "" | startswith("http")) then $raw_url else ($yt + $raw_url) end) as $url |
          "- **\(.name // "unnamed")** (\(.mimeType // "unknown"), \(
            (.size // 0) |
            if . > 1048576 then "\(. / 1048576 * 10 | floor / 10)MB"
            elif . > 1024 then "\(. / 1024 | floor)KB"
            else "\(.)B" end
          )) — \(.author.login // "unknown"), \((.created // 0) / 1000 | floor | strftime("%Y-%m-%d %H:%M UTC"))  \n  \($url)"
        ),
        ""
      else empty end
    '

    # VCS Changes
    printf '%s' "$vcs_json" | jq -r '
      if length > 0 then
        "\n## VCS Changes\n",
        (sort_by(-.date) | .[] |
          "- `\(.version // "?" | .[0:8])` \(.author.fullName // .author.login // "unknown") — \((.date // 0) / 1000 | floor | strftime("%Y-%m-%d %H:%M UTC"))  \n  \(.text // "No message" | split("\n") | .[0])\(
            (.urls // []) | if length > 0 then "\n  " + (join("  \n  ")) else "" end
          )"
        ),
        ""
      else empty end
    '

    # Comments
    printf '%s' "$comments_json" | jq -r '
      [.[] | select(.deleted != true)] |
      if length > 0 then
        "\n## Comments (\(length))\n",
        (.[] |
          "### \(.author.fullName // .author.login // "unknown") — \((.created // 0) / 1000 | floor | strftime("%Y-%m-%d %H:%M UTC"))\(if .pinned == true then " [PINNED]" else "" end)\n\n\(.text // "*empty*")\n\n---\n"
        )
      else
        "\n## Comments\n\n*No comments.*\n"
      end
    '

  } > "$outfile"

  echo "  Saved: $outfile"
}

cmd_fetch() {
  if [[ $# -eq 0 ]]; then
    echo "Usage: yt.sh fetch ISSUE-1 [ISSUE-2 ...]" >&2
    exit 1
  fi

  echo "Fetching $# issue(s) ..."
  echo ""

  local pids=()
  for id in "$@"; do
    fetch_issue "$id" &
    pids+=($!)
  done

  local failed=0
  for pid in "${pids[@]}"; do
    wait "$pid" || ((failed++))
  done

  echo ""
  if [[ $failed -gt 0 ]]; then
    echo "Done. $failed issue(s) failed." >&2
  else
    echo "Done."
  fi
}

# --- search ----------------------------------------------------------------

search_query() {
  local query="$1"
  local tmpfile="$2"

  local response http_code body
  response=$(curl -s -w "\n%{http_code}" \
    -H "Authorization: Bearer $YT_TOKEN" \
    -H "Accept: application/json" \
    -G \
    --data-urlencode "query=${query}" \
    --data-urlencode "fields=idReadable,summary,description,updated,reporter(login),customFields(name,value(name))" \
    --data-urlencode '$top=20' \
    "$YT/api/issues")

  http_code=$(echo "$response" | tail -1)
  body=$(echo "$response" | sed '$d')

  if [[ "$http_code" -ge 400 ]]; then
    echo "  Search FAILED (HTTP $http_code): $query" >&2
    {
      echo "## Query: \`${query}\`"
      echo ""
      echo "*Error: HTTP ${http_code}*"
      echo ""
    } > "$tmpfile"
    return 1
  fi

  local count
  count=$(printf '%s' "$body" | jq 'length')

  {
    echo "## Query: \`${query}\`"
    echo ""
    echo "Found **${count}** issue(s)."
    echo ""
    printf '%s' "$body" | jq -r --arg yt "$YT" '
      if length == 0 then
        "*No results.*\n"
      else
        (.[] |
          def cf_name(name): [.customFields[]? | select(.name == name) | .value.name // "—"] | first // "—";
          "### [\(.idReadable)](\($yt)/issue/\(.idReadable)) \(.summary // "No summary")\n",
          "**State**: \(cf_name("State")) | **Priority**: \(cf_name("Priority")) | **Updated**: \((.updated // 0) / 1000 | floor | strftime("%Y-%m-%d %H:%M UTC"))\n",
          (.description // "" | if length > 500 then .[0:500] + "\n\n*(truncated)*" elif length > 0 then . else "*No description.*" end),
          "\n---\n"
        )
      end
    '
  } > "$tmpfile"

  echo "  Query done: \"${query}\" ($count results)"
}

cmd_search() {
  if [[ $# -eq 0 ]]; then
    echo "Usage: yt.sh search \"query1\" [\"query2\" ...]" >&2
    exit 1
  fi

  local timestamp
  timestamp=$(date +%s)
  local outfile="/tmp/yt-search-${timestamp}.md"

  echo "Running $# search(es) ..."
  echo ""

  local pids=()
  local tmpfiles=()

  local i=1
  for query in "$@"; do
    local tmpfile="/tmp/.yt-search-part-${timestamp}-${i}.tmp"
    tmpfiles+=("$tmpfile")
    search_query "$query" "$tmpfile" &
    pids+=($!)
    ((i++))
  done

  for pid in "${pids[@]}"; do
    wait "$pid" || true
  done

  # Merge
  {
    echo "# YouTrack Search Results"
    echo ""
    echo "_Generated: $(date -u '+%Y-%m-%d %H:%M UTC')_"
    echo ""
    for tmpfile in "${tmpfiles[@]}"; do
      if [[ -f "$tmpfile" ]]; then
        cat "$tmpfile"
        echo ""
      fi
    done
  } > "$outfile"

  # Cleanup
  for tmpfile in "${tmpfiles[@]}"; do
    rm -f "$tmpfile"
  done

  echo ""
  echo "Results saved: $outfile"
}

# --- Main dispatch ---------------------------------------------------------

case "${1:-}" in
  fetch)
    shift
    cmd_fetch "$@"
    ;;
  search)
    shift
    cmd_search "$@"
    ;;
  -h|--help|"")
    echo "Usage: yt.sh <command> [args...]" >&2
    echo "" >&2
    echo "Commands:" >&2
    echo "  fetch  ISSUE-1 [ISSUE-2 ...]    Fetch full issue details to /tmp/ISSUE-ID.md" >&2
    echo "  search \"query1\" [\"query2\" ...]   Search issues, save to /tmp/yt-search-TIMESTAMP.md" >&2
    exit 1
    ;;
  *)
    # Default: treat all args as search queries
    cmd_search "$@"
    ;;
esac
