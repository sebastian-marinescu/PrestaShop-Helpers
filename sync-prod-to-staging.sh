#!/bin/bash

# ------------------------------------------------------------------------------
# PrestaShop Staging Synchronization Script
# Synchronizes Staging with Production on the same server.
# ------------------------------------------------------------------------------

# Set colors
RED='\033[0;31m'
GREEN='\033[0;32m'
ORANGE='\033[0;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Determine script directory
DIR="${BASH_SOURCE%/*}"
if [[ ! -d "$DIR" ]]; then DIR="$PWD"; fi

# Import helpers if common.sh exists
if [ -f "$DIR/common.sh" ]; then
    . "$DIR/common.sh"
fi

# Load environment configuration
ENV_FILE="$DIR/.env"
if [ ! -f "$ENV_FILE" ]; then
    echo -e "${RED}[Error] Configuration file .env not found in helper submodule!${NC}"
    echo -e "Please copy .env.example to .env and configure it before running this script."
    exit 1
fi

# shellcheck source=/dev/null
. "$ENV_FILE"

# Parse arguments
DRY_RUN=false
HTACCESS_ONLY=false
for arg in "$@"; do
    case "$arg" in
        --dry-run|-d)
            DRY_RUN=true
            ;;
        --htaccess-only|--images-only)
            HTACCESS_ONLY=true
            ;;
    esac
done

# Resolve absolute physical paths (dereferencing symlinks)
PROD_DIR_PHYS=$(readlink -f "$PROD_DIR")
STAGING_DIR_PHYS=$(readlink -f "$STAGING_DIR")
PRESERVE_TEMP_DIR="$(dirname "${STAGING_DIR_PHYS}")/staging_sync_preserve"

# Mode notifications
if [ "$DRY_RUN" = true ]; then
    echo -e "${ORANGE}==================================================${NC}"
    echo -e "${ORANGE}             DRY-RUN MODE ENABLED                 ${NC}"
    echo -e "${ORANGE}       No changes will be written to disk/DB      ${NC}"
    echo -e "${ORANGE}==================================================${NC}"
fi
if [ "$HTACCESS_ONLY" = true ]; then
    echo -e "${BLUE}==================================================${NC}"
    echo -e "${BLUE}            HTACCESS-ONLY MODE ENABLED            ${NC}"
    echo -e "${BLUE}   Only Staging .htaccess & image rules updated   ${NC}"
    echo -e "${BLUE}   (DB, Git, modules & caches remain untouched)   ${NC}"
    echo -e "${BLUE}==================================================${NC}"
fi

# 1. Validation Checks & Fail-Safes
echo -e "${BLUE}=== Running validation checks & safety checks... ===${NC}"

# Fail-Safe 1: Current working directory or script directory must not contain 'production'
pwd_lower=$(echo "$PWD" | tr '[:upper:]' '[:lower:]')
dir_lower=$(echo "$DIR" | tr '[:upper:]' '[:lower:]')

if [[ "$pwd_lower" == *"production"* ]] || [[ "$dir_lower" == *"production"* ]]; then
    echo -e "${RED}[CRITICAL ERROR] Execution blocked! Current working directory or script path contains 'production'. This script must only be executed from Staging!${NC}"
    exit 1
fi

# Fail-Safe 2: Staging and Production physical directories must not match
if [ "$STAGING_DIR_PHYS" == "$PROD_DIR_PHYS" ]; then
    echo -e "${RED}[CRITICAL ERROR] STAGING_DIR and PROD_DIR resolve to the same physical path ($STAGING_DIR_PHYS)! Aborting execution.${NC}"
    exit 1
fi

# Fail-Safe 3: Staging and Production domains must not match
if [ "$STAGING_DOMAIN" == "$PROD_DOMAIN" ]; then
    echo -e "${RED}[CRITICAL ERROR] STAGING_DOMAIN and PROD_DOMAIN are identical ('$PROD_DOMAIN')! Aborting execution.${NC}"
    exit 1
fi

if [ ! -d "$PROD_DIR_PHYS" ]; then
    echo -e "${RED}[Error] Production directory does not exist: $PROD_DIR_PHYS${NC}"
    exit 1
fi

if [ ! -d "$STAGING_DIR_PHYS" ]; then
    echo -e "${RED}[Error] Staging directory does not exist: $STAGING_DIR_PHYS${NC}"
    exit 1
fi

for cmd in mysql mysqldump rsync git php curl; do
    if ! command -v "$cmd" &> /dev/null; then
        echo -e "${RED}[Error] Required CLI tool '$cmd' is not available on the system.${NC}"
        exit 1
    fi
done

echo -e "${GREEN}[Ok] All paths and CLI tools validated.${NC}"

if [ "$HTACCESS_ONLY" != true ]; then
# Read database credentials
STAGING_PARAMS="${STAGING_DIR_PHYS}/app/config/parameters.php"
PROD_PARAMS="${PROD_DIR_PHYS}/app/config/parameters.php"

