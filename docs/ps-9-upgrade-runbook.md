# PrestaShop 8 → 9 Upgrade Runbook & Known Pitfalls

A generic, battle-tested runbook for upgrading a PrestaShop **8.2.x** store to **PrestaShop 9.x** using `ps-upgrade.sh`, covering branch strategy, common breaking changes, staging verification, production rollout, and rollback.

---

## 1. Branch & Preparation Strategy

- Create a dedicated preparation branch (e.g. `upgrade/ps-9.x`) from your stable branch (`main` / `master`).
- Keep **only preparation & compatibility changes** on this branch (fixed overrides, updated parent/child theme, compatible module updates, module autoloader/compatibility patches).
- Do **not** commit the ~48,000 core files written by the Update Assistant on Staging while Production is still on PrestaShop 8 – keep the branch clean as a reusable preparation branch for the Production rollout.
- Only after Production has been upgraded and verified, commit the final PrestaShop 9 core state and merge back into `main` / `master`.

---

## 2. PrestaShop 9 Breaking Changes & Common Pitfalls

Check these items before and during your Staging test run:

1. **Do NOT preserve `index.php` in `UPGRADE_PRESERVE_FILES` (CRITICAL):**
   - PrestaShop 9 introduces a new Symfony front controller in root `index.php`.
   - If `index.php` is listed in `UPGRADE_PRESERVE_FILES` (e.g. for legacy page-cache modules), restoring the PrestaShop 8 `index.php` after the upgrade will immediately cause HTTP 500 across the entire Front Office.
2. **Controller & Class Overrides (Strict PHP Return Types & Removed Core Classes):**
   - Run `./ps-upgrade.sh report --to=9` and resolve all `⛔` (incompatible signature / removed parent class) findings first.
   - Notable removals: `AdminCartsControllerCore` was removed; many FrontController methods (`init()`, `initContent()`, `bootstrap()`, `getProductSearchVariables()`, `getDefaultProductSearchProvider()`, `getTemplateVarSuppliers()`, etc.) now require strict return types (`: void`, `: array`, etc.).
3. **Removed Database Columns (`meta_keywords`):**
   - PrestaShop 9 drops `meta_keywords` from `*_lang` tables (`product_lang`, `category_lang`, `cms_lang`, `manufacturer_lang`, `supplier_lang`).
   - Any custom SQL queries or overrides selecting `pl.meta_keywords` will silently fail (`executeS()` returning `false`) and yield empty product listings.
4. **Removed Legacy PHP Methods & Constants in Modules:**
   - `Tools::displayPrice()` was removed → replace with `$context->getCurrentLocale()->formatPrice($amount, $currencyIso)` (compatible with both PS 8 and PS 9).
   - `Tools::encrypt()` was removed → replace with `Tools::hash()`.
   - `_CAN_LOAD_FILES_` constant was removed → legacy modules checking `if (!defined('_CAN_LOAD_FILES_')) { exit; }` will terminate PHP silently (`HTTP 200`, 0-byte empty response, no error log entry!) when the Symfony Module Manager scans `modules/`. Replace with `_PS_VERSION_`.
   - `Symfony\Component\Translation\TranslatorInterface` was removed in Symfony 6 → replace with `Symfony\Contracts\Translation\TranslatorInterface` (also compatible with PS 8.2).
5. **Strict `AbstractLazyArray` Mutations:**
   - Assigning method-backed keys on `ProductLazyArray` / `ProductListingLazyArray` (e.g. `$presented['rounded_display_price'] = ...`) throws a `RuntimeException` in PrestaShop 9.
   - Use `$presented->offsetSet($key, $value, true)` (`$force = true`) when modifying presented product data in `actionPresentProduct` / `actionPresentProductListing` hooks.
6. **Null Legacy Controller in the Symfony Module Manager:**
   - When the PS 9 Symfony Module Manager instantiates modules, `$this->context->controller` may be `null`.
   - Modules accessing `$this->context->controller->warnings[]` or `->errors[]` inside `__construct()` without an `is_object()` guard will crash the Module Manager with a fatal `Error`.
7. **Module `vendor/` Folders & `.gitignore` in Git Deployments:**
   - Modern PS 9 modules using Symfony services (`config/services.yml`) require `vendor/autoload.php` for PSR-4 class loading.
   - If a third-party module ships a `.gitignore` ignoring `vendor/`, committing the module update via Git will silently omit `vendor/autoload.php` and break Symfony container compilation in the Back Office. Ensure runtime autoloader files are tracked (or installed via `composer install --no-dev --optimize-autoloader`).
