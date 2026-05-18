#!/bin/zsh
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  ./shapr3d-extract-parasolid.sh [-o output_dir] FILE.shapr

Extracts Parasolid transmit blobs from a Shapr3D .shapr workspace SQLite DB.
This is experimental: files are raw Shapr3D-stored Parasolid records, not an
official Shapr3D export.
EOF
}

die() {
  echo "error: $*" >&2
  exit 1
}

have_cmd() {
  command -v "$1" >/dev/null 2>&1
}

safe_name() {
  local name="$1"
  name="${name:t:r}"
  name="${name//[^A-Za-z0-9._-]/_}"
  [[ -n "$name" ]] || name="shapr_project"
  printf '%s\n' "$name"
}

output_dir=""
input_file=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    -o|--output)
      [[ $# -ge 2 ]] || die "$1 requires a path"
      output_dir="$2"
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
      [[ -z "$input_file" ]] || die "unexpected extra argument: $1"
      input_file="$1"
      shift
      ;;
  esac
done

[[ -n "$input_file" ]] || { usage >&2; exit 2; }
[[ -f "$input_file" ]] || die "file not found: $input_file"

for cmd in unzip sqlite3 mktemp mkdir rm sed wc; do
  have_cmd "$cmd" || die "missing required command: $cmd"
done

sqlite_table_exists() {
  local table="$1"
  [[ "$(sqlite3 "$tmp_dir/workspace" "SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = '$table';")" == "1" ]]
}

sqlite_column_exists() {
  local table="$1"
  local column="$2"
  [[ "$(sqlite3 "$tmp_dir/workspace" "SELECT count(*) FROM pragma_table_info('$table') WHERE name = '$column';")" == "1" ]]
}

project_name="$(safe_name "$input_file")"
[[ -n "$output_dir" ]] || output_dir="${project_name}_parasolid"

tmp_dir="$(mktemp -d -t shapr3d-parasolid.XXXXXX)"
trap "rm -rf '$tmp_dir'" EXIT

unzip -p "$input_file" workspace > "$tmp_dir/workspace"
sqlite3 "$tmp_dir/workspace" "PRAGMA integrity_check;" | grep -qx "ok" || die "workspace SQLite integrity check failed"

mkdir -p "$output_dir"

sqlite3 "$tmp_dir/workspace" <<SQL
.mode tabs
.headers on
.output '$output_dir/tables.tsv'
SELECT name, sql FROM sqlite_master WHERE type = 'table' ORDER BY name;
.output '$output_dir/counts.tsv'
SELECT 'HistoryImportedBodies' AS table_name, count(*) AS row_count FROM HistoryImportedBodies
UNION ALL SELECT 'BodyRevisionPartitions', count(*) FROM BodyRevisionPartitions
UNION ALL SELECT 'Shapes', count(*) FROM Shapes
UNION ALL SELECT 'SketchControllers', count(*) FROM SketchControllers
UNION ALL SELECT 'HistoryTreeNodes', count(*) FROM HistoryTreeNodes
UNION ALL SELECT 'Metadata', count(*) FROM Metadata;
SQL

if sqlite_table_exists HistoryImportedPrototypes; then
  printf 'HistoryImportedPrototypes\t%s\n' \
    "$(sqlite3 "$tmp_dir/workspace" "SELECT count(*) FROM HistoryImportedPrototypes;")" \
    >> "$output_dir/counts.tsv"
fi

if sqlite_column_exists HistoryImportedBodies BodyData; then
  sqlite3 "$tmp_dir/workspace" \
    "SELECT writefile('$output_dir/imported_body_' || ImportedBodyID || '.x_t', BodyData) FROM HistoryImportedBodies;" \
    >/dev/null
fi

if sqlite_table_exists HistoryImportedPrototypes; then
  sqlite3 "$tmp_dir/workspace" \
    "SELECT writefile('$output_dir/imported_prototype_' || ImportedPrototypeID || '.x_t', BodyData) FROM HistoryImportedPrototypes;" \
    >/dev/null
fi

if sqlite_column_exists BodyRevisionPartitions Phase; then
  sqlite3 "$tmp_dir/workspace" \
    "SELECT writefile('$output_dir/partition_' || PartitionID || '_phase_' || COALESCE(Phase, 0) || '_block.x_t', Block) FROM BodyRevisionPartitions WHERE Block IS NOT NULL AND COALESCE(IsDeleted, 0) = 0;" \
    >/dev/null
  sqlite3 "$tmp_dir/workspace" \
    "SELECT writefile('$output_dir/partition_' || PartitionID || '_phase_' || COALESCE(Phase, 0) || '_deltas.x_t', Deltas) FROM BodyRevisionPartitions WHERE Deltas IS NOT NULL AND COALESCE(IsDeleted, 0) = 0;" \
    >/dev/null
else
  sqlite3 "$tmp_dir/workspace" \
    "SELECT writefile('$output_dir/partition_' || PartitionID || '_block.x_t', Block) FROM BodyRevisionPartitions WHERE Block IS NOT NULL;" \
    >/dev/null
  sqlite3 "$tmp_dir/workspace" \
    "SELECT writefile('$output_dir/partition_' || PartitionID || '_deltas.x_t', Deltas) FROM BodyRevisionPartitions WHERE Deltas IS NOT NULL;" \
    >/dev/null
fi

cat > "$output_dir/README.txt" <<EOF
Source: $input_file

Extracted from the inner Shapr3D workspace SQLite database.

Files:
- imported_body_*.x_t: raw BodyData blobs from HistoryImportedBodies.
- imported_prototype_*.x_t: raw BodyData blobs from HistoryImportedPrototypes, when present.
- partition_*_block.x_t / partition_*_phase_*_block.x_t: raw Block blobs from BodyRevisionPartitions.
- partition_*_deltas.x_t / partition_*_phase_*_deltas.x_t: raw Deltas blobs from BodyRevisionPartitions.
- tables.tsv: SQLite table schemas.
- counts.tsv: selected table row counts.

Notes:
- This is not an official Shapr3D export.
- The blobs identify as Parasolid transmit records in tested files.
- Some downstream CAD tools may reject partition/delta records even when they
  contain valid Parasolid text.
EOF

echo "Saved: $output_dir"
echo "Extracted .x_t files: $(find "$output_dir" -name '*.x_t' -type f | wc -l | sed 's/^ *//')"