if [ ! -f "$STAGING_PARAMS" ] || [ ! -f "$PROD_PARAMS" ]; then
    echo -e "${RED}[Error] PrestaShop parameters.php configuration files are missing!${NC}"
    exit 1
fi

# Extraction helper
get_param() {
    local key=$1
    local file=$2
    awk -F"'" "/^[[:space:]]*'$key'[[:space:]]*=>/{print \$4; exit}" "$file"
}

stagingDbHost=$(get_param "database_host" "$STAGING_PARAMS")
stagingDbName=$(get_param "database_name" "$STAGING_PARAMS")
stagingDbUser=$(get_param "database_user" "$STAGING_PARAMS")
stagingDbPass=$(get_param "database_password" "$STAGING_PARAMS")
stagingDbPrefix=$(get_param "database_prefix" "$STAGING_PARAMS")

prodDbHost=$(get_param "database_host" "$PROD_PARAMS")
prodDbName=$(get_param "database_name" "$PROD_PARAMS")
prodDbUser=$(get_param "database_user" "$PROD_PARAMS")
prodDbPass=$(get_param "database_password" "$PROD_PARAMS")
prodDbPrefix=$(get_param "database_prefix" "$PROD_PARAMS")

echo -e "Staging Database:   ${GREEN}${stagingDbName}${NC} on ${GREEN}${stagingDbHost}${NC} (Prefix: '${stagingDbPrefix}')"
echo -e "Production Database:${ORANGE}${prodDbName}${NC} on ${ORANGE}${prodDbHost}${NC} (Prefix: '${prodDbPrefix}')"

stagingDbName_lower=$(echo "$stagingDbName" | tr '[:upper:]' '[:lower:]')
prodDbName_lower=$(echo "$prodDbName" | tr '[:upper:]' '[:lower:]')

# Fail-Safe 4A: Target Staging database name must not equal Production database name
if [ "$stagingDbName_lower" = "$prodDbName_lower" ]; then
    echo -e "${RED}[CRITICAL ERROR] Target Staging database name matches Production database name ('$prodDbName')! Aborting to protect Production database.${NC}"
    echo -e "${ORANGE}[Hint] Your Staging app/config/parameters.php currently contains Production database credentials. Please restore Staging parameters.php before running sync.${NC}"
    exit 1
fi

# Fail-Safe 4B: Target Staging database name must not contain 'production'
if [[ "$stagingDbName_lower" == *"production"* ]]; then
    echo -e "${RED}[CRITICAL ERROR] Target Staging database name ('$stagingDbName') contains 'production'! Aborting to protect Production database.${NC}"
    echo -e "${ORANGE}[Hint] Your Staging app/config/parameters.php currently contains Production database credentials. Please restore Staging parameters.php before running sync.${NC}"
    exit 1
fi

# Fail-Safe 4C: Target Staging database name must contain 'staging'
if [[ "$stagingDbName_lower" != *"staging"* ]]; then
    echo -e "${RED}[CRITICAL ERROR] Target Staging database name ('$stagingDbName') does not contain 'staging'! Aborting execution for safety.${NC}"
    exit 1
fi

# 2. Auto-Detect Staging-Only Modules
echo -e "\n${BLUE}=== Detecting Staging-Only Modules... ===${NC}"
STAGING_MODULES_DIR="${STAGING_DIR_PHYS}/modules"
PROD_MODULES_DIR="${PROD_DIR_PHYS}/modules"

MODULES_TO_PRESERVE=""

