# Source this file from bash or zsh. Needs Docker and, in the environment:
#   BW_CLIENTID, BW_CLIENTSECRET, BW_PASSWORD
# Optional: BW_ORG_ID, BW_COLLECTION_ID

BW_SECRETS_IMAGE="${BW_SECRETS_IMAGE:-bw-secrets}"
BW_SECRETS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"

bw_build() {
  docker build -t "$BW_SECRETS_IMAGE" "$BW_SECRETS_DIR"
}

# Variables are passed by name only ("-e BW_PASSWORD"), so their values never
# show up in the host's process list.
_bw_run() {
  docker image inspect "$BW_SECRETS_IMAGE" >/dev/null 2>&1 || bw_build || return 1
  docker run --rm --user "$(id -u):$(id -g)" \
    -e BW_CLIENTID -e BW_CLIENTSECRET -e BW_PASSWORD \
    -e BW_ORG_ID -e BW_COLLECTION_ID \
    -v "$PWD:/work" \
    "$BW_SECRETS_IMAGE" "$@"
}

# bw_get_secrets [environment] [item]: downloads .env and .env.<environment>
bw_get_secrets() {
  _bw_run get "${1:-development}" "${2:-$(basename "$PWD")}"
}

# bw_get_all_secrets <item> [dir]: downloads every .env* attachment
bw_get_all_secrets() {
  [ -n "${1:-}" ] || { echo "Usage: bw_get_all_secrets <item> [dir]" >&2; return 1; }
  local out="${2:-$HOME/envs/$1}"
  mkdir -p "$out" && chmod 700 "$out" && (cd "$out" && _bw_run get_all "$1" .)
}

# bw_push_secrets [environment] [item]: uploads .env and .env.<environment>.
# If you define bw_after_push(), it is called with the same two values: use it
# to drop whatever cache your deploy keeps.
bw_push_secrets() {
  local environment="${1:-development}" item="${2:-$(basename "$PWD")}"
  _bw_run push "$environment" "$item" || return $?
  if command -v bw_after_push >/dev/null 2>&1; then
    bw_after_push "$environment" "$item"
  fi
}

# bw_verify_secrets <item> <environment> <container-filter> [ssh-target]
# Compares what a running container really has against the vault. Only key names
# are printed. Values are compared by SHA-256, and the container's values never
# leave their host. Returns 1 if anything differs.
bw_verify_secrets() {
  [ $# -ge 3 ] || { echo "Usage: bw_verify_secrets <item> <env> <container-filter> [ssh-target]" >&2; return 1; }
  local item="$1" environment="$2" filter="$3" target="${4:-}"
  local tmp name file key value local_hash remote_hash same=0 differs=0 missing=0
  tmp="$(mktemp -d)" || return 1
  file="$tmp/.env.$environment"

  (cd "$tmp" && _bw_run get "$environment" "$item") >/dev/null
  [ -s "$file" ] || { echo "Could not download .env.$environment of $item" >&2; rm -rf "$tmp"; return 1; }

  name="$(_bw_on "$target" "docker ps --filter name=$filter --format '{{.Names}}' | head -n 1")"
  [ -n "$name" ] || { echo "No running container matches $filter" >&2; rm -rf "$tmp"; return 1; }
  echo "Vault vs container $name:"

  while IFS='=' read -r key value || [ -n "$key" ]; do
    # Only valid variable names: the key ends up in a remote command.
    printf '%s' "$key" | grep -qE '^[A-Za-z_][A-Za-z0-9_]*$' || continue
    value="${value%$'\r'}"
    # Compose strips one pair of surrounding quotes; do the same.
    case "$value" in
      \"*\") value="${value#\"}"; value="${value%\"}" ;;
      \'*\') value="${value#\'}"; value="${value%\'}" ;;
    esac
    local_hash="$(printf '%s' "$value" | sha256sum | cut -d' ' -f1)"
    remote_hash="$(_bw_on "$target" "docker exec $name sh -c 'printenv $key >/dev/null && printf %s \"\$$key\" | sha256sum'" | cut -d' ' -f1)"
    if [ -z "$remote_hash" ]; then
      echo "  not set  $key"; missing=$((missing + 1))
    elif [ "$local_hash" = "$remote_hash" ]; then
      echo "  ok       $key"; same=$((same + 1))
    else
      echo "  DIFFERS  $key"; differs=$((differs + 1))
    fi
  done < "$file"
  rm -rf "$tmp"

  echo "$same match, $differs differ, $missing not set in the container"
  [ $((same + differs)) -gt 0 ] && [ "$differs" -eq 0 ]
}

_bw_on() { # ssh-target-or-empty command
  if [ -n "$1" ]; then
    ssh -n -o BatchMode=yes -o ConnectTimeout=6 "$1" "$2"
  else
    sh -c "$2" </dev/null
  fi
}
