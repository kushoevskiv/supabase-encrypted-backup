-- What the database allows, one line per fact: anon/authenticated privileges on every table,
-- column, sequence and function in public, plus RLS flags and every RLS policy.
-- Run it on the old and the new database after a restore: the outputs should match.
--   psql "$DB" -X -qAt -f checks.sql > checks.txt
-- (The weekly workflow saves this as backup/checks.txt and compares it in the restore test.)
set search_path = public;
with r(role) as (values ('anon'), ('authenticated')),
rel as (select oid, relname, relkind from pg_class
        where relnamespace = 'public'::regnamespace and relkind in ('r','p','v','m','f','S')
          and not exists (select from pg_depend d where d.objid = pg_class.oid and d.deptype = 'e'))
select 'table|' || rel.relname || '|' || r.role || '|' || p.priv
  from rel cross join r
  cross join (values ('SELECT'),('INSERT'),('UPDATE'),('DELETE'),('TRUNCATE'),('REFERENCES'),('TRIGGER')) p(priv)
 where rel.relkind <> 'S' and has_table_privilege(r.role, rel.oid, p.priv)
union all
select 'column|' || rel.relname || '.' || a.attname || '|' || r.role || '|' || p.priv
  from rel join pg_attribute a on a.attrelid = rel.oid and a.attnum > 0 and not a.attisdropped
  cross join r cross join (values ('SELECT'),('INSERT'),('UPDATE'),('REFERENCES')) p(priv)
 where rel.relkind <> 'S' and has_column_privilege(r.role, rel.oid, a.attnum, p.priv)
   and not has_table_privilege(r.role, rel.oid, p.priv)
union all
select 'sequence|' || rel.relname || '|' || r.role || '|' || p.priv
  from rel cross join r cross join (values ('USAGE'),('SELECT'),('UPDATE')) p(priv)
 where rel.relkind = 'S' and has_sequence_privilege(r.role, rel.oid, p.priv)
union all
select 'function|' || f.oid::regprocedure || '|' || r.role || '|EXECUTE'
  from pg_proc f cross join r
 where f.pronamespace = 'public'::regnamespace and has_function_privilege(r.role, f.oid, 'EXECUTE')
   and not exists (select from pg_depend d where d.objid = f.oid and d.deptype = 'e')
union all
select 'rls|' || c.relname || '|enabled=' || c.relrowsecurity || '|forced=' || c.relforcerowsecurity
  from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind in ('r','p')
union all
select 'policy|' || tablename || '|' || policyname || '|' || permissive || '|' || cmd || '|' || roles::text
       || '|using=' || coalesce(regexp_replace(qual, '\s+', ' ', 'g'), '-')
       || '|check=' || coalesce(regexp_replace(with_check, '\s+', ' ', 'g'), '-')
  from pg_policies where schemaname = 'public'
order by 1;
