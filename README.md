# Supabase encrypted backup (GitHub Actions)

[![license](https://img.shields.io/github/license/kushoevskiv/supabase-encrypted-backup)](LICENSE) ![Supabase](https://img.shields.io/badge/Supabase-Postgres-3ECF8E) ![GitHub Actions](https://img.shields.io/badge/runs%20on-GitHub%20Actions-2088FF)

A weekly, encrypted backup of your Supabase database that **you** control. Every run:

- **restores it into an empty Postgres** shaped like Supabase, to prove it actually opens
- **compares your RLS policies and grants with last week's** and turns red if `anon` gained access to something
- **logs in as a logged-out visitor on the restored copy** and shows what they can actually read, table by table and column by column
- **signs in as one user and tries another user's rows** on the restored copy, and turns red if it can change or delete them

Free, one workflow file in your own repo, about 15 minutes to set up. Your database URL never leaves GitHub.

Useful if you are on the Supabase free plan, or if you built your app with Lovable (on your own Supabase project; Lovable Cloud is not supported), Bolt, Cursor or similar and an AI tool edits your database for you.

## What it backs up

- All your tables (`public` schema): data, RLS policies, functions, triggers, and grants (who can read, write or call what)
- Your users (`auth.users`, `auth.identities`), so people can still log in after a restore
- The triggers on `auth.users` (like "create a profile on signup"). They live in the `auth` schema, so a plain `public` dump misses them and new signups silently stop working after a restore.
- `extras.sql`: your cron jobs (pg_cron), which tables are on realtime, and your storage buckets and storage policies. These live outside `public`, so a `public` dump silently drops them.
- Optional: the **files** in Storage, as a separate encrypted artifact (see [Storage files](#storage-files-optional) below).

The result is encrypted with AES256 and kept for 90 days as a GitHub Actions artifact.

## Restore test on every run

After the backup is uploaded, the job decrypts it (so the passphrase is tested too) and restores it into a throwaway Postgres shaped like a Supabase project, as the same non-superuser `postgres` role you get on Supabase, with the same commands as [RESTORE.md](RESTORE.md). Then it compares the row count of every table with the backup, and checks that `anon` and `authenticated` have exactly the privileges, RLS flags and policies they had on the live database. The result shows up on the run's Summary page. This is a real run from my own app ([tastebox](https://www.tastebox.com.tr)); yours will list your own tables:

| table | rows in backup | rows after restore |
|---|---|---|
| auth.users | 6 | 6 |
| public.profiles | 6 | 6 |
| public.user_films | 562 | 562 |
| ... | | |

RLS tables: 16, policies: 23, functions: 10, triggers: 5, cron jobs: 3, realtime tables: 0, buckets: 0, storage policies: 0<br>
OK: every table restored with the same row count.<br>
OK: privileges, RLS and policies match the live database (315 rows).

If anything doesn't come back, the job turns red. The test runs after the upload, so a failing test never costs you the backup itself. The restore follows the order that avoids the usual traps: table definitions first, then users, then your data, and keys, triggers and policies last, so a signup trigger can't fire during the restore and create duplicate rows.

**Not included:** other schemas you created yourself. If an RLS policy calls a helper function in another schema (say `private.is_admin()`), add that schema to the dump with another `-n`, or the restore test fails on that policy. Also not included: Edge Functions and their secrets, and Auth settings. Storage files only if you turn that on (below).

## Storage files (optional)

`pg_dump` only copies the database: the list of uploaded files is in `storage.objects`, the files themselves are not. Add four secrets and the job copies them too:

| secret | where |
|---|---|
| `STORAGE_S3_ENDPOINT`, `STORAGE_S3_REGION` | Supabase -> Storage -> S3 Configuration |
| `STORAGE_S3_KEY_ID`, `STORAGE_S3_SECRET` | same page, "New access key". These keys bypass RLS: treat them like `service_role`. |

Every file is downloaded with rclone and checked against `storage.objects` on the live database: the same files, the same sizes. Then it is encrypted with your `BACKUP_PASSPHRASE`, decrypted again and every file checked by SHA-256, and kept as a separate artifact (`storage-<date>`) for 30 days. A file the database lists but Storage no longer has turns the job red:

```
FAILED: the downloaded files differ from storage.objects (< live database, > downloaded):
< avatars|ghost/missing.png
```

Limits: a free private repo has 500 MB of artifact space in total, and the free Supabase plan 5 GB of egress a month. So above 200 MB the job doesn't copy and tells you why; change it with the repository variables `STORAGE_MAX_MB` and `STORAGE_RETENTION_DAYS`. For bigger buckets, copy Storage to your own S3/R2/B2 bucket instead, or use one of the tools below.

## Weekly security report

Every run also writes a security report on the Summary page. All examples below are from my own app.

### Changes since the last backup

Every privilege, RLS flag and policy is compared with last week's backup. Risky changes turn the job red: RLS turned off on a table, `anon` gaining access to something that already existed (a `revoke` undone), or a write policy open to everyone. Everything else is listed for review, and a table-wide grant narrowed to a few columns is reported as narrowed, not as new access.

Useful when an AI tool edits your database for you: a policy that quietly got wider shows up the next Sunday instead of never.

### What a logged-out visitor can read

On the restored copy (never on your live database) the job becomes `anon`, the role your public key uses, and tries to read every table and view:

| table | rows a visitor can read | total rows | columns a visitor can read |
|---|---|---|---|
| `user_films` | 0 | 562 |  |
| `profiles` | **6** | 6 | id, username, display_name, avatar_url, ... |
| `user_stats` | **4** | 5 | user_id, stats, updated_at |

Most scanners check that RLS is *on*. This checks what it actually *lets through*. The first time I ran it, it showed that private profiles in my app still exposed two columns to anyone with the public key. RLS was on and every scanner was happy; the grant was simply too wide.

### Can one user touch another user's rows?

Also on the restored copy, inside a transaction that is rolled back. For every table with an owner column (a foreign key to `auth.users`, a foreign key to a table keyed by it such as `profiles`, or a column named `user_id`, `owner_id` and so on), B is the user with the most rows there and A is another user. The job signs in as A the way PostgREST does (role `authenticated` plus A's JWT claims, with Supabase's real `auth.uid()`) and tries to read, update and delete B's rows:

| table | owner column | A reads own rows | B's rows | A can read | A can update | A can delete |
|---|---|---|---|---|---|---|
| `user_films` | user_id | 135 of 135 | 148 | 0 | 0 | 0 |
| `profiles` | id | 1 of 1 | 1 | **1** | 0 | 0 |

Reading can be intended (public profiles are). Updating or deleting another user's rows almost never is, so that turns the job red. "A reads own rows" is the proof the sign-in works: zeros mean nothing if A can't see its own rows either. To check the check, I added the classic mistake `for all to authenticated using (auth.role() = 'authenticated')` to `user_films` on the test copy: the job went red with A able to read, update and delete all 148 of B's rows.

It needs at least two users in the backup, and it only finds tables that have an owner column.

### Security scan

In the spirit of Supabase's security advisor: tables anon can reach with RLS off, views that expose `auth.users`, views that skip RLS (no `security_invoker`), write policies open to everyone, `security definer` functions without a fixed `search_path`, `security definer` functions anon can call, and public storage buckets.

| level | check | object | detail |
|---|---|---|---|
| INFO | RLS on but no policy | `film_meta` | only service_role can use this table (fine if intended) |
| INFO | security definer callable by anon | `username_available(text)` | runs with its owner's rights; check it only does what a visitor may do |

### Alerts (optional)

A failed or red run already emails you through GitHub. For faster alerts add any of these secrets:

- `DISCORD_WEBHOOK_URL`: Discord channel -> Edit Channel -> Integrations -> Webhooks -> New Webhook -> Copy URL
- `TELEGRAM_BOT_TOKEN` and `TELEGRAM_CHAT_ID`: create a bot with @BotFather, send it a message, then read your chat id from `https://api.telegram.org/bot<token>/getUpdates`
- `HEALTHCHECK_URL`: a free check on [healthchecks.io](https://healthchecks.io) with a 7 day period and 1 day grace. It emails you if the job **stops running at all** (GitHub can disable scheduled workflows), which no failure email can.

## Setup

Works with a Supabase project you own (you need its database connection string). **Lovable Cloud projects don't give you one**, so this can't back them up until the app is moved to your own Supabase project.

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
- **Testing as a superuser proves nothing.** On Supabase you restore as `postgres`, which is not a superuser. A test that restores as a superuser passes even when the real restore fails: the dump's default privileges for `supabase_admin` stop a real restore with "permission denied to change default privileges". The restore test runs as a non-superuser `postgres`, so it hits the same walls you would.
- **Test what you stored.** The test decrypts the uploaded file instead of reusing the plain copy, so a wrong passphrase or a broken archive turns the job red.
- **Restore order.** Restoring `public` before the users fails on foreign keys to `auth.users`, and creating triggers before the data makes them fire on every restored row.

## Compared with other tools

- **Supabase's own backups**: daily on paid plans. They stay inside Supabase, and nothing tells you whether your RLS changed.
- **[ReviveDB](https://revivedb.dev)**: hosted, also restore-tests, and backs up Storage and Edge Functions (this one has no Edge Functions, and Storage only up to a few hundred MB). Free for one project.
- **[backupdrill](https://www.npmjs.com/package/backupdrill)**: open-source CLI for backups and restore drills, including Storage.
- **[rlsgrid](https://github.com/matte97p/rlsgrid)**: tests cross-user access with synthetic data and a config file; more thorough if you want to describe your access rules. The cross-user test here needs no setup and uses the real rows of the restored copy.
- **This repo**: no service to trust with your database URL, and the two checks I haven't seen elsewhere: the week-over-week alert when `anon` gains access, and the logged-out visitor test.

If you have gigabytes in Storage, use one of the others for the files, or both.

## Background

I built this for my own live app with a lot of help from Claude (AI): most of the SQL and shell was written in that back-and-forth. Every check above was run against my own app's real database before it went in here, and the change alert, the cross-user test and the Storage check were also tested on purpose with a broken copy, to see them turn red.

I wrote about checking it: [I had a backup for my Supabase app. Then I actually tried to open it.](https://dev.to/kushoevskiv/i-had-a-backup-for-my-supabase-app-then-i-actually-tried-to-open-it-he7)

How the restore test works, and the triggers it showed I'd never backed up: [I added a restore test to my Supabase backups](https://dev.to/kushoevskiv/i-added-a-restore-test-to-my-supabase-backups-it-showed-two-triggers-id-never-backed-up-3nlj)

More on securing Supabase apps: [security audit case study](https://gist.github.com/kushoevskiv/2b903ab2c462d27de8d68fcce764a2b1)

If you'd rather have someone else do it: I check Lovable and Bolt apps before they move to their own Supabase (migration plan, RLS check, written report): [Upwork project](https://www.upwork.com/services/product/development-it-a-migration-plan-and-security-check-for-your-lovable-or-bolt-app-2128690955568483021)

## License

MIT
