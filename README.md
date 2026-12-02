# Supabase encrypted backup (GitHub Actions)

A weekly, encrypted backup of your Supabase database that **you** control, and every run **restores it into an empty Postgres to prove it actually opens**. Free, runs on GitHub Actions, about 15 minutes to set up.

Useful if you are on the Supabase free plan, or if you built your app with Lovable, Bolt, Cursor or similar and have never thought about backups.

## What it backs up

- All your tables (`public` schema): data, RLS policies, functions, triggers, and grants (who can read, write or call what)
- Your users (`auth.users`, `auth.identities`), so people can still log in after a restore
- The triggers on `auth.users` (like "create a profile on signup"). They live in the `auth` schema, so a plain `public` dump misses them and new signups silently stop working after a restore.

The result is encrypted with AES256 and kept for 90 days as a GitHub Actions artifact.

## Restore test on every run

After the backup is uploaded, the job restores it into a throwaway Postgres container and compares the row count of every table with the backup. It also checks that `anon` and `authenticated` can do exactly what they could on the live database. The result shows up on the run's Summary page. This is a real run from my own app ([tastebox](https://www.tastebox.com.tr)); yours will list your own tables:

| table | rows in backup | rows after restore |
|---|---|---|
| auth.users | 6 | 6 |
| public.profiles | 6 | 6 |
| public.user_films | 562 | 562 |
| ... | | |

RLS tables: 16, policies: 23, functions: 10, triggers: 5<br>
OK: every table restored with the same row count.<br>
OK: anon/authenticated privileges match the live database (254 rows).

If anything doesn't come back, the job turns red. The test runs after the upload, so a failing test never costs you the backup itself. The restore follows the order that avoids the usual traps: table definitions first, then users, then your data, and keys, triggers and policies last, so a signup trigger can't fire during the restore and create duplicate rows.

**Not included:** schemas other than `public` and the two auth tables. If an RLS policy calls a helper function in another schema (say `private.is_admin()`), add that schema to the dump with another `-n`, or the restore test fails on that policy. Also not included: files in Supabase **Storage** (uploaded images, documents). `pg_dump` only copies the database. If your app stores user files, back those up separately.

## Setup

1. Create a **private** GitHub repository (or use your app's repo if it is private).
2. Copy [`weekly-backup.yml`](weekly-backup.yml) to `.github/workflows/weekly-backup.yml`.
3. Add two secrets in Settings -> Secrets and variables -> Actions:
   - `SUPABASE_DB_URL`: Supabase -> Connect -> **Session pooler** connection string, with your database password
   - `BACKUP_PASSPHRASE`: a long random password. Save it in a password manager. Without it the backup can't be opened.
4. Check your Postgres version (Supabase -> Project Settings -> Infrastructure) and change `PG_MAJOR` in the workflow if it is not 17.
   Also change the number in `image: pgvector/pgvector:pg17` (the restore test database) to the same version.
5. Actions tab -> weekly-backup -> **Run workflow**. It should finish green, show an artifact and a restore test table on the Summary page.

## Then open it yourself once

The automatic test proves the backup restores. You should still download and decrypt one by hand, so you know your passphrase works and you've done it before the day you need it. Follow [RESTORE.md](RESTORE.md).

## Why each detail matters

- **Matching pg_dump version.** An older pg_dump refuses to dump a newer server, so the workflow installs the right client.
- **Users are in a different schema.** Dumping only `public` gives you all the data and nobody who can log in.
- **Encryption.** The dump contains every user's email. Artifacts can be downloaded by anyone with access to the repo.
- **`if-no-files-found: error`.** If the dump fails, the job goes red instead of quietly uploading nothing.
- **Grants.** Dumping with `--no-privileges` keeps your RLS policies but drops every grant and revoke. Even with privileges, pg_dump only writes grants relative to Postgres' built-in defaults, so on a new Supabase project (which grants every new table and function to `anon`) a `revoke execute` or a column-only grant silently comes back open. The restore wipes `anon`/`authenticated` grants and replays the dump's, and the restore test runs against Supabase-style default privileges and compares every grant with the live database.
- **Restore order.** Restoring `public` before the users fails on foreign keys to `auth.users`, and creating triggers before the data makes them fire on every restored row.

## Background

I built this for my own live app and wrote about checking it: [I had a backup for my Supabase app. Then I actually tried to open it.](https://dev.to/kushoevskiv/i-had-a-backup-for-my-supabase-app-then-i-actually-tried-to-open-it-he7)

How the restore test works, and the triggers it showed I'd never backed up: [I added a restore test to my Supabase backups](https://dev.to/kushoevskiv/i-added-a-restore-test-to-my-supabase-backups-it-showed-two-triggers-id-never-backed-up-3nlj)

More on securing Supabase apps: [security audit case study](https://gist.github.com/kushoevskiv/2b903ab2c462d27de8d68fcce764a2b1)

## License

MIT
