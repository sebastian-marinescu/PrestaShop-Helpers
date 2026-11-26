# Staging Synchronization Guide (Production to Staging)

This guide describes how to configure and run the `sync-prod-to-staging.sh` script to synchronize your Staging environment with the Production environment on the same server.

## Features of the Script
1. **Dynamic Path Resolution**: Safely handles physical paths behind symlinks (like `/home/www/staging` and `production`).
2. **WIP Folder Protection**: Automatically compares staging/modules and production/modules. Any staging-only directories (e.g. `custom_module` or `smartblog`) are automatically backed up before the Git sync and restored afterward.
3. **Submodule Protection**: Leaves submodules completely untouched (preserves any local development inside submodules).
4. **Dynamic Git Alignment**: Dynamically detects the currently active branch on Staging (e.g., `staging`, `feature/image-grid`, or `master`) and aligns it with its remote counterpart, preserving your active workspace branch instead of forcing a checkout to `master`.
5. **Database Replication & Dual Backups**: Automatically creates safety database backups for **BOTH Production** (`backup_prod_before_sync_*.sql`) and **Staging** (`backup_staging_before_sync_*.sql`) in `helper/backups/` before performing any database operations. Dumps Production with automatic optimization (skipping heavy data for logs & statistics while keeping table structures), imports it into Staging, and updates shop URLs (`ps_shop_url` and `ps_configuration`), with options to override the shop email (`PS_SHOP_EMAIL`) and automatically disable production-only modules (like `ps_accounts`). Keeps the 3 newest backups for both environments and cleans up older ones (>7 days).
6. **Zero-Transfer Image Fallback**: Automatically updates `.htaccess` on Staging to rewrite domain checks (`staging.example.com`), support clean product URLs (`235689-product...jpg`), and injects fallback redirects in `img/.htaccess`. Any missing product or CMS image automatically redirects on-the-fly to Production (`https://example.com/...`) without 403 Forbidden errors, saving gigabytes of disk space and sync time.
7. **Cache Cleansing**: Deletes PrestaShop's Symfony cache and triggers a PHP OPcache reset via HTTP curl.
8. **Fail-Safe Protection**: Abstract, project-agnostic safety checks that block execution if called from inside a directory containing `production`, or if Staging and Production physical directories, domains, or database names match.
9. **Vendor Sync**: `vendor/` is not tracked in Git, so it is mirrored from Production with `rsync --delete`. This prevents Staging from mixing core files of one PrestaShop version with the `vendor/` folder of another one (e.g. after an upgrade test with [`ps-upgrade.sh`](ps-upgrade.md)).

> [!NOTE]
> After an upgrade test on Staging, you can go back either with `./ps-upgrade.sh restore` (exact state before the test) or with this sync script (current Production state).
> The sync script keeps the **currently checked out branch** – so switch back first (e.g. `git checkout -f master`), otherwise it would align the `upgrade/ps-…` branch with an old database.

---

## Instructions for Use on the Server

> [!WARNING]
> **Always run this script from the Staging helper directory** (`/home/www/staging/helper/`). Never run it from the Production helper directory, as the script loads the configuration and executes operations relative to its physical location.

### Step 1: Copy and Edit the Configuration
Connect via SSH to the server, navigate to this folder, and copy the template config:
```bash
cd /home/www/staging/helper
cp .env.example .env
```
Open `.env` and verify the settings. Adjust the default parameters to match your server setup:
* `SYNC_MODE=local`
* `PROD_DIR=/home/www/production`
* `STAGING_DIR=/home/www/staging`
* `PROD_DOMAIN=example.com`
* `STAGING_DOMAIN=staging.example.com`
* `AUTO_PRESERVE_STAGING_ONLY_MODULES=true`
* `SYNC_IMAGES=false` (highly recommended to keep it false to use Apache redirects and avoid heavy rsync transfers)
* `DEVELOPER_EMAIL=dev@domain.com` (change this to your email to override the shop email address on Staging)
* `DISABLE_MODULES_ON_STAGING="ps_accounts"` (space-separated list of modules to disable on Staging)

### Step 2: Make the Script Executable
Give the script execution permissions:
```bash
chmod +x sync-prod-to-staging.sh
```

### Step 3: Run a Dry Run (Safely Check Actions)
Before performing the sync, run the script with the `--dry-run` or `-d` flag. This will validate all files, paths, database credentials, list the modules it intends to preserve, and print the commands it *would* run:
```bash
./sync-prod-to-staging.sh --dry-run
```
Carefully check the output to ensure the paths and identified WIP modules are correct.

### Step 4: Perform the Sync
Run the script without flags to initiate the sync:
```bash
./sync-prod-to-staging.sh
```
Once it finishes, open the Staging website in your browser to verify that it is loading correctly, showing Production content, and displaying images via the rewrite fallback.

### Optional: Re-apply `.htaccess` & Image Fallback Rules Only (No DB/File Sync)
If PrestaShop regenerates `.htaccess` on Staging (e.g. after a PrestaShop upgrade or Back-Office SEO/URL save) and product images disappear in the Front-Office, you can re-apply only the Staging `.htaccess` domain rewrite, Basic Auth, and Production image fallback rules without touching the database, Git branch, modules, or caches:
```bash
./sync-prod-to-staging.sh --htaccess-only
# Preview without writing:
./sync-prod-to-staging.sh --htaccess-only --dry-run
```
