<?php
/**
 * admin/_settings_lib.php — অ্যাডমিন-সেটিংসের ছোট key/value স্টোর।
 * additive `app_settings` টেবিল; ডিফল্ট মান কোডেই থাকে, তাই টেবিল খালি থাকলেও চলে।
 */
declare(strict_types=1);

function settings_ensure(): void
{
    static $done = false;
    if ($done) { return; }
    db()->query("CREATE TABLE IF NOT EXISTS app_settings (
        skey VARCHAR(64) NOT NULL PRIMARY KEY,
        svalue VARCHAR(255) NOT NULL,
        updated_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci");
    $done = true;
}

function settings_all(): array
{
    settings_ensure();
    static $cache = null;
    if ($cache !== null) { return $cache; }
    $cache = [];
    $r = db()->query('SELECT skey, svalue FROM app_settings');
    if ($r) {
        while ($x = $r->fetch_assoc()) { $cache[(string)$x['skey']] = (string)$x['svalue']; }
    }
    return $cache;
}

function settings_get(string $key, string $default = ''): string
{
    $all = settings_all();
    return array_key_exists($key, $all) ? $all[$key] : $default;
}

function settings_set(string $key, string $value): void
{
    settings_ensure();
    $st = db()->prepare('INSERT INTO app_settings (skey, svalue) VALUES (?, ?)
                         ON DUPLICATE KEY UPDATE svalue = VALUES(svalue)');
    $st->bind_param('ss', $key, $value);
    $st->execute();
    $st->close();
}

function settings_delete(string $key): void
{
    settings_ensure();
    $st = db()->prepare('DELETE FROM app_settings WHERE skey = ?');
    $st->bind_param('s', $key);
    $st->execute();
    $st->close();
}
