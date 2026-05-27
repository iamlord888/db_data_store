#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"

GSQL="${GSQL:-gsql}"
PORT="${GSPORT:-26000}"
ADMIN_DB="${GSDATABASE:-postgres}"
DB_NAME="imdb"
TGZ_PATH=""
WORKDIR=""
DROP_DB=0
CREATE_DB=1
PREPARE_ONLY=0

TABLES=(
  aka_name
  aka_title
  cast_info
  char_name
  comp_cast_type
  company_name
  company_type
  complete_cast
  info_type
  keyword
  kind_type
  link_type
  movie_companies
  movie_info
  movie_info_idx
  movie_keyword
  movie_link
  name
  person_info
  role_type
  title
)

usage() {
  cat <<'EOF'
Usage:
  ./import_imdb_from_tgz.sh --tgz /path/to/imdb.tgz [options]

Options:
  --tgz PATH              Path to JOB/IMDB imdb.tgz. Required.
  --port PORT             GaussDB port. Default: ${GSPORT:-26000}
  --admin-db DB           Database used to create/drop target DB. Default: ${GSDATABASE:-postgres}
  --db DB                 Target database name. Default: imdb
  --workdir DIR           Working directory for extracted CSV and generated SQL.
                          Default: ./imdb_import_work
  --drop-db               Drop target database before creating it.
  --no-create-db          Do not create/drop database; import into existing DB.
  --prepare-only          Only extract CSV and generate load SQL; do not run gsql.
  -h, --help              Show this help.

Typical centralized GaussDB import:
  ./import_imdb_from_tgz.sh --tgz /path/to/imdb.tgz --port 26000 --admin-db postgres --db imdb --drop-db
EOF
}

die() {
  echo "error: $*" >&2
  exit 1
}

log() {
  echo
  echo "==> $*"
}

validate_ident() {
  local value="$1"
  local label="$2"
  if [[ ! "$value" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
    die "$label must be a simple SQL identifier, got: $value"
  fi
}

abs_path() {
  local path="$1"
  local dir
  local base
  dir="$(dirname "$path")"
  base="$(basename "$path")"
  echo "$(cd "$dir" && pwd -P)/$base"
}

sql_escape_path() {
  printf "%s" "$1" | sed "s/'/''/g"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --tgz)
      TGZ_PATH="${2:-}"
      shift 2
      ;;
    --port)
      PORT="${2:-}"
      shift 2
      ;;
    --admin-db)
      ADMIN_DB="${2:-}"
      shift 2
      ;;
    --db)
      DB_NAME="${2:-}"
      shift 2
      ;;
    --workdir)
      WORKDIR="${2:-}"
      shift 2
      ;;
    --drop-db)
      DROP_DB=1
      shift
      ;;
    --no-create-db)
      CREATE_DB=0
      shift
      ;;
    --prepare-only)
      PREPARE_ONLY=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      die "unknown argument: $1"
      ;;
  esac
done

[[ -n "$TGZ_PATH" ]] || die "--tgz is required"
[[ -f "$TGZ_PATH" ]] || die "tgz file not found: $TGZ_PATH"

validate_ident "$ADMIN_DB" "--admin-db"
validate_ident "$DB_NAME" "--db"

TGZ_PATH="$(abs_path "$TGZ_PATH")"

if [[ -z "$WORKDIR" ]]; then
  WORKDIR="$(pwd)/imdb_import_work"
fi
mkdir -p "$WORKDIR"
WORKDIR="$(cd "$WORKDIR" && pwd -P)"

RAW_DIR="$WORKDIR/raw"
DATA_DIR="$WORKDIR/data"
GEN_DIR="$WORKDIR/generated_sql"
LOAD_SQL="$GEN_DIR/02_load_client_copy.sql"
SERVER_COPY_SQL="$GEN_DIR/02_load_server_copy_template.sql"

log "Preparing workdir: $WORKDIR"
rm -rf "$RAW_DIR" "$DATA_DIR" "$GEN_DIR"
mkdir -p "$RAW_DIR" "$DATA_DIR" "$GEN_DIR"

log "Extracting $TGZ_PATH"
tar -xzf "$TGZ_PATH" -C "$RAW_DIR"

log "Normalizing CSV paths"
missing=()
for table in "${TABLES[@]}"; do
  csv_path="$(find "$RAW_DIR" -type f -name "$table.csv" -print -quit)"
  if [[ -z "$csv_path" ]]; then
    missing+=("$table.csv")
    continue
  fi
  ln -s "$csv_path" "$DATA_DIR/$table.csv"
done

