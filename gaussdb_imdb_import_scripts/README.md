# JOB/IMDB Import Scripts for Centralized GaussDB

These scripts import the original JOB benchmark `imdb.tgz` into a centralized GaussDB database.

The main script accepts the downloaded `imdb.tgz`, extracts the 21 CSV files, generates a client-side `\copy` load script, creates the schema, loads data, creates JOB indexes, runs `ANALYZE`, and verifies key row counts.

## Quick Start

```bash
chmod +x import_imdb_from_tgz.sh

./import_imdb_from_tgz.sh \
  --tgz /path/to/imdb.tgz \
  --port 26000 \
  --admin-db postgres \
  --db imdb \
  --drop-db
```

If your environment already has these variables:

```bash
GSPORT=26000
GSDATABASE=postgres
```

you can run:

```bash
./import_imdb_from_tgz.sh --tgz /path/to/imdb.tgz --drop-db
```

## Prepare Only

To only extract the CSV files and generate the load SQL without touching the database:

```bash
./import_imdb_from_tgz.sh --tgz /path/to/imdb.tgz --prepare-only
```

The generated client-side load file is placed under:

```text
imdb_import_work/generated_sql/02_load_client_copy.sql
```

## Expected Key Counts

After import, `05_verify.sql` should report approximately:

```text
title             2528569
cast_info        36268744
movie_info       14850081
movie_keyword     4523930
movie_companies   2609129
```

The public index count should be about 44: 21 primary-key indexes plus 23 JOB secondary indexes.

## Notes

- The default loader uses `gsql` client-side `\copy`, so the CSV files only need to be readable by the shell user running `gsql`.
- If you prefer server-side `COPY`, the script also generates `02_load_server_copy_template.sql`; replace `__IMDB_DATA_DIR__` with an absolute path readable by the GaussDB server process.
- `role_type.csv` is loaded with `HEADER true`; the other JOB CSV files are loaded without headers.
