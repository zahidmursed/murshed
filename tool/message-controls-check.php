<?php
/**
 * tool/message-controls-check.php — বার্তা-কন্ট্রোল (সংশোধন / রি-কল / নিজের-ফোনে
 * লুকানো) + নোটিফিকেশন-আউটবক্সের লাইভ গেট (T-৪৮)।
 *
 * প্রমাণ করে (লাইভ HTTP + লাইভ DB, ক্লায়েন্টে বিশ্বাস নয়):
 *  ME1  টোকেন ছাড়া এডিট/মোছা → 401
 *  ME2  নিজের বার্তা সংশোধন → 200, পুলে **নতুন লেখা + edited=true**
 *  ME3  অন্যের বার্তা সংশোধন → 403 NOT_AUTHOR
 *  ME4  গ্রুপেও সংশোধন চলে (সদস্য-নিজের)
 *  ME5  জানালার বাইরে (৫ মিনিট+) → 400 EDIT_WINDOW
 *  ME6  মোছা বার্তা সংশোধন → 400 DELETED
 *  ME7  সিস্টেম-বার্তা সংশোধন → 400 KIND
 *  ME8  রি-কল (everyone) → 200; পুলে deleted=true, সার্ভারে সারি থাকে (soft)
 *  ME9  অন্যের বার্তা রি-কল → 403
 *  ME10 রি-কলের জানালা (২ মিনিট+) → 400 RECALL_WINDOW
 *  ME11 `mode=mine` → শুধু অনুরোধকারীর পুলে বার্তাটি আর আসে না, **ওপাশের
 *       শিক্ষকের পুলে আসে** এবং DB-র সারি অক্ষত (N-৪/ N-১৩-বিরোধী কিছু নয়)
 *  ME12 আউটবক্স: `message_events`-এ ঠিক সংখ্যক সারি, `realtime_tail.php`-এর
 *       `changes[]` তা দেয়, দ্বিতীয় কার্সরে **রিপ্লে হয় না**
 *  ME13 লক্ষ্য-পুনরানয়ন (`?seqs=`) নন-সদস্যে খালি/403 — পাশ দিয়ে পড়া যায় না
 *  ME14 হিসাব-অক্ষততা: সাময়িক ডেটা মোছা, আসল বার্তা/কথোপকথন before=after
 *
 * প্রস্তুতি: `php tool/chat-test-users.php` + `... extra` (+ রিয়েলটাইম সার্ভার
 * চালু, ME12-এর জন্য)। `--no-tail` দিলে ME12 বাদ (সার্ভার বন্ধ থাকলে)।
 */
declare(strict_types=1);
$m = new mysqli('127.0.0.1', 'root', '', 'dakhila_camera');
$m->set_charset('utf8mb4');
$BASE = 'http://127.0.0.1/Jamiatussunnah_apps';
$fails = 0;
$skipTail = in_array('--no-tail', $argv, true);

function req(string $url, ?array $post = null, ?string $token = null): array
{
    $ch = curl_init($url);
    $hdr = [];
    if ($token !== null) { $hdr[] = 'Authorization: Bearer ' . $token; }
    curl_setopt_array($ch, [
        CURLOPT_RETURNTRANSFER => true, CURLOPT_TIMEOUT => 25,
        CURLOPT_HTTPHEADER => $hdr,
    ]);
    if ($post !== null) {
        curl_setopt($ch, CURLOPT_POST, true);
        curl_setopt($ch, CURLOPT_POSTFIELDS, json_encode($post, JSON_UNESCAPED_UNICODE));
        $hdr[] = 'Content-Type: application/json';
        curl_setopt($ch, CURLOPT_HTTPHEADER, $hdr);
    }
    $b = curl_exec($ch); $c = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE); curl_close($ch);
    return ['code' => $c, 'body' => (string)$b, 'json' => json_decode((string)$b, true)];
}
function uuid(): string
{
    $h = bin2hex(random_bytes(20));
    return sprintf('%s-%s-%s-%s-%s', substr($h, 0, 8), substr($h, 8, 4),
        substr($h, 12, 4), substr($h, 16, 4), substr($h, 20, 12));
}
$gate = static function (string $id, string $what, bool $ok, string $got) use (&$fails): void {
    echo str_pad($id, 6) . ($ok ? 'PASS ' : 'FAIL ') . str_pad($what, 50) . '| ' . $got . "\n";
    if (!$ok) { $GLOBALS['fails']++; }
};

