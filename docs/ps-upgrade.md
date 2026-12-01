# PrestaShop Upgrade Toolkit (`ps-upgrade.sh`)

Safe, repeatable PrestaShop core upgrades from the command line. The toolkit handles:

- **Pre-flight checks & reports:** environment, PHP, disk space/inodes, Git, core file integrity, overrides, modules, parent theme, and child theme
- **Backups** excluding the large `img/` directory and a **one-command restore**
- **Maintenance mode** with automatic IP whitelisting
- **Core upgrades** via the official **Update Assistant CLI** (`autoupgrade`) using a locally verified release archive
- **Smoke tests**, **Git comparison** between Staging and Production, and complete **logging**

The toolkit is project-agnostic: almost everything is auto-detected. Project-specific settings live exclusively in `.env`.

---

## Contents

1. [Concept](#1-concept)
2. [Requirements](#2-requirements)
3. [Setup & `.env`](#3-setup--env)
4. [Command Reference](#4-command-reference)
5. [Workflow: Patch / Minor Upgrade (Staging → Production)](#5-workflow-patch--minor-upgrade-staging--production)
   - [First-Time Setup & Pre-Flight Checklist](#51-first-time-setup--pre-flight-checklist)
6. [Workflow: Major Upgrade incl. Theme (e.g. 8.2 → 9.x)](#6-workflow-major-upgrade-incl-theme-eg-82--9x)
7. [Backup & Restore](#7-backup--restore)
8. [Report Symbols](#8-report-symbols)
9. [Logs & Reports](#9-logs--reports)
10. [Troubleshooting](#10-troubleshooting)
11. [Using with Other Projects](#11-using-with-other-projects)

---

## 1. Concept

| Aspect | Implementation |
|---|---|
| **Upgrade Engine** | The official Update Assistant CLI (`modules/autoupgrade/bin/console update:start`). This ensures database migrations (both SQL **and** PHP upgrade callbacks) run properly. The legacy scripts in `archive/` (`get-/run-sql-migrations.sh`) only execute SQL and must **not** be used. |
| **Release Source** | Official PrestaShop distribution API (`https://api.prestashop-project.org`), the same source used by the Update Assistant. 8.x is the Open Source edition; 9.x is the "Classic Edition". The API also provides supported PHP version ranges and MD5 checksums. |
| **Reproducibility** | Each release ZIP is downloaded **once**, verified by MD5, and stored with SHA256 checksums in `ps-upgrade/releases/`. Production provably uses the **exact same** archive previously tested on Staging. |
| **Backups** | Managed by the toolkit itself rather than the Update Assistant: a `tar.gz` of the document root excluding `img/` plus a full DB dump and a SHA256 `manifest.json`. |
| **Matching PHP Version** | The toolkit queries the **web server's** live PHP version via `env-check.php` and selects the matching CLI binary. A temporary `php` shim ensures chained internal `autoupgrade` sub-processes (which invoke plain `php`) use the exact same version. |
| **Strategy** | Always upgrade **Staging** first (fresh copy from Production via [`sync-prod-to-staging.sh`](sync-prod-to-staging.md)), verify thoroughly, then run Production with the identical verified ZIP. |

```mermaid
flowchart LR
    S1["sync-prod-to-staging.sh"] --> S2["Staging: ps-upgrade.sh upgrade"]
    S2 --> S3["Test & Review Report"]
    S3 -->|"Issue found"| S4["Staging: restore & fix"]
    S4 --> S2
    S3 -->|"Verified"| S5["Push branch upgrade/ps-VERSION"]
    S5 --> P1["Production: upgrade --production (same ZIP)"]
    P1 --> P2["Compare with tested branch"]
    P2 -->|"Identical"| P3["Fast-forward master, disable maintenance"]
    P2 -->|"Error"| P4["Production: restore"]
```

**What the toolkit deliberately does NOT do:**
- Automatically overwrite theme files or child-theme overrides. It **lists** what needs manual review.
- Automatically rewrite PHP overrides. It flags which ones are affected.
- Clear PrestaShop's Back-Office internal cache settings; it clears `var/cache` and PHP OPcache.

---

## 2. Requirements

- SSH access to the server and `bash` (Linux or FreeBSD; both GNU and BSD userlands are supported)
- CLI tools: `mysql`, `mysqldump` (or `mariadb`, `mariadb-dump`), `tar`, `gzip`, `rsync`, `curl`, `git` (all checked automatically)
- A PHP CLI binary matching the **same major.minor version as the web server**, with `zip`, `tokenizer`, and `json` extensions enabled
- Module `autoupgrade` (Update Assistant) in `modules/autoupgrade` (update via `./ps-upgrade.sh autoupgrade-update`)
- The `helper/` directory placed in the shop root (e.g. as a Git submodule). `helper/env-check.php` and `helper/reset_opcache.php` must be reachable over HTTPS; the required `.htaccess` rules are included in `helper/.htaccess`.

---

## 3. Setup & `.env`

```bash
cd /path/to/staging/helper               # or /path/to/production/helper
cp .env.example .env                     # if not already created (also used by sync-prod-to-staging.sh)
chmod 600 .env
chmod +x ps-upgrade.sh ps-backup.sh ps-restore.sh
./ps-upgrade.sh info                     # displays auto-detected settings
```

Usually this minimal `.env` is all you need:

```dotenv
PROD_DIR=/path/to/production
STAGING_DIR=/path/to/staging
BACKUP_DIR=/path/to/backups
SMOKE_HTTP_AUTH="user:password"          # Optional Basic Auth credentials on Staging (for smoke tests)
```

### All Variables

| Variable | Default | Auto-detected? | Description |
|---|---|---|---|
| `PROD_DIR` / `STAGING_DIR` | – | – | Environment paths used to detect whether the script runs on Staging or Production. Symlinks are resolved automatically. |
| `PS_ENV` | – | ✅ via paths | Forces `staging` or `production`. **Without configuration, Production is assumed** (maximum safety). |
| `PS_ROOT` | `helper/..` | ✅ | Shop document root |
| `ADMIN_DIR` | – | ✅ folder with `themes/new-theme` + `index.php` | Admin directory name |
| `BACKUP_DIR` | `<parent of shop root>/backups` | – | Base folder. The toolkit writes **only** inside `<BACKUP_DIR>/ps-upgrade/`. Must be outside the web root. |
| `BACKUP_KEEP` | `5` | – | Number of backup sets to keep per environment (rotation only affects toolkit sets) |
| `BACKUP_EXCLUDE_PATHS` | – | – | Additional paths to exclude from backups (relative to shop root, space-separated) |
| `MAINTENANCE_IPS` | – | – | Additional IPs whitelisted during maintenance mode (comma-separated), e.g. your browser's IPv6 address |
| `SMOKE_HTTP_AUTH` | – | – | `user:password` for Basic-Auth protected environments (smoke tests) |
| `PHP_BIN` | – | ✅ matching Web PHP | Force a specific PHP CLI binary path |
| `WEB_PHP_VERSION` | – | ✅ via `env-check.php` | Fallback if `env-check.php` is unreachable (e.g. `8.2`) |
| `ENV_CHECK_TOKEN` | – | ✅ auto-generated | Shared token protecting `helper/env-check.php` and `helper/reset_opcache.php` |
| `THEME_NAME` | – | ✅ `shop.theme_name` | Active theme |
| `THEME_PARENT` | – | ✅ `parent:` in `theme.yml` | Parent theme |
| `THEME_MODULES` | – | ✅ `dependencies.modules` in `theme.yml` | Modules bundled with the theme (list or globs, e.g. `"theme_mod* custom_*"`) |
| `THEME_MIN_VERSION_FOR_PS<N>` | – | ✅ via theme packages | Minimum parent-theme version for PrestaShop major N, e.g. `THEME_MIN_VERSION_FOR_PS9=4.8.0` |
| `STAGING_DB_MUST_CONTAIN` | – | – | Additional fail-safe: Staging database name must contain this substring |
| `UPGRADE_PRESERVE_FILES` | `.htaccess robots.txt img/.htaccess` | – | Files restored if modified by the upgrade (the new version is saved in `logs/`) |
| `GIT_COMPARE_EXCLUDE` | `app/config/parameters.php .htaccess img/.htaccess robots.txt` | – | Ignored paths when comparing Production ↔ tested Staging branch |
| `UPGRADE_BRANCH_PREFIX` | `upgrade/ps-` | – | Upgrade branch prefix on Staging |
| `PHP_MEMORY_LIMIT` | `2048M` | – | `memory_limit` for the Update Assistant CLI |
| `PHP_REQUIRED_EXTENSIONS` | `curl dom fileinfo gd iconv intl json mbstring openssl pdo_mysql simplexml zip` | – | PHP extensions checked for both CLI and Web |
| `MYSQL_BIN` / `MYSQLDUMP_BIN` | `mysql` / `mysqldump` | – | Alternative database client binaries (e.g. `mariadb`, `mariadb-dump`) |
| `RELEASES_API_URL` | `https://api.prestashop-project.org` | – | Release API endpoint |

---

## 4. Command Reference

```bash
./ps-upgrade.sh <command> [options]
```

### Commands

| Command | Modifies Shop? | Description |
|---|---|---|
| `info` | No | Shows detected environment: paths, DB, theme, PHP binaries, Web PHP, `autoupgrade`, maintenance status |
| `versions` | No | Available PrestaShop versions with status (`✅` / `⚠️` / `⛔`), latest per minor line (`--all` for all) |
| `check` | No¹ | Pre-flight checks for a target version. Exits with code `1` on blockers. |
| `report` | No¹ | Same as `check`, plus child-theme overrides, theme modules, theme package updates, and `update:check-modules` |
| `backup` | Backup files | Creates a backup set (files without `img/` + DB). Shortcut: `./ps-backup.sh` |
| `list-backups` | No | Lists backup sets for the current environment |
| `restore [set\|latest]` | **Yes** | Restores files **and** DB from a backup set. Shortcut: `./ps-restore.sh` |
| `upgrade` | **Yes** | Runs the full upgrade workflow (see below) |
| `smoke` | No | Smoke tests: homepage, category, product, cart, and Admin login page |
| `maintenance on\|off\|status` | Yes / Yes / No | Controls maintenance mode (`off` restores the original values) |
| `autoupgrade-update` | **Yes** | Installs the PrestaShop-recommended version of Update Assistant (`autoupgrade`) |
| `theme-index` | No | Indexes and lists staged theme packages (`ps-upgrade/themes/*.zip`) |
| `help` | No | Shows CLI help |

¹ `check` and `report` download the release ZIP into the local cache and place a copy in `<admin>/autoupgrade/download/` for prerequisite checks without modifying the live store.

### Options

| Option | Applies to | Description |
|---|---|---|
| `--to=<version>` | `check`, `report`, `upgrade` | Target version: `8.2.9`, `9.2` (latest 9.2.x), `9` (latest 9.x), `latest`, `latest-minor`, `latest-patch`. **Without `--to`, an interactive menu is shown.** |
| `--all` | `versions`, menu | Show all versions instead of only the latest per minor line |
| `--include-prerelease` | `versions`, `check`, `upgrade` | Include Beta / RC releases |
| `--dry-run`, `-d` | `upgrade`, `backup`, `restore`, `autoupgrade-update` | Validate everything and print the plan **without making changes** |
| `--yes`, `-y` | All | Automatically answer standard prompts with "yes". Does **not** bypass `--production` or critical `JA` confirmations. |
| `--production` | `upgrade`, `restore`, `maintenance`, `autoupgrade-update` | **Required** for mutating actions on Production. Also prompts to type the shop domain. |
| `--confirm-domain=<domain>` | Same as `--production` | Non-interactive domain confirmation (for automation) |
| `--allow-dirty` | `check`, `upgrade` | Allow uncommitted Git changes (skips automatic commit) |
| `--skip-backup` | `upgrade` | Skip pre-upgrade backup. **Allowed on Staging only.** |
| `--git-pre-merge=<ref>` | `upgrade` | Runs `git merge --ff-only <ref>` after backup and maintenance mode, e.g. for a prepared theme commit (see §6) |
| `--no-git` | `upgrade` | Disable Git operations (branch, commit, comparison) |
| `--theme-old=<zip\|git-ref>` | `report` | Alternative "old" base for the child-theme report. Default: **installed** files (`themes/<parent>`, `modules/`) |
| `--theme-new=<zip>` | `report` | New theme ZIP. Default: auto-selected from `ps-upgrade/themes/` matching the target version line. Native modules are compared against the release ZIP. |
| `--set=<name>` | `restore` | Backup set name (alternative to positional argument) |
| `--refresh` | Release commands | Bypass the 60-minute release API cache |
| `--verbose`, `-v` | `check`, `report`, `upgrade` | Also display unchanged overrides and full lists |
| `--version`, `-V` | All | Print toolkit version and exit |

### What `upgrade` Does Step by Step

1. **Pre-flight checks** (same as `check`). Aborts on `⛔` blockers; critical findings require typing `JA`, warnings require `y`.
2. **Production confirmation**: requires `--production` plus typing the domain.
3. **Enable maintenance mode**: sets `PS_SHOP_ENABLE=0`, whitelisting your SSH IP, the server's own IP (for smoke tests), `MAINTENANCE_IPS`, and any already-whitelisted IPs.
4. **Backup set**: creates and verifies `files.tar.gz` + `db.sql.gz` + `manifest.json`.
5. **Git**: on Staging, creates branch `upgrade/ps-<version>`, optionally runs `--git-pre-merge`.
6. **Update Assistant**: runs `update:start --channel=local` with `--regenerate-email-templates=0`, `--disable-all-overrides=0`, `--disable-non-native-modules=0`, and `--uninstall-incompatible-modules=0`.
7. **Post-upgrade steps**: compares and restores configured `UPGRADE_PRESERVE_FILES` (`.htaccess`, `robots.txt`, `img/.htaccess`, saving newly generated versions to `logs/`), clears Symfony cache and PHP OPcache.
8. **Verification**: verifies file vs. DB version, runs HTTP smoke tests, checks for new errors in logs, and summarizes module DB changes.
9. **On failure**: keeps the shop in maintenance mode and offers an automatic **restore**.
10. **Git sync**:
    - Staging: commits on the upgrade branch and offers to push.
    - Production: compares against `origin/upgrade/ps-<version>`. If identical, offers to fast-forward `master`.
11. **Disable maintenance mode** (after confirmation), restoring original maintenance settings.

---

## 5. Workflow: Patch / Minor Upgrade (Staging → Production)

Example: `8.2.1 → 8.2.9`.

```bash
# --- STAGING -------------------------------------------------------------
cd /path/to/staging/helper
./sync-prod-to-staging.sh                  # Fresh copy of Production on Staging
./ps-upgrade.sh check                      # Interactive version menu + all checks
./ps-upgrade.sh backup                     # Recommended once: test restore!
./ps-upgrade.sh restore latest             #   (proves rollback works end-to-end)
./ps-upgrade.sh upgrade --to=8.2.9         # Execute the upgrade
#   → Test in browser (checkout, payment methods, emails, PDFs, Back Office)
#   → Commit + push branch upgrade/ps-8.2.9 (prompted by the script)

# --- PRODUCTION (same version, identical verified ZIP) -------------------
cd /path/to/production/helper
./ps-upgrade.sh check --to=8.2.9
./ps-upgrade.sh upgrade --to=8.2.9 --production
```

> [!TIP]
> Always run one backup-and-restore drill (`backup` → `restore latest`) on Staging before your first real upgrade.

### 5.1 First-Time Setup & Pre-Flight Checklist

Before running your first upgrade in a new environment:

- [ ] **1. Configure `.env` on Staging and Production (`staging/helper/.env` & `production/helper/.env`):**
  - `PROD_DIR=/path/to/production`
  - `STAGING_DIR=/path/to/staging`
  - `BACKUP_DIR=/path/to/backups` (must be outside the document root)
  - `SMOKE_HTTP_AUTH="user:pass"` (if Staging uses Apache Basic Auth)
  - Optional: add custom modified files (such as customized CLDR XML files) to `UPGRADE_PRESERVE_FILES` — **never** include `index.php` when upgrading to PrestaShop 9.
- [ ] **2. Stage theme archives (optional for patches, required for major upgrades):**
  - Upload your parent theme ZIP package(s) unmodified into `<BACKUP_DIR>/ps-upgrade/themes/` and run `./ps-upgrade.sh theme-index`.
- [ ] **3. Verify environment & PHP detection (`./ps-upgrade.sh info` & `./ps-upgrade.sh versions`):**
  - Confirm the CLI PHP binary automatically matches the web server's PHP version.
- [ ] **4. Update Update Assistant (`autoupgrade`):**
  - Ensure the recommended version is installed:
    ```bash
    ./ps-upgrade.sh autoupgrade-update
    ```
- [ ] **5. Run pre-flight checks on Staging (`./ps-upgrade.sh check --to=<version>`):**
  - **PHP upper-bound warnings (`⚠️`):** Some 8.2.x releases declare `php_max_version = 8.1`. If the store already runs PHP 8.2 without degradation, the toolkit intentionally classifies this as a non-blocking warning (`⚠️`).
  - **Modified core files (`⚠️ Core integrity`):** Review any patched core files flagged by the report. Security hotfixes included in the target release can be safely overwritten; project-specific changes should be moved to overrides/modules beforehand or re-applied afterward.
- [ ] **6. Run a one-time backup & restore drill on Staging:**
  - Execute `./ps-upgrade.sh backup` followed by `./ps-upgrade.sh restore latest` to verify rollback behavior.
- [ ] **7. Execute the Staging upgrade and verify:**
  - Run `./ps-upgrade.sh upgrade --to=<version>`, test cart, checkout, payment providers, transactional emails, and Back Office, and clear PrestaShop cache if needed.

---

## 6. Workflow: Major Upgrade incl. Theme (e.g. 8.2 → 9.x)

A major PrestaShop upgrade normally requires a compatible parent-theme release (e.g. a 4.7.x theme line for PS 8 vs. a 4.8.x theme line for PS 9). Because the new parent theme targets the new core, theme and core must be updated **within the same maintenance window**.

> [!NOTE]
> Also review the **[PrestaShop 8 → 9 Upgrade Runbook](ps-9-upgrade-runbook.md)** for common PrestaShop 9 breaking changes and production rollout tips.

### 6.1 Stage Your Theme Package

Upload the unmodified theme download (any filename, including nested ThemeForest archives) to `<BACKUP_DIR>/ps-upgrade/themes/`:

```bash
./ps-upgrade.sh theme-index
#   theme   mytheme   4.7.x   8.0.0 – open   theme-bundle.zip :: Prestashop 8.x/theme_4_7_x.zip
#   theme   mytheme   4.8.x   9.0.0 – open   theme-bundle.zip :: Prestashop 9.x/theme_4_8_x.zip
#   module  custom_slider 6.x.y …
```

The toolkit inspects nested ZIP archives automatically and caches the index in `themes/index.tsv`.

### 6.2 Generate Compatibility & Diff Report (Staging)

```bash
./ps-upgrade.sh report --to=9
```

The Markdown report adds:

- **Theme gate:** `⛔` if the currently installed parent theme only supports PS 8 and a PS 9 compatible package is available.
- **Child-theme overrides** (`themes/<child>/templates/**`, `themes/<child>/modules/**`): marks each file `🟢` / `🟠` / `🔴` / `⚪` with a ready-to-run `diff` command, CR-normalized 3-way `git merge-file` conflict detection, and collapsible inline parent diffs.
  - **Old** is the currently installed parent/module state.
  - **New** is the new theme ZIP (parent templates and bundled theme modules) or the target PrestaShop release ZIP (native modules such as `ps_shoppingcart`).
  - Third-party modules not included in either archive are listed with `⚪` ("check during module updates").
- **Theme modules** (e.g. `theme_mod*`): local modifications since the commit that introduced the installed parent theme (which a theme update would overwrite), version jumps, added and removed modules.
- **Theme package updates:** newer module versions bundled in the theme package (such as security releases).
- **PHP overrides:** incompatible method signatures / removed parent classes (`⛔`) and modified core methods (`🟠`) compared against 9.x.

### 6.3 Prepare Theme Commit (Staging)

```bash
git checkout -b upgrade/ps-9.2.1
# Install the PS 9 parent theme + theme modules, and adapt child-theme & PHP overrides per the report
git add -A && git commit -m "Update parent theme and overrides for PS 9"
THEME_COMMIT=$(git rev-parse HEAD)
```

### 6.4 Upgrade (Staging)

```bash
./ps-upgrade.sh upgrade --to=9.2.1          # on branch upgrade/ps-9.2.1
#   → Core upgrade is committed as a second commit on the same branch and pushed
```

### 6.5 Production

```bash
./ps-upgrade.sh upgrade --to=9.2.1 --production --git-pre-merge=<THEME_COMMIT>
```

The toolkit fast-forward merges `<THEME_COMMIT>` **after** creating the backup and enabling maintenance mode, then runs the core upgrade and compares the result against the tested Staging branch.

> [!WARNING]
> On Production, do **not** check out the full Staging upgrade branch beforehand. It already contains the target core files, which would cause the Update Assistant to treat the store as already up to date.

---

## 7. Backup & Restore

### Directory Layout

```text
<BACKUP_DIR>/                      e.g. /path/to/backups
├── … (your own files remain untouched)
└── ps-upgrade/
    ├── ps-upgrade.log             Summary log (one line per run)
    ├── logs/                      Full ANSI-stripped log per run
    ├── reports/                   Markdown checklists per run
    ├── releases/                  Release ZIPs/XMLs (+ SHA256SUMS), API cache
    ├── themes/                    Theme packages, cache/, extracted/, index.tsv
    ├── state/                     Saved maintenance original values, locks
    └── sets/<env>_<date>_<label>/
        ├── files.tar.gz           Document root WITHOUT img/, .git, var/cache, var/logs, var/sessions,
        │                          <admin>/autoupgrade/{backup,download,latest,tmp}, helper/backups
        ├── db.sql.gz              Full dump (--single-transaction --routines --triggers)
        ├── manifest.json          Versions, Git branch/HEAD, theme, PHP, SHA256, sizes
        └── maintenance.state      (if created during an upgrade)
```

- **Retention rotation:** Keeps the newest `BACKUP_KEEP` sets per environment. Only folders in `sets/` with a valid `manifest.json` are managed.
- **Verification:** `gzip -t` and the SQL dump completion marker are verified on creation; SHA256 checksums are verified before every restore.

### Restore

```bash
./ps-upgrade.sh list-backups
./ps-upgrade.sh restore latest                       # Staging
./ps-upgrade.sh restore <set-name> --production      # Production
```

Restore sequence:

1. Verify SHA256 checksums
2. Enable maintenance mode
3. Extract archive and sync into the document root via `rsync --delete` (**`img/`, `.git/`, `helper/`, and `autoupgrade` working folders remain untouched**)
4. Reset Git to the backup's branch/HEAD
5. Drop **all** database tables (including tables created after the backup) and import the dump
6. Clear caches, run smoke tests, and prompt to disable maintenance mode

> [!IMPORTANT]
> A restore reverts the database to the exact backup timestamp. Any orders or customers created after the backup will be lost (during an upgrade this is safe because maintenance mode is active).

---

## 8. Report Symbols

| Symbol | Meaning |
|---|---|
| ✅ | Check passed |
| 🟢 | Unchanged, no action required |
| 🟠 | Changed, **review manually** (e.g. parent template or core method changed) |
| 🔴 | Removed — override is orphaned or core method no longer exists |
| ⛔ | **Blocker** (upgrade aborted) or **critical** (requires typing `JA`) |
| ⚠️ | Warning (confirm with `y`) |
| ⚪ | No comparison available or custom file without upstream counterpart |
| 🆕 | New in theme package |
| ℹ️ | Informational |

**Blockers** (abort): missing CLI tools/extensions, no matching PHP binary, Web PHP outside the target version's supported PHP range (when worse than current state), incompatible parent theme, insufficient disk space/inodes, uncommitted Git changes (without `--allow-dirty`), missing `autoupgrade`.

**Critical** (require typing `JA`): overrides with incompatible signatures or removed parent classes, failures in `update:check-requirements`, mismatched file vs. DB PrestaShop version, `PHP_BIN` mismatching Web PHP.

---

## 9. Logs & Reports

- **`ps-upgrade/logs/<date>_<env>_<command>.log`**: **complete** output of every run (stripped of ANSI color codes), including auto-detected settings, PHP candidates, core integrity & override checks, Update Assistant output, backup paths with SHA256 checksums, and smoke test results. **Passwords are never logged.** Database credentials are passed via a temporary `chmod 600` option file.
- **`ps-upgrade/ps-upgrade.log`**: one-line summary per run:

  ```text
  2026-11-20 10:14 | staging    | upgrade        | 8.2.1 → 8.2.9        | OK       | logs/20261120-101402_staging_upgrade.log
  ```

  Possible statuses: `OK`, `FAILED`, `BLOCKED`, `RESTORED`, `DRY-RUN`, `ABORTED`, `NO-TARGET`.
- **`ps-upgrade/reports/<date>_<env>_<command>.md`**: interactive Markdown checklist (`- [ ]`) of all findings, including `diff` commands and inline diffs.

---

## 10. Troubleshooting

| Issue | Resolution |
|---|---|
| **"No PHP CLI binary matching version X found"** | Run `./ps-upgrade.sh info` to list detected binaries and set `PHP_BIN=/path/to/php` in `.env` (e.g. `php8.2`, `php8.3`, or `php-legacy`). |
| **Web PHP check unreachable** | Verify `https://<domain>/helper/env-check.php?token=<ENV_CHECK_TOKEN>` returns JSON and that the allow block in `helper/.htaccess` is intact. As a fallback, set `WEB_PHP_VERSION=8.2` in `.env`. |
| **"PHP officially supported only up to 8.1" for an 8.2.x target** | PrestaShop 8.2.x declares `php_max_version = 8.1`. If the store already runs PHP 8.2, this is not a regression, so the toolkit reports only `⚠️` and the CLI does not block. |
| **Locked out during maintenance mode** | SSH often uses IPv4 while your browser uses IPv6 (or vice versa). Add your browser's public IP (e.g. from `https://ifconfig.co`) to `MAINTENANCE_IPS` or enter it when prompted. |
| **Smoke test returns HTTP 401** | Set `SMOKE_HTTP_AUTH="user:pass"` in `.env` for Basic-Auth protected Staging sites. |
| **Smoke test returns HTTP 503** | The server's own outgoing IP was not whitelisted (`env-check.php` unreachable?). Add the server IP shown by `./ps-upgrade.sh info` to `MAINTENANCE_IPS`. |
| **Update Assistant fails mid-upgrade** | Inspect the run log and `<admin>/autoupgrade/` logs. The store remains in maintenance mode; roll back with `./ps-upgrade.sh restore <set>`. |
| **Script aborted while maintenance mode is still active** | Run `./ps-upgrade.sh maintenance off` (on Production add `--production`) to restore original maintenance values. |
| **"Another toolkit process is already running"** | Confirm no run is active, then remove the lock directory `ps-upgrade/state/<env>.lock`. |
| **Production differs from tested Staging branch** | Check the diff list in the log. Common causes: differing native module versions (downloaded via Addons) or Production-only files. Git is left untouched when mismatches occur. |
| **Reset Staging back to Production after an upgrade test** | Either run `./ps-upgrade.sh restore` (exact pre-test state) or `git checkout -f master` followed by `./sync-prod-to-staging.sh`. |

---

## 11. Using with Other Projects

1. Add `helper/` into the new shop root (e.g. as a Git submodule).
2. Create a minimal `.env`:

   ```dotenv
   PROD_DIR=/path/to/production
   STAGING_DIR=/path/to/staging       # optional
   BACKUP_DIR=/path/to/outside/docroot/backups
   ```

3. Run `./ps-upgrade.sh info` to verify auto-detection, and override settings (`ADMIN_DIR`, `THEME_PARENT`, `THEME_MODULES`, `PHP_BIN`, …) only if needed.
4. Optionally place the customer's theme ZIPs in `<BACKUP_DIR>/ps-upgrade/themes/` for child-theme & module diff reports.
5. Follow the workflows in §5 and §6.

> [!NOTE]
> If **no** environment matches `PROD_DIR` or `STAGING_DIR` (and `PS_ENV` is unset), the toolkit safely treats the installation as **Production**, enforcing `--production` and domain confirmation.