if [ "$AUTO_PRESERVE_STAGING_ONLY_MODULES" = true ]; then
    for dir in "${STAGING_MODULES_DIR}"/*/; do
        if [ -d "$dir" ]; then
            module_name=$(basename "$dir")
            # Skip if it is not a real directory or exists on production
            if [ ! -d "${PROD_MODULES_DIR}/${module_name}" ]; then
                echo -e "Detected WIP Staging-Only Module: ${ORANGE}modules/${module_name}${NC}"
                MODULES_TO_PRESERVE="${MODULES_TO_PRESERVE} modules/${module_name}"
            fi
        fi
    done
fi

# Always preserve app/config/parameters.php since it is versioned in git but contains local database configurations
if [ -f "${STAGING_DIR_PHYS}/app/config/parameters.php" ]; then
    MODULES_TO_PRESERVE="app/config/parameters.php ${MODULES_TO_PRESERVE}"
fi

# Add manual preserve paths
for path in $PRESERVE_PATHS; do
    echo -e "Detected manual preservation path: ${ORANGE}${path}${NC}"
    MODULES_TO_PRESERVE="${MODULES_TO_PRESERVE} ${path}"
done

# 3. Save WIP Files
if [ -n "$MODULES_TO_PRESERVE" ]; then
    echo -e "\n${BLUE}=== Preserving WIP files... ===${NC}"
    if [ "$DRY_RUN" = true ]; then
        echo "[Dry-Run] Would back up files to: ${PRESERVE_TEMP_DIR}"
        for path in $MODULES_TO_PRESERVE; do
            echo "[Dry-Run] Would copy ${STAGING_DIR_PHYS}/${path} to backup directory."
        done
    else
        # Clear backup dir if it exists
        rm -rf "$PRESERVE_TEMP_DIR"
        mkdir -p "$PRESERVE_TEMP_DIR"
        
        for path in $MODULES_TO_PRESERVE; do
            if [ -e "${STAGING_DIR_PHYS}/${path}" ]; then
                echo "Backing up: ${path}"
                parent_dir=$(dirname "${PRESERVE_TEMP_DIR}/${path}")
                mkdir -p "$parent_dir"
                cp -rp "${STAGING_DIR_PHYS}/${path}" "${PRESERVE_TEMP_DIR}/${path}"
            fi
        done
        echo -e "${GREEN}[Ok] WIP files backed up.${NC}"
    fi
else
    echo -e "\n${GREEN}No WIP files to preserve.${NC}"
fi

# 4. Git Alignment
echo -e "\n${BLUE}=== Aligning Git Repository... ===${NC}"

# Detect current active branch on Staging (fallback to master if detached or empty)
cd "$STAGING_DIR_PHYS" || exit 1
CURRENT_BRANCH=$(git branch --show-current 2>/dev/null)
if [ -z "$CURRENT_BRANCH" ] || [ "$CURRENT_BRANCH" = "HEAD" ]; then
    CURRENT_BRANCH=$(git rev-parse --abbrev-ref HEAD 2>/dev/null)
fi
if [ -z "$CURRENT_BRANCH" ] || [ "$CURRENT_BRANCH" = "HEAD" ]; then
    CURRENT_BRANCH="master"
fi

if [ "$DRY_RUN" = true ]; then
    echo -e "[Dry-Run] Detected active branch on Staging: ${ORANGE}${CURRENT_BRANCH}${NC}"
    echo "[Dry-Run] Would run in ${STAGING_DIR_PHYS}:"
    echo "  git update-index --no-assume-unchanged .htaccess img/.htaccess"
    echo "  git reset --hard"
    echo "  git fetch origin"
    echo "  git checkout ${CURRENT_BRANCH}"
    echo "  git reset --hard origin/${CURRENT_BRANCH} (if origin/${CURRENT_BRANCH} exists)"
else
    echo -e "Active branch on Staging: ${GREEN}${CURRENT_BRANCH}${NC}"
    echo "Current Staging Git status:"
    git status -s
    
    # Backup Staging parameters.php before Git reset
    PARAM_BACKUP="/tmp/staging_params_backup_$(date +%s).php"
    if [ -f "${STAGING_DIR_PHYS}/app/config/parameters.php" ]; then
        cp -fp "${STAGING_DIR_PHYS}/app/config/parameters.php" "$PARAM_BACKUP"
    fi

    echo "Releasing ignored files in Git index..."
    for f in app/config/parameters.php .htaccess img/.htaccess; do
        git -C "$STAGING_DIR_PHYS" update-index --no-assume-unchanged "$f" 2>/dev/null || true
    done
    
    echo "Resetting local modifications..."
    git reset --hard
    
    echo "Fetching latest changes from origin..."
    git fetch origin
    
    echo "Checking out active branch '${CURRENT_BRANCH}'..."
    git checkout "$CURRENT_BRANCH"
    
    # Check if origin/$CURRENT_BRANCH exists on remote
    if git rev-parse --verify "origin/$CURRENT_BRANCH" &>/dev/null; then
        echo "Resetting branch '${CURRENT_BRANCH}' to origin/${CURRENT_BRANCH}..."
        git reset --hard "origin/$CURRENT_BRANCH"
    else
        echo "Remote branch 'origin/$CURRENT_BRANCH' not found; resetting local '${CURRENT_BRANCH}'..."
        git reset --hard
    fi
    
    # Restore Staging's parameters.php
    if [ -f "$PARAM_BACKUP" ]; then
        echo "Restoring Staging-specific parameters.php..."
        cp -fp "$PARAM_BACKUP" "${STAGING_DIR_PHYS}/app/config/parameters.php"
        rm -f "$PARAM_BACKUP"
    fi
    
    echo "Locking parameters.php in Git index (assume-unchanged)..."
    git update-index --assume-unchanged app/config/parameters.php 2>/dev/null
    
    echo -e "${GREEN}[Ok] Staging git aligned on branch '${CURRENT_BRANCH}'.${NC}"
fi

# 5. Restore WIP Files
if [ -n "$MODULES_TO_PRESERVE" ]; then
    echo -e "\n${BLUE}=== Restoring WIP files... ===${NC}"
    if [ "$DRY_RUN" = true ]; then
        for path in $MODULES_TO_PRESERVE; do
            echo "[Dry-Run] Would restore ${PRESERVE_TEMP_DIR}/${path} back to ${STAGING_DIR_PHYS}/${path}"
        done
    else
        for path in $MODULES_TO_PRESERVE; do
            if [ -e "${PRESERVE_TEMP_DIR}/${path}" ]; then
                echo "Restoring: ${path}"
                # Ensure destination folder exists
                dest_parent=$(dirname "${STAGING_DIR_PHYS}/${path}")
                mkdir -p "$dest_parent"
                # Remove if git pulled a placeholder or old version
                rm -rf "${STAGING_DIR_PHYS:?}/${path:?}"
                cp -rp "${PRESERVE_TEMP_DIR}/${path}" "${STAGING_DIR_PHYS}/${path}"
            fi
        done
        # Clean up temporary backup folder
        rm -rf "$PRESERVE_TEMP_DIR"
        echo -e "${GREEN}[Ok] WIP files restored.${NC}"
    fi
fi

# 6. Database Dump & Import
echo -e "\n${BLUE}=== Synchronizing Database... ===${NC}"
DATE=$(date "+%Y%m%d_%H%M%S")
STAGING_BACKUP_DIR="${STAGING_DIR_PHYS}/helper/backups"
STAGING_BACKUP_FILE="${STAGING_BACKUP_DIR}/backup_staging_before_sync_${DATE}.sql"
PROD_BACKUP_FILE="${STAGING_BACKUP_DIR}/backup_prod_before_sync_${DATE}.sql"
TEMP_PROD_DUMP="/tmp/prod_dump_${DATE}.sql"

if [ "$DRY_RUN" = true ]; then
    echo "[Dry-Run] Would ensure backup directory exists: ${STAGING_BACKUP_DIR}"
    echo "[Dry-Run] Would backup Production database to: ${PROD_BACKUP_FILE}"
    echo "[Dry-Run] Would backup Staging database to: ${STAGING_BACKUP_FILE}"
    echo "[Dry-Run] Would dump Production database to: ${TEMP_PROD_DUMP}"
    echo "[Dry-Run] Would import ${TEMP_PROD_DUMP} into Staging database (${stagingDbName})"
    echo "[Dry-Run] Would run URL adjustments on Staging database:"
    echo "  UPDATE ${stagingDbPrefix}shop_url SET domain = '${STAGING_DOMAIN}', domain_ssl = '${STAGING_DOMAIN}';"
    echo "  UPDATE ${stagingDbPrefix}configuration SET value = '${STAGING_DOMAIN}' WHERE name = 'PS_SHOP_DOMAIN';"
    echo "  UPDATE ${stagingDbPrefix}configuration SET value = '${STAGING_DOMAIN}' WHERE name = 'PS_SHOP_DOMAIN_SSL';"
    if [ -n "$DEVELOPER_EMAIL" ]; then
        echo "  UPDATE ${stagingDbPrefix}configuration SET value = '${DEVELOPER_EMAIL}' WHERE name = 'PS_SHOP_EMAIL';"
    fi
    if [ -n "$DISABLE_MODULES_ON_STAGING" ]; then
        for mod in $DISABLE_MODULES_ON_STAGING; do
            echo "  DELETE FROM ${stagingDbPrefix}module_shop WHERE id_module = (SELECT id_module FROM ${stagingDbPrefix}module WHERE name = '${mod}');"
            echo "  UPDATE ${stagingDbPrefix}module SET active = 0 WHERE name = '${mod}';"
        done
    fi
    echo "[Dry-Run] Would run backup cleanup (keeping last 3 backups, deleting older than 7 days)"
else
    # Ensure backup directory exists
    mkdir -p "$STAGING_BACKUP_DIR"

    # A. Safety Backup Production & Staging DB
    echo "Creating safety backup of Production database..."
    mysqldump -h"${prodDbHost}" -u"${prodDbUser}" -p"${prodDbPass}" "${prodDbName}" > "$PROD_BACKUP_FILE"
    echo -e "${GREEN}[Ok] Production database safety backup saved to: ${PROD_BACKUP_FILE}${NC}"

    echo "Creating backup of current Staging database..."
    mysqldump -h"${stagingDbHost}" -u"${stagingDbUser}" -p"${stagingDbPass}" "${stagingDbName}" > "$STAGING_BACKUP_FILE"
    echo -e "${GREEN}[Ok] Staging database backup saved to: ${STAGING_BACKUP_FILE}${NC}"

    # B. Cleanup old backups (keep at least the 3 newest backups, delete older than 7 days)
    echo "Cleaning up old database backups..."
    for prefix in backup_staging_before_sync_ backup_prod_before_sync_; do
        backups=()
        while IFS= read -r backup_file; do
            [ -n "$backup_file" ] && backups+=("$backup_file")
        done < <(ls -t "${STAGING_BACKUP_DIR}/${prefix}"*.sql 2>/dev/null)
        if [ ${#backups[@]} -gt 3 ]; then
            for ((i=3; i<${#backups[@]}; i++)); do
                file="${backups[$i]}"
                if [ -n "$(find "$file" -mtime +7 2>/dev/null)" ]; then
                    echo "Deleting old backup: $(basename "$file")"
                    rm -f "$file"
                fi
            done
        fi
    done

    # C. Dump Production DB (Optimized schema + data pass)
    if [ "${EXCLUDE_HEAVY_DB_DATA:-true}" = true ]; then
        echo "Dumping Production database (Optimized: skipping heavy log & statistics data)..."
        # Pass 1: Dump schema (structures only) for all tables
        mysqldump -h"${prodDbHost}" -u"${prodDbUser}" -p"${prodDbPass}" --no-data "${prodDbName}" > "$TEMP_PROD_DUMP"
        
        # Pass 2: Dump data for all tables EXCEPT logs & statistics
        IGNORE_ARGS=""
        for tbl in log mail connections connections_page connections_source guest pagenotfound statsearch report404 gdpr_activity_log; do
            IGNORE_ARGS="${IGNORE_ARGS} --ignore-table=${prodDbName}.${prodDbPrefix}${tbl}"
        done
        mysqldump -h"${prodDbHost}" -u"${prodDbUser}" -p"${prodDbPass}" --no-create-info ${IGNORE_ARGS} "${prodDbName}" >> "$TEMP_PROD_DUMP"
    else
        echo "Dumping Production database (Full dump)..."
        mysqldump -h"${prodDbHost}" -u"${prodDbUser}" -p"${prodDbPass}" "${prodDbName}" > "$TEMP_PROD_DUMP"
    fi

    # D. Import into Staging DB
    echo "Importing Production database dump into Staging..."
    mysql -h"${stagingDbHost}" -u"${stagingDbUser}" -p"${stagingDbPass}" "${stagingDbName}" < "$TEMP_PROD_DUMP"
    rm -f "$TEMP_PROD_DUMP"

    # E. Adjust shop URLs and domains in Staging
    echo "Adjusting Staging URLs and configs in database..."
    SQL_QUERIES="
        UPDATE ${stagingDbPrefix}shop_url SET domain = '${STAGING_DOMAIN}', domain_ssl = '${STAGING_DOMAIN}';
        UPDATE ${stagingDbPrefix}configuration SET value = '${STAGING_DOMAIN}' WHERE name = 'PS_SHOP_DOMAIN';
        UPDATE ${stagingDbPrefix}configuration SET value = '${STAGING_DOMAIN}' WHERE name = 'PS_SHOP_DOMAIN_SSL';
    "
    if [ -n "$DEVELOPER_EMAIL" ]; then
        SQL_QUERIES="${SQL_QUERIES} UPDATE ${stagingDbPrefix}configuration SET value = '${DEVELOPER_EMAIL}' WHERE name = 'PS_SHOP_EMAIL';"
    fi
    if [ -n "$DISABLE_MODULES_ON_STAGING" ]; then
        for mod in $DISABLE_MODULES_ON_STAGING; do
            SQL_QUERIES="${SQL_QUERIES} DELETE FROM ${stagingDbPrefix}module_shop WHERE id_module = (SELECT id_module FROM ${stagingDbPrefix}module WHERE name = '${mod}');"
            SQL_QUERIES="${SQL_QUERIES} UPDATE ${stagingDbPrefix}module SET active = 0 WHERE name = '${mod}';"
        done
    fi
    mysql -h"${stagingDbHost}" -u"${stagingDbUser}" -p"${stagingDbPass}" "${stagingDbName}" -e "${SQL_QUERIES}"
    echo -e "${GREEN}[Ok] Database sync, URL adaptation and config overrides complete.${NC}"
fi

# 7. Asset Sync (rsync)
echo -e "\n${BLUE}=== Synchronizing Assets... ===${NC}"

sync_dir() {
    local name=$1
    echo "Syncing ${name} directory..."
    if [ "$DRY_RUN" = true ]; then
        echo "[Dry-Run] Would run: rsync -avz --delete --exclude='.htaccess' --exclude='index.php' ${PROD_DIR_PHYS}/${name}/ ${STAGING_DIR_PHYS}/${name}/"
    else
        rsync -avz --delete --exclude='.htaccess' --exclude='index.php' "${PROD_DIR_PHYS}/${name}/" "${STAGING_DIR_PHYS}/${name}/"
    fi
}

sync_dir "download"
sync_dir "upload"

# vendor/ is not tracked in Git (see .gitignore) – keep it identical to Production,
# otherwise Staging may mix core files of one version with vendor/ of another one
# (e.g. after an upgrade test with ps-upgrade.sh).
if [ -d "${PROD_DIR_PHYS}/vendor" ]; then
    echo "Syncing vendor directory (not tracked in Git)..."
    if [ "$DRY_RUN" = true ]; then
        echo "[Dry-Run] Would run: rsync -a --delete ${PROD_DIR_PHYS}/vendor/ ${STAGING_DIR_PHYS}/vendor/"
    else
        rsync -a --delete "${PROD_DIR_PHYS}/vendor/" "${STAGING_DIR_PHYS}/vendor/"
    fi
else
    echo -e "${ORANGE}[Warning] ${PROD_DIR_PHYS}/vendor not found – vendor sync skipped.${NC}"
fi

# Sync module-level vendor/ directories for custom submodules (where vendor/ is
# gitignored, e.g. custom_module_a, custom_module_b)
# or when vendor/autoload.php is missing on Staging. Never overwrite Git-tracked
# module vendor/ folders (such as modules/autoupgrade/vendor).
echo "Syncing gitignored module vendor directories..."
for prod_mod_vendor in "${PROD_DIR_PHYS}"/modules/*/vendor; do
    [ -d "$prod_mod_vendor" ] || continue
    mod_name=$(basename "$(dirname "$prod_mod_vendor")")
    staging_mod_dir="${STAGING_DIR_PHYS}/modules/${mod_name}"
    [ -d "$staging_mod_dir" ] || continue
    if [ -e "${staging_mod_dir}/.git" ] || [ ! -f "${staging_mod_dir}/vendor/autoload.php" ]; then
        if [ "$DRY_RUN" = true ]; then
            echo "[Dry-Run] Would run: rsync -a --delete ${prod_mod_vendor}/ ${staging_mod_dir}/vendor/"
        else
            rsync -a --delete "${prod_mod_vendor}/" "${staging_mod_dir}/vendor/"
        fi
    fi