if [[ ${#missing[@]} -gt 0 ]]; then
  printf 'Missing CSV files:\n' >&2
  printf '  %s\n' "${missing[@]}" >&2
  exit 1
fi

csv_count="$(find "$DATA_DIR" -maxdepth 1 -type l -name '*.csv' | wc -l | tr -d ' ')"
[[ "$csv_count" = "21" ]] || die "expected 21 CSV files, got $csv_count"

log "Generating client-side \\copy SQL"
{
  echo "\\timing on"
  echo
  for table in "${TABLES[@]}"; do
    csv_path="$(sql_escape_path "$DATA_DIR/$table.csv")"
    if [[ "$table" = "role_type" ]]; then
      echo "\\copy $table FROM '$csv_path' WITH (FORMAT csv, DELIMITER ',', QUOTE '\"', ESCAPE '\\\\', NULL '', HEADER true);"
    else
      echo "\\copy $table FROM '$csv_path' WITH (FORMAT csv, DELIMITER ',', QUOTE '\"', ESCAPE '\\\\', NULL '');"
    fi
  done
} > "$LOAD_SQL"

log "Generating server-side COPY template"
{
  echo "-- Optional alternative to 02_load_client_copy.sql."
  echo "-- Replace __IMDB_DATA_DIR__ with an absolute path readable by the GaussDB server process."
  echo
  for table in "${TABLES[@]}"; do
    if [[ "$table" = "role_type" ]]; then
      echo "COPY $table FROM '__IMDB_DATA_DIR__/$table.csv' WITH (FORMAT csv, DELIMITER ',', QUOTE '\"', ESCAPE '\\\\', NULL '', HEADER true);"
    else
      echo "COPY $table FROM '__IMDB_DATA_DIR__/$table.csv' WITH (FORMAT csv, DELIMITER ',', QUOTE '\"', ESCAPE '\\\\', NULL '');"
    fi
  done
} > "$SERVER_COPY_SQL"

cat > "$GEN_DIR/README.generated.txt" <<EOF
Generated files:
  $LOAD_SQL
  $SERVER_COPY_SQL

Data dir:
  $DATA_DIR

Client-side import command:
  $GSQL -p $PORT -d $DB_NAME -r -v ON_ERROR_STOP=1 -f "$LOAD_SQL"
EOF

if [[ "$PREPARE_ONLY" = "1" ]]; then
  log "Prepare-only mode complete"
  echo "Generated load SQL: $LOAD_SQL"
  echo "Data directory: $DATA_DIR"
  exit 0
fi

command -v "$GSQL" >/dev/null 2>&1 || die "gsql command not found: $GSQL"

if [[ "$CREATE_DB" = "1" ]]; then
  log "Preparing database: $DB_NAME"
  if [[ "$DROP_DB" = "1" ]]; then
    "$GSQL" -p "$PORT" -d "$ADMIN_DB" -r -v ON_ERROR_STOP=1 -c "DROP DATABASE IF EXISTS $DB_NAME;"
    "$GSQL" -p "$PORT" -d "$ADMIN_DB" -r -v ON_ERROR_STOP=1 -c "CREATE DATABASE $DB_NAME;"
  else
    exists="$("$GSQL" -p "$PORT" -d "$ADMIN_DB" -r -t -A -c "SELECT 1 FROM pg_database WHERE datname = '$DB_NAME';" | tr -d '[:space:]' || true)"
    if [[ "$exists" = "1" ]]; then
      echo "Database $DB_NAME already exists; skipping CREATE DATABASE. Use --drop-db for a clean rebuild."
    else
      "$GSQL" -p "$PORT" -d "$ADMIN_DB" -r -v ON_ERROR_STOP=1 -c "CREATE DATABASE $DB_NAME;"
    fi
  fi
fi

log "Creating schema"
"$GSQL" -p "$PORT" -d "$DB_NAME" -r -v ON_ERROR_STOP=1 -f "$SCRIPT_DIR/01_schema.sql"

log "Loading CSV data with client-side \\copy"
"$GSQL" -p "$PORT" -d "$DB_NAME" -r -v ON_ERROR_STOP=1 -f "$LOAD_SQL"

log "Creating secondary indexes"
"$GSQL" -p "$PORT" -d "$DB_NAME" -r -v ON_ERROR_STOP=1 -f "$SCRIPT_DIR/03_fkindexes.sql"

log "Running ANALYZE"
"$GSQL" -p "$PORT" -d "$DB_NAME" -r -v ON_ERROR_STOP=1 -f "$SCRIPT_DIR/04_analyze.sql"

log "Verifying import"
"$GSQL" -p "$PORT" -d "$DB_NAME" -r -v ON_ERROR_STOP=1 -f "$SCRIPT_DIR/05_verify.sql"

log "Done"
echo "Workdir kept at: $WORKDIR"
