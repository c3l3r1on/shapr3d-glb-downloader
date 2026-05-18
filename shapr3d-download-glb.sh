#!/bin/zsh
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  ./shapr3d-download-glb.sh [--glb] [-o output.glb] SHAPR3D_LINK
  ./shapr3d-download-glb.sh --stl [-o output.stl] SHAPR3D_LINK
  ./shapr3d-download-glb.sh --shapr [-o output.shapr] [--token TOKEN] SHAPR3D_LINK

Examples:
  ./shapr3d-download-glb.sh 'https://app.shapr3d.com/p/.../v/VIEW_LINK_ID?...'
  ./shapr3d-download-glb.sh -o model.glb 'https://app.shapr3d.com/p/.../v/VIEW_LINK_ID?...'
  ./shapr3d-download-glb.sh --stl -o model.stl 'https://app.shapr3d.com/p/.../v/VIEW_LINK_ID?...'
  SHAPR3D_BEARER_TOKEN='...' ./shapr3d-download-glb.sh --shapr -o UntitledProject.shapr 'https://app.shapr3d.com/p/PROJECT_ID/v/VIEW_LINK_ID?...'

Notes:
  --glb downloads the public Webviewer mesh export.
  --stl downloads the public Webviewer mesh export and converts it to STL with assimp.
  --shapr downloads the native .shapr project via /web/projects/{projectId}.
          It requires an authenticated Bearer token from the Shapr3D web app/HAR.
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

  for cmd in curl sed mktemp dd head tr mv cat uname file grep; do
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

ensure_stl_dependencies() {
  brew_install_if_missing assimp assimp
}

ensure_gltf_transform_runner() {
  have_cmd gltf-transform && return 0
  brew_install_if_missing npx node
}

decode_draco_glb() {
  local input_glb="$1"
  local output_glb="$2"

  ensure_gltf_transform_runner

  if have_cmd gltf-transform; then
    gltf-transform copy "$input_glb" "$output_glb"
  else
    npx -y @gltf-transform/cli copy "$input_glb" "$output_glb"
  fi
}

