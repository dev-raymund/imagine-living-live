#!/usr/bin/env bash
# Run on the VPS as user ploi (pull the development page CTA update from GitHub main).
#   cd /home/ploi/imagineliving.co.uk
#   curl -fsSL "https://raw.githubusercontent.com/dev-raymund/imagine-living-live/main/scripts/vps-pull-development-cta.sh" -o /tmp/vps-pull-development-cta.sh
#   bash /tmp/vps-pull-development-cta.sh dev-raymund imagine-living-live
# Never run as root.
#
# What it ships, on every development detail page:
#   - "View phone number" becomes "Call us <number>", a tel: link
#   - "Request more details" opens the contact form in the side panel and
#     submits it in place, so the visitor stays on the development page
#   - a Brochure download row under "Property information & downloads", fed by a
#     new Brochure field on the development blueprint
#   - the property card specs (type, beds, baths, size) on one row
#
# It deliberately does NOT replace development-detail.antlers.html: the repo copy
# also carries the September properties-grid rebuild, which was never deployed.
# The brochure row is inserted into the live template instead.
#
# Everything it replaces is backed up first to ~/backups/development-cta-<time>/,
# together with a restore.sh. Afterwards it loads the main pages; if any of them
# fails it prints the error and runs restore.sh itself.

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

CTA=resources/views/components/developments/_development-sidebar-cta.antlers.html
PANELS=resources/views/components/developments/_development-panel-templates.antlers.html
FIELDSET=resources/fieldsets/development_detail.yaml
DETAIL=resources/views/development-detail.antlers.html

# Replaced whole, but only if the live copy is still the one last deployed
# (sha256 of the repo copy before this change). Otherwise stop untouched.
declare -A BEFORE=(
    ["$CTA"]=bbcb175817280f6343bfbd7e3bf2bc900cb272679eb4153725fc22afbca07303
    ["$PANELS"]=3979ff1d6406d411c8bb9cd321dfb769f2d673335821fa608002cea7658620d6
)
# ...or already this update (a re-run).
declare -A AFTER=(
    ["$CTA"]=b85a7f68a6662e4f996f1c28b79803d6622c58910aa9df9baf22bbb0c383008f
    ["$PANELS"]=088e1546f416ec38ad826ce223f43cbdf1a0f8ce61d888236fcd0af0a5d38355
)
# The fieldset is editable in the control panel, so a mismatch there only skips
# it (the Brochure field then has to be added by hand) instead of stopping.
FIELDSET_BEFORE=d1c9467056ba627dfe8062920eb8ac7f604be5f27ff2feb840abb6f5717d7c46

CODE_FILES=(
    "$CTA"
    "$PANELS"
    resources/views/components/developments/developmentDetail.js
    resources/views/components/developments/developmentDetail.css
    # Built assets, since this script doesn't run npm. The live layout loads
    # /site.js and /site.generated.css.
    public/site.js
    public/site.generated.css
)

echo "→ Checking the live copies are the expected versions"
for f in "${!BEFORE[@]}"; do
    current="$(sha256sum "$f" | cut -d' ' -f1)"
    if [ "$current" != "${BEFORE[$f]}" ] && [ "$current" != "${AFTER[$f]}" ]; then
        echo "   ✗ $f has changed on the server since the last deploy." >&2
        echo "   Nothing has been touched. Send this output so the change can be merged." >&2
        exit 1
    fi
done
if ! grep -q '{{ /floor_plan }}' "$DETAIL"; then
    echo "   ✗ $DETAIL has no {{ /floor_plan }} line to put the brochure row after." >&2
    echo "   Nothing has been touched." >&2
    exit 1
fi
echo "   ok"

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

# Download everything before touching the site, so a failed download (raw
# GitHub returns the odd transient 502) can't leave it half-updated.
pull() {
    local rel="$1"
    local attempt
    echo "→ $rel"
    mkdir -p "$STAGE/$(dirname "$rel")"
    for attempt in 1 2 3; do
        if curl -fsSL --retry 2 --retry-delay 2 "${BASE}/${rel}" -o "$STAGE/$rel"; then
            return 0
        fi
        echo "   retry ${attempt}/3 after transient failure"
        sleep 3
    done
    echo "   FAILED: ${rel} - nothing on the site has been changed" >&2
    return 1
}

echo "Downloading from ${BASE}"
for f in "${CODE_FILES[@]}" "$FIELDSET"; do
    pull "$f"
done