done

if [ "$SYNC_IMAGES" = true ]; then
    echo "Syncing images (SYNC_IMAGES=true)..."
    if [ "$DRY_RUN" = true ]; then
        echo "[Dry-Run] Would run: rsync -avz --delete --exclude='.htaccess' --exclude='index.php' --exclude='default.jpg' --exclude='default.png' ${PROD_DIR_PHYS}/img/ ${STAGING_DIR_PHYS}/img/"
    else
        rsync -avz --delete --exclude='.htaccess' --exclude='index.php' --exclude='default.jpg' --exclude='default.png' "${PROD_DIR_PHYS}/img/" "${STAGING_DIR_PHYS}/img/"
    fi
else
    echo -e "${ORANGE}Image directory sync skipped (SYNC_IMAGES=false). Fallback Apache Rewrite rules will handle images.${NC}"
fi
fi # end if [ "$HTACCESS_ONLY" != true ]

# 8. Apache Rewrite Rules for Image Fallback & Domain Adaptations
echo -e "\n${BLUE}=== Updating Apache Rules & Image Fallbacks in .htaccess... ===${NC}"
HTACCESS_FILE="${STAGING_DIR_PHYS}/.htaccess"
IMG_HTACCESS_FILE="${STAGING_DIR_PHYS}/img/.htaccess"

