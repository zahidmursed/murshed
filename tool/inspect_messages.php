<?php
require_once __DIR__ . '/../api/config.php';
$c = db();

echo "======================================================================\n";
echo "                   বার্তা আদান-প্রদান লগ নিরীক্ষা রিপোর্ট                 \n";
echo "======================================================================\n\n";

// 1. Total count
$res = $c->query("SELECT COUNT(*) as cnt FROM messages");
$totalMsgs = $res->fetch_assoc()['cnt'];
echo "🔹 সর্বমোট বার্তা আদান-প্রদান হয়েছে: {$totalMsgs} টি\n\n";

// 2. Active conversations
echo "======================================================================\n";
echo "📌 সক্রিয় কথোপকথন তালিকা (Conversations)\n";
echo "======================================================================\n";
$convRes = $c->query("
    SELECT c.*,
           (SELECT COUNT(*) FROM messages m WHERE m.conversation_id = c.id) as msg_count,
           (SELECT MAX(seq) FROM messages m WHERE m.conversation_id = c.id) as max_seq
    FROM conversations c
    ORDER BY c.created_at ASC
");

while ($conv = $convRes->fetch_assoc()) {
    $cid = $c->real_escape_string($conv['id']);
    $partsRes = $c->query("
        SELECT cm.user_id, u.full_name, cm.member_role, cr.read_seq
        FROM conversation_members cm
        JOIN users u ON cm.user_id = u.id
        LEFT JOIN conversation_reads cr ON cr.conversation_id = cm.conversation_id AND cr.user_id = cm.user_id
        WHERE cm.conversation_id = '{$cid}'
    ");
    $partNames = [];
    while ($p = $partsRes->fetch_assoc()) {
        $readStatus = isset($p['read_seq']) ? "পড়া হয়েছে (read_seq: {$p['read_seq']})" : "পড়া হয়নি (unread)";
        $partNames[] = "{$p['full_name']} [ID: {$p['user_id']} | {$p['member_role']} | {$readStatus}]";
    }
    
    $title = !empty($conv['title']) ? $conv['title'] : 'Direct (১-টু-১ বার্তালাপ)';
    $kind = $conv['kind'] ?? 'direct';
    echo "• কথোপকথন ID: {$conv['id']}\n";
    echo "  - ধরন: {$kind} | শিরোনাম/নাম: {$title}\n";
    echo "  - সর্বমোট বার্তা: {$conv['msg_count']} টি | সর্বশেষ সিকোয়েন্স (Seq): " . ($conv['max_seq'] ?: 0) . " | তৈরির সময়: {$conv['created_at']}\n";
    echo "  - সদস্যবৃন্দ:\n";
    foreach ($partNames as $pn) {
        echo "     └─ {$pn}\n";
    }
    echo "\n";
}

// 3. Recent 20 messages
echo "======================================================================\n";
echo "📨 সাম্প্রতিক আদান-প্রদানকৃত ২০টি বার্তার বিস্তারিত বিবরণ\n";
echo "======================================================================\n";
$msgRes = $c->query("
    SELECT m.id, m.conversation_id, m.seq, m.author_user_id, u.full_name as author_name, 
           m.kind, m.body, m.client_msg_id, m.created_at, m.attachment_id,
           a.file_name as att_name, a.size_bytes as att_size
    FROM messages m
    JOIN users u ON m.author_user_id = u.id
    LEFT JOIN attachments a ON a.id = m.attachment_id
    ORDER BY m.id DESC
    LIMIT 20
");

while ($m = $msgRes->fetch_assoc()) {
    $attInfo = $m['attachment_id'] ? " [সংযুক্ত ফাইল: {$m['att_name']} ({$m['att_size']} bytes)]" : "";
    echo "[#{$m['id']}] {$m['created_at']} | কথোপকথন: {$m['conversation_id']} (ক্রম/Seq: {$m['seq']})\n";
    echo "   প্রেরক: {$m['author_name']} (ID: {$m['author_user_id']})\n";
    echo "   ধরন: {$m['kind']}{$attInfo}\n";
    echo "   বিষয়বস্তু/টেক্সট: {$m['body']}\n";
    echo "----------------------------------------------------------------------\n";
}
