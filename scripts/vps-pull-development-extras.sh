#!/usr/bin/env bash
# Run on the VPS as user ploi (WhatsApp button, extra downloads, Utilities section).
#   cd /home/ploi/imagineliving.co.uk
#   curl -fsSL "https://raw.githubusercontent.com/dev-raymund/imagine-living-live/main/scripts/vps-pull-development-extras.sh" -o /tmp/vps-pull-development-extras.sh
#   bash /tmp/vps-pull-development-extras.sh dev-raymund imagine-living-live
# Never run as root. Works before or after vps-pull-development-properties.sh.
#
# On development pages:
#   - sidebar gets a green "WhatsApp 07375 905925" button (wa.me link)
#   - "Property information & downloads" gets EPC document, KID document and
#     any number of "Other downloads" (label + file), after the brochure
#   - a "Utilities, rights & restrictions" row that opens a panel of
#     label/value rows, exactly like Material information
# In the control panel (development entries) the matching fields are added at
# the end of the form: Utilities, rights & restrictions / EPC document /
# KID document / Other downloads. Rows only show on a page once filled in.
#
# Also (scripts/patch-status-size.php, small exact edits to the live files):
#   - the listing status shows as a coloured badge (Available / Sold / New /
#     Coming soon) above the development title and on the corner of the main
#     photo, and on the cards on /developments; "Live" now reads "Available"
#   - a "Size (sq m)" field next to "Size (sq ft)" on developments and on
#     property units; pages show "807 sq ft / 75 sq m" (or whichever is filled)
#
# Files replaced whole must be the versions last deployed, otherwise it stops
# before touching anything. The page template only gets two include lines
# added (so it works on either version of it); the fieldset only gets the new
# fields appended (keeping any control panel edits). Everything is backed up
# first to ~/backups/development-extras-<time>/ with a restore.sh; if a page
# fails afterwards it prints the error and runs restore.sh itself.

set -euo pipefail
php() { command php -d error_reporting=24575 "$@"; }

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

DEV=resources/views/components/developments
CTA=$DEV/_development-sidebar-cta.antlers.html
PANELS=$DEV/_development-panel-templates.antlers.html
JS=public/site.js
CSS=public/site.generated.css
DETAIL=resources/views/development-detail.antlers.html
FIELDSET=resources/fieldsets/development_detail.yaml
LAYOUT=resources/views/layout.antlers.html
SNIPPET=scripts/snippets/development-fields-extra.yaml
NEW_PARTIALS=(
    $DEV/_development-extra-info-rows.antlers.html
    $DEV/_development-extra-downloads.antlers.html
    $DEV/_development-extra-status-badge.antlers.html
    $DEV/_development-extra-size.antlers.html
)
PATCHER=scripts/patch-status-size.php
# Files patch-status-size.php may edit (only those present are touched).
PATCHED=(
    "$DETAIL"
    resources/views/components/showcasecard/_showcase-card.antlers.html
    resources/views/components/showcasecard/_showcase-card-detail.antlers.html
    resources/views/components/showcasecard/_showcase-card-specs.antlers.html
    $DEV/_development-property-card.antlers.html
    $DEV/_development-unit-specs.antlers.html
    resources/views/property-variant.antlers.html
    resources/blueprints/collections/developments/development.yaml
    resources/fieldsets/property_unit.yaml
)

# Accepted current versions (sha256) of the files replaced whole; the last
# entry of each is this update itself, so a re-run passes.
declare -A OK=(
    ["$CTA"]="b85a7f68a6662e4f996f1c28b79803d6622c58910aa9df9baf22bbb0c383008f 1cbc02e7e42eb300c276024de61c3019bb36f9f9aa70228eb7c1501b99605aeb"
    ["$PANELS"]="088e1546f416ec38ad826ce223f43cbdf1a0f8ce61d888236fcd0af0a5d38355 2662994e664e951008288c5abe07d2b1c2ac3f9476b1d427f581471c718857b0"
    ["$JS"]="01c442217f1d9015b974ed000aabb88f9e58bfdeec43f697ebcd9f36f2934e0a e54d53381eec9c00ef9b4438af18bbe9e6b2019ae96c393e20e0674093757e8f"
    ["$CSS"]="822ea83fe7763ce6581bbaf2399e98241e7c5b4da7f48ca3be060c0e4b63eb8f e6cf5a7c3e093a1959b484856845f68e1b85f7b3fae94a97993205bb3ceb48ca cf1a05ebae7a3de21de633e1280454e28d1dd2c90989c00595e86dc2e188f591 c7305f30b936b753f7580a8af2f0f35b385655f97d4c2e878e8ee0ffce7a3f09 e8fbe02c55133463a31e883d0f96c88d00e5a46c4515ab09502d20431541fdcf e8637279d8141d6036aa08024468ee4a2305bcab9fe9be5339edfcd268cd54a3"
)
WHOLE=("$CTA" "$PANELS" "$JS" "$CSS")
CSS_AFTER=e8637279d8141d6036aa08024468ee4a2305bcab9fe9be5339edfcd268cd54a3
VERSION="${CSS_AFTER:0:8}"