export_stl_from_glb() {
  local input_glb="$1"
  local output_stl="$2"
  local tmp_decoded_glb tmp_err

  tmp_err="$(mktemp -t shapr3d-assimp.XXXXXX.err)"
  if assimp export "$input_glb" "$output_stl" >"$tmp_err" 2>&1; then
    rm -f "$tmp_err"
    return 0
  fi

  if grep -qi "Draco" "$tmp_err"; then
    tmp_decoded_glb="$(mktemp -t shapr3d-decoded.XXXXXX.glb)"
    decode_draco_glb "$input_glb" "$tmp_decoded_glb"
    rm -f "$output_stl"
    if assimp export "$tmp_decoded_glb" "$output_stl" >"$tmp_err" 2>&1; then
      rm -f "$tmp_decoded_glb" "$tmp_err"
      return 0
    fi
    cat "$tmp_err" >&2
    rm -f "$tmp_decoded_glb" "$tmp_err"
    return 1
  fi

  cat "$tmp_err" >&2
  rm -f "$tmp_err"
  return 1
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

  if [[ "$path" == */p/* ]]; then
    local project_id="${path#*/p/}"
    project_id="${project_id%%/*}"
    [[ -n "$project_id" ]] || project_id="unknown"
    die "GLB mode needs /p/<projectId>/v/<viewLinkId>; the provided link only contains /p/<projectId> (${project_id}). Use a published view link with /v/... or run with --shapr for the native project file."
  fi

  die "could not find /v/<viewLinkId> in the provided URL"
}

extract_project_id() {
  local url="$1"
  local path="${url%%\?*}"
  path="${path%%#*}"

  if [[ "$path" == */p/* ]]; then
    local id="${path#*/p/}"
    id="${id%%/*}"
    [[ -n "$id" ]] && printf '%s\n' "$id" && return 0
  fi

  die "could not find /p/<projectId> in the provided URL"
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

extract_shapr_url() {
  local file="$1"
  sed -nE 's/.*"latestRevision":\{.*"fileDownload":\{"method":"GET","url":"([^"]*)".*/\1/p' "$file" \
    | head -n 1 \
    | sed 's/\\u0026/\&/g; s#\\/#/#g'
}

download_glb() {
  local input_url="$1"
  local output_arg="$2"
  local quiet="${3:-0}"
  local view_link_id tracking_id browser_fp_id tmp_json tmp_glb api_url http_code model_url project_id revision_id output magic

  view_link_id="$(extract_view_link_id "$input_url")"
  tracking_id="$(uuid_v4)"
  browser_fp_id="$(uuid_v4)"

  tmp_json="$(mktemp -t shapr3d-web-export.XXXXXX.json)"
  tmp_glb="$(mktemp -t shapr3d-model.XXXXXX.glb)"
  trap "rm -f '$tmp_json' '$tmp_glb'" EXIT

  api_url="https://sync.api.shapr3d.com/web/web-exports?v=${view_link_id}"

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

  if [[ -n "$output_arg" ]]; then
    output="$output_arg"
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
  rm -f "$tmp_json"
  trap - EXIT

  [[ "$quiet" == "1" ]] || echo "Saved: $output"
}

download_stl() {
  local input_url="$1"
  local output_arg="$2"
  local view_link_id tmp_glb output

  ensure_stl_dependencies

  view_link_id="$(extract_view_link_id "$input_url")"
  tmp_glb="$(mktemp -t shapr3d-model.XXXXXX.glb)"
  trap "rm -f '$tmp_glb'" EXIT

  if [[ -n "$output_arg" ]]; then
    output="$output_arg"
  else
    output="shapr3d_${view_link_id}.stl"
  fi

  download_glb "$input_url" "$tmp_glb" 1
  trap "rm -f '$tmp_glb'" EXIT
  export_stl_from_glb "$tmp_glb" "$output"
  rm -f "$tmp_glb"
  trap - EXIT

  echo "Saved: $output"
}

download_shapr() {
  local input_url="$1"
  local output_arg="$2"
  local token="$3"
  local project_id tracking_id browser_fp_id tmp_json tmp_shapr api_url http_code shapr_url title revision_id output magic

  [[ -n "$token" ]] || die "--shapr requires --token TOKEN or SHAPR3D_BEARER_TOKEN"

  project_id="$(extract_project_id "$input_url")"
  tracking_id="$(uuid_v4)"
  browser_fp_id="$(uuid_v4)"

  tmp_json="$(mktemp -t shapr3d-project.XXXXXX.json)"
  tmp_shapr="$(mktemp -t shapr3d-project.XXXXXX.shapr)"
  trap "rm -f '$tmp_json' '$tmp_shapr'" EXIT

  api_url="https://sync.api.shapr3d.com/web/projects/${project_id}"

  http_code="$(
    curl -sS -o "$tmp_json" -w '%{http_code}' -X GET \
      -A "$browser_user_agent" \
      -H 'Accept: application/json, text/plain, */*' \
      -H 'Accept-Language: en-US,en;q=0.9,pl;q=0.8' \
      -H 'Origin: https://app.shapr3d.com' \
      -H "Referer: ${browser_referer}" \
      -H 'x-shapr-app-version: 2026.1.0' \
      -H "x-shapr-user-tracking-id: ${tracking_id}" \
      -H "X-Shapr-Browser-FP-Id: ${browser_fp_id}" \
      -H "Authorization: Bearer ${token}" \
      "$api_url"
  )"

  [[ "$http_code" == "200" ]] || {
    echo "Shapr3D project API returned HTTP $http_code" >&2
    cat "$tmp_json" >&2
    echo >&2
    exit 1
  }

  shapr_url="$(extract_shapr_url "$tmp_json")"
  [[ -n "$shapr_url" ]] || die "could not find latestRevision.fileDownload.url in API response"

  title="$(json_string_value title "$tmp_json")"
  revision_id="$(json_number_value revisionId "$tmp_json")"

  if [[ -n "$output_arg" ]]; then
    output="$output_arg"
  else
    [[ -n "$title" ]] || title="Shapr3DProject"
    title="${title//[^A-Za-z0-9._-]/_}"
    [[ -n "$revision_id" ]] || revision_id="latest"
    output="${title}_rev${revision_id}.shapr"
  fi

  curl -sS -L -o "$tmp_shapr" \
    -A "$browser_user_agent" \
    -H 'Accept: application/octet-stream,*/*' \
    -H 'Accept-Language: en-US,en;q=0.9,pl;q=0.8' \
    -H "Referer: ${browser_referer}" \
    "$shapr_url"

  magic="$(LC_ALL=C dd if="$tmp_shapr" bs=2 count=1 2>/dev/null)"
  [[ "$magic" == "PK" ]] || {
    echo "Downloaded file is not a .shapr zip. First bytes/response:" >&2
    LC_ALL=C head -c 300 "$tmp_shapr" >&2 || true
    echo >&2
    exit 1
  }

  mv "$tmp_shapr" "$output"
  rm -f "$tmp_json"
  trap - EXIT

  echo "Saved: $output"
}

ensure_dependencies

browser_user_agent="Mozilla/5.0 (Macintosh; Intel Mac OS X 14_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Safari/605.1.15"
browser_referer="https://app.shapr3d.com/"

mode="glb"
output_arg=""
token="${SHAPR3D_BEARER_TOKEN:-}"
input_url=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --glb)
      mode="glb"
      shift
      ;;
    --shapr)
      mode="shapr"
      shift
      ;;
    --stl)
      mode="stl"
      shift
      ;;
    -o|--output)
      [[ $# -ge 2 ]] || die "$1 requires a path"
      output_arg="$2"
      shift 2
      ;;
    --token)
      [[ $# -ge 2 ]] || die "--token requires a bearer token"
      token="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -*)
      die "unknown option: $1"
      ;;
    *)
      [[ -z "$input_url" ]] || die "unexpected extra argument: $1"
      input_url="$1"
      shift
      ;;
  esac
done

[[ -n "$input_url" ]] || { usage >&2; exit 2; }

case "$mode" in
  glb) download_glb "$input_url" "$output_arg" ;;
  stl) download_stl "$input_url" "$output_arg" ;;
  shapr) download_shapr "$input_url" "$output_arg" "$token" ;;
  *) die "unknown mode: $mode" ;;
esac
