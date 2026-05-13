#!/bin/zsh
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  ./shapr3d-download-glb.sh SHAPR3D_LINK [output.glb]

Example:
  ./shapr3d-download-glb.sh 'https://app.shapr3d.com/p/.../v/VIEW_LINK_ID?...'
EOF
}

die() {
  echo "error: $*" >&2
  exit 1
}

is_macos() {
  [[ "$(uname -s)" == "Darwin" ]]
}

have_cmd() {
  command -v "$1" >/dev/null 2>&1
}

install_homebrew_if_needed() {
  have_cmd brew && return 0
  is_macos || die "automatic dependency installation is supported only on macOS"

  echo "Homebrew is missing. Installing Homebrew..."
  NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"

  if [[ -x /opt/homebrew/bin/brew ]]; then
    eval "$(/opt/homebrew/bin/brew shellenv)"
  elif [[ -x /usr/local/bin/brew ]]; then
    eval "$(/usr/local/bin/brew shellenv)"
  fi

  have_cmd brew || die "Homebrew installation finished, but brew is still not in PATH"
}

brew_install_if_missing() {
  local cmd="$1"
  local formula="$2"
  have_cmd "$cmd" && return 0

  install_homebrew_if_needed
  echo "Installing missing dependency: $cmd ($formula)..."
  brew install "$formula"
  have_cmd "$cmd" || die "installed $formula, but command is still missing: $cmd"
}

ensure_dependencies() {
  local missing=()
  local cmd

  for cmd in curl sed mktemp dd head tr mv cat uname; do
    have_cmd "$cmd" || missing+=("$cmd")
  done

  if (( ${#missing[@]} > 0 )); then
    is_macos || die "missing required commands: ${missing[*]}"

    for cmd in "${missing[@]}"; do
      case "$cmd" in
        curl) brew_install_if_missing curl curl ;;
        *)
          die "missing required macOS system command: $cmd"
          ;;
      esac
    done
  fi
}

uuid_v4() {
  if have_cmd uuidgen; then
    uuidgen | tr '[:upper:]' '[:lower:]'
    return 0
  fi

  if have_cmd openssl; then
    local hex
    local variant
    hex="$(openssl rand -hex 16)"
    variant="$(printf '%x' "$(( (0x${hex[17,17]} & 3) | 8 ))")"
    printf '%s-%s-4%s-%s%s-%s\n' \
      "${hex[1,8]}" \
      "${hex[9,12]}" \
      "${hex[14,16]}" \
      "$variant" \
      "${hex[18,20]}" \
      "${hex[21,32]}"
    return 0
  fi

  if is_macos; then
    brew_install_if_missing openssl openssl@3
    uuid_v4
    return 0
  fi

  die "missing uuidgen or openssl for UUID generation"
}

extract_view_link_id() {
  local url="$1"
  local path="${url%%\?*}"
  path="${path%%#*}"

  if [[ "$path" == */v/* ]]; then
    local id="${path#*/v/}"
    id="${id%%/*}"
    [[ -n "$id" ]] && printf '%s\n' "$id" && return 0
  fi

  die "could not find /v/<viewLinkId> in the provided URL"
}

json_string_value() {
  local key="$1"
  local file="$2"
  sed -nE 's/.*"'$key'":"([^"]*)".*/\1/p' "$file" | head -n 1
}

json_number_value() {
  local key="$1"
  local file="$2"
  sed -nE 's/.*"'$key'":([0-9]+).*/\1/p' "$file" | head -n 1
}

extract_model_url() {
  local file="$1"
  sed -nE 's/.*"modelFileDownload":\{"method":"GET","url":"([^"]*)".*/\1/p' "$file" \
    | head -n 1 \
    | sed 's/\\u0026/\&/g; s#\\/#/#g'
}

ensure_dependencies

[[ $# -ge 1 && $# -le 2 ]] || { usage >&2; exit 2; }

input_url="$1"
view_link_id="$(extract_view_link_id "$input_url")"
tracking_id="$(uuid_v4)"
browser_fp_id="$(uuid_v4)"

tmp_json="$(mktemp -t shapr3d-web-export.XXXXXX.json)"
tmp_glb="$(mktemp -t shapr3d-model.XXXXXX.glb)"
trap 'rm -f "$tmp_json" "$tmp_glb"' EXIT

api_url="https://sync.api.shapr3d.com/web/web-exports?v=${view_link_id}"
browser_user_agent="Mozilla/5.0 (Macintosh; Intel Mac OS X 14_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Safari/605.1.15"
browser_referer="https://app.shapr3d.com/"

http_code="$(
  curl -sS -o "$tmp_json" -w '%{http_code}' -X POST \
    -A "$browser_user_agent" \
    -H 'Accept: application/json, text/plain, */*' \
    -H 'Accept-Language: en-US,en;q=0.9,pl;q=0.8' \
    -H 'Content-Type: application/json' \
    -H 'Origin: https://app.shapr3d.com' \
    -H "Referer: ${browser_referer}" \
    -H 'x-shapr-app-version: 2026.1.0' \
    -H "x-shapr-user-tracking-id: ${tracking_id}" \
    -H "X-Shapr-Browser-FP-Id: ${browser_fp_id}" \
    --data '{}' \
    "$api_url"
)"

[[ "$http_code" == "200" ]] || {
  echo "Shapr3D API returned HTTP $http_code" >&2
  cat "$tmp_json" >&2
  echo >&2
  exit 1
}

model_url="$(extract_model_url "$tmp_json")"
[[ -n "$model_url" ]] || die "could not find modelFileDownload.url in API response"

project_id="$(json_string_value projectId "$tmp_json")"
revision_id="$(json_number_value revisionId "$tmp_json")"

if [[ $# -eq 2 ]]; then
  output="$2"
else
  [[ -n "$project_id" ]] || project_id="unknown-project"
  [[ -n "$revision_id" ]] || revision_id="unknown-revision"
  output="shapr3d_${project_id}_rev${revision_id}.glb"
fi

curl -sS -L -o "$tmp_glb" \
  -A "$browser_user_agent" \
  -H 'Accept: model/gltf-binary,application/octet-stream,*/*' \
  -H 'Accept-Language: en-US,en;q=0.9,pl;q=0.8' \
  -H "Referer: ${browser_referer}" \
  "$model_url"

magic="$(LC_ALL=C dd if="$tmp_glb" bs=4 count=1 2>/dev/null)"
[[ "$magic" == "glTF" ]] || {
  echo "Downloaded file is not a GLB. First bytes/response:" >&2
  LC_ALL=C head -c 300 "$tmp_glb" >&2 || true
  echo >&2
  exit 1
}

mv "$tmp_glb" "$output"
trap 'rm -f "$tmp_json"' EXIT

echo "Saved: $output"