// বেসলাইন স্বাভাবিকীকরণ: আগের (ব্যর্থ) রানের থেকে-যাওয়া সদস্য-নেই কথোপকথন
// মোছা — নাহলে সেই পরিসংখ্যান এই রানের "অক্ষুণ্ণতা" দাবিকে মিথ্যা-লাল করত।
// (একই হাউসকিপিং `admin-inbox-check.php`-এর ক্লিনআপেও আছে, F১১-এর নীতির মতো।)
$m->query('DELETE c FROM conversations c LEFT JOIN conversation_members x
             ON x.conversation_id = c.id WHERE x.conversation_id IS NULL');
$snap = $m->query('SELECT (SELECT COUNT(*) FROM messages) m,
                          (SELECT COUNT(*) FROM conversations) c')->fetch_assoc();

// ---- টেস্ট-ইউজার (আগের মতোই `mch_*`) --------------------------------------
$m->query("DELETE FROM users WHERE email LIKE 'mch\\_%test@invalid.local'");
$mk = static function (string $email, string $name, string $role) use ($m): string {
    $st = $m->prepare('INSERT INTO users (id, email, full_name, role, password_hash, created_at)
                       VALUES (?, ?, ?, ?, ?, NOW())');
    $id = uuid(); $h = password_hash('x', PASSWORD_DEFAULT);
    $st->bind_param('sssss', $id, $email, $name, $role, $h);
    $st->execute(); $st->close();
    return $id;
};
$tokOf = static function (string $uid) use ($m): string {
    $t = 'TESTMCH' . substr(bin2hex(random_bytes(14)), 0, 17);
    $st = $m->prepare('INSERT INTO auth_tokens (token, user_id, device_id, created_at, expires_at)
                       VALUES (?, ?, ?, NOW(), DATE_ADD(NOW(), INTERVAL 1 DAY))');
    $dev = 'gate-mch';
    $st->bind_param('sss', $t, $uid, $dev);
    $st->execute(); $st->close();
    return $t;
};
$aId = $mk('mch_a_test@invalid.local', 'কন্ট্রোল-আ', 'teacher');
$bId = $mk('mch_b_test@invalid.local', 'কন্ট্রোল-বি', 'teacher');
$xId = $mk('mch_x_test@invalid.local', 'কন্ট্রোল-এক্স', 'teacher');
$aTok = $tokOf($aId); $bTok = $tokOf($bId); $xTok = $tokOf($xId);

// direct A↔B + গ্রুপ A,B (এক্স সদস্য নয়)
$open = req("$BASE/api/conversations_open.php", ['peer_user_id' => $bId], $aTok);
$direct = (string)($open['json']['conversation']['id'] ?? '');
$grp = req("$BASE/api/group_create.php", ['title' => 'কন্ট্রোল গ্রুপ', 'member_ids' => [$bId]], $aTok);
$group = (string)($grp['json']['conversation']['id'] ?? '');
if ($direct === '' || $group === '') {
    $gate('ME0', 'direct + গ্রুপ কথোপকথন খোলা', false,
        'direct=' . $direct . ' group=' . $group);
    exit(1);
}

function send(string $base, string $conv, string $body, string $tok): array
{
    return req("$base/api/messages_send.php",
        ['conversation_id' => $conv, 'client_msg_id' => uuid(), 'body' => $body], $tok);
}
function pull(string $base, string $tok, int $since = 0, string $conv = '', string $seqs = ''): array
{
    $q = "$base/api/messages_pull.php?since_seq=$since";
    if ($conv !== '') { $q .= '&conversation_id=' . rawurlencode($conv); }
    if ($seqs !== '') { $q .= '&seqs=' . rawurlencode($seqs); }
    return req($q, null, $tok);
}
function findMsg(array $j, string $conv, int $seq): ?array
{
    foreach (($j['messages'] ?? []) as $mRow) {
        if ((string)($mRow['conv'] ?? '') === $conv && (int)($mRow['seq'] ?? 0) === $seq) { return $mRow; }
    }
    return null;
}

// ---- ME1: টোকেন ছাড়া ---------------------------------------------------------
$one = send($BASE, $direct, 'সংশোধনের আগের লেখা', $aTok);
$seq1 = (int)($one['json']['seq'] ?? 0);
$noAuth = req("$BASE/api/messages_edit.php",
    ['conversation_id' => $direct, 'seq' => $seq1, 'body' => 'চুরি'], null);
$noAuthDel = req("$BASE/api/messages_delete.php",
    ['conversation_id' => $direct, 'seq' => $seq1], null);
$gate('ME1', 'টোকেন ছাড়া এডিট/মোছা → 401',
    $noAuth['code'] === 401 && $noAuthDel['code'] === 401,
    'edit=' . $noAuth['code'] . ' delete=' . $noAuthDel['code'] . ' (seq=' . $seq1 . ')');

// ---- ME2: নিজের সংশোধন -------------------------------------------------------
$ed = req("$BASE/api/messages_edit.php",
    ['conversation_id' => $direct, 'seq' => $seq1, 'body' => 'সংশোধনের পরের লেখা'], $aTok);
$p2 = pull($BASE, $aTok, 0, $direct, (string)$seq1);
$row2 = findMsg($p2['json'] ?? [], $direct, $seq1);
$gate('ME2', 'নিজের বার্তা সংশোধন → পুলে নতুন লেখা + edited=true',
    $ed['code'] === 200 && ($ed['json']['changed'] ?? false) === true
      && $row2 !== null && (string)$row2['body'] === 'সংশোধনের পরের লেখা'
      && ($row2['edited'] ?? null) === true,
    'HTTP ' . $ed['code'] . ' body=' . (string)($row2['body'] ?? 'নেই') .
    ' edited=' . var_export($row2['edited'] ?? null, true));

// ---- ME3: অন্যের বার্তা ------------------------------------------------------
$byB = req("$BASE/api/messages_edit.php",
    ['conversation_id' => $direct, 'seq' => $seq1, 'body' => 'অন্যের হাত'], $bTok);
$gate('ME3', 'অন্যের বার্তা সংশোধন → 403 NOT_AUTHOR',
    $byB['code'] === 403 && ($byB['json']['error'] ?? '') === 'NOT_AUTHOR',
    'HTTP ' . $byB['code'] . ' error=' . (string)($byB['json']['error'] ?? ''));

// ---- ME4: গ্রুপে নিজের সংশোধন ----------------------------------------------
$g1 = send($BASE, $group, 'গ্রুপের প্রথম লেখা', $aTok);
$gSeq = (int)($g1['json']['seq'] ?? 0);
$gEd = req("$BASE/api/messages_edit.php",
    ['conversation_id' => $group, 'seq' => $gSeq, 'body' => 'গ্রুপে সংশোধিত'], $aTok);
$gPull = pull($BASE, $bTok, 0, $group, (string)$gSeq);
$gRow = findMsg($gPull['json'] ?? [], $group, $gSeq);
$gate('ME4', 'গ্রুপে সংশোধন → ওপাশের সদস্যের পুলেও নতুন লেখা',
    $gEd['code'] === 200 && $gRow !== null && (string)$gRow['body'] === 'গ্রুপে সংশোধিত',
    'HTTP ' . $gEd['code'] . ' body=' . (string)($gRow['body'] ?? 'নেই'));

// ---- ME5: জানালা শেষ --------------------------------------------------------
$m->query("UPDATE messages SET created_at = DATE_SUB(NOW(), INTERVAL 6 MINUTE)
           WHERE conversation_id = '$direct' AND seq = $seq1");
$late = req("$BASE/api/messages_edit.php",
    ['conversation_id' => $direct, 'seq' => $seq1, 'body' => 'দেরি'], $aTok);
$gate('ME5', '৫ মিনিট পর সংশোধন → 400 EDIT_WINDOW',
    $late['code'] === 400 && ($late['json']['error'] ?? '') === 'EDIT_WINDOW',
    'HTTP ' . $late['code'] . ' error=' . (string)($late['json']['error'] ?? ''));

// ---- ME6: মোছা বার্তা সংশোধন ------------------------------------------------
$m->query("UPDATE messages SET created_at = NOW() WHERE conversation_id = '$direct' AND seq = $seq1");
$del = req("$BASE/api/messages_delete.php",
    ['conversation_id' => $direct, 'seq' => $seq1], $aTok);
$afterDel = req("$BASE/api/messages_edit.php",
    ['conversation_id' => $direct, 'seq' => $seq1, 'body' => 'মোছার পর'], $aTok);
$gate('ME6', 'রি-কলের পর সংশোধন → 400 DELETED',
    $del['code'] === 200 && $afterDel['code'] === 400 && ($afterDel['json']['error'] ?? '') === 'DELETED',
    'del=' . $del['code'] . ' edit=' . $afterDel['code'] . '/' . (string)($afterDel['json']['error'] ?? ''));

// ---- ME7: সিস্টেম-বার্তা -----------------------------------------------------
$sysSeq = (int)($grp['json']['system_seq'] ?? 0);
if ($sysSeq < 1) {
    $rs = $m->query("SELECT MAX(seq) s FROM messages WHERE conversation_id = '$group' AND kind = 'system'");
    $sysSeq = (int)($rs->fetch_assoc()['s'] ?? 0);
}
$sysEd = $sysSeq > 0
    ? req("$BASE/api/messages_edit.php",
        ['conversation_id' => $group, 'seq' => $sysSeq, 'body' => 'সিস্টেমে হাত'], $aTok)
    : ['code' => 0, 'json' => ['error' => 'কোনো সিস্টেম-বার্তা নেই']];
$gate('ME7', 'সিস্টেম-বার্তা সংশোধন → 400 KIND',
    $sysSeq > 0 && $sysEd['code'] === 400 && ($sysEd['json']['error'] ?? '') === 'KIND',
    'sys_seq=' . $sysSeq . ' HTTP ' . $sysEd['code'] . ' error=' . (string)($sysEd['json']['error'] ?? ''));

// ---- ME8: রি-কল দেখা যায় ---------------------------------------------------
$r8 = pull($BASE, $bTok, 0, $direct, (string)$seq1);
$row8 = findMsg($r8['json'] ?? [], $direct, $seq1);
$keptRow = (int)$m->query("SELECT COUNT(*) c FROM messages WHERE conversation_id = '$direct'
                            AND seq = $seq1 AND deleted_at IS NOT NULL")->fetch_assoc()['c'];
$gate('ME8', 'রি-কল → ওপাশের ফোনে deleted=true, সার্ভারে সারি অক্ষত (soft)',
    $row8 !== null && ($row8['deleted'] ?? null) === true && $keptRow === 1,
    'deleted=' . var_export($row8['deleted'] ?? null, true) . ' row_kept=' . $keptRow);

// ---- ME9: অন্যের রি-কল -----------------------------------------------------
$g2 = send($BASE, $group, 'বি-র নিজের বার্তা', $bTok);
$g2Seq = (int)($g2['json']['seq'] ?? 0);
$steal = req("$BASE/api/messages_delete.php", ['conversation_id' => $group, 'seq' => $g2Seq], $aTok);
$gate('ME9', 'অন্যের বার্তা রি-কল → 403 NOT_AUTHOR',
    $steal['code'] === 403 && ($steal['json']['error'] ?? '') === 'NOT_AUTHOR',
    'HTTP ' . $steal['code'] . ' error=' . (string)($steal['json']['error'] ?? ''));

// ---- ME10: রি-কলের জানালা --------------------------------------------------
$m->query("UPDATE messages SET created_at = DATE_SUB(NOW(), INTERVAL 3 MINUTE)
           WHERE conversation_id = '$group' AND seq = $g2Seq");
$lateDel = req("$BASE/api/messages_delete.php", ['conversation_id' => $group, 'seq' => $g2Seq], $bTok);
$gate('ME10', '২ মিনিট পর রি-কল → 400 RECALL_WINDOW',
    $lateDel['code'] === 400 && ($lateDel['json']['error'] ?? '') === 'RECALL_WINDOW',
    'HTTP ' . $lateDel['code'] . ' error=' . (string)($lateDel['json']['error'] ?? ''));

// ---- ME11: `mode=mine` -----------------------------------------------------
// তিনটি বার্তা: আগের / লুকানো-হবে / পরের। **একটি** বার্তা লুকাতে গেয়ে আগের-পরের
// বার্তাও লুকিয়ে যায় কি না, আর তালিকার প্রিভিউতে সেটার লেখা ওঠে কি না — দুটোই দেখা।
$oldTxt = 'ME১১-এর আগের বার্তা';
$hideTxt = 'শুধু আমার ফোনে লুকানো বার্তা';
$newTxt = 'ME১১-এর পরের বার্তা';
$oldS = (int)(send($BASE, $group, $oldTxt, $aTok)['json']['seq'] ?? 0);
$hidS = (int)(send($BASE, $group, $hideTxt, $aTok)['json']['seq'] ?? 0);
$hide = req("$BASE/api/messages_delete.php",
    ['conversation_id' => $group, 'seq' => $hidS, 'mode' => 'mine'], $aTok);
$newS = (int)(send($BASE, $group, $newTxt, $aTok)['json']['seq'] ?? 0);
$aAfter = pull($BASE, $aTok, 0, $group, '');      // সাধারণ পুল (কার্সর ০)
$bAfter = pull($BASE, $bTok, 0, $group, '');
$aSeqs = [];
foreach (($aAfter['json']['messages'] ?? []) as $rw) {
    if ((string)($rw['conv'] ?? '') === $group) { $aSeqs[] = (int)$rw['seq']; }
}
$bSeqs = [];
foreach (($bAfter['json']['messages'] ?? []) as $rw) {
    if ((string)($rw['conv'] ?? '') === $group) { $bSeqs[] = (int)$rw['seq']; }
}
$rowAlive = (int)$m->query("SELECT COUNT(*) c FROM messages WHERE conversation_id = '$group'
                             AND seq = $hidS AND deleted_at IS NULL")->fetch_assoc()['c'];
// তালিকার প্রিভিউ (A-এর জন্য) — লুকানো বার্তার লেখা থাকলে চলবে না
$listA = req("$BASE/api/conversations_list.php", null, $aTok);
$convA = null;
foreach (($listA['json']['conversations'] ?? []) as $cRow) {
    if ((string)($cRow['id'] ?? '') === $group) { $convA = $cRow; }
}
$prevTxt = (string)($convA['preview'] ?? '');
$gate('ME11', 'mode=mine → শুধু সেটি লুকায় (আগের/পরের থাকে), DB সারি অক্ষত, প্রিভিউতে লেখা নেই',
    $hide['code'] === 200 && ($hide['json']['hidden_for_me'] ?? false) === true
      && in_array($oldS, $aSeqs, true) && in_array($newS, $aSeqs, true)
      && !in_array($hidS, $aSeqs, true)
      && in_array($hidS, $bSeqs, true) && $rowAlive === 1
      && $prevTxt !== $hideTxt,
    'আবেদনকারী=' . implode(',', $aSeqs) . ' ওপাশ=' . implode(',', $bSeqs) .
    ' row=' . $rowAlive . ' প্রিভিউ=' . mb_substr($prevTxt, 0, 18));

// ---- ME12: আউটবক্স + টেইল ---------------------------------------------------
// প্রত্যাশিত ইভেন্ট: ME2 (direct এডিট) + ME4 (গ্রুপ এডিট) + ME8 (রি-কল) = ৩টি;
// বাকি সব কল ব্যর্থ হওয়ায় (403/400) কোনো ইভেন্ট বসার কথা নয় — সংখ্যা হুবহু দেখাই।
// ⚠️ **এই রানের conv-এর মধ্যেই সীমাবদ্ধ** (গ্লোবাল গণনা ভুল): একই DB-তে
// `realtime-check`/`admin-inbox` নিজের টেস্ট-বার্তা এডিট করে, তাই `message_events`
// এ অন্যের সারি থাকতে পারে — আগে সেটি গুনে ME12/ME14 মিথ্যা-লাল হচ্ছিল (মাপা)।
$inConvs = "'" . $m->real_escape_string($direct) . "','" . $m->real_escape_string($group) . "'";
$evtWant = 3;
$evtRows = (int)$m->query("SELECT COUNT(*) c FROM message_events
                            WHERE conversation_id IN ($inConvs)")->fetch_assoc()['c'];
if ($skipTail) {
    $gate('ME12', 'আউটবক্সে হুবহু ৩টি ইভেন্ট (ব্যর্থ কলে বসে না) — টেইল বাদ',
        $evtRows === $evtWant, 'rows=' . $evtRows . ' প্রত্যাশিত=' . $evtWant);
} else {
    $key = trim((string)@file_get_contents(__DIR__ . '/../uploads/realtime.key'));
    // টেইল `since_evt=0` হলে **পুরোনো ২০০টি** আসে — অন্য গেটের ইভেন্ট জমে
    // গেলে এই রানের ৩টি সারি সেই জানালার বাইরে চলে যেত (মিথ্যা-লাল)। তাই
    // কার্সর ধরানো হয় এই রানের প্রথম ইভেন্টের ঠিক আগে, আর `since_seq` বসানো
    // হয় বর্তমান max(messages.id) — বার্তা-টেইল টেনে রেসপন্স ফুলিয়ে না-লাগিয়ে।
    $minEvt = (int)$m->query("SELECT COALESCE(MIN(id),0) i FROM message_events
                               WHERE conversation_id IN ($inConvs)")->fetch_assoc()['i'];
    $maxMsg = (int)$m->query('SELECT COALESCE(MAX(id),0) i FROM messages')->fetch_assoc()['i'];
    $t1 = req("$BASE/api/realtime_tail.php?since_seq=$maxMsg&since_evt=" . ($minEvt - 1)
              . '&key=' . rawurlencode($key));
    // টেইল সার্বিক — এই রানের কথোপকথন দুটোতেই ফিল্টার
    $all = $t1['json']['changes'] ?? [];
    $ch = [];
    foreach ($all as $cRow) {
        $cv = (string)($cRow['conv'] ?? '');
        if ($cv === $direct || $cv === $group) { $ch[] = $cRow; }
    }
    $types = [];
    foreach ($ch as $cRow) { $types[] = (string)($cRow['type'] ?? '?'); }
    $maxEvt = (int)($t1['json']['max_evt_id'] ?? 0);
    $t2 = req("$BASE/api/realtime_tail.php?since_seq=$maxEvt&since_evt=$maxEvt&key=" . rawurlencode($key));
    $replay = [];
    foreach (($t2['json']['changes'] ?? []) as $cRow) {
        $cv = (string)($cRow['conv'] ?? '');
        if ($cv === $direct || $cv === $group) { $replay[] = $cRow; }
    }
    $gate('ME12', 'টেইল `changes[]` এডিট+মোছা দেয়; দ্বিতীয় কার্সরে রিপ্লে হয় না',
        $t1['code'] === 200 && count($ch) === $evtWant && $evtRows === $evtWant
          && in_array('edited', $types, true) && in_array('deleted', $types, true)
          && $t2['code'] === 200 && $replay === [],
        'HTTP ' . $t1['code'] . ' events=' . count($ch) . '/' . $evtWant .
        ' (টেইলে সর্বমোট=' . count($all) . ') types=' . implode(',', array_unique($types)) .
        ' রিপ্লে=' . count($replay));
}

// ---- ME13: নন-সদস্য লক্ষ্য-পুনরানয়ন পারে না --------------------------------
$xGet = pull($BASE, $xTok, 0, $direct, (string)$seq1);
$xList = $xGet['json']['messages'] ?? [];
$gate('ME13', 'নন-সদস্য `?seqs=` পাশ দিয়েও বার্তা পড়ে না',
    count($xList) === 0, 'HTTP ' . $xGet['code'] . ' messages=' . count($xList));

// ---- ME14: পরিষ্কার-হিসাব ---------------------------------------------------
$m->query("DELETE FROM users WHERE email LIKE 'mch\\_%test@invalid.local'"); // CASCADE: conv/msg/events/tokens
// গ্রুপ-কথোপকথনের `created_by` FK `ON DELETE SET NULL` — সদস্য-সারি গেলেও
// conv-টি থেকে যায় (admin-inbox-ও একই কাজ করে)। তাই সদস্য-নেই কথোপকথন মোছা।
$m->query('DELETE c FROM conversations c LEFT JOIN conversation_members x
             ON x.conversation_id = c.id WHERE x.conversation_id IS NULL');
$evMine = (int)$m->query("SELECT COUNT(*) c FROM message_events
                           WHERE conversation_id IN ($inConvs)")->fetch_assoc()['c'];
$evAll = (int)$m->query('SELECT COUNT(*) c FROM message_events')->fetch_assoc()['c'];
$usrLeft = (int)$m->query("SELECT COUNT(*) c FROM users WHERE email LIKE 'mch\\_%test@invalid.local'")->fetch_assoc()['c'];
$after = $m->query('SELECT (SELECT COUNT(*) FROM messages) m,
                           (SELECT COUNT(*) FROM conversations) c')->fetch_assoc();
// `fetch_assoc()` সংখ্যাকে **স্ট্রিং** দেয় — `=== (int)`-এ সর্বদা মিথ্যা হয়
// (গেটের নিজের ভুল, এই রাউন্ডে ধরা পড়ল)। দুই পাশই int করা হলো।
// ⚠️ একই রাউন্ডে আরেকটি ভুল: `message_events`-এর **গ্লোবাল** গণনা ধরেছিল
// `$evLeft === 0` — অন্য গেট (realtime-check/admin-inbox) নিজের সারি রেখে গেলে
// তা মিথ্যা-লাল হত। এখন দাবি শুধু **এই রানের conv-এর সারি ০**, বাকিগুলো
// সম্পর্কে কিছু দাবি করা হয় না (গ্লোবাল সংখ্যা কেবল তথ্য হিসেবে ছাপা)।
$gate('ME14', 'সাময়িক ডেটা মোছা ও আসল হিসাব অক্ষত',
    (int)$after['m'] === (int)$snap['m'] && (int)$after['c'] === (int)$snap['c']
      && $evMine === 0 && $usrLeft === 0,
    'messages=' . $snap['m'] . '→' . $after['m'] . ' convs=' . $snap['c'] . '→' . $after['c'] .
    ' events_আমার=' . $evMine . ' events_সর্বমোট=' . $evAll . ' users_বাকি=' . $usrLeft);

echo PHP_EOL . ($fails === 0 ? 'MESSAGE_CONTROLS_GATES_PASS' : "MESSAGE_CONTROLS_GATE_FAILURES=$fails") . PHP_EOL;
exit($fails === 0 ? 0 : 1);