8. **Theme & Smarty 5 Changes:**
   - Static PHP calls in Smarty templates (e.g. `Configuration::get(...)`, `SomeClass::method(...)`) should be replaced with controller-assigned template variables.
   - PrestaShop 9.2 introduces core `$structured_data` JSON-LD rendering in `templates/_partials/head.tpl`.
   - `SupplierController` now assigns `$suppliers` instead of legacy `$brands` – child themes overriding supplier templates should support `$suppliers|default:$brands`.
   - Separate category menu thumbnails (`0_thumb`) were removed in PS 9; verify category thumbnail rendering in mega-menu modules/templates.
   - Product availability adds `'in_stock'` alongside `'available'` / `'last_remaining_items'`.
9. **Back Office `ps_mbo` & PHP-FPM Stability:**
   - If the bundled `ps_mbo` (e.g. `5.3.2`) causes Back Office Dashboard or Module Manager timeouts/blank pages on PHP-FPM, temporarily disable it via CLI (`bin/console prestashop:module disable ps_mbo`), upload the latest `5.3.x` release ZIP (e.g. `>= 5.3.4`) in the Module Manager, and re-enable it.
10. **`.htpasswd` Inside Shop Root on Staging:**
    - Some security modules unconditionally delete `<shop_root>/.htpasswd` during upgrades or resets.
    - If your Staging environment uses Apache Basic Auth, store the `.htpasswd` file **outside** the shop root (e.g. `/path/to/.staging.htpasswd`) so no module can remove it and trigger site-wide Apache HTTP 500 errors.
11. **Regenerating PrestaShop 9 `.htaccess` Rules:**
    - If `.htaccess` is preserved by `UPGRADE_PRESERVE_FILES`, save once under **Shop Parameters → Traffic & SEO** after the upgrade so PrestaShop regenerates the `# ~~start~~ ... # ~~end~~` block with PS 9 additions (`Options -Indexes`, `HTTP_AUTHORIZATION` for the new Admin API). Custom rules outside those markers remain intact.
12. **OPcache / Symfony Cache Race Condition After Module Upgrades:**
    - If a module upgrade triggers `Failed opening required '.../var/cache/prod/admin/Container...'`, clear `var/cache/prod/*` and reset PHP-FPM OPcache (e.g. via `helper/reset_opcache.php?token=<ENV_CHECK_TOKEN>`).
13. **Back Office URLs:**
    - Legacy PS 8 bookmarks pointing to `/sell/catalog/products-v2/...` return 404 in PS 9, where the route is `/sell/catalog/products/...`.

---

## 3. Useful CLI Diagnostic Commands

```bash
# Scan ALL modules in modules/ for constructor fatal errors in one pass
/path/to/php -d display_errors=1 -d error_reporting=E_ALL -r '
  define("_PS_ADMIN_DIR_", getcwd() . "/<admin_dir>");
  require "config/config.inc.php";
  $fails = 0; $ok = 0;
  foreach (glob("modules/*", GLOB_ONLYDIR) as $dir) {
    $name = basename($dir);
    if (!file_exists("$dir/$name.php")) continue;
    try {
      $m = Module::getInstanceByName($name);
      $ok++;
    } catch (Throwable $e) {
      $fails++;
      echo "FAIL [$name]: " . get_class($e) . ": " . $e->getMessage() . " @ " . $e->getFile() . ":" . $e->getLine() . "\n";
    }
  }
  echo "Done: OK=$ok, FAIL=$fails\n";
'

# Filter Symfony logs for real errors (excluding deprecation noise)
grep -E "\.(ERROR|CRITICAL|EMERGENCY|ALERT):" var/logs/prod-*.log | tail -n 30

# Temporarily disable/enable a blocking module via CLI
/path/to/php bin/console prestashop:module disable <module_name>
/path/to/php bin/console prestashop:module enable <module_name>
```

---

## 4. Staging Verification Checklist

Complete these checks on Staging before scheduling the Production rollout:

### Checkout & Payments (High Priority)
- [ ] Full cart → checkout → test order flow (guest and registered customer)
- [ ] Every active payment module tested end-to-end (watch for removed `Tools::displayPrice()` calls in payment templates, strategies, and webhooks)
- [ ] Order confirmation page, tracking scripts, transactional emails, customer order history, and PDF invoice

