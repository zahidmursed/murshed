<?php
/**
 * tool/ring-outbox-check.php — গ্রুপ-রিং টেকসইকরণের DB-স্তরের গেট (Apache লাগে না)।
 *
 * **যা যাচাই করে (মাপা ২০২৬-১১-০৭ ব্যর্থতার প্রতিকার):**
 *  R1  `call_ring_outbox()` আমন্ত্রিতদের প্রত্যেকের জন্য `call_signals`-এ ring বসায়,
 *      payload-এ `group/creator/mode/invited` — অর্থাৎ ws-ফ্রেম হুবহু পুনর্গঠনযোগ্য।
 *  R2  `call_pending_rings_for()` পুনঃসংযোগে হারানো রিং ফেরায় (frame-আকৃতিতে)।
 *  R3  কল `canceled`/`missed` হলে আর কোনো ring ফেরে না — ভূতুড়ে রিং নেই।
 *  R4  সাময়িক সব মোছা (CASCADE), আসল গণনা অক্ষত।
 *
 * চালান: `php tool/ring-outbox-check.php`  (MySQL/XAMPP চালু থাকতে হবে)
 */
declare(strict_types=1);
require __DIR__ . '/../server/api/_call_lib.php';

$fails = 0;
$gate = function (string $id, string $what, bool $ok, string $got) use (&$fails): void {
    printf("%-4s %s %-62s | %s\n", $id, $ok ? 'PASS' : 'FAIL', $what, $got);
    if (!$ok) { $fails++; }
};

$snapUsers = (int)db()->query('SELECT COUNT(*) c FROM users')->fetch_assoc()['c'];
$snapConvs = (int)db()->query('SELECT COUNT(*) c FROM conversations')->fetch_assoc()['c'];
$snapCalls = (int)db()->query('SELECT COUNT(*) c FROM call_sessions')->fetch_assoc()['c'];

$tag = 'ring_out_' . bin2hex(random_bytes(4));
$like = "email LIKE '{$tag}%'";
$U = [];
$ins = db()->prepare('INSERT INTO users (id, email, full_name, role, password_hash)
                      VALUES (?, ?, ?, ?, ?)');
foreach (['ক', 'খ', 'গ'] as $i => $nm) {
    $id = uuid4();
    $mail = $tag . '_' . $i . '@invalid.local';
    $role = 'teacher';
    $hash = password_hash(bin2hex(random_bytes(8)), PASSWORD_DEFAULT);
    $ins->bind_param('sssss', $id, $mail, $nm, $role, $hash);
    $ins->execute();
    $U[] = $id;
}
$ins->close();

$convId = uuid4();
$a = $U[0];
db()->query("INSERT INTO conversations (id, kind, user_a, user_b, title, created_by, last_msg_seq)
             VALUES ('$convId','group',NULL,NULL,'রিং-আউটবক্স গেট','$a',0)");
for ($i = 0; $i < 3; $i++) {
    $role = $i === 0 ? 'owner' : 'member';
    db()->query("INSERT INTO conversation_members (conversation_id, user_id, member_role, joined_at)
                 VALUES ('$convId','{$U[$i]}','$role',NOW())");
}

$callId = uuid4();
$mode = 'video';
$st = db()->prepare('INSERT INTO call_sessions (id, conversation_id, caller_user_id, callee_user_id,
                                                mode, state, started_at, duration_s)
                     VALUES (?, ?, ?, NULL, ?, \'ringing\', NOW(), 0)');
$st->bind_param('ssss', $callId, $convId, $a, $mode);
$st->execute();
$st->close();
call_add_participants($callId, $a, [$U[1], $U[2]]);

$n = call_ring_outbox($callId, $convId, $a, $mode, [$U[1], $U[2]]);
$esc = db()->real_escape_string($callId);
$rows = db()->query("SELECT to_user_id, payload FROM call_signals
                      WHERE call_id='$esc' AND event='ring'")->fetch_all(MYSQLI_ASSOC);
$to = array_map(static fn($r) => (string)$r['to_user_id'], $rows);
$p = json_decode((string)($rows[0]['payload'] ?? ''), true);
$gate('R1', 'ring আউটবক্সে আমন্ত্রিত ২ জনের ২ সারি + group/mode/invited',
    $n === 2 && count($rows) === 2 && !array_diff([$U[1], $U[2]], $to)
    && is_array($p) && ($p['group'] ?? 0) === 1 && ($p['mode'] ?? '') === 'video'
    && ($p['creator'] ?? '') === $a && count($p['invited'] ?? []) === 2,
    'n=' . $n . ' rows=' . count($rows) . ' group=' . ($p['group'] ?? '-')
    . ' mode=' . ($p['mode'] ?? '-') . ' invited=' . count($p['invited'] ?? []));

$pending = call_pending_rings_for($U[1]);
$hit = $pending[0] ?? [];
$gate('R2', 'পুনঃসংযোগে pending_rings রিং-ফ্রেম ফেরায় (ws-আকৃতি)',
    count($pending) === 1 && ($hit['type'] ?? '') === 'signal'
    && ($hit['event'] ?? '') === 'ring' && ($hit['call_id'] ?? '') === $callId
    && ($hit['to'] ?? '') === $U[1] && ($hit['from'] ?? '') === $a
    && ($hit['conv'] ?? '') === $convId && ($hit['mode'] ?? '') === 'video',
    'pending=' . count($pending) . ' event=' . ($hit['event'] ?? '-')
    . ' to_ok=' . (($hit['to'] ?? '') === $U[1] ? 'হ্যাঁ' : 'না'));

$up = db()->prepare("UPDATE call_sessions SET state='canceled', ended_at=NOW() WHERE id=?");
$up->bind_param('s', $callId);
$up->execute();
$up->close();
$gate('R3', 'বাতিল কলের ring আর ফেরে না (ভূতুড়ে রিং-প্রতিরোধ)',
    call_pending_rings_for($U[1]) === [],
    'pending=' . count(call_pending_rings_for($U[1])));

db()->query("DELETE FROM users WHERE $like");
db()->query("DELETE FROM conversations WHERE id='$convId'");
$u = (int)db()->query('SELECT COUNT(*) c FROM users')->fetch_assoc()['c'];
$cn = (int)db()->query('SELECT COUNT(*) c FROM conversations')->fetch_assoc()['c'];
$cs = (int)db()->query('SELECT COUNT(*) c FROM call_sessions')->fetch_assoc()['c'];
$sig = (int)db()->query("SELECT COUNT(*) c FROM call_signals WHERE call_id='$esc'")->fetch_assoc()['c'];
$gate('R4', 'সাময়িক সব মোছা (CASCADE), signal ০, আসল গণনা অক্ষত',
    $sig === 0 && $u === $snapUsers && $cn === $snapConvs && $cs === $snapCalls,
    'sig=' . $sig . ' users=' . $snapUsers . '→' . $u
    . ' conv=' . $snapConvs . '→' . $cn . ' calls=' . $snapCalls . '→' . $cs);

echo PHP_EOL . ($fails === 0 ? 'RING_OUTBOX_GATES_PASS' : 'RING_OUTBOX_GATE_FAILURES=' . $fails) . PHP_EOL;
exit($fails === 0 ? 0 : 1);
