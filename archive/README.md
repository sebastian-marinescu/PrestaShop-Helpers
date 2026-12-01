# Archived Legacy Scripts

This directory preserves older standalone helper scripts from earlier PrestaShop workflows for **historical reference only**. None of these files are used or required by the active toolkit in the repository root.

> [!WARNING]
> **Do NOT use `get-sql-migrations.sh` or `run-sql-migrations.sh` for PrestaShop upgrades.**
> Those scripts only apply raw `.sql` migration files and skip essential PHP upgrade callbacks, leaving PrestaShop database state inconsistent. Always use [`../ps-upgrade.sh`](../docs/ps-upgrade.md), which runs the official Update Assistant (`autoupgrade`) CLI.

## Archived Files

| File(s) | Historical Purpose | Superseded By |
|---|---|---|
| `get-sql-migrations.sh`, `run-sql-migrations.sh` | **Deprecated** SQL-only upgrade migration helpers | [`ps-upgrade.sh`](../docs/ps-upgrade.md) (official `autoupgrade` CLI) |
| `backup.sh`, `common.sh` | Legacy Git auto-commit backup script and its shared Bash color/helper file | [`ps-upgrade.sh`](../docs/ps-upgrade.md) / standard Git workflows |
| `backup-db.sh`, `backup-database.php` | Earlier standalone database dump scripts | [`ps-upgrade.sh backup`](../docs/ps-upgrade.md#7-backup--restore) / `ps-backup.sh` |
| `img-from-thumb.sh`, `missing-images.txt` | Historical utility to recreate missing original product images from thumbnail variants | Zero-transfer Apache image fallback in [`sync-prod-to-staging.sh`](../docs/sync-prod-to-staging.md) |
| `test-mailer-2023.php` | Legacy standalone script for testing PHP `mail()` and PrestaShop `Mail::Send()` | Built-in PrestaShop Back-Office test email (`Advanced Parameters → E-mail`) |

## Security Note

Direct HTTP access to this directory is blocked via [`archive/.htaccess`](.htaccess) (`Require all denied` / `Deny from all`).

Back to the main documentation: [`../README.md`](../README.md)
