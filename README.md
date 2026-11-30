# Supabase encrypted backup (GitHub Actions)

A weekly, encrypted backup of your Supabase database that **you** control. Free, runs on GitHub Actions, about 15 minutes to set up.

Useful if you are on the Supabase free plan, or if you built your app with Lovable, Bolt, Cursor or similar and have never thought about backups.

## What it backs up

- All your tables (`public` schema): data, RLS policies, functions, triggers
- Your users (`auth.users`, `auth.identities`), so people can still log in after a restore

The result is encrypted with AES256 and kept for 90 days as a GitHub Actions artifact.

**Not included:** files in Supabase **Storage** (uploaded images, documents). `pg_dump` only copies the database. If your app stores user files, back those up separately.

## Setup

1. Create a **private** GitHub repository (or use your app's repo if it is private).
2. Copy [`weekly-backup.yml`](weekly-backup.yml) to `.github/workflows/weekly-backup.yml`.
3. Add two secrets in Settings -> Secrets and variables -> Actions:
   - `SUPABASE_DB_URL`: Supabase -> Connect -> **Session pooler** connection string, with your database password
   - `BACKUP_PASSPHRASE`: a long random password. Save it in a password manager. Without it the backup can't be opened.
4. Check your Postgres version (Supabase -> Project Settings -> Infrastructure) and change `PG_MAJOR` in the workflow if it is not 17.
5. Actions tab -> weekly-backup -> **Run workflow**. It should finish green and show an artifact.

## Then actually open it

This is the step most people skip. Follow [RESTORE.md](RESTORE.md): download, decrypt, count the rows with [`verify.sh`](verify.sh) and compare them with your live database.

## Why each detail matters

- **Matching pg_dump version.** An older pg_dump refuses to dump a newer server, so the workflow installs the right client.
- **Users are in a different schema.** Dumping only `public` gives you all the data and nobody who can log in.
- **Encryption.** The dump contains every user's email. Artifacts can be downloaded by anyone with access to the repo.
- **`if-no-files-found: error`.** If the dump fails, the job goes red instead of quietly uploading nothing.

## Background

I built this for my own live app and wrote about checking it: [I had a backup for my Supabase app. Then I actually tried to open it.](https://dev.to/kushoevskiv/i-had-a-backup-for-my-supabase-app-then-i-actually-tried-to-open-it-he7)

More on securing Supabase apps: [security audit case study](https://gist.github.com/kushoevskiv/2b903ab2c462d27de8d68fcce764a2b1)

## License

MIT
