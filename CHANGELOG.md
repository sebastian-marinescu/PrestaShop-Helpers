# Changelog

All notable changes to **PrestaShop Helpers** will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.0.0] - 2026-12-01

### Added
- **PrestaShop Upgrade Toolkit (`ps-upgrade.sh`, `ps-backup.sh`, `ps-restore.sh`, `lib/*`):**
  - Safe, repeatable PrestaShop 8.x & 9.x core upgrades driven by the official Update Assistant (`autoupgrade`) CLI.
  - Official PrestaShop distribution API integration (`api.prestashop-project.org`) with 60-minute caching, MD5 + SHA256 release verification, and single-ZIP reproducibility across Staging and Production.
  - Pre-flight audits and interactive Markdown checklist reports (`check`, `report`) covering Web vs. CLI PHP matching (`env-check.php` + automatic `php` shim), disk space/inodes, Git state, core checksum integrity, token-based PHP override signature analysis (`lib/ps-tools.php`), module `ps_versions_compliancy`, and nested theme-archive indexing (`theme-index`) with CR-normalized 3-way `git merge-file` child-theme diffs.
  - Fast verified backup & restore (`backup`, `list-backups`, `restore`) excluding `img/`, with SHA256 `manifest.json`, automatic retention rotation (`BACKUP_KEEP`), and `rsync --delete` rollback.
  - Smart maintenance mode (`maintenance on|off|status`) with automatic SSH/server IP whitelisting and original-state restoration.
  - Post-upgrade file preservation (`UPGRADE_PRESERVE_FILES`), Symfony/OPcache clearing, HTTP smoke tests (`smoke`), `--git-pre-merge`, `--dry-run`, `--version` / `-V`, and Production domain confirmation fail-safes.
  - Portable support for both Linux (GNU) and FreeBSD (BSD userland, including anchored `bsdtar` excludes).
- **Production-to-Staging Sync (`sync-prod-to-staging.sh`):**
  - Automated Staging refresh with dual pre-sync DB backups, optimized DB replication, URL/email overrides, WIP Staging-only module preservation, Git submodule protection, `vendor/` + module `vendor/` sync, zero-transfer Apache image fallback, and `--htaccess-only` fast repair mode.
- **Documentation & CI:**
  - Comprehensive English documentation in [`docs/`](docs/ps-upgrade.md), including the [PrestaShop 8 → 9 Upgrade Runbook](docs/ps-9-upgrade-runbook.md) and [Staging Sync Guide](docs/sync-prod-to-staging.md).
  - GitHub Actions lint workflow (`.github/workflows/lint.yml`) running `bash -n`, `shellcheck`, and `php -l`.

### Security
- Protected `reset_opcache.php` and `env-check.php` with `ENV_CHECK_TOKEN` (`hash_equals`) and `X-Robots-Tag: noindex, nofollow`.
- Hardened `.htaccess` rules across root (blocking `.env`, `.sh`, `.sql`, `.gz`, `.log`, `.dbconf`, `.bak`), `lib/`, `docs/`, and `archive/`.

### Deprecated / Archived
- Moved legacy standalone scripts (`get-sql-migrations.sh`, `run-sql-migrations.sh`, `backup.sh`, `backup-db.sh`, `backup-database.php`, `common.sh`, `img-from-thumb.sh`, `missing-images.txt`, `test-mailer-2023.php`) to [`archive/`](archive/README.md).
