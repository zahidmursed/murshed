<?php
/**
 * POST verify_docs.php   (JSON বডি)
 * হেডার: Authorization: Bearer <token>
 * বডি: {"items":[{"dakhila":"554","doc_type":"PHOTO"}, ...]}   — একবারে সর্বোচ্চ ৫০০
 * → {ok, present:[{dakhila, doc_type}...], missing:[{dakhila, doc_type}...]}
 *
 * কাজ: সিঙ্ক-শেষে ফোনের ডক-অবস্থা সার্ভারের সঙ্গে মিলিয়ে নেওয়া।
 *  - ফোনে "synced" কিন্তু সার্ভারে নেই  ⇒ অ্যাপ আবার অপেক্ষমাণ করে (নতুন করে পাঠায়)
 *  - ফোনে "ব্যর্থ" কিন্তু সার্ভারে আছে    ⇒ অ্যাপ সরাসরি synced করে (আবার আপলোড নয়)
 * `deleted_at IS NULL` সারিই "আছে" — push_doc.php-এর dedup-শর্তের হুবহু অনুরূপ;
 * নাহলে soft-deleted সারি দেখিয়ে ছবি চিরকাল synced-এ আটকে থাকত।
 *
 * পুরোনো অ্যাপ এই ফাইল ডাকে না — যোগ করলে কিছুই ভাঙে না (সম্পূর্ণ সংযোজন)।
 */
require_once __DIR__ . '/config.php';

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') fail('METHOD', 'POST প্রয়োজন', 405);
require_user();

$b     = body();
$items = $b['items'] ?? null;
if (!is_array($items)) fail('ARGS', 'items অ্যারে দিন');
if (count($items) > 500) fail('ARGS', 'একবারে সর্বোচ্চ ৫০০ আইটেম', 413);
if (!$items) json_out(['ok' => true, 'present' => [], 'missing' => []]);

// অনুরোধ-তালিকা (dedupe + যাচাই) — ভুল doc_type বাদ যায়, কল ভাঙে না
$wanted   = [];   // "dakhila|TYPE" => [dakhila, TYPE]
$dakhilas = [];   // distinct দাখিলা — একটি IN-কোয়েরিতেই সব
foreach ($items as $it) {
    if (!is_array($it)) continue;
    $dakhila = trim((string)($it['dakhila'] ?? ''));
    $docType = strtoupper(trim((string)($it['doc_type'] ?? '')));
    if ($dakhila === '' || !in_array($docType, ['PHOTO', 'BIRTH', 'FORM'], true)) {
        continue;
    }
    $wanted["$dakhila|$docType"] = [$dakhila, $docType];
    $dakhilas[$dakhila] = true;
}
if (!$wanted) json_out(['ok' => true, 'present' => [], 'missing' => []]);

// এক কোয়েরি: এই দাখিলাগুলোর সব সক্রিয় ডকুমেন্ট (≤৫০০ distinct দাখিলা)
$keys = array_keys($dakhilas);
$ph   = implode(',', array_fill(0, count($keys), '?'));
$stmt = db()->prepare(
    "SELECT dakhila, doc_type FROM documents
      WHERE deleted_at IS NULL AND dakhila IN ($ph)");
$stmt->bind_param(str_repeat('s', count($keys)), ...$keys);
$stmt->execute();

$found = [];
foreach ($stmt->get_result()->fetch_all(MYSQLI_ASSOC) as $row) {
    $found[(string)$row['dakhila'] . '|' . strtoupper((string)$row['doc_type'])] = true;
}

$present = [];
$missing = [];
foreach ($wanted as $key => [$dakhila, $docType]) {
    $row = ['dakhila' => $dakhila, 'doc_type' => $docType];
    if (isset($found[$key])) {
        $present[] = $row;
    } else {
        $missing[] = $row;
    }
}

json_out(['ok' => true, 'present' => $present, 'missing' => $missing]);