echo "→ Checking the live copies are expected versions"
for f in "${WHOLE[@]}"; do
    current="$(sha256sum "$f" | cut -d' ' -f1)"
    case " ${OK[$f]} " in
        *" $current "*) ;;
        *)
            echo "   ✗ $f is not a version this script knows (sha256 $current)." >&2
            echo "   Nothing has been touched. Send this output." >&2
            exit 1 ;;
    esac
done
for anchor in '{{ floor_plan }}' '{{ /brochure }}'; do
    if ! grep -qF "$anchor" "$DETAIL"; then
        echo "   ✗ $DETAIL has no $anchor line (run vps-pull-development-cta.sh first?)." >&2
        echo "   Nothing has been touched." >&2
        exit 1
    fi
done
if ! grep -qE 'href="/site\.generated\.css(\?v=[a-z0-9]+)?"' "$LAYOUT"; then
    echo "   ✗ couldn't find the stylesheet link in $LAYOUT. Nothing has been touched." >&2
    exit 1
fi
if ! grep -q 'handle: epc_document' "$FIELDSET"; then
    last_key="$(grep -E '^[A-Za-z_]+:' "$FIELDSET" | tail -n 1)"
    if [ "$last_key" != "fields:" ]; then
        echo "   ✗ $FIELDSET doesn't end with its fields list (last key: $last_key)." >&2
        echo "   Nothing has been touched. Send this output." >&2
        exit 1
    fi
fi
echo "   ok"

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
pull() {
    local rel="$1" attempt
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
    exit 1
}
SOURCES=($DEV/developmentDetail.js $DEV/developmentDetail.css)
echo "Downloading from ${BASE}"
for f in "${WHOLE[@]}" "${NEW_PARTIALS[@]}" "${SOURCES[@]}" "$SNIPPET" "$PATCHER"; do
    pull "$f"
done
for f in "${WHOLE[@]}"; do
    want="${OK[$f]##* }"
    if [ "$(sha256sum "$STAGE/$f" | cut -d' ' -f1)" != "$want" ]; then
        echo "   ✗ downloaded $f is not the expected build - nothing changed" >&2
        echo "   (GitHub can take a few minutes to serve a new push; try again shortly)" >&2
        exit 1
    fi
done
echo "→ Checking the status badge / sq m edits can be made"
if ! php "$STAGE/$PATCHER" --check; then
    echo "   Nothing has been touched. Send this output." >&2
    exit 1
fi

BACKUP="${BACKUP_ROOT:-$HOME/backups}/development-extras-$(date +%Y%m%d-%H%M%S)"
echo "→ Backing up to $BACKUP"
mkdir -p "$BACKUP/files"
NEW_FILES=()
for f in "${WHOLE[@]}" "${NEW_PARTIALS[@]}" "${SOURCES[@]}" "$DETAIL" "$FIELDSET" "$LAYOUT" "${PATCHED[@]}"; do
    if [ -f "$f" ]; then
        mkdir -p "$BACKUP/files/$(dirname "$f")"
        cp -p "$f" "$BACKUP/files/$f"
    else
        NEW_FILES+=("$f")
    fi
done
{
    echo "#!/usr/bin/env bash"
    echo "# Puts back everything vps-pull-development-extras.sh changed on $(date '+%Y-%m-%d %H:%M')."
    echo "set -euo pipefail"
    echo 'php() { command php -d error_reporting=24575 "$@"; }'
    echo "cd \"$APP_DIR\""
    echo "cp -a \"$BACKUP/files/.\" ."
    for f in "${NEW_FILES[@]}"; do echo "rm -f \"$f\""; done
    echo "php please stache:clear"
    echo "php artisan view:clear"
    echo "php artisan cache:clear"
    echo "php please static:clear"
    echo "echo \"✓ Restored the files from $BACKUP\""
} > "$BACKUP/restore.sh"

status() {
    curl -s -o /dev/null -w '%{http_code}' --max-time 120 "${SITE_URL}$1" || true
}
roll_back() {
    local reason="$1" log err=""
    echo "   ✗ $reason"
    log="$(ls -t storage/logs/laravel*.log 2>/dev/null | head -n 1 || true)"
    if [ -n "$log" ]; then
        err="$(grep -h -E '^\[[^]]+\] [a-z]+\.ERROR' "$log" | tail -n 1 | cut -c1-900 || true)"
    fi
    echo "→ Putting the previous version back"
    bash "$BACKUP/restore.sh" >/dev/null 2>&1 || bash "$BACKUP/restore.sh"
    echo "   / now returns $(status /)"
    echo
    echo "✗ Deploy rolled back. Nothing from this update is live."
    echo "  Reason: $reason"
    if [ -n "$err" ]; then echo "  Last error logged: $err"; fi
    echo "  Send these lines."
    exit 1
}