if [ "$DRY_RUN" = true ]; then
    echo "[Dry-Run] Would adapt HTTP_HOST rules in ${HTACCESS_FILE} from ${PROD_DOMAIN} to ${STAGING_DOMAIN}"
    echo "[Dry-Run] Would enable Basic Auth password protection in ${HTACCESS_FILE}"
    echo "[Dry-Run] Would inject product image clean URL fallback rules into ${HTACCESS_FILE}"
    echo "[Dry-Run] Would update permissions and inject missing image fallback rules into ${IMG_HTACCESS_FILE}"
else
    # A. Adapt PrestaShop HTTP_HOST rewrite conditions in root .htaccess so product/category rules match on Staging
    if [ -f "$HTACCESS_FILE" ]; then
        # Use portable sed with .bak extension to work seamlessly on both GNU and BSD/FreeBSD sed
        sed -i.bak "s/RewriteCond %{HTTP_HOST} ^${PROD_DOMAIN}\$/RewriteCond %{HTTP_HOST} ^(${STAGING_DOMAIN}|${PROD_DOMAIN})\$/g" "$HTACCESS_FILE" && rm -f "$HTACCESS_FILE.bak"
        
        # Enable Basic Auth password protection for Staging
        # Uncomments the 4 commented-out lines below "# Password Protection"
        if grep -q '^#AuthUserFile' "$HTACCESS_FILE"; then
            sed -i.bak 's/^#AuthUserFile/AuthUserFile/; s/^#AuthType/AuthType/; s/^#AuthName/AuthName/; s/^#Require valid-user/Require valid-user/' "$HTACCESS_FILE" && rm -f "$HTACCESS_FILE.bak"
            echo -e "${GREEN}[Ok] Password protection enabled for Staging.${NC}"
        elif grep -q '^AuthUserFile' "$HTACCESS_FILE"; then
            echo -e "${GREEN}[Ok] Password protection already active.${NC}"
        else
            echo -e "${ORANGE}[Warning] No password protection lines found in .htaccess. Staging is NOT password-protected!${NC}"
        fi
        
        # Remove legacy fallback blocks cleanly using portable awk
        awk '/# Staging Image Fallback Start/{p=1; next} /# Staging Image Fallback End/{p=0; next} /# Staging Clean URL Image Fallback Start/{p=1; next} /# Staging Clean URL Image Fallback End/{p=0; next} !p' "$HTACCESS_FILE" > "$HTACCESS_FILE.tmp" && mv "$HTACCESS_FILE.tmp" "$HTACCESS_FILE"

        # Inject clean URL fallback in root .htaccess using full %{REQUEST_URI} to preserve exact filenames
        (
            echo "# Staging Clean URL Image Fallback Start"
            echo "<IfModule mod_setenvif.c>"
            echo "  SetEnvIfNoCase Authorization \"(.+)\" HTTP_AUTHORIZATION=\$1"
            echo "</IfModule>"
            echo ""
            echo "<IfModule mod_rewrite.c>"
            echo "  RewriteEngine On"
            echo "  # Rewrite clean URLs to physical paths on Staging so they can be checked and served locally"
            echo "  RewriteRule ^(([\d])(?:\-[\w-]*)?)/.+(\.(?:jpe?g|webp|png|avif|gif))\$ img/p/\$2/\$1\$3 [L]"
            echo "  RewriteRule ^(([\d])([\d])(?:\-[\w-]*)?)/.+(\.(?:jpe?g|webp|png|avif|gif))\$ img/p/\$2/\$3/\$1\$4 [L]"
            echo "  RewriteRule ^(([\d])([\d])([\d])(?:\-[\w-]*)?)/.+(\.(?:jpe?g|webp|png|avif|gif))\$ img/p/\$2/\$3/\$4/\$1\$5 [L]"
            echo "  RewriteRule ^(([\d])([\d])([\d])([\d])(?:\-[\w-]*)?)/.+(\.(?:jpe?g|webp|png|avif|gif))\$ img/p/\$2/\$3/\$4/\$5/\$1\$6 [L]"
            echo "  RewriteRule ^(([\d])([\d])([\d])([\d])([\d])(?:\-[\w-]*)?)/.+(\.(?:jpe?g|webp|png|avif|gif))\$ img/p/\$2/\$3/\$4/\$5/\$6/\$1\$7 [L]"
            echo "  RewriteRule ^(([\d])([\d])([\d])([\d])([\d])([\d])(?:\-[\w-]*)?)/.+(\.(?:jpe?g|webp|png|avif|gif))\$ img/p/\$2/\$3/\$4/\$5/\$6/\$7/\$1\$8 [L]"
            echo "  RewriteRule ^(([\d])([\d])([\d])([\d])([\d])([\d])([\d])(?:\-[\w-]*)?)/.+(\.(?:jpe?g|webp|png|avif|gif))\$ img/p/\$2/\$3/\$4/\$5/\$6/\$7/\$8/\$1\$9 [L]"
            echo "  RewriteRule ^c/([\d]+)(\-[\.*\w-]*)/.+(\.(?:jpe?g|webp|png|avif|gif))\$ img/c/\$1\$2\$3 [L]"
            echo "  RewriteRule ^c/([a-zA-Z_-]+)(-[\d]+)?/.+(\.(?:jpe?g|webp|png|avif|gif))\$ img/c/\$1\$2\$3 [L]"
            echo "</IfModule>"
            echo "# Staging Clean URL Image Fallback End"
            echo ""
            cat "$HTACCESS_FILE"
        ) > "${HTACCESS_FILE}.tmp" && mv "${HTACCESS_FILE}.tmp" "$HTACCESS_FILE"
        echo -e "${GREEN}[Ok] Root .htaccess rules updated for Staging domain & clean URLs.${NC}"
    fi

    # B. Update img/.htaccess to grant access and redirect missing images without 403 Forbidden errors
    if [ -d "${STAGING_DIR_PHYS}/img" ]; then
        # Create an updated img/.htaccess that allows access and handles missing files
        cat <<EOT > "$IMG_HTACCESS_FILE"
