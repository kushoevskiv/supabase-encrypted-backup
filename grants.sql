-- What anon and authenticated can actually do in the public schema:
-- table, column, sequence and function privileges, one line each.
-- Run it on the old and the new database after a restore: the outputs should match.
--   psql "$DB" -X -qAt -f grants.sql > grants.txt
-- (The weekly workflow saves this as backup/grants.txt and compares it in the restore test.)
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
order by 1;