BACKUP="${BACKUP_ROOT:-$HOME/backups}/development-cta-$(date +%Y%m%d-%H%M%S)"
echo "→ Backing up current files to $BACKUP"
mkdir -p "$BACKUP/files"
for f in "${CODE_FILES[@]}" "$FIELDSET" "$DETAIL"; do
    if [ -f "$f" ]; then
        mkdir -p "$BACKUP/files/$(dirname "$f")"
        cp -p "$f" "$BACKUP/files/$f"
    fi
done
{
    echo "#!/usr/bin/env bash"
    echo "# Puts back everything vps-pull-development-cta.sh replaced on $(date '+%Y-%m-%d %H:%M')."
    echo "set -euo pipefail"
    echo "cd \"$APP_DIR\""
    echo "cp -a \"$BACKUP/files/.\" ."
    echo "php please stache:clear"
    echo "php artisan view:clear"
    echo "php artisan cache:clear"
    echo "php please static:clear"
    echo "echo \"✓ Restored the files from $BACKUP\""
} > "$BACKUP/restore.sh"

status() {
    curl -s -o /dev/null -w '%{http_code}' --max-time 60 "${SITE_URL}$1" || true
}

# From here on, anything that goes wrong puts the previous version back.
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

echo "→ Installing code"
for f in "${CODE_FILES[@]}"; do
    mkdir -p "$(dirname "$f")"
    cp "$STAGE/$f" "$f"
done

echo "→ Brochure field ($FIELDSET)"
current="$(sha256sum "$FIELDSET" | cut -d' ' -f1)"
if [ "$current" = "$FIELDSET_BEFORE" ]; then
    cp "$STAGE/$FIELDSET" "$FIELDSET"
    echo "   added"
elif grep -q 'handle: brochure' "$FIELDSET"; then
    echo "   already there"
else
    FIELDSET_SKIPPED=1
    echo "   SKIPPED: edited in the control panel since. Add an Assets field with"
    echo "   handle 'brochure' (max 1 file) to the development detail fieldset by hand."
fi

echo "→ Brochure row ($DETAIL)"
if grep -q '{{ brochure }}' "$DETAIL"; then
    echo "   already there"
else
    cat > "$STAGE/brochure.html" <<'ROW'
{{ brochure }}
<a href="{{ url }}" class="development-detail__info-row development-detail__info-row--download" download>
    <span>Brochure</span>
    <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true">
        <path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"></path>
        <polyline points="7 10 12 15 17 10"></polyline>
        <line x1="12" y1="15" x2="12" y2="3"></line>
    </svg>
</a>
{{ /brochure }}
ROW
    # Insert after the first {{ /floor_plan }}, at that line's indentation.
    awk -v rowfile="$STAGE/brochure.html" '
        { print }
        !done && /\{\{ \/floor_plan \}\}/ {
            match($0, /^[ \t]*/); indent = substr($0, 1, RLENGTH)
            while ((getline line < rowfile) > 0) print indent line
            done = 1
        }
    ' "$DETAIL" > "$STAGE/detail.new"
    cp "$STAGE/detail.new" "$DETAIL"
    echo "   inserted"
fi

echo "→ Caches (cache:clear also empties the static page cache)"
{
    php please stache:clear &&
    php artisan view:clear &&
    php artisan cache:clear &&
    php please static:clear
} || roll_back "clearing caches failed"

# Each page twice: the first request renders and caches it, the second is
# served from the static cache. Either can fail on its own.
echo "→ Checking the site"
for p in / /developments /developments/cityview-point /contact-us; do
    for pass in render cached; do
        code="$(status "$p")"
        if [ "$code" = "000" ]; then
            UNCHECKED=1
            echo "   ? $p could not be reached from the server; check it in a browser"
            break 2
        fi
        if [ "$code" != "200" ]; then
            roll_back "$p returned $code ($pass)"
        fi
    done
    echo "   ✓ $p"
done
if [ -z "${UNCHECKED:-}" ]; then
    if curl -s --max-time 60 "${SITE_URL}/developments/cityview-point" | grep -q 'development-panel-enquiry'; then
        echo "   ✓ enquiry popup present on /developments/cityview-point"
    else
        roll_back "/developments/cityview-point does not contain the enquiry popup"
    fi
fi

echo
echo "✓ Done."
if [ -n "${UNCHECKED:-}" ]; then
    echo "  ! The site couldn't be checked from the server - open it in a browser now."
fi
if [ -n "${FIELDSET_SKIPPED:-}" ]; then
    echo "  ! Brochure field was not added - see above."
fi
echo "  Check any development page: Call us, Request more details (popup), Brochure row"
echo "  Undo everything: bash $BACKUP/restore.sh"