# Staging Image Directory Fallback Start
<IfModule mod_rewrite.c>
  RewriteEngine On
  RewriteCond %{REQUEST_FILENAME} !-f
  RewriteRule ^(.*)\$ https://${PROD_DOMAIN}/img/\$1 [QSA,L,R=302]
</IfModule>
# Staging Image Directory Fallback End

# Apache 2.2
<IfModule !mod_authz_core.c>
    Order allow,deny
    Allow from all
</IfModule>

# Apache 2.4
<IfModule mod_authz_core.c>
    Require all granted
</IfModule>
EOT
        echo -e "${GREEN}[Ok] img/.htaccess permissions & fallback updated successfully.${NC}"
    fi

    # C. Lock files in the local Git index so they are hidden from 'git status'
    echo "Hiding parameters.php and .htaccess modifications from Git status..."
    for f in app/config/parameters.php .htaccess img/.htaccess; do
        git -C "$STAGING_DIR_PHYS" update-index --assume-unchanged "$f" 2>/dev/null || true
    done
fi

if [ "$HTACCESS_ONLY" = true ]; then
    echo -e "\n${GREEN}==================================================${NC}"
    if [ "$DRY_RUN" = true ]; then
        echo -e "${GREEN}        DRY-RUN HTACCESS UPDATE COMPLETE          ${NC}"
    else
        echo -e "${GREEN}      STAGING .HTACCESS & IMAGE RULES APPLIED     ${NC}"
    fi
    echo -e "${GREEN}==================================================${NC}"
    exit 0
