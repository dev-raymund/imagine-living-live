#!/usr/bin/env bash
# Run on the VPS as user ploi (page-speed fixes from GitHub main).
#   cd /home/ploi/imagineliving.co.uk
#   curl -fsSL "https://raw.githubusercontent.com/dev-raymund/imagine-living-live/main/scripts/vps-pull-speed.sh" -o /tmp/vps-pull-speed.sh
#   bash /tmp/vps-pull-speed.sh dev-raymund imagine-living-live
# Never run as root.
#
# What it changes (see scripts/apply-image-optimisations.php):
#   - homepage hero, banners, featured grid, image-aside and the development
#     gallery use resized WebP images instead of the 1-2 MB original uploads;
#     gallery slides after the first load lazily
#   - resized images are written to public/img and served by nginx as plain
#     files, instead of going through PHP on every request
#   - Leaflet (147 KB) is no longer loaded on every page, only on development
#     pages, which already load it themselves
# It patches the templates in place, so it works whether or not the CTA and
# properties updates have been run, and in either order.
#
# Everything it changes is backed up first to ~/backups/speed-<time>/ with a
# restore.sh. Afterwards it loads the main pages; if any fails it prints the
# error and runs restore.sh itself.

set -euo pipefail

GITHUB_USER="${1:-dev-raymund}"
GITHUB_REPO="${2:-imagine-living-live}"
BRANCH="${3:-main}"
BASE="${BASE:-https://raw.githubusercontent.com/${GITHUB_USER}/${GITHUB_REPO}/${BRANCH}}"

APP_DIR="${APP_DIR:-/home/ploi/imagineliving.co.uk}"
SITE_URL="${SITE_URL:-https://imagineliving.co.uk}"
cd "$APP_DIR"

if [ "$(id -u)" -eq 0 ]; then
    echo "Run this as ploi, not root." >&2
    exit 1
fi

PATCHER=scripts/apply-image-optimisations.php
TOUCHED=(
    config/statamic/assets.php
    resources/views/layout.antlers.html
    resources/views/components/hero/_hero.antlers.html
    resources/views/components/banner/_banner.antlers.html
    resources/views/components/featuredgrid/_featured-grid.antlers.html
    resources/views/components/imgasideover/_imgasideover.antlers.html
    resources/views/development-detail.antlers.html
)

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

echo "→ Downloading $PATCHER"
mkdir -p "$STAGE/scripts"
for attempt in 1 2 3; do
    if curl -fsSL --retry 2 --retry-delay 2 "${BASE}/${PATCHER}" -o "$STAGE/$PATCHER"; then
        break
    fi
    [ "$attempt" = 3 ] && { echo "   FAILED - nothing on the site has been changed" >&2; exit 1; }
    echo "   retry ${attempt}/3"; sleep 3
done

BACKUP="${BACKUP_ROOT:-$HOME/backups}/speed-$(date +%Y%m%d-%H%M%S)"
echo "→ Backing up current files to $BACKUP"
mkdir -p "$BACKUP/files"
for f in "${TOUCHED[@]}"; do
    mkdir -p "$BACKUP/files/$(dirname "$f")"
    cp -p "$f" "$BACKUP/files/$f"
done
CONFIG_CACHED=""
[ -f bootstrap/cache/config.php ] && CONFIG_CACHED=1
{
    echo "#!/usr/bin/env bash"
    echo "# Puts back everything vps-pull-speed.sh changed on $(date '+%Y-%m-%d %H:%M')."
    echo "set -euo pipefail"
    echo "cd \"$APP_DIR\""
    echo "cp -a \"$BACKUP/files/.\" ."
    if [ -n "$CONFIG_CACHED" ]; then echo "php artisan config:cache"; else echo "php artisan config:clear"; fi
    echo "php please stache:clear"
    echo "php artisan view:clear"
    echo "php artisan cache:clear"
    echo "php please static:clear"
    echo "echo \"✓ Restored the files from $BACKUP\""
} > "$BACKUP/restore.sh"