### Storefront & Catalog
- [ ] Homepage, category listings, layered navigation / filters, instant search, sales / prices-drop page, brands & suppliers pages
- [ ] Product page: standard products, combination switching, price rounding/discounts, custom product configurators, reviews, wishlist
- [ ] CMS pages, blog, contact forms, newsletter, GDPR consent widgets

### Back Office (on Target PHP Version, e.g. PHP 8.3 / 8.4)
- [ ] Dashboard and Module Manager load cleanly and quickly
- [ ] Open, edit, and **save** a product (verifies Symfony product form modifiers & module hooks)
- [ ] Open an order and change its status
- [ ] Page builder / theme editor opens and saves cleanly
- [ ] Review third-party modules for PS 9 compatible updates
- [ ] Disable Debug Mode, click **Save** under *Shop Parameters → Traffic & SEO*, clear PrestaShop cache, and verify zero new errors in PHP & Symfony logs

---

## 5. Production Rollout Playbook

### Step 0 – Pre-Flight (Zero Downtime)
1. Merge any recent hotfixes from `main` / `master` into your preparation branch (`upgrade/ps-9.x`) and re-verify on Staging if needed.
2. Stage all required ZIP archives on the server (PrestaShop 9 release ZIP, PS 9 module upgrade ZIPs such as updated security/MBO/payment modules).
3. Verify `helper/.env` on Production:
   - Confirm **`index.php` is NOT** in `UPGRADE_PRESERVE_FILES`.
   - Confirm custom files you do want preserved (e.g. `.htaccess`, `robots.txt`, custom CLDR XML, custom `error500.html`) are listed.
4. Schedule a low-traffic maintenance window (allow 45–60 minutes).

### Step 1 – Checkout Preparation Branch & Run Pre-Upgrade Report
```bash
cd /path/to/production
git status -sb
git fetch origin
git checkout upgrade/ps-9.x
git submodule update --init

cd helper
./ps-upgrade.sh report --to=9
```
Confirm `0` critical (`⛔`) overrides and `0` unresolved child-theme conflicts before continuing.

### Step 2 – Execute Core Upgrade
```bash
cd /path/to/production/helper
./ps-upgrade.sh upgrade --to=9.x.y
```
- Automatically enables maintenance mode (keeping your SSH IP whitelisted), creates SHA256-verified file & DB backups, runs the official Update Assistant CLI, restores configured preserve files, and runs smoke tests.
- If a post-upgrade module update (e.g. `ps_mbo` or a security module) is required before smoke tests pass, answer **`N`** to the rollback prompt so the shop stays safely in maintenance mode while you apply Step 3.

### Step 3 – Post-Upgrade Actions (Still in Maintenance Mode)
1. **Update Back Office / Security / Payment Modules** staged in Step 0 (disable any blocking module via CLI first if needed, upload ZIPs via Module Manager, re-enable).
2. **Switch PHP Version** in your hosting control panel to the target version tested on Staging (e.g. PHP `8.3` or `8.4`).
3. **Regenerate `.htaccess` & Clear Caches:**
   - Back Office → *Shop Parameters → Traffic & SEO* → **Save**
   - Back Office → *Advanced Parameters → Performance* → **Clear cache** (ensure Debug Mode is **OFF**)
   - Trigger OPcache reset if needed (`helper/reset_opcache.php?token=<ENV_CHECK_TOKEN>`)
4. **Verify Smoke Tests** (Storefront, category, product, cart, checkout, Back Office, PHP & Symfony logs).
5. **Disable Maintenance Mode** once all checks are green, and monitor logs for the next 15–30 minutes.

### Step 4 – Finalize Git State
1. Commit the verified PrestaShop 9 core state on the upgrade branch and merge into `main` / `master`.
2. Re-sync Staging from Production (`sync-prod-to-staging.sh`) so Production, Staging, and `main` / `master` are back in alignment.

---

## 6. Emergency Rollback

If an unexpected blocker occurs during the Production rollout:

```bash
cd /path/to/production/helper
./ps-upgrade.sh list-backups
./ps-upgrade.sh restore <backup-set-name>
```

If PHP was already switched to a newer version, revert the PHP version in the hosting control panel back to the previous version as well.