fi

# 9. Cache Reset & OPcache reset
echo -e "\n${BLUE}=== Resetting Caches... ===${NC}"
if [ "$DRY_RUN" = true ]; then
    echo "[Dry-Run] Would delete var/cache/prod/* and var/cache/dev/*"
    echo "[Dry-Run] Would hit reset endpoint: https://${STAGING_DOMAIN}/helper/reset_opcache.php"
else
    echo "Clearing PrestaShop Symfony cache..."
    # Fast rename & background delete trick to avoid waiting for thousands of file deletions
    for env in prod dev; do
        cache_path="${STAGING_DIR_PHYS}/var/cache/${env}"
        if [ -d "$cache_path" ]; then
            old_cache_path="${cache_path}_old_$(date +%s)"
            mv "$cache_path" "$old_cache_path" 2>/dev/null
            mkdir -p "$cache_path"
            chmod 775 "$cache_path" 2>/dev/null
            rm -rf "$old_cache_path" &
        fi
    done
    
    echo "Resetting PHP OPcache..."
    # Ensure reset_opcache.php is accessible even with Basic Auth enabled on Staging
    HELPER_HTACCESS="${STAGING_DIR_PHYS}/helper/.htaccess"
    
    # Remove old auto-generated block if present, then append fresh block
    if [ -f "$HELPER_HTACCESS" ]; then
        # Strip previously injected block between markers
        awk '/# Sync Script Auth Bypass Start/{p=1; next} /# Sync Script Auth Bypass End/{p=0; next} !p' "$HELPER_HTACCESS" > "${HELPER_HTACCESS}.tmp" && mv "${HELPER_HTACCESS}.tmp" "$HELPER_HTACCESS"
    fi
    
    cat <<'HELPERHT' >> "$HELPER_HTACCESS"
