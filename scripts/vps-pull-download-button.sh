#!/usr/bin/env bash
# Run on the VPS as user ploi (floor plan / brochure "Download" button).
#   cd /home/ploi/imagineliving.co.uk
#   curl -fsSL "https://raw.githubusercontent.com/dev-raymund/imagine-living-live/main/scripts/vps-pull-download-button.sh" -o /tmp/vps-pull-download-button.sh
#   bash /tmp/vps-pull-download-button.sh dev-raymund imagine-living-live
# Never run as root.
#
# CSS only: the Floor plan and Brochure rows on development pages get a pink
# "Download" button on the right instead of the faint grey icon. No templates
# change. The built stylesheet is replaced only if it is the version currently
# in the repo before this change; otherwise it stops untouched. Backed up first
# to ~/backups/download-button-<time>/ with a restore.sh; rolls back itself if
# the site check fails.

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
SRC=resources/views/components/developments/developmentDetail.css
CSS_BEFORE=822ea83fe7763ce6581bbaf2399e98241e7c5b4da7f48ca3be060c0e4b63eb8f
CSS_AFTER=e6cf5a7c3e093a1959b484856845f68e1b85f7b3fae94a97993205bb3ceb48ca

echo "→ Checking the live stylesheet"
current="$(sha256sum "$CSS" | cut -d' ' -f1)"
if [ "$current" = "$CSS_AFTER" ]; then
    echo "   already up to date - nothing to do"
    exit 0
fi
if [ "$current" != "$CSS_BEFORE" ]; then
    echo "   ✗ $CSS is not the expected version (sha256 $current)." >&2
    echo "   Nothing has been touched. Send this output." >&2
    exit 1
fi
echo "   ok"

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
for f in "$CSS" "$SRC"; do
    echo "→ $f"
    mkdir -p "$STAGE/$(dirname "$f")"
    curl -fsSL --retry 3 --retry-delay 2 "${BASE}/${f}" -o "$STAGE/$f" ||
        { echo "   FAILED - nothing on the site has been changed" >&2; exit 1; }
done
if [ "$(sha256sum "$STAGE/$CSS" | cut -d' ' -f1)" != "$CSS_AFTER" ]; then
    echo "   ✗ downloaded stylesheet is not the expected build - nothing changed" >&2
    exit 1
fi

BACKUP="${BACKUP_ROOT:-$HOME/backups}/download-button-$(date +%Y%m%d-%H%M%S)"
echo "→ Backing up to $BACKUP"
mkdir -p "$BACKUP/files"
for f in "$CSS" "$SRC"; do
    mkdir -p "$BACKUP/files/$(dirname "$f")"
    cp -p "$f" "$BACKUP/files/$f"
done
{
    echo "#!/usr/bin/env bash"
    echo "set -euo pipefail"
    echo "cd \"$APP_DIR\""
    echo "cp -a \"$BACKUP/files/.\" ."
    echo "php please static:clear"
    echo "echo \"✓ Restored the files from $BACKUP\""
} > "$BACKUP/restore.sh"

echo "→ Installing"
cp "$STAGE/$CSS" "$CSS"
cp "$STAGE/$SRC" "$SRC"
php please static:clear

echo "→ Checking"
code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 60 "${SITE_URL}/developments/cityview-point" || true)"
if [ "$code" != "200" ] && [ "$code" != "000" ]; then
    echo "   ✗ /developments/cityview-point returned $code - putting the previous version back"
    bash "$BACKUP/restore.sh"
    exit 1
fi
if curl -s --max-time 60 "${SITE_URL}/site.generated.css" | grep -q 'content:"Download"'; then
    echo "   ✓ new stylesheet is being served"
else
    echo "   ? couldn't confirm the new stylesheet from the server; check in a browser (hard refresh)"
fi

echo
echo "✓ Done. Hard-refresh a development page (Ctrl+F5) to see the Download buttons."
echo "  Undo: bash $BACKUP/restore.sh"
