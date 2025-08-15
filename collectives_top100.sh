#!/usr/bin/env bash
set -euo pipefail

# ====== CONFIG ======
# GitHub repos to include (owner/repo)
REPOS=(
  "NVIDIA/nccl"
  "NVIDIA/nccl-tests"
  "ROCm/rccl"
  "ROCm/rccl-tests"
  "aws/aws-ofi-nccl"
  "ROCm/aws-ofi-rccl"
  "oneapi-src/oneCCL"
)

# Stack Overflow tags to include
SO_TAGS=("nccl" "rccl" "oneccl")

# Output files
GITHUB_OUT="top100_collectives_github.csv"
SO_OUT="top_stackoverflow_answerers.csv"

# ====== Helpers ======
gh_api() {
  local url="$1"
  if [[ -n "${GITHUB_TOKEN:-}" ]]; then
    curl -sSfL -H "Authorization: Bearer $GITHUB_TOKEN" -H "Accept: application/vnd.github+json" "$url"
  else
    curl -sSfL -H "Accept: application/vnd.github+json" "$url"
  fi
}

# ====== Fetch & aggregate GitHub contributors ======
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

echo "github_login,contributions,total_contributions,profile_url,repos_counted" > "$GITHUB_OUT"

# Accumulate all contributors across repos
# Using associative arrays requires bash 4+.
declare -A COUNT BYREPO

for repo in "${REPOS[@]}"; do
  echo "Fetching contributors for $repo..."
  page=1
  while : ; do
    url="https://api.github.com/repos/$repo/contributors?per_page=100&page=$page"
    data="$(gh_api "$url" || true)"
    # Stop if empty page
    [[ -z "$data" || "$data" == "[]" ]] && break
    # Extract login & contributions from JSON
    # jq is recommended; fallback simple parsing if jq unavailable.
    if command -v jq >/dev/null 2>&1; then
      while IFS= read -r row; do
        login="$(jq -r '.login' <<<"$row")"
        contrib="$(jq -r '.contributions' <<<"$row")"
        [[ "$login" == "null" || -z "$login" ]] && continue
        COUNT["$login"]=$(( ${COUNT["$login"]:-0} + contrib ))
        BYREPO["$login"]=$(( ${BYREPO["$login"]:-0} + 1 ))
      done < <(jq -c '.[] | {login, contributions}' <<<"$data")
    else
      # Minimal fallback without jq (less robust):
      logins=( $(grep -o '"login":"[^"]\+"' <<<"$data" | sed 's/"login":"//;s/"$//') )
      contribs=( $(grep -o '"contributions":[0-9]\+' <<<"$data" | sed 's/"contributions"://') )
      for i in "${!logins[@]}"; do
        login="${logins[$i]}"
        contrib="${contribs[$i]:-0}"
        COUNT["$login"]=$(( ${COUNT["$login"]:-0} + contrib ))
        BYREPO["$login"]=$(( ${BYREPO["$login"]:-0} + 1 ))
      done
    fi
    ((page++))
  done
done

# Turn into CSV sorted by total_contributions desc, take top 100
{
  for login in "${!COUNT[@]}"; do
    total="${COUNT[$login]}"
    repos="${BYREPO[$login]}"
    echo "$login,-,-,$(printf 'https://github.com/%s' "$login"),$repos,$total"
  done | awk -F, '{print $1","$6","$6","$4","$5}' \
     | sort -t, -k2,2nr \
     | awk -F, 'BEGIN{OFS=","} {print $1,$2,$3,$4,$5}' \
     | head -100
} >> "$GITHUB_OUT"

echo "Wrote GitHub Top 100 => $GITHUB_OUT"

# ====== Fetch Stack Overflow top answerers for each tag ======
# Requires Stack Exchange API (no key needed for light usage).
echo "tag,display_name,user_link,answer_count,score" > "$SO_OUT"
for tag in "${SO_TAGS[@]}"; do
  echo "Fetching Stack Overflow top answerers for tag [$tag]..."
  # 'top-answerers' endpoint (all-time): /tags/{tag}/top-answerers/all_time
  curl -sSfL "https://api.stackexchange.com/2.3/tags/${tag}/top-answerers/all_time?site=stackoverflow&pagesize=100" \
   | jq -r --arg TAG "$tag" '
      .items[] | [
        $TAG,
        .user.display_name,
        .user.link,
        .post_count,
        .score
      ] | @csv' >> "$SO_OUT"
done

echo "Wrote Stack Overflow tag top answerers => $SO_OUT"

echo
echo "Done. Open:"
echo "  $(pwd)/$GITHUB_OUT"
echo "  $(pwd)/$SO_OUT"
