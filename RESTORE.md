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

## 4. Restoring into a new database (if you ever need it)

```bash
pg_restore --no-owner --no-privileges -d "<new database url>" backup/public.dump
pg_restore --no-owner --no-privileges --data-only -d "<new database url>" backup/auth.dump
```

Restore into a fresh project, never over a live database you are not sure about.

## 5. Clean up

Delete the decrypted files when you are done. They contain every user's email.

```bash
rm -rf backup backup.tar
```
