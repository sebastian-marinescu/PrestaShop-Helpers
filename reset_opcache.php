<?php
/**
 * PrestaShop Helpers - PHP OPcache reset endpoint.
 *
 * Called via HTTP by ps-upgrade.sh and sync-prod-to-staging.sh to flush
 * PHP-FPM / web server OPcache after upgrades or Staging syncs.
 *
 * Protected by ENV_CHECK_TOKEN from helper/.env.
 *
 * @author Sebastian G. Marinescu
 */
header('Content-Type: text/plain; charset=utf-8');
header('Cache-Control: no-store, no-cache, must-revalidate');
header('X-Robots-Tag: noindex, nofollow');

$token = '';
$envFile = __DIR__ . '/.env';
if (is_readable($envFile)) {
    foreach ((array) file($envFile) as $line) {
        if (preg_match('/^\s*ENV_CHECK_TOKEN\s*=\s*["\']?([A-Za-z0-9_\-]+)["\']?\s*$/', (string) $line, $m)) {
            $token = $m[1];
        }
    }
}

$given = isset($_GET['token']) ? (string) $_GET['token'] : '';
if ($token === '' || strlen($token) < 16 || !hash_equals($token, $given)) {
    http_response_code(403);
    echo 'Forbidden.';
    exit;
}

if (function_exists('opcache_reset')) {
    opcache_reset();
    echo 'OPcache cleared.';
} else {
    echo 'OPcache not enabled.';
}
