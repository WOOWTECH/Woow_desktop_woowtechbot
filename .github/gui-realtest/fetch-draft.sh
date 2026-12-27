#!/usr/bin/env bash
# Download some assets of the DRAFT release TAG of this repository, byte for byte as they would be published. Read only:
# it lists the releases and fetches asset bytes; it changes nothing about the release. A draft is not visible on the
# /releases/tags/ endpoint, so the release is found in the list, and it must still be a draft (this checks the files
# before anyone publishes them).
# Usage: fetch-draft.sh TAG DEST_DIR INFO_JSON NAME...   (GH_TOKEN and GITHUB_REPOSITORY come from the workflow)
set -euo pipefail
tag=$1 dest=$2 info=$3; shift 3
mkdir -p "$dest" "$(dirname "$info")"
gh api --paginate "repos/$GITHUB_REPOSITORY/releases?per_page=100" \
  --jq ".[] | select(.tag_name == \"$tag\") | {id, draft, prerelease, name, html_url, target_commitish, assets: [.assets[] | {id, name, size}]}" > "$info.jsonl"
python3 -I - "$info.jsonl" "$info" <<'PY'
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
if len(rows) != 1:
    sys.exit(f"expected one release for the tag, found {len(rows)}")
r = rows[0]
if r["draft"] is not True:
    sys.exit("the release is no longer a draft: this check is for the draft's files")
json.dump(r, open(sys.argv[2], "w"), indent=1)
print(f"draft release {r['name']} id={r['id']} assets={len(r['assets'])}")
PY
for name in "$@"; do
  read -r id size < <(python3 -I -c 'import json,sys; a=[x for x in json.load(open(sys.argv[1]))["assets"] if x["name"]==sys.argv[2]]; print(a[0]["id"], a[0]["size"]) if len(a)==1 else sys.exit("no asset "+sys.argv[2])' "$info" "$name")
  gh api -H "Accept: application/octet-stream" "repos/$GITHUB_REPOSITORY/releases/assets/$id" > "$dest/$name"
  got=$(wc -c < "$dest/$name" | tr -d ' ')
  [[ "$got" == "$size" ]] || { echo "$name: downloaded $got bytes, the release lists $size" >&2; exit 1; }
  echo "$name $size bytes"
done
