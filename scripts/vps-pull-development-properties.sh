#!/usr/bin/env bash
# Run on the VPS as user ploi (pull the full-width properties section from GitHub main).
#   cd /home/ploi/imagineliving.co.uk
#   curl -fsSL "https://raw.githubusercontent.com/dev-raymund/imagine-living-live/main/scripts/vps-pull-development-properties.sh" -o /tmp/vps-pull-development-properties.sh
#   bash /tmp/vps-pull-development-properties.sh dev-raymund imagine-living-live
# Never run as root. Run vps-pull-development-cta.sh first.
#
# Ships the September properties-section rebuild that never reached the server:
#   - "Properties in this development" runs the full container width, three
#     cards across on desktop, with working filters and a "Found N" count
#   - each card's "View details" opens that bedroom configuration's own page,
#     /developments/{slug}/properties/{n}-bedroom (new route + controller)
#   - the headline price is derived from the property units (new tag)
# Its CSS and JS are already live (shipped with the cookie consent and CTA
# updates); this is the templates and PHP that go with them.
#
# Every file it replaces must be a version that is known to have been deployed,
# otherwise it stops before touching anything. Everything is backed up first to
# ~/backups/development-properties-<time>/ with a restore.sh. Afterwards it loads
# the main pages; if any fails it prints the error and runs restore.sh itself.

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

DETAIL=resources/views/development-detail.antlers.html
CARD=resources/views/components/developments/_development-property-unit-card.antlers.html
ROUTES=routes/web.php
CONTROLLER=app/Http/Controllers/DevelopmentPropertyController.php
TAG=app/Tags/UnitPriceRange.php
VARIANT=resources/views/property-variant.antlers.html

# sha256 of every version each file can be on the server, the last one being
# this update itself (so a re-run passes).
DETAIL_OK=(
    f8d383e937d4f8b7cde474169761f92d458ade3fa3462d82fa29448a91d4ebb7 # 18 Aug + brochure row
    88e13d2c923157ba85922c6c687008554c7937475b43509dda0bd284139f78b7 # 28 Aug + brochure row
    7c0579da39ad30f2b0dadc88d026fb4b3b745a54cfb31e85bf61b4d033ff3514 # 31 Aug + brochure row
    b6a248e733bdd73b38013f437b8389a063f638162d2a8e6e93948635b2aac8bb # 18 Aug + brochure + speed
    926571a923bf66a33b1dbc740bc5579370c99b7778b21401a908bf0cde238dbd # 28 Aug + brochure + speed
    50c001a4fd5676539d1dbf2392811634b84a92561374c9470af1f00b8e9ab159 # 31 Aug + brochure + speed
    8b46d4ffb5354d049cbdde86852657e42a451caaa146e6e51b0e564f2afb7265 # this update, before speed
    1006b339d463674c7b61a9d30ac34ca509e52011a9519da063ade04ed2ca37ba # this update
)
CARD_OK=(
    ef0527e4182af087c053a2c5236db5a165c56cca76af5863f94adf8d242cef98 # June
    28749d04b217f0e5d210210c810180e2865ec62cb187dc856ba162182525d509 # 1 Sep
    628b40c880952f56a1decbfb0602fa30bc9c9944a245152a0cfed7e8ba36f631 # this update
)
ROUTES_OK=(
    fff0f3da036a70282e32d4e7db1b70122d48e5a7fa941f63e7ed79e1e2c63f19 # original (2 Jun)
    f08c6c46e1efb8b38762a46fdba264d50f5e7b10d2cba2a7a5e0e1809104ccba # 3 Jun, before the bedroom pages
    278d61ec4e96b93285b46ab4d8e45bc590309d6e0f110e5f90dcc6feefd564bf # this update
)

check() {
    local f="$1"; shift
    local current
    # Include lines added by vps-pull-development-extras.sh are ignored, so the
    # check works whether or not that script has been run.
    current="$(grep -v 'development-extra-' "$f" | sha256sum | cut -d' ' -f1)"
    for ok in "$@"; do
        [ "$current" = "$ok" ] && return 0
    done
    echo "   ✗ $f is not a version this script knows (sha256 $current)." >&2
    echo "   Nothing has been touched. Send this output so the change can be merged." >&2
    exit 1
}