echo "→ Installing code"
for f in "${WHOLE[@]}" "${NEW_PARTIALS[@]}" "${SOURCES[@]}"; do
    mkdir -p "$(dirname "$f")"
    cp "$STAGE/$f" "$f"
done
sed -i -E "s#href=\"/site\.generated\.css(\?v=[a-z0-9]+)?\"#href=\"/site.generated.css?v=${VERSION}\"#" "$LAYOUT"

echo "→ Page template ($DETAIL)"
if grep -q 'development-extra-downloads' "$DETAIL"; then
    echo "   already there"
else
    # One include line before the first {{ floor_plan }} and one after the
    # first {{ /brochure }}, at those lines' indentation.
    awk '
        !a && /\{\{ floor_plan \}\}/ { match($0, /^[ \t]*/); print substr($0, 1, RLENGTH) "{{ partial:components/developments/development-extra-info-rows }}"; a = 1 }
        { print }
        !b && /\{\{ \/brochure \}\}/ { match($0, /^[ \t]*/); print substr($0, 1, RLENGTH) "{{ partial:components/developments/development-extra-downloads }}"; b = 1 }
    ' "$DETAIL" > "$STAGE/detail.new"
    cp "$STAGE/detail.new" "$DETAIL"
    echo "   added"
fi

echo "→ Control panel fields ($FIELDSET)"
if grep -q 'handle: epc_document' "$FIELDSET"; then
    echo "   already there"
else
    # Keep the file's line endings.
    if grep -q $'\r$' "$FIELDSET"; then
        sed 's/$/\r/' "$STAGE/$SNIPPET" >> "$FIELDSET"
    else
        cat "$STAGE/$SNIPPET" >> "$FIELDSET"
    fi
    php -r 'require "vendor/autoload.php"; $y = Symfony\Component\Yaml\Yaml::parseFile($argv[1]); foreach (["utilities_rights_restrictions","epc_document","kid_document","other_downloads"] as $h) { if (!in_array($h, array_column($y["fields"], "handle"), true)) { fwrite(STDERR, "missing $h\n"); exit(1); } }' "$FIELDSET" ||
        roll_back "the fieldset is not valid after adding the fields"
    echo "   added"
fi

echo "→ Status badge and Size (sq m)"
php "$STAGE/$PATCHER" || roll_back "couldn't make the status badge / sq m edits"

echo "→ Caches"
{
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
        [ "$code" = "200" ] || roll_back "$p returned $code ($pass)"
    done
    echo "   ✓ $p"
done
if [ -z "${UNCHECKED:-}" ]; then
    PAGE_FILE="$BACKUP/cityview-point-after.html"
    curl -s --max-time 180 "${SITE_URL}/developments/cityview-point" -o "$PAGE_FILE" || true
    grep -q 'wa.me/447375905925' "$PAGE_FILE" || roll_back "no WhatsApp button on /developments/cityview-point"
    echo "   ✓ WhatsApp button"
    grep -q 'status-badge--header' "$PAGE_FILE" || roll_back "no status badge on /developments/cityview-point"
    echo "   ✓ status badge"
    if grep -q 'development-panel-utilities' "$PAGE_FILE"; then
        echo "   ✓ Utilities panel template"
    else
        UTIL_WARN=1
        echo "   ! Utilities panel not found in the page (kept the update; details below)"
        echo "     panel file has it: $(grep -c 'development-panel-utilities' "$PANELS") / page bytes: $(wc -c < "$PAGE_FILE") / page ends with </html>: $(grep -c '</html>' "$PAGE_FILE")"
        echo "     panel templates in page: $(grep -o 'id="development-panel-[a-z-]*"' "$PAGE_FILE" | tr '\n' ' ')"
    fi
    if grep -q "site.generated.css?v=${VERSION}" "$PAGE_FILE"; then echo "   ✓ new stylesheet linked (?v=${VERSION})"; fi
fi

echo
echo "✓ Done."
if [ -n "${UTIL_WARN:-}" ]; then echo "  ! Send me a screenshot of the Utilities lines above."; fi
if [ -n "${UNCHECKED:-}" ]; then
    echo "  ! The site couldn't be checked from the server - open it in a browser now."
fi
echo "  In the control panel, open a development: the new fields are at the end of the form."
echo "  Undo everything: bash $BACKUP/restore.sh"
