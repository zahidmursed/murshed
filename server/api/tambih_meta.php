<?php
/**
 * GET tambih_meta.php
 * হেডার: Authorization: Bearer <token>
 * → {ok, is_admin, uid, categories[], actions[], classes[], sections{class_id:[...]}}
 *
 * অ্যাপের ফর্ম/ফিল্টার-ড্রপডাউনের অপশন: ক্যাটাগরি, ব্যবস্থা, ustaz-এর
 * অ্যাসাইনড ক্লাস ও সেকশন (admin হলে সব)।
 */
require_once __DIR__ . '/_tambih_api.php';

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'GET') {
    fail('METHOD', 'GET প্রয়োজন', 405);
}
$user = tambih_api_user();
$scope = tambih_scope($user);

$classes = [];
if ($scope['all']) {
    $r = db()->query('SELECT id, name, display_name FROM classes WHERE is_active = 1 ORDER BY sort, name');
    while ($x = $r->fetch_assoc()) {
        $classes[] = ['id' => (int)$x['id'],
                      'name' => (string)($x['display_name'] ?: $x['name'])];
    }
} else {
    foreach (array_keys($scope['classes']) as $cid) {
        $classes[] = ['id' => (int)$cid,
                      'name' => tambih_class_names()[$cid] ?? ('ক্লাস #' . $cid)];
    }
}

// সেকশন: প্রতি অ্যাসাইনড/সক্রিয় ক্লাসের জন্য (ustaz → শুধু অ্যাসাইনড)
$sections = [];
foreach ($classes as $c) {
    $cid = (int)$c['id'];
    $allowed = null;
    if (!$scope['all'] && isset($scope['classes'][$cid])) {
        $cc = $scope['classes'][$cid];
        $allowed = $cc['all'] ? null : $cc['sections'];
    }
    $st = db()->prepare('SELECT id, name FROM sections WHERE class_id = ? AND is_active = 1 ORDER BY sort, name');
    $st->bind_param('i', $cid);
    $st->execute();
    $list = [];
    $rr = $st->get_result();
    while ($x = $rr->fetch_assoc()) {
        if ($allowed === null || in_array((int)$x['id'], $allowed, true)) {
            $list[] = ['id' => (int)$x['id'], 'name' => (string)$x['name']];
        }
    }
    $st->close();
    if ($list !== []) {
        $sections[(string)$cid] = $list;
    }
}

$cats = [];
foreach (tambih_categories() as $c) {
    $cats[] = ['id' => (int)$c['id'], 'name' => (string)$c['name_bn']];
}
$acts = [];
foreach (tambih_actions() as $a) {
    $acts[] = ['id' => (int)$a['id'], 'name' => (string)$a['name_bn'],
               'needs_admin' => (int)$a['needs_admin']];
}

json_out([
    'ok'        => true,
    'is_admin'  => tambih_is_admin($user),
    'uid'       => (string)$user['id'],
    'categories'=> $cats,
    'actions'   => $acts,
    'classes'   => $classes,
    'sections'  => $sections,
]);