echo "→ Checking the live copies are expected versions"
if ! grep -q '{{ brochure }}' "$DETAIL"; then
    echo "   ✗ Run vps-pull-development-cta.sh first. Nothing has been touched." >&2
    exit 1
fi
check "$DETAIL" "${DETAIL_OK[@]}"
check "$CARD" "${CARD_OK[@]}"
check "$ROUTES" "${ROUTES_OK[@]}"
echo "   ok"

# The extras partials are included by the new template, so ship them too
# (identical to what vps-pull-development-extras.sh installs).
EXTRA_INFO=resources/views/components/developments/_development-extra-info-rows.antlers.html
EXTRA_DOWNLOADS=resources/views/components/developments/_development-extra-downloads.antlers.html
EXTRA_BADGE=resources/views/components/developments/_development-extra-status-badge.antlers.html
EXTRA_SIZE=resources/views/components/developments/_development-extra-size.antlers.html
CODE_FILES=("$DETAIL" "$CARD" "$ROUTES" "$CONTROLLER" "$TAG" "$VARIANT" "$EXTRA_INFO" "$EXTRA_DOWNLOADS" "$EXTRA_BADGE" "$EXTRA_SIZE")

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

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
for f in "${CODE_FILES[@]}"; do
    pull "$f"
done

BACKUP="${BACKUP_ROOT:-$HOME/backups}/development-properties-$(date +%Y%m%d-%H%M%S)"
echo "→ Backing up current files to $BACKUP"
mkdir -p "$BACKUP/files"
NEW_FILES=()
for f in "${CODE_FILES[@]}"; do
    if [ -f "$f" ]; then
        mkdir -p "$BACKUP/files/$(dirname "$f")"
        cp -p "$f" "$BACKUP/files/$f"
    else
        NEW_FILES+=("$f")
    fi
done
{
    echo "#!/usr/bin/env bash"
    echo "# Puts back everything vps-pull-development-properties.sh replaced on $(date '+%Y-%m-%d %H:%M')."
    echo "set -euo pipefail"
    echo "cd \"$APP_DIR\""
    echo "cp -a \"$BACKUP/files/.\" ."
    for f in "${NEW_FILES[@]}"; do
        echo "rm -f \"$f\""
    done
    echo "composer dump-autoload -o --no-interaction"
    echo "php artisan route:clear"
    echo "php please stache:clear"
    echo "php artisan view:clear"
    echo "php artisan cache:clear"
    echo "php please static:clear"
    echo "echo \"✓ Restored the files from $BACKUP\""
} > "$BACKUP/restore.sh"

status() {
    curl -s -o /dev/null -w '%{http_code}' --max-time 60 "${SITE_URL}$1" || true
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

echo "→ Installing code"
for f in "${CODE_FILES[@]}"; do
    mkdir -p "$(dirname "$f")"
    cp "$STAGE/$f" "$f"
done

echo "→ Autoloader (new controller and tag), routes and caches"
{
    composer dump-autoload -o --no-interaction &&
    php artisan route:clear &&
    php please stache:clear &&
    php artisan view:clear &&
    php artisan cache:clear &&
    php please static:clear
} || roll_back "clearing caches failed"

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
    page="$(curl -s --max-time 60 "${SITE_URL}/developments/cityview-point")"
    echo "$page" | grep -q 'data-property-list' ||
        roll_back "/developments/cityview-point does not have the new properties section"
    echo "   ✓ new properties section on /developments/cityview-point"
    # First "View details" link on the page, if any unit has a bedroom count.
    link="$(echo "$page" | grep -oE 'href="[^"]*/properties/[0-9]+-bedroom"' | head -n 1 | sed 's/^href="//;s/"$//' || true)"
    if [ -n "$link" ]; then
        link="${link#"$SITE_URL"}"
        code="$(status "$link")"
        [ "$code" = "200" ] || roll_back "$link returned $code"
        echo "   ✓ $link"
    fi
fi

echo
echo "✓ Done."
if [ -n "${UNCHECKED:-}" ]; then
    echo "  ! The site couldn't be checked from the server - open it in a browser now."
fi
echo "  Check any development page: properties section full width, filters, View details"
echo "  Undo everything: bash $BACKUP/restore.sh"
