<?php
// Adds the listing status badge and the "Size (sq m)" field.
// Small, exact edits to whatever version of each file is on the server, so
// nothing else in those files changes. Safe to run again (skips what is done).
// Used by vps-pull-status-size.sh; run from the site root:  php scripts/patch-status-size.php [--check]

$check = in_array('--check', $argv, true);
$errors = [];
$changes = [];

function readf($f) { return file_get_contents($f); }
function eol($s) { $p = strpos($s, "\n"); return ($p !== false && $p > 0 && $s[$p - 1] === "\r") ? "\r\n" : "\n"; }

// Insert $new as its own line before/after the first line containing $anchor,
// copying that line's indentation. Skipped if $marker is already in the file.
function insert_line(&$src, $anchor, $new, $where, $marker, $file, &$errors) {
    if (strpos($src, $marker) !== false) return false;
    $e = eol($src);
    $lines = explode($e, $src);
    foreach ($lines as $i => $line) {
        if (strpos($line, $anchor) !== false) {
            preg_match('/^\s*/', $line, $m);
            $indent = $m[0];
            if ($where === 'after' && substr(rtrim($line), -1) === '>') $indent .= '    ';
            array_splice($lines, $where === 'before' ? $i : $i + 1, 0, [$indent . $new]);
            $src = implode($e, $lines);
            return true;
        }
    }
    $errors[] = "$file: couldn't find  $anchor";
    return false;
}

$badge = '{{ partial:components/developments/development-extra-status-badge class="%s" }}';
$size = '{{ partial:components/developments/development-extra-size }}';

$templates = [
    'resources/views/development-detail.antlers.html' => [
        ['insert', '<h1 class="heading-2 uppercase text-brand-primary font-bold">{{ title }}</h1>', sprintf($badge, 'status-badge--header'), 'before', 'status-badge--header', true],
        ['insert', '<div class="swiper-container development-detail__gallery-slider', sprintf($badge, 'status-badge--overlay'), 'after', 'status-badge--overlay', true],
    ],
    'resources/views/components/showcasecard/_showcase-card.antlers.html' => [
        ['insert', '<div class="swiper-container showcase-card-slider', sprintf($badge, 'status-badge--overlay'), 'after', 'status-badge--overlay', true],
    ],
    'resources/views/components/showcasecard/_showcase-card-detail.antlers.html' => [
        ['insert', '<div class="swiper-container showcase-card-slider', sprintf($badge, 'status-badge--overlay'), 'after', 'status-badge--overlay', false],
    ],
    'resources/views/components/showcasecard/_showcase-card-specs.antlers.html' => [
        ['replace', 'or size_sq_ft }}', 'or size_sq_ft or size_sq_m }}'],
        ['replace', '{{ if size_sq_ft }}', '{{ if size_sq_ft or size_sq_m }}'],
        ['replace', '{{ size_sq_ft }} sq ft', $size],
    ],
    'resources/views/components/developments/_development-property-card.antlers.html' => [
        ['replace', '{{ if size_sq_ft }}', '{{ if size_sq_ft or size_sq_m }}'],
        ['replace', '{{ size_sq_ft }} sq ft', $size],
    ],
    'resources/views/components/developments/_development-unit-specs.antlers.html' => [
        ['replace', '{{ if size_sq_ft }}', '{{ if size_sq_ft or size_sq_m }}'],
        ['replace', '{{ size_sq_ft }} sq ft', $size],
    ],
    'resources/views/property-variant.antlers.html' => [
        ['replace', '{{ if size_sq_ft }}', '{{ if size_sq_ft or size_sq_m }}'],
        ['replace', '{{ size_sq_ft }} sq ft', $size],
    ],
];

foreach ($templates as $file => $ops) {
    if (!is_file($file)) continue; // optional files (not on every version of the site)
    $src = readf($file);
    $orig = $src;
    foreach ($ops as $op) {
        if ($op[0] === 'insert') {
            [, $anchor, $new, $where, $marker, $required] = $op;
            if (strpos($src, $marker) === false && strpos($src, $anchor) === false && !$required) continue;
            insert_line($src, $anchor, $new, $where, $marker, $file, $errors);
        } else {
            $src = str_replace($op[1], $op[2], $src);
        }
    }
    if ($src !== $orig) {
        $changes[] = $file;
        if (!$check) file_put_contents($file, $src);
    }
}

// "Size (sq m)" field: a copy of the size_sq_ft field, placed right after it.
$fieldFiles = [
    'resources/blueprints/collections/developments/development.yaml',
    'resources/fieldsets/property_unit.yaml',
];
require_once 'vendor/autoload.php';
foreach ($fieldFiles as $file) {
    if (!is_file($file)) { $errors[] = "$file: missing"; continue; }
    $src = readf($file);
    if (preg_match('/^\s*handle:\s*size_sq_m\s*$/m', $src)) continue;
    $e = eol($src);
    $lines = explode($e, $src);
    $at = null;
    foreach ($lines as $i => $l) if (preg_match('/^\s*handle:\s*size_sq_ft\s*$/', $l)) { $at = $i; break; }
    if ($at === null || $at === 0 || !preg_match('/^(\s*)-\s*$/', $lines[$at - 1], $m)) {
        $errors[] = "$file: couldn't find the size_sq_ft field";
        continue;
    }
    $dashIndent = strlen($m[1]);
    $end = $at + 1;
    while ($end < count($lines)) {
        $l = $lines[$end];
        if (trim($l) !== '' && strlen($l) - strlen(ltrim($l)) <= $dashIndent) break;
        $end++;
    }
    $block = array_slice($lines, $at - 1, $end - ($at - 1));
    while ($block && trim(end($block)) === '') array_pop($block);
    $copy = [];
    foreach ($block as $l) {
        if (preg_match('/^\s*(listable|instructions|validate|default):/', $l)) continue;
        $l = preg_replace('/handle:\s*size_sq_ft/', 'handle: size_sq_m', $l);
        $l = preg_replace("/display:.*$/", "display: 'Size (sq m)'", $l);
        $l = preg_replace('/type:\s*integer/', 'type: float', $l);
        $l = preg_replace('/icon:\s*integer/', 'icon: float', $l);
        $copy[] = $l;
    }
    array_splice($lines, $at - 1 + count($block), 0, $copy);
    $new = implode($e, $lines);
    try {
        $parsed = \Symfony\Component\Yaml\Yaml::parse($new);
    } catch (\Throwable $t) {
        $errors[] = "$file: result is not valid YAML (" . $t->getMessage() . ')';
        continue;
    }
    if (strpos(json_encode($parsed), '"handle":"size_sq_m"') === false) {
        $errors[] = "$file: size_sq_m not found after editing";
        continue;
    }
    $changes[] = $file;
    if (!$check) file_put_contents($file, $new);
}

foreach ($changes as $c) echo "   " . ($check ? 'would change ' : '✓ ') . $c . PHP_EOL;
if (!$changes) echo "   (already done)" . PHP_EOL;
foreach ($errors as $err) fwrite(STDERR, "   ✗ $err" . PHP_EOL);
exit($errors ? 1 : 0);