echo "→ Patching templates and config"
# Checks every patch first and writes nothing if any doesn't match.
if ! php "$STAGE/$PATCHER" "$APP_DIR"; then
    echo "✗ Nothing has been changed. Send this output." >&2
    exit 1
fi
mkdir -p scripts && cp "$STAGE/$PATCHER" "$PATCHER"

status() {
    curl -s -o /dev/null -w '%{http_code}' --max-time "${2:-60}" "${SITE_URL}$1" || true
}

roll_back() {
    echo "   ✗ $1"
    local log
    log="$(ls -t storage/logs/laravel*.log 2>/dev/null | head -n 1 || true)"
    if [ -n "$log" ]; then
        echo "   Last error logged:"
        grep -h -E '^\[[^]]+\] [a-z]+\.ERROR' "$log" | tail -n 1 | cut -c1-900 || true
    fi
    echo "→ Putting the previous version back"
    bash "$BACKUP/restore.sh"
    echo "   / now returns $(status /)"
    echo
    echo "✗ Deploy rolled back. Nothing from this update is live. Send the error line above."
    exit 1
}

echo "→ Config and caches"
{
    if [ -n "$CONFIG_CACHED" ]; then php artisan config:cache; else php artisan config:clear; fi &&
    php please stache:clear &&
    php artisan view:clear &&
    php artisan cache:clear &&
    php please static:clear
} || roll_back "clearing caches failed"

# The first visit to each page now generates its resized images, which can
# take a while on image-heavy pages, so warm them with a generous timeout
# before the real checks.
PAGES=(/ /developments /about-us /contact-us /developments/cityview-point)
echo "→ Generating resized images (first visit to each page; can take a few minutes)"
# A gateway timeout (504) here is expected on /developments: the web server
# gives up waiting, but the images made so far are kept, so each retry gets
# further until the page renders.
for p in "${PAGES[@]}"; do
    for try in 1 2 3 4 5 6 7 8; do
        start=$(date +%s)
        code="$(status "$p" 600)"
        echo "   $p → $code in $(( $(date +%s) - start ))s"
        case "$code" in 200|404|000) break ;; esac
        sleep 2
    done
done

echo "→ Checking the site"
for p in "${PAGES[@]}"; do
    for pass in render cached; do
        code="$(status "$p")"
        if [ "$code" = "000" ]; then
            UNCHECKED=1
            echo "   ? $p could not be reached from the server; check it in a browser"
            break 2
        fi
        # /about-us is optional: not every install has it.
        if [ "$code" = "404" ] && [ "$p" = "/about-us" ]; then
            break
        fi
        if [ "$code" != "200" ]; then
            roll_back "$p returned $code ($pass)"
        fi
    done
    echo "   ✓ $p"
done

if [ -z "${UNCHECKED:-}" ]; then
    home="$(curl -s --max-time 60 "${SITE_URL}/")"
    img="$(echo "$home" | grep -oE "/img/[^\"' )]+\.webp" | head -n 1 || true)"
    [ -n "$img" ] || roll_back "the homepage has no resized (.webp) images"
    file="public${img}"
    [ -f "$file" ] || roll_back "$img is referenced but $file was not generated"
    code="$(status "$img")"
    [ "$code" = "200" ] || roll_back "$img returned $code"
    echo "   ✓ resized images generated and served ($img)"
    if echo "$home" | grep -q 'unpkg.com/leaflet'; then
        roll_back "the homepage still loads Leaflet"
    fi
    echo "   ✓ Leaflet no longer on the homepage"
fi

echo
echo "✓ Done."
if [ -n "${UNCHECKED:-}" ]; then
    echo "  ! The site couldn't be checked from the server - open it in a browser now."
fi
echo "  Resized images: $(find public/img -type f 2>/dev/null | wc -l) files, $(du -sh public/img 2>/dev/null | cut -f1)"
echo "  Undo everything: bash $BACKUP/restore.sh"
