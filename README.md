# Supabase encrypted backup (GitHub Actions)

A weekly, encrypted backup of your Supabase database that **you** control, and every run **restores it into an empty Postgres to prove it actually opens**. Free, runs on GitHub Actions, about 15 minutes to set up.

Useful if you are on the Supabase free plan, or if you built your app with Lovable, Bolt, Cursor or similar and have never thought about backups.

## What it backs up

- All your tables (`public` schema): data, RLS policies, functions, triggers, and grants (who can read, write or call what)
- Your users (`auth.users`, `auth.identities`), so people can still log in after a restore
- The triggers on `auth.users` (like "create a profile on signup"). They live in the `auth` schema, so a plain `public` dump misses them and new signups silently stop working after a restore.
- `extras.sql`: your cron jobs (pg_cron), which tables are on realtime, and your storage buckets and storage policies. These live outside `public`, so a `public` dump silently drops them.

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
OK: privileges, RLS and policies match the live database (293 rows).

If anything doesn't come back, the job turns red. The test runs after the upload, so a failing test never costs you the backup itself. The restore follows the order that avoids the usual traps: table definitions first, then users, then your data, and keys, triggers and policies last, so a signup trigger can't fire during the restore and create duplicate rows.

**Not included:** other schemas you created yourself. If an RLS policy calls a helper function in another schema (say `private.is_admin()`), add that schema to the dump with another `-n`, or the restore test fails on that policy. Also not included: Edge Functions and their secrets, Auth settings, and the files in Supabase **Storage** (uploaded images, documents). `pg_dump` only copies the database. If your app stores user files, back those up separately.

## Weekly security report

Every run also checks the live database and writes a report on the Summary page:

- **Security scan**, in the spirit of Supabase's security advisor: tables anon can reach with RLS off, views that expose `auth.users`, views that skip RLS (no `security_invoker`), write policies open to everyone, `security definer` functions without a fixed `search_path`, `security definer` functions anon can call, and public storage buckets.
- **Changes since the last backup**: every privilege, RLS flag and policy is compared with last week's backup. Risky changes turn the job red: RLS turned off on a table, `anon` gaining access to something that already existed (a `revoke` undone), or a write policy open to everyone. Everything else is listed for review.

- **What a logged-out visitor can read**: on the restored copy (never on your live database) the job becomes `anon`, the role your public key uses, and tries every table and view. You get a table like this, from my own app:

| table | rows a visitor can read | total rows | columns a visitor can read |
|---|---|---|---|
| `user_films` | 0 | 562 |  |
| `profiles` | **6** | 6 | id, username, display_name, avatar_url, ... |
| `user_stats` | **4** | 5 | user_id, stats, updated_at |

  Existing scanners check that RLS is *on*. This checks what it actually *lets through*.

Useful when an AI tool edits your database for you: a policy that quietly got wider shows up the next Sunday instead of never.

Example from my app:

| level | check | object | detail |
|---|---|---|---|
| INFO | RLS on but no policy | `film_meta` | only service_role can use this table (fine if intended) |
| INFO | security definer callable by anon | `username_available(text)` | runs with its owner's rights; check it only does what a visitor may do |

No changes in privileges, RLS or policies.

### Alerts (optional)

A failed or red run already emails you through GitHub. For faster alerts add any of these secrets:

- `DISCORD_WEBHOOK_URL`: Discord channel -> Edit Channel -> Integrations -> Webhooks -> New Webhook -> Copy URL
- `TELEGRAM_BOT_TOKEN` and `TELEGRAM_CHAT_ID`: create a bot with @BotFather, send it a message, then read your chat id from `https://api.telegram.org/bot<token>/getUpdates`
- `HEALTHCHECK_URL`: a free check on [healthchecks.io](https://healthchecks.io) with a 7 day period and 1 day grace. It emails you if the job **stops running at all** (GitHub can disable scheduled workflows), which no failure email can.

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
- **Testing as a superuser proves nothing.** On Supabase you restore as `postgres`, which is not a superuser. A test that restores as a superuser passes even when the real restore fails: the dump's default privileges for `supabase_admin` stop a real restore with "permission denied to change default privileges". The restore test runs as a non-superuser `postgres`, so it hits the same walls you would.
- **Test what you stored.** The test decrypts the uploaded file instead of reusing the plain copy, so a wrong passphrase or a broken archive turns the job red.
- **Restore order.** Restoring `public` before the users fails on foreign keys to `auth.users`, and creating triggers before the data makes them fire on every restored row.

## Background

I built this for my own live app and wrote about checking it: [I had a backup for my Supabase app. Then I actually tried to open it.](https://dev.to/kushoevskiv/i-had-a-backup-for-my-supabase-app-then-i-actually-tried-to-open-it-he7)

How the restore test works, and the triggers it showed I'd never backed up: [I added a restore test to my Supabase backups](https://dev.to/kushoevskiv/i-added-a-restore-test-to-my-supabase-backups-it-showed-two-triggers-id-never-backed-up-3nlj)

More on securing Supabase apps: [security audit case study](https://gist.github.com/kushoevskiv/2b903ab2c462d27de8d68fcce764a2b1)

## License

MIT
