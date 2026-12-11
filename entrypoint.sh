#!/bin/sh
# Runs inside the container. Requires BW_CLIENTID, BW_CLIENTSECRET, BW_PASSWORD.
# Optional: BW_ORG_ID and BW_COLLECTION_ID to keep items in an organization.
set -eu

die() { echo "Error: $*" >&2; exit 1; }

# "bw unlock" sometimes returns an empty session after several API-key logins in
# a row (rate limiting), so retry with a growing pause.
bw_auth() {
  : "${BW_CLIENTID:?}" "${BW_CLIENTSECRET:?}" "${BW_PASSWORD:?}"
  for attempt in 1 2 3 4; do
    bw logout >/dev/null 2>&1 || true
    bw login --apikey >/dev/null 2>&1 || true
    BW_SESSION=$(bw unlock --passwordenv BW_PASSWORD --raw 2>/dev/null || true)
    if [ -n "$BW_SESSION" ]; then
      export BW_SESSION
      bw sync >/dev/null
      return 0
    fi
    [ "$attempt" -lt 4 ] && sleep $((attempt * ${BW_RETRY_SECONDS:-15}))
  done
  die "could not unlock the vault after 4 attempts"
}

# Prints the id of the item with this exact name, or nothing.
find_item() {
  ids=$(bw list items --search "$1" | jq -r --arg name "$1" --arg org "${BW_ORG_ID:-}" \
    '.[] | select(.name == $name and (.organizationId // "") == $org) | .id')
  [ "$(echo "$ids" | grep -c .)" -le 1 ] || die "more than one item is called \"$1\""
  echo "$ids"
}

create_item() {
  bw get template item |
    jq --arg name "$1" --arg org "${BW_ORG_ID:-}" --arg collection "${BW_COLLECTION_ID:-}" \
      '.name = $name | .type = 2 | .secureNote = {type: 0}
       | if $org != "" then .organizationId = $org | .collectionIds = [$collection] else . end' |
    bw encode | bw create item | jq -r '.id'
}

attachment_ids() {
  bw get item "$1" | jq -r --arg file "$2" '.attachments // [] | .[] | select(.fileName == $file) | .id'
}

require_item() {
  item=$(find_item "$1")
  [ -n "$item" ] || die "item \"$1\" not found"
  echo "$item"
}

download() { # item_id file_name output_dir
  bw get attachment "$2" --itemid "$1" --output "$3/" >/dev/null
  chmod 600 "$3/$2"
  echo "Downloaded: $2"
}

cmd_get() { # environment item_name
  bw_auth
  item=$(require_item "$2")
  found=0
  for file in ".env" ".env.$1"; do
    if [ -n "$(attachment_ids "$item" "$file")" ]; then
      download "$item" "$file" .
      found=1
    else
      echo "Not in the vault: $file (skipped)"
    fi
  done
  [ "$found" -eq 1 ] || die "nothing to download"
}

cmd_get_all() { # item_name output_dir
  bw_auth
  item=$(require_item "$1")
  bw get item "$item" | jq -r '.attachments // [] | .[] | .fileName | select(startswith(".env"))' |
    while read -r file; do download "$item" "$file" "$2"; done
}

cmd_push() { # environment item_name
  [ -f .env ] || [ -f ".env.$1" ] || die "no .env or .env.$1 here"
  bw_auth
  item=$(find_item "$2")
  if [ -z "$item" ]; then
    item=$(create_item "$2")
    [ -n "$item" ] || die "could not create item \"$2\""
    echo "Created item: $2"
  fi
  for file in ".env" ".env.$1"; do
    [ -f "$file" ] || continue
    old=$(attachment_ids "$item" "$file")
    # Upload first, delete afterwards: if the upload fails, the old copy survives.
    bw create attachment --file "$file" --itemid "$item" >/dev/null || die "upload of $file failed"
    for id in $old; do bw delete attachment "$id" --itemid "$item" >/dev/null; done
    echo "Pushed: $file"
  done
}

command=${1:-help}
[ $# -gt 0 ] && shift
case "$command" in
  get) cmd_get "$@" ;;
  get_all) cmd_get_all "$@" ;;
  push) cmd_push "$@" ;;
  *) echo "Commands: get <env> <item> | get_all <item> <dir> | push <env> <item>" ;;
esac
