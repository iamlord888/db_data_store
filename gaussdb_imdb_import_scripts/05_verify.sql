SELECT relname, reltuples::bigint AS estimated_rows
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE c.relkind = 'r'
  AND n.nspname = 'public'
ORDER BY relname;

SELECT count(*) AS public_index_count
FROM pg_indexes
WHERE schemaname = 'public';

SELECT 'title' AS table_name, count(*) AS rows FROM title
UNION ALL SELECT 'cast_info', count(*) FROM cast_info
UNION ALL SELECT 'movie_info', count(*) FROM movie_info
UNION ALL SELECT 'movie_keyword', count(*) FROM movie_keyword
UNION ALL SELECT 'movie_companies', count(*) FROM movie_companies
ORDER BY table_name;
