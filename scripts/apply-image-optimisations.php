<?php
/**
 * Page-speed patches, applied as exact string replacements so they work on
 * whichever version of each template is on the server.
 *
 *   php scripts/apply-image-optimisations.php [app dir]
 *
 * - Hero, banner, featured-grid, image-aside and development gallery images
 *   go through Glide (resized WebP) instead of the original uploads, some of
 *   which are 1-2 MB PNGs. Gallery slides after the first load lazily.
 * - Glide writes its output under public/img ('cache' => true), so nginx
 *   serves resized images as static files instead of booting Laravel for each.
 * - Leaflet is no longer loaded by the layout on every page; the development
 *   detail page, the only page with a map, already loads it itself.
 *
 * Every patch is checked before any file is written. A patch whose "after"
 * text is already there counts as done, so re-running is safe. If any patch
 * matches neither its "before" nor its "after" text, nothing is written and
 * the script exits 1.
 */

$root = rtrim($argv[1] ?? getcwd(), '/\\');

$glideHero = '{{ if image }}{{ glide :src="image" width="1920" fit="max" format="webp" quality="75" }}{{ /if }}';

$patches = [
    [
        'config/statamic/assets.php',
        "        'cache' => false,\n",
        "        'cache' => true,\n",
    ],
    [
        'resources/views/layout.antlers.html',
        <<<'TXT'
      <link rel="stylesheet" href="https://unpkg.com/leaflet@1.9.4/dist/leaflet.css"
            integrity="sha256-p4NxAoJBhIIN+hmNHrzRCf9tD/miZyoHS5obTRR9BMY="
            crossorigin="" />

TXT,
        '',
    ],
    [
        'resources/views/layout.antlers.html',
        <<<'TXT'
      <script defer src="https://unpkg.com/leaflet@1.9.4/dist/leaflet.js"
            integrity="sha256-20nQCchB9co0qIjJZRGuk2/Z9VM+kNiyxNV1lvTlZBo="
            crossorigin=""></script>

TXT,
        '',
    ],
    [
        'resources/views/components/hero/_hero.antlers.html',
        "url( '{{ image }}' )",
        "url( '$glideHero' )",
    ],
    [
        'resources/views/components/banner/_banner.antlers.html',
        "url( '{{ image }}' )",
        "url( '$glideHero' )",
    ],
    [
        'resources/views/components/featuredgrid/_featured-grid.antlers.html',
        '{{ assets:images limit="1"}}{{ url }}{{ /assets:images }}',
        '{{ assets:images limit="1"}}{{ glide:id width="1000" fit="max" format="webp" quality="75" }}{{ /assets:images }}',
    ],
    [
        'resources/views/components/imgasideover/_imgasideover.antlers.html',
        '<img src="{{ url }}" loading="lazy"',
        '<img src="{{ glide:id width="1200" fit="max" format="webp" quality="75" }}" loading="lazy" decoding="async"',
    ],
    [
        'resources/views/development-detail.antlers.html',
        <<<'TXT'
                    <a class="js-development-gallery__content" href="{{ url }}">
                        <img src="{{ url }}" alt="{{ title }}" />
TXT,
        <<<'TXT'
                    <a class="js-development-gallery__content" href="{{ glide:id width="2000" fit="max" format="webp" quality="80" }}">
                        <img src="{{ glide:id width="1400" fit="max" format="webp" quality="78" }}" alt="{{ title }}" {{ if first }}fetchpriority="high"{{ else }}loading="lazy"{{ /if }} decoding="async" />
TXT,
    ],
    [
        'resources/views/development-detail.antlers.html',
        <<<'TXT'
                <div class="swiper-slide">
                    <img src="{{ url }}" alt="{{ title }}" />
TXT,
        <<<'TXT'
                <div class="swiper-slide">
                    <img src="{{ glide:id width="600" height="300" fit="crop" format="webp" quality="70" }}" alt="{{ title }}" loading="lazy" decoding="async" />
TXT,
    ],
];

$files = [];
$failed = false;

foreach ($patches as [$rel, $before, $after]) {
    $path = "$root/$rel";
    if (! array_key_exists($rel, $files)) {
        if (! is_file($path)) {
            fwrite(STDERR, "   ✗ $rel: file missing\n");
            $failed = true;
            continue;
        }
        // Work in LF; remember whether to write CRLF back.
        $raw = file_get_contents($path);
        $files[$rel] = ['crlf' => strpos($raw, "\r\n") !== false, 'text' => str_replace("\r\n", "\n", $raw), 'changed' => false];
    }

    $text = $files[$rel]['text'];
    $hasBefore = substr_count($text, $before);
    $hasAfter = $after !== '' && strpos($text, $after) !== false;

    if ($hasBefore === 1) {
        $files[$rel]['text'] = str_replace($before, $after, $text);
        $files[$rel]['changed'] = true;
        echo "   ✓ $rel: " . strtok(trim($before), "\n") . "\n";
    } elseif ($hasBefore === 0 && ($hasAfter || ($after === '' && strpos($text, 'unpkg.com/leaflet') === false))) {
        echo "   = $rel: already done\n";
    } else {
        fwrite(STDERR, "   ✗ $rel: expected text found $hasBefore times: " . strtok(trim($before), "\n") . "\n");
        $failed = true;
    }
}

if ($failed) {
    fwrite(STDERR, "Nothing was written.\n");
    exit(1);
}

foreach ($files as $rel => $f) {
    if ($f['changed']) {
        $out = $f['crlf'] ? str_replace("\n", "\r\n", $f['text']) : $f['text'];
        file_put_contents("$root/$rel", $out);
    }
}

echo "Done.\n";
