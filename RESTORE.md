# Opening and checking a backup

A backup you have never opened is just a file you hope works. Do this once after setup, then every few months.

## 1. Download and decrypt

Actions -> weekly-backup -> pick a run -> Artifacts -> download. Then:

```bash
unzip backup-YYYY-MM-DD.zip
gpg -d backup-YYYY-MM-DD.tar.gpg > backup.tar   # asks for BACKUP_PASSPHRASE
tar xf backup.tar                               # creates backup/public.dump and backup/auth.dump
```

You need `pg_restore` with the same major version as your database (for example `postgresql-client-17`). Check it before the day you actually need it.

## 2. Count rows in the backup

```bash
./verify.sh backup/public.dump
```

## 3. Count rows in the live database

Run this in the Supabase SQL editor:

```sql
select table_name,
       (xpath('/row/c/text()',
         query_to_xml(format('select count(*) as c from public.%I', table_name), false, true, '')))[1]::text::int as rows
from information_schema.tables
where table_schema = 'public' and table_type = 'BASE TABLE'
order by 1;
```

The numbers should match (tables that change a lot, like analytics, can differ by the rows added since the backup ran). Also check that `auth.users` is in `backup/auth.dump`:

```bash
./verify.sh backup/auth.dump
```

## 4. Restoring into a new Supabase project (if you ever need it)

Order matters. Your tables point at `auth.users`, so the users must be there before the foreign keys are created, and triggers must be created after the data or they fire on every restored row.

```bash
DB="<new project's connection string>"
R="pg_restore --no-owner --no-privileges --exit-on-error -d $DB"

# 1. your table definitions (skip "SCHEMA public", the new project already has it)
pg_restore -l backup/public.dump | grep -v ' SCHEMA - public ' > public.list
$R --section=pre-data -L public.list backup/public.dump
# 2. users, then your data
$R --data-only backup/auth.dump
$R --section=data backup/public.dump
# 3. keys, indexes, triggers and RLS policies
$R --section=post-data backup/public.dump
# 4. triggers on auth.users (e.g. "create profile on signup"), if you had any
pg_restore -l backup/auth-schema.dump | grep ' TRIGGER ' > auth-triggers.list
$R -L auth-triggers.list backup/auth-schema.dump
```

A new Supabase project already has its own `auth.users` table, so only the triggers come from `auth-schema.dump`. Backups made before this file was added don't have it: recreate those triggers by hand.

Restore into a fresh project, never over a live database you are not sure about. The workflow's restore test does the same steps against an empty Postgres every week.

## 5. Clean up

Delete the decrypted files when you are done. They contain every user's email.

```bash
rm -rf backup backup.tar
```
