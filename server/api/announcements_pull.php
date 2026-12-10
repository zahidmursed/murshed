<?php
/**
 * GET announcements_pull.php
 * হেডার: Authorization: Bearer <token>
 * → {ok, announcements: [{id, title, body, priority, created_at, author}]}
 *
 * মোবাইল অ্যাপের হোম স্ক্রিনে (ListScreen) সক্রিয় ব্যানার প্রদর্শনের জন্য
 * এটি ব্যবহার করা হয়।
 */
declare(strict_types=1);

require_once __DIR__ . '/config.php';

$user = require_user();

$st = db()->query('SELECT a.id, a.title, a.body, a.priority, a.created_at, u.full_name AS author
                     FROM announcements a
                     LEFT JOIN users u ON u.id = a.created_by
                    WHERE a.is_active = 1
                    ORDER BY (a.priority = \'urgent\') DESC, a.created_at DESC
                    LIMIT 5');

$rows = [];
if ($st) {
    while ($r = $st->fetch_assoc()) {
        $rows[] = [
            'id'         => (int)$r['id'],
            'title'      => (string)$r['title'],
            'body'       => (string)$r['body'],
            'priority'   => (string)$r['priority'],
            'created_at' => (string)$r['created_at'],
            'author'     => (string)($r['author'] ?? 'অ্যাডমিন'),
        ];
    }
}

json_out([
    'ok'            => true,
    'announcements' => $rows,
]);
