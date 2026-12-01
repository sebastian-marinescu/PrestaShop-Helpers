# PrestaShop Helpers — CLI Upgrade, Backup & Staging-Sync Toolkit

[![PrestaShop](https://img.shields.io/badge/PrestaShop-8.x%20%7C%209.x-DF0067?logo=prestashop&logoColor=white)](https://www.prestashop-project.org/)
[![Shell](https://img.shields.io/badge/Shell-Bash%20%2B%20PHP%20CLI-4EAA25?logo=gnu-bash&logoColor=white)](#requirements-compatibility--security)
[![Platform](https://img.shields.io/badge/Platform-Linux%20%7C%20FreeBSD-0078D6)](#requirements-compatibility--security)
[![Lint](https://github.com/sebastian-marinescu/PrestaShop-Helpers/actions/workflows/lint.yml/badge.svg)](https://github.com/sebastian-marinescu/PrestaShop-Helpers/actions/workflows/lint.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

A production-tested **PrestaShop CLI upgrade, backup/restore, and staging synchronization toolkit** built with portable Bash and PHP CLI helpers.

Designed to replace fragile Back-Office web upgrades and manual migration checklists, **PrestaShop Helpers** automates safe, reproducible **PrestaShop 8.x & 9.x core upgrades** via the official **Update Assistant (`autoupgrade`) CLI** — complete with pre-flight override & module compatibility audits, nested theme-archive diffing, fast backups without `img/`, smart maintenance mode, HTTP smoke tests, Git branch alignment, and a zero-transfer Production-to-Staging sync workflow.

---

## Table of Contents

- [Why PrestaShop Helpers?](#why-prestashop-helpers)
- [Key Features](#key-features)
- [Upgrade Workflow (Staging → Production)](#upgrade-workflow-staging--production)
- [Quick Start](#quick-start)
- [Command Reference](#command-reference)
- [Repository Overview](#repository-overview)
- [Requirements, Compatibility & Security](#requirements-compatibility--security)
- [Frequently Asked Questions (FAQ)](#frequently-asked-questions-faq)
- [License](#license)

---

## Why PrestaShop Helpers?

Upgrading and maintaining live PrestaShop stores often breaks in the same predictable places:

- **Back-Office UI timeouts & inconsistent runs:** Web-based upgrades can time out mid-migration or download different artifacts between Staging and Production. `ps-upgrade.sh` drives the official `autoupgrade` CLI from a single verified, SHA256-tracked release ZIP.
- **Multi-gigabyte `img/` bottlenecks:** Backing up or syncing tens of gigabytes of product images makes every test cycle painful. This toolkit excludes `img/` from upgrade backups and uses Apache rewrite rules on Staging to fall back to Production images on the fly.
- **Web PHP vs. CLI PHP mismatches:** Shared and managed servers frequently run a different default `php` binary on the CLI than in PHP-FPM/Apache. The toolkit queries the web server's live PHP version via `env-check.php` and injects a `php` shim so every internal `autoupgrade` step runs on the exact matching PHP binary.
- **PrestaShop 8 → 9 breaking changes:** Strict PHP return types on overridden controllers, removed core classes, legacy module calls, and parent-theme updates are caught *before* touching the database via token-based static analysis and automated child-theme diff reports.
- **SQL-only migration traps:** Legacy SQL-only scripts skip PrestaShop's PHP upgrade callbacks. Using the official Update Assistant CLI guarantees both SQL and PHP data migrations execute properly.

---

## Key Features

### PrestaShop Upgrade Toolkit (`ps-upgrade.sh`)

- **Official Update Assistant CLI Engine:** Wraps `modules/autoupgrade/bin/console update:start --channel=local` and fetches official PrestaShop 8.x (Open Source) and 9.x (Classic Edition) release packages from `https://api.prestashop-project.org` with MD5 and SHA256 verification.
- **Identical Release Reproducibility:** Downloads and verifies the release archive once into `<BACKUP_DIR>/ps-upgrade/releases/`, ensuring Production runs the exact same ZIP previously verified on Staging.
- **Pre-Upgrade Checks & Actionable Markdown Reports (`check` / `report`):**
  - **Web vs. CLI PHP Matching:** Probes `helper/env-check.php` (protected by `ENV_CHECK_TOKEN`) to match the web server's PHP version and required extensions (`curl`, `dom`, `fileinfo`, `gd`, `iconv`, `intl`, `json`, `mbstring`, `openssl`, `pdo_mysql`, `simplexml`, `zip`).
  - **Environment & Integrity Gates:** Checks disk space, inodes, Git working-tree cleanliness, `autoupgrade` version, and PrestaShop core file checksums.
  - **PHP Override Compatibility Analyzer (`lib/ps-tools.php`):** Token-based PHP inspection detects incompatible method signatures, removed parent core classes, and modified core methods against the target PrestaShop release.
  - **Module Compatibility Audit:** Evaluates `ps_versions_compliancy`, checks staged compatible module archives inside theme packages, and integrates `update:check-modules`.
  - **Nested Theme Archive Indexer & Child-Theme Diffs (`theme-index`):** Automatically indexes nested ThemeForest / theme ZIP packages, tracks theme-module changes, and produces checklist-ready child-theme template/module diff reports with CR-normalized 3-way `git merge-file` conflict checks, ready-to-run `diff` commands, and collapsible inline diffs.
- **Fast Verified Backups & Restores (`ps-backup.sh` / `ps-restore.sh`):**
  - Archives the document root (`files.tar.gz`) excluding `img/`, `.git/`, `var/cache/`, `var/logs/`, `var/sessions/`, and `autoupgrade` working folders.
  - Creates a full consistent database dump (`db.sql.gz` via `--single-transaction --routines --triggers`) plus a SHA256 `manifest.json` with automatic retention rotation (`BACKUP_KEEP`).
  - One-command restore verifies checksums, restores files with `rsync --delete` (leaving `img/`, `.git/`, and `helper/` untouched), drops and re-imports all tables cleanly, and resets caches.
- **Smart Maintenance Mode (`maintenance on|off|status`):** Toggles `PS_SHOP_ENABLE`, automatically whitelists your SSH client IP, the server's own IP (for smoke tests), `MAINTENANCE_IPS`, and existing entries, and restores exact original values on completion or recovery.
- **Post-Upgrade Verification & Git Workflow:** Preserves configured files (`UPGRADE_PRESERVE_FILES`, e.g. `.htaccess`, `robots.txt`, `img/.htaccess`), clears Symfony cache and PHP-FPM OPcache, runs HTTP smoke tests (`smoke` across home, category, product, cart, and Admin login), supports `--git-pre-merge=<ref>` for coordinated major theme + core upgrades, and compares Production against the tested Staging Git branch.
- **Production Fail-Safes:** Auto-detects Staging vs. Production via physical paths (defaulting safely to **Production** when unconfigured), requires `--production` plus interactive domain confirmation on live shops, supports `--dry-run`, and prevents overlapping runs with lockfiles.

### Production-to-Staging Synchronization (`sync-prod-to-staging.sh`)

- **Dual Safety Database Backups:** Automatically dumps both Production and Staging databases before making changes, retaining the 3 newest backups per environment and pruning backups older than 7 days.
- **Optimized Database Replication:** Optionally skips heavy log and statistics row data (`ps_log`, `ps_connections`, `ps_guest`, etc.) while keeping table schemas intact (up to 90% faster), rewrites shop URLs (`ps_shop_url` and `ps_configuration`), overrides `PS_SHOP_EMAIL` with `DEVELOPER_EMAIL`, and disables Production-only modules (`DISABLE_MODULES_ON_STAGING`).
- **Zero-Transfer Image Fallback:** Configures Staging `.htaccess` and `img/.htaccess` so missing product/CMS images seamlessly redirect to Production without copying gigabytes of media. Includes `--htaccess-only` to re-apply rewrite rules immediately after PrestaShop regenerates `.htaccess`.
- **WIP & Git Safety:** Preserves Staging-only WIP modules (`AUTO_PRESERVE_STAGING_ONLY_MODULES`), leaves Git submodules intact, aligns the active Staging Git branch with its remote, and mirrors gitignored `vendor/` and module `vendor/` directories safely.

### PrestaShop 8 → 9 Upgrade Runbook (`ps-9-upgrade-runbook.md`)

- A project-agnostic, field-tested English guide documenting branch preparation strategy, **13 PrestaShop 9 breaking changes & pitfalls** (root `index.php` Symfony front controller, strict return types, dropped `meta_keywords` columns, removed `Tools::displayPrice()` / `Tools::encrypt()` / `_CAN_LOAD_FILES_`, `AbstractLazyArray::offsetSet(..., true)`, null controller in Symfony Module Manager, Smarty 5 changes, `ps_mbo` stability, OPcache race conditions), a one-pass CLI module crash scanner, a Staging QA checklist, and Production rollout & rollback playbooks.

---

## Upgrade Workflow (Staging → Production)

```mermaid
flowchart LR
    S1["Staging: sync-prod-to-staging.sh"] --> S2["Staging: ps-upgrade.sh check / report"]
    S2 --> S3["Staging: ps-upgrade.sh upgrade"]
    S3 --> S4["Test Storefront, Checkout & Back Office"]
    S4 -->|"Issue found"| S5["Staging: ps-upgrade.sh restore latest"]
    S5 --> S2
    S4 -->|"Verified"| S6["Push upgrade/ps-VERSION Branch"]
    S6 --> P1["Production: ps-upgrade.sh upgrade --production"]
    P1 --> P2["Compare Branch, Smoke Tests & Logs"]
    P2 -->|"Match & OK"| P3["Fast-Forward Master & Disable Maintenance"]
    P2 -->|"Error"| P4["Production: ps-upgrade.sh restore"]
```

---

## Quick Start

### 1. Install into Your Shop Root

Add `PrestaShop-Helpers` as a Git submodule inside your PrestaShop root directory (`helper/`), or clone it there:

```bash
cd /path/to/prestashop
git submodule add git@github.com:sebastian-marinescu/PrestaShop-Helpers.git helper
```

### 2. Configure `.env` & Permissions

Copy `.env.example` to `.env` inside `helper/` on your server and restrict its permissions:

```bash
cd /path/to/staging/helper
cp .env.example .env
chmod 600 .env
chmod +x ps-upgrade.sh ps-backup.sh ps-restore.sh sync-prod-to-staging.sh
```

A minimal `.env` configuration only needs your environment paths (everything else — `ADMIN_DIR`, `THEME_NAME`, `THEME_PARENT`, `THEME_MODULES`, `PHP_BIN`, `WEB_PHP_VERSION`, and `ENV_CHECK_TOKEN` — is auto-detected):

```dotenv
PROD_DIR=/path/to/production
STAGING_DIR=/path/to/staging
BACKUP_DIR=/path/to/backups          # Must be outside the web document root
PROD_DOMAIN=example.com
STAGING_DOMAIN=staging.example.com
SMOKE_HTTP_AUTH="user:password"      # Optional: Basic Auth credentials on Staging
```

### 3. Verify Environment Detection

```bash
./ps-upgrade.sh info
./ps-upgrade.sh versions
```

### 4. Run a Patch / Minor Upgrade (Example: `8.2.x → 8.2.9`)

```bash
# --- STAGING ---------------------------------------------------------------
cd /path/to/staging/helper
./sync-prod-to-staging.sh              # Fresh Production copy on Staging
./ps-upgrade.sh check --to=8.2.9       # Pre-flight checks (no modifications)
./ps-upgrade.sh backup                 # Recommended one-time restore drill
./ps-upgrade.sh restore latest         # Verify rollback works before upgrading
./ps-upgrade.sh upgrade --to=8.2.9     # Run upgrade, smoke tests & Git commit

# --- PRODUCTION (uses the exact same verified release ZIP) -----------------
cd /path/to/production/helper
./ps-upgrade.sh check --to=8.2.9
./ps-upgrade.sh upgrade --to=8.2.9 --production
```

### 5. Run a Major Upgrade (Example: `8.2 → 9.x`)

```bash
# Index your parent theme / ThemeForest ZIP packages placed in <BACKUP_DIR>/ps-upgrade/themes/
./ps-upgrade.sh theme-index

# Generate full compatibility + child-theme diff + module report
./ps-upgrade.sh report --to=9

# After preparing your theme/override commit on Staging and testing the upgrade:
./ps-upgrade.sh upgrade --to=9.2.1 --production --git-pre-merge=<THEME_COMMIT>
```

> [!TIP]
> Follow the step-by-step **[PrestaShop 8 → 9 Upgrade Runbook](docs/ps-9-upgrade-runbook.md)** before attempting a major version upgrade.

---

## Command Reference

### `ps-upgrade.sh` Commands

```bash
./ps-upgrade.sh <command> [options]
```

| Command | Modifies Shop? | Description |
|---|---|---|
| `info` | No | Displays auto-detected paths, DB settings, active/parent theme, PHP CLI candidates, Web PHP version, `autoupgrade` status, and maintenance state |
| `versions` | No | Lists available PrestaShop releases with compatibility status (`✅` / `⚠️` / `⛔`); latest per minor line by default (`--all` for full list) |
| `check` | No¹ | Runs all pre-flight checks for a target version (exits with code `1` on blockers) |
| `report` | No¹ | Same as `check`, plus child-theme overrides, theme-module diffs, theme package updates, and `update:check-modules` Markdown checklists |
| `backup` | Backup files | Creates a verified backup set (docroot without `img/` + DB + `manifest.json`). Shortcut: `./ps-backup.sh` |
| `list-backups` | No | Lists available backup sets for the current environment |
| `restore [set\|latest]` | **Yes** | Restores files **and** database from a verified backup set. Shortcut: `./ps-restore.sh` |
| `upgrade` | **Yes** | Runs full upgrade pipeline: checks, maintenance mode, backup, Git branch/pre-merge, `autoupgrade` CLI, file preservation, cache clear, smoke tests, and Git sync |
| `smoke` | No | Runs HTTP smoke tests against homepage, category, product, cart, and Admin login |
| `maintenance on\|off\|status` | Yes / Yes / No | Enables/disables maintenance mode with IP whitelisting and restores original settings on `off` |
| `autoupgrade-update` | **Yes** | Updates `modules/autoupgrade` to the version recommended by PrestaShop |
| `theme-index` | No | Indexes and lists theme/module ZIP packages stored in `<BACKUP_DIR>/ps-upgrade/themes/` |
| `help` | No | Shows CLI help |

¹ `check` and `report` download and verify the target release ZIP into the local cache and `<admin>/autoupgrade/download/` for requirement/override analysis without modifying the live store.

### Common `ps-upgrade.sh` Options

| Option | Description |
|---|---|
| `--to=<version>` | Target version (`8.2.9`, `9.2`, `9`, `latest`, `latest-minor`, `latest-patch`). Opens an interactive menu if omitted |
| `--all` / `--include-prerelease` | Show all patch versions or include Beta/RC releases |
| `--dry-run`, `-d` | Validate everything and print the execution plan without making changes |
| `--yes`, `-y` | Auto-confirm standard prompts (never bypasses `--production`, domain input, or critical `JA` confirmations) |
| `--production` | Required for mutating commands on Production; prompts for domain confirmation (`--confirm-domain=<domain>` for automation) |
| `--git-pre-merge=<ref>` | Runs `git merge --ff-only <ref>` after backup & maintenance mode (e.g., for prepared major theme commits) |
| `--allow-dirty` / `--no-git` | Allow uncommitted Git changes (skips auto-commit) or disable Git integration completely |
| `--skip-backup` | Skip pre-upgrade backup (allowed on **Staging only**) |
| `--theme-old=<zip\|git-ref>` / `--theme-new=<zip>` | Override comparison bases for the `report` child-theme diff |
| `--refresh` / `--verbose`, `-v` | Bypass the 60-minute release API cache / print unchanged overrides and full lists |
| `--version`, `-V` | Print the toolkit version (`PSU_VERSION`) and exit |

### `sync-prod-to-staging.sh` Commands

```bash
./sync-prod-to-staging.sh                  # Full Staging sync (Git, DB, vendor/, .htaccess fallback)
./sync-prod-to-staging.sh --dry-run        # Preview paths, WIP modules, and commands safely
./sync-prod-to-staging.sh --htaccess-only  # Re-apply Staging .htaccess rewrites & image fallback only
```

---

## Repository Overview

### Active Toolkit Scripts

| File | Purpose | Docs |
|---|---|---|
| `ps-upgrade.sh` | Main PrestaShop CLI Upgrade Toolkit: audits, reports, backups, maintenance, upgrades, smoke tests, and Git sync | [docs/ps-upgrade.md](docs/ps-upgrade.md) |
| `ps-backup.sh` / `ps-restore.sh` | Convenience wrappers for `ps-upgrade.sh backup` and `ps-upgrade.sh restore` | [docs/ps-upgrade.md](docs/ps-upgrade.md#7-backup--restore) |
| `sync-prod-to-staging.sh` | Synchronizes Staging from Production (Git alignment, optimized DB sync, WIP preservation, `vendor/`, `.htaccess` image fallback) | [docs/sync-prod-to-staging.md](docs/sync-prod-to-staging.md) |
| `env-check.php` | Token-protected endpoint queried by `ps-upgrade.sh` to detect web server PHP version, extensions, and server IP | [docs/ps-upgrade.md](docs/ps-upgrade.md#3-setup--env) |
| `reset_opcache.php` | Token-protected endpoint to reset PHP-FPM / web server OPcache via HTTP after upgrades or Staging syncs | – |
| `.env.example` | Documented configuration template for both `sync-prod-to-staging.sh` and `ps-upgrade.sh` | [.env.example](.env.example) |

### Documentation & Runbooks

| Document | Language | Audience & Scope |
|---|---|---|
| [docs/ps-9-upgrade-runbook.md](docs/ps-9-upgrade-runbook.md) | English | **PrestaShop 8 → 9 Upgrade Runbook:** branch strategy, 13 common PS 9 breaking changes, CLI module diagnostic snippet, QA checklist, and rollout/rollback playbook |
| [docs/ps-upgrade.md](docs/ps-upgrade.md) | English | **Complete `ps-upgrade.sh` Reference:** architecture, all `.env` variables, CLI commands, Patch/Major workflows, backup layout, report symbols, and troubleshooting |
| [docs/sync-prod-to-staging.md](docs/sync-prod-to-staging.md) | English | **Staging Sync Guide:** feature breakdown, `.env` configuration, dry-run validation, and `--htaccess-only` recovery |
| [CHANGELOG.md](CHANGELOG.md) | English | Release history following Keep a Changelog & Semantic Versioning |

### Toolkit Internals (`lib/`)

| File | Responsibility |
|---|---|
| `lib/ps-common.sh` | Portable GNU/BSD helpers, environment auto-detection, fail-safes, locking, logging, and database wrappers |
| `lib/ps-releases.sh` | Official PrestaShop Release API client (60-minute cache), interactive version menu, MD5/SHA256 verification |
| `lib/ps-maintenance.sh` | Maintenance mode toggle with automatic IP whitelisting and original-state persistence |
| `lib/ps-backup.sh` | Docroot `tar.gz` (excluding `img/`), `db.sql.gz` dumps, SHA256 `manifest.json`, rotation, and `rsync --delete` restore |
| `lib/ps-reports.sh` | Pre-flight blockers/warnings, theme-package indexing, child-theme 3-way merge & diff reports, and module audits |
| `lib/ps-tools.php` | CLI-only PHP helper for JSON/XML/YAML parsing, nested ZIP inspection, core checksum verification, and token-based PHP override analysis |

### Archived Legacy Scripts

Older standalone scripts from earlier PrestaShop workflows (`backup.sh`, `backup-db.sh`, `backup-database.php`, `common.sh`, `get-sql-migrations.sh`, `run-sql-migrations.sh`, `img-from-thumb.sh`, `missing-images.txt`, and `test-mailer-2023.php`) have been moved to [`archive/`](archive/README.md) for historical reference. They are not required by the active toolkit and should not be used for upgrades — see [`archive/README.md`](archive/README.md) for details.

---

## Requirements, Compatibility & Security

- **Operating System:** Linux (GNU userland) or FreeBSD (BSD userland, including anchored root excludes for `bsdtar`).
- **Shell & CLI Tools:** `bash`, `mysql` / `mysqldump` (or `mariadb` / `mariadb-dump`), `tar`, `gzip`, `rsync`, `curl`, `git`.
- **PHP & Update Assistant:** A PHP CLI binary matching the web server's `major.minor` version (with `zip`, `tokenizer`, `json`, and standard PrestaShop extensions) and `modules/autoupgrade` installed (updatable via `./ps-upgrade.sh autoupgrade-update`).
- **Web Hardening:**
  - `helper/.htaccess` disables directory indexes (`Options -Indexes`) and blocks HTTP access to `.env`, `.sh`, `.sql`, `.gz`, `.log`, `.dbconf`, and `.bak` files while allowing `env-check.php` and `reset_opcache.php` through Basic Auth.
  - `helper/lib/.htaccess`, `helper/docs/.htaccess`, and `helper/archive/.htaccess` deny all direct HTTP requests (`lib/` and `ps-tools.php` are CLI-only, and documentation/archived scripts are not web-accessible).
  - Both `env-check.php` and `reset_opcache.php` require a 16+ character `ENV_CHECK_TOKEN` (verified via `hash_equals()`) and send `X-Robots-Tag: noindex, nofollow`.
  - Database credentials are never written to logs (passed via a temporary `chmod 600` defaults file), and all backups, release archives, logs, and reports are stored outside the web root in `<BACKUP_DIR>/ps-upgrade/`.

---

## Frequently Asked Questions (FAQ)

<details>
<summary><strong>How is <code>ps-upgrade.sh</code> different from running Update Assistant in the PrestaShop Back Office?</strong></summary>

`ps-upgrade.sh` executes the official `modules/autoupgrade/bin/console` engine under the exact PHP version used by your web server, eliminating browser/PHP-FPM timeouts, verifying MD5/SHA256 release archives once for both Staging and Production, backing up files (without `img/`) + DB independently, running pre-flight override/theme analyses, and automating smoke tests and Git tracking.
</details>

<details>
<summary><strong>Why are <code>img/</code> files excluded from upgrade backups and Staging syncs?</strong></summary>

Product and CMS images often account for 90%+ of a store's disk footprint while PrestaShop core upgrades do not replace catalog images. Excluding `img/` keeps `backup` and `restore` operations fast and small, while `sync-prod-to-staging.sh` uses Apache rewrite rules in `img/.htaccess` to serve missing images directly from Production.
</details>

<details>
<summary><strong>What if the server's default <code>php</code> CLI binary differs from the web server's PHP version?</strong></summary>

`ps-upgrade.sh` queries `helper/env-check.php` over HTTPS to read the active Web PHP version, locates the matching CLI binary automatically (or uses `PHP_BIN` from `.env`), and prepends a temporary `php` shim to `PATH` so sub-processes spawned by `autoupgrade` also use the right version.
</details>

<details>
<summary><strong>Can I use this toolkit to upgrade from PrestaShop 8.2 to PrestaShop 9?</strong></summary>

Yes. `ps-upgrade.sh` supports both patch/minor upgrades (`8.2.x → 8.2.y`) and major upgrades (`8.x → 9.x`), including nested parent-theme archive indexing, child-theme 3-way merge diffing, override signature checking, and `--git-pre-merge` for coordinating theme updates with the core upgrade. See [docs/ps-9-upgrade-runbook.md](docs/ps-9-upgrade-runbook.md) for the full PrestaShop 9 checklist.
</details>

<details>
<summary><strong>Why are <code>get-sql-migrations.sh</code> and <code>run-sql-migrations.sh</code> deprecated?</strong></summary>

PrestaShop upgrades include PHP migration callbacks in addition to raw SQL files. Running SQL migrations alone leaves database state inconsistent. Both scripts have been moved to [`archive/`](archive/README.md) — always use `ps-upgrade.sh`, which runs the official `autoupgrade` CLI upgrade pipeline.
</details>

---

## License

MIT License — Copyright © 2020–2026 [Sebastian G. Marinescu](LICENSE).