# Sync Script Auth Bypass Start
Options -Indexes

# Allow reset_opcache.php to be called without Basic Auth (protected by ENV_CHECK_TOKEN, used by sync/upgrade scripts)
<Files "reset_opcache.php">
    <IfModule mod_authz_core.c>
        Require all granted
    </IfModule>
    <IfModule !mod_authz_core.c>
        Order allow,deny
        Allow from all
        Satisfy any
    </IfModule>
</Files>

# Deny access to sensitive files (.env, backups, shell scripts, logs)
<FilesMatch "\.(env|sh|sql|gz|log|dbconf|bak)$">
    <IfModule mod_authz_core.c>
        Require all denied
    </IfModule>
    <IfModule !mod_authz_core.c>
        Order deny,allow
        Deny from all
    </IfModule>
</FilesMatch>
# Sync Script Auth Bypass End
HELPERHT
    if [ -z "${ENV_CHECK_TOKEN:-}" ]; then
        ENV_CHECK_TOKEN="$(openssl rand -hex 16 2>/dev/null || php -r 'echo bin2hex(random_bytes(16));' 2>/dev/null || head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n')"
        if [ -n "$ENV_CHECK_TOKEN" ]; then
            {
                printf '\n# Auto-generated by sync-prod-to-staging.sh (%s): token for helper/reset_opcache.php and helper/env-check.php\n' "$(date '+%Y-%m-%d')"
                printf 'ENV_CHECK_TOKEN=%s\n' "$ENV_CHECK_TOKEN"
            } >> "$ENV_FILE"
            chmod 600 "$ENV_FILE" 2>/dev/null || true
        fi
    fi
    # Make curl call to trigger web-server OPcache reset (in case CLI doesn't clear FPM)
    # We bypass SSL verification check if the hosting provider uses an internal self-signed SSL certificate on the staging domain
    OPCACHE_RESET_URL="https://${STAGING_DOMAIN}/helper/reset_opcache.php"
    echo "Calling ${OPCACHE_RESET_URL}..."
    if [ -n "${ENV_CHECK_TOKEN:-}" ] && curl -fsS -k -L "${OPCACHE_RESET_URL}?token=${ENV_CHECK_TOKEN}"; then
        echo -e "\n${GREEN}[Ok] Caches successfully reset.${NC}"
    else
        echo -e "\n${ORANGE}[Warn] Could not reset OPcache via ${OPCACHE_RESET_URL} (check ENV_CHECK_TOKEN / HTTPS).${NC}"
    fi
fi

echo -e "\n${GREEN}==================================================${NC}"
if [ "$DRY_RUN" = true ]; then
    echo -e "${GREEN}             DRY-RUN SYNC COMPLETE                ${NC}"
else
    echo -e "${GREEN}          STAGING SYNC SUCCESSFULLY RUN           ${NC}"
fi
echo -e "${GREEN}==================================================${NC}"
