# Opening and checking a backup

A backup you have never opened is just a file you hope works. Do this once after setup, then every few months.

## 1. Download and decrypt

Actions -> weekly-backup -> pick a run -> Artifacts -> download. Then:

```bash
unzip backup-YYYY-MM-DD.zip
gpg -d backup-YYYY-MM-DD.tar.gpg > backup.tar   # asks for BACKUP_PASSPHRASE
tar xf backup.tar                               # creates the backup/ folder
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

Order matters. Your tables point at `auth.users`, so the users must be there before the foreign keys are created, and triggers must be created after the data or they fire on every restored row. These are the same commands the weekly restore test runs, as the same non-superuser `postgres` role you get on Supabase.

```bash
DB="<new project's connection string>"
R="pg_restore --no-owner --no-privileges --exit-on-error -d $DB"
RP="pg_restore --no-owner --exit-on-error -d $DB"   # public keeps its grants

# 1. your table definitions. Skip "SCHEMA public" (the new project has it) and the
#    DEFAULT ACL entries: Supabase manages those, and postgres is not allowed to change
#    supabase_admin's default privileges ("permission denied to change default privileges").
pg_restore -l backup/public.dump | grep -v ' SCHEMA - public ' | grep -v ' DEFAULT ACL ' > public.list
$RP --section=pre-data -L public.list backup/public.dump
# 2. users, then your data
$R --data-only backup/auth.dump
$RP --section=data -L public.list backup/public.dump
# 3. keys, indexes, triggers, RLS policies and grants
$RP --section=post-data -L public.list backup/public.dump
# 3b. grants: a new Supabase project hands every new table and function to anon and
#     authenticated, and the dump never revokes that. Wipe their grants, then replay the dump's.
psql "$DB" -X -v ON_ERROR_STOP=1 -c "
  revoke all on all tables in schema public from anon, authenticated;
  revoke all on all sequences in schema public from anon, authenticated;
  revoke all on all routines in schema public from anon, authenticated;"
grep ' ACL ' public.list > acl.list
$RP -L acl.list backup/public.dump
# 4. triggers on auth.users (e.g. "create profile on signup"), if you had any
pg_restore -l backup/auth-schema.dump | grep ' TRIGGER ' > auth-triggers.list
$R -L auth-triggers.list backup/auth-schema.dump
# 5. cron jobs, realtime tables and storage buckets (enable pg_cron first if you used it:
#    Database -> Extensions). The file ends with your storage policies: on Supabase postgres
#    does not own storage.objects, so if they fail with "must be owner of table objects",
#    create them in Dashboard -> Storage -> Policies using the definitions in the file.
psql "$DB" -X -v ON_ERROR_STOP=1 -f backup/extras.sql
```

Then check that privileges, RLS and policies came back. Run [`checks.sql`](checks.sql) on the new database and compare it with the copy saved in the backup:

```bash
psql "$DB" -X -qAt -f checks.sql | diff backup/checks.txt - && echo "privileges, RLS and policies match"
```

Without step 3b and this check, a restore can look fine while the new project's default grants have replaced yours: a column grant, a `revoke execute` on a function or a table hidden from `anon` is gone, and nothing fails to tell you. Older backups have `grants.txt` instead: compare it with the output minus the `rls|` and `policy|` lines (`grep -vE '^(rls|policy)\|'`) or, if they were dumped with `--no-privileges`, no grants at all: re-run your grant/revoke migrations after restoring them.

A new Supabase project already has its own `auth.users` table, so only the triggers come from `auth-schema.dump`. Backups made before this file was added don't have it: recreate those triggers by hand.

Restore into a fresh project, never over a live database you are not sure about.

### Storage files

If the job copied Storage, download the `storage-<date>` artifact too, then:

```bash
gpg -d storage-*.tar.gpg | tar xf -
(cd storage && sha256sum --quiet -c SHA256SUMS && echo "all files intact")
```

`storage/<bucket>/` holds each bucket's files with their original paths. To put them back, create the buckets on the new project (`extras.sql` above does), make S3 access keys there and copy each folder with rclone, using the same settings as the workflow (`list_version = 2`, `force_path_style = true`):

```bash
rclone copy storage/avatars sb:avatars
```

Files uploaded this way get a new `owner` (none). Policies that check the folder name (`(storage.foldername(name))[1] = auth.uid()::text`) keep working; policies that check `owner = auth.uid()` don't match these files until you set `owner` again. Note: I tested the download, the comparison and the archive, not yet this upload into a fresh project.

**Not in the backup:** Storage files unless you turned that on, Edge Functions and their secrets, Auth settings (providers, redirect URLs, email templates), active sessions (everyone signs in again) and MFA factors (users set up MFA again). Note them down separately.

## 5. Clean up

Delete the decrypted files when you are done. They contain every user's email.

```bash
rm -rf backup backup.tar
```
