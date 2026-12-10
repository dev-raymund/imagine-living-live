#!/usr/bin/env bash
# Run on the VPS as user ploi (stylesheet update from GitHub main).
#   cd /home/ploi/imagineliving.co.uk
#   curl -fsSL "https://raw.githubusercontent.com/dev-raymund/imagine-living-live/main/scripts/vps-pull-css.sh" -o /tmp/vps-pull-css.sh
#   bash /tmp/vps-pull-css.sh dev-raymund imagine-living-live
# Never run as root.
#
# Stylesheet only. Installs the current build from the repo, which contains
# everything shipped before (Download button, mobile fixes) plus:
#   - the Home / For Sale / To Rent / Bedrooms / Property Type labels above
#     "Properties in this development" are hidden (they did nothing)
# Update CSS_OK / CSS_AFTER here whenever the stylesheet is rebuilt.
# The built stylesheet is replaced only if it is a known live version. The
# layout's stylesheet link gets a ?v= version so phones fetch the new file
# instead of a cached one. Backed up first to ~/backups/css-<time>/
# with a restore.sh; rolls back itself if the site check fails.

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

CSS=public/site.generated.css
LAYOUT=resources/views/layout.antlers.html
CSS_OK=(
    822ea83fe7763ce6581bbaf2399e98241e7c5b4da7f48ca3be060c0e4b63eb8f # CTA update
    e6cf5a7c3e093a1959b484856845f68e1b85f7b3fae94a97993205bb3ceb48ca # + Download button
    cf1a05ebae7a3de21de633e1280454e28d1dd2c90989c00595e86dc2e188f591 # + mobile fixes
    c7305f30b936b753f7580a8af2f0f35b385655f97d4c2e878e8ee0ffce7a3f09 # + hidden filter labels
)
CSS_AFTER=e8fbe02c55133463a31e883d0f96c88d00e5a46c4515ab09502d20431541fdcf
VERSION="${CSS_AFTER:0:8}"

echo "→ Checking the live files"
current="$(sha256sum "$CSS" | cut -d' ' -f1)"
known=""
for ok in "${CSS_OK[@]}" "$CSS_AFTER"; do [ "$current" = "$ok" ] && known=1; done
if [ -z "$known" ]; then
    echo "   ✗ $CSS is not a version this script knows (sha256 $current)." >&2
    echo "   Nothing has been touched. Send this output." >&2
    exit 1
fi
if ! grep -qE 'href="/site\.generated\.css(\?v=[a-z0-9]+)?"' "$LAYOUT"; then
    echo "   ✗ couldn't find the stylesheet link in $LAYOUT. Nothing has been touched." >&2
    exit 1
fi
echo "   ok"

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
echo "→ Downloading $CSS"
mkdir -p "$STAGE/public"
for attempt in 1 2 3; do
    if curl -fsSL --retry 2 --retry-delay 2 "${BASE}/${CSS}" -o "$STAGE/$CSS"; then break; fi
    [ "$attempt" = 3 ] && { echo "   FAILED - nothing on the site has been changed" >&2; exit 1; }
    echo "   retry ${attempt}/3"; sleep 3
done
if [ "$(sha256sum "$STAGE/$CSS" | cut -d' ' -f1)" != "$CSS_AFTER" ]; then
    echo "   ✗ downloaded stylesheet is not the expected build - nothing changed" >&2
    exit 1
fi

BACKUP="${BACKUP_ROOT:-$HOME/backups}/css-$(date +%Y%m%d-%H%M%S)"
echo "→ Backing up to $BACKUP"
for f in "$CSS" "$LAYOUT"; do
    mkdir -p "$BACKUP/files/$(dirname "$f")"
    cp -p "$f" "$BACKUP/files/$f"
done
{
    echo "#!/usr/bin/env bash"
    echo "set -euo pipefail"
    echo "cd \"$APP_DIR\""
    echo "cp -a \"$BACKUP/files/.\" ."
    echo "php artisan view:clear"
    echo "php please static:clear"
    echo "echo \"✓ Restored the files from $BACKUP\""
} > "$BACKUP/restore.sh"

echo "→ Installing"
cp "$STAGE/$CSS" "$CSS"
sed -i -E "s#href=\"/site\.generated\.css(\?v=[a-z0-9]+)?\"#href=\"/site.generated.css?v=${VERSION}\"#" "$LAYOUT"
php artisan view:clear
php please static:clear

echo "→ Checking"
for p in / /developments /developments/cityview-point /contact-us; do
    code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 120 "${SITE_URL}$p" || true)"
    if [ "$code" = "000" ]; then
        echo "   ? $p could not be reached from the server; check it in a browser"
        continue
    fi
    if [ "$code" != "200" ]; then
        echo "   ✗ $p returned $code - putting the previous version back"
        bash "$BACKUP/restore.sh"
        exit 1
    fi
    echo "   ✓ $p"
done
if curl -s --max-time 60 "${SITE_URL}/developments/cityview-point" | grep -q "site.generated.css?v=${VERSION}"; then
    echo "   ✓ pages link the new stylesheet (?v=${VERSION})"
else
    echo "   ? couldn't confirm the stylesheet link; check in a browser"
fi

echo
echo "✓ Done. Open a development page on your phone."
echo "  Undo: bash $BACKUP/restore.sh"
