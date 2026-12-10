<?php
/**
 * admin/_layout.php — প্যানেলের সাধারণ HTML খোলস (হেডার/নেভ/ফুটার)।
 * প্রতিটি পেজ: `layout_header('শিরোনাম', $user)` … `layout_footer()`।
 *
 * ২০২৬-১২-১০: নেভিগেশন পুনর্গঠিত। আগে এক `<nav>`-এ ৩১টি ফ্ল্যাট লিংক +
 * তাম্বীহের ৬টি = ৩৬টি লিংক `flex-wrap` দিয়ে ৮+ লাইনে ভাঙত (style.css-এর
 * পুরোনো কমেন্টেই স্বীকার করা ছিল)। এখন **৬টি টপ-লেভেল গ্রুপ** + ড্যাশবোর্ড:
 *   ড্যাশবোর্ড · শিক্ষার্থী · একাডেমিক · যোগাযোগ · ব্যবস্থাপনা · সিস্টেম ·
 *   অ্যাকাউন্ট — প্রতিটি `<details class="dd">` ড্রপডাউন (তাম্বীহের মতোই)।
 *
 * গ্রুপের ভেতরে সাব-হেডিং: একটি আইটেমের key যদি `'--'` দিয়ে শুরু হয়, সেটি
 * লিংক নয় — সেকশন-হেডিং (যেমন `'--att' => 'হাজিরা'`)।
 *
 * সক্রিয়-গ্রুপ হাইলাইট: `admin_nav_group_of()` ম্যাপ দিয়ে **উপ-পাতাও**
 * (syllabus_view.php) নিজের গ্রুপ চিহ্নিত করে — আগে উপ-পাতায় কোনো মেনুই জ্বলত না।
 *
 * শিক্ষক (role=teacher): আগের মতোই কেবল তাম্বীহ + প্রোফাইল, তবে এখন
 * গ্রুপ-লেভেলে ফিল্টার হয় — খালি গ্রুপ পুরো লুকিয়ে যায়।
 */
declare(strict_types=1);

/**
 * প্যানেলের সম্পূর্ণ নেভিগেশন-কাঠামো।
 *
 * প্রতিটি গ্রুপ: ['label' => শিরোনাম, 'icon' => চিহ্ন, 'items' => [file => label]]।
 * `items`-এ `'--xxx'` key = সেকশন-হেডিং (লিংক নয়, `admin_nav_group_of()`-এও ঢোকে না)।
 *
 * ⚠️ প্রতিটি আইটেমের ফাইল admin/-এ **আছে** কিনা তা `tool/admin-nav-check.php`
 * গেট যাচাই করে — নতুন পাতা যোগ করলে এখানেও যোগ করুন, নইলে গেট লাল হবে।
 */
function admin_nav_groups(): array
{
    return [
        'students' => [
            'label' => 'শিক্ষার্থী',
            'icon'  => '👥',
            'items' => [
                'students.php'   => 'ছাত্র-তালিকা',
                'id_cards.php'   => 'স্টুডেন্ট আইডি কার্ড',
                'registrations.php' => 'নতুন অ্যাপ আবেদন',
                '--rep'          => 'রিপোর্ট',
                'report.php'     => 'ছাত্র রিপোর্ট',
                'sync_log.php'   => 'সিঙ্ক লগ ও অ্যাপ ইউজার',
            ],
        ],
        'academic' => [
            'label' => 'একাডেমিক',
            'icon'  => '📚',
            'items' => [
                'routine.php'    => 'ক্লাসের সময়-সূচী',
                'syllabus.php'   => 'পাঠ্যসূচি',
                'import_results.php' => 'পরীক্ষার নম্বর',
                '--att'          => 'হাজিরা',
                'attendance.php' => 'হাজিরা',
                'attendance_report.php' => 'হাজিরা রিপোর্ট',
            ],
        ],
        'comm' => [
            'label' => 'যোগাযোগ',
            'icon'  => '💬',
            'items' => [
                'messages.php'   => 'বার্তা ও কল কেন্দ্র',
                'chat.php'       => 'লাইভ চ্যাট',
                'call.php'       => 'লাইভ অডিও কল',
                'chat_files.php' => 'চ্যাট ফাইল · ডিস্ক',
                '--fb'           => 'অভিযোগ',
                'feedback.php'   => 'অভিযোগ ও পরামর্শ',
            ],
        ],
        'manage' => [
            'label' => 'ব্যবস্থাপনা',
            'icon'  => '🏛',
            'items' => [
                'teachers.php'   => 'শিক্ষক তালিকা',
                'teacher_invite.php' => 'শিক্ষক ডকুমেন্ট আমন্ত্রণ',
                'announcements.php'  => 'প্রাতিষ্ঠানিক নোটিশ বোর্ড',
            ],
        ],
        'system' => [
            'label' => 'সিস্টেম',
            'icon'  => '⚙',
            'items' => [
                'docs_browser.php' => 'ডক ফোল্ডার',
                'backup.php'       => 'ডাটাবেজ ব্যাকআপ',
                '--log'            => 'নিরীক্ষা',
                'audit.php'        => 'অডিট লগ',
                'user_audit.php'   => 'ইউজার অডিট',
                'alert_settings.php' => 'অ্যালার্ট থ্রেশহোল্ড',
            ],
        ],
        'account' => [
            'label' => 'অ্যাকাউন্ট',
            'icon'  => '🔐',
            'items' => [
                'users.php'      => 'ইউজার ব্যবস্থাপনা',
                'reset_requests.php' => 'পাসওয়ার্ড-রিসেট আবেদন',
                'otp_pending.php'    => 'OTP রিসেট',
                '--me'           => 'আমি',
                'profile.php'    => 'আমার প্রোফাইল',
            ],
        ],
        'finance' => [
            'label' => 'হিসাব',
            'icon'  => '💰',
            'items' => [
                'account_entry.php'  => 'হিসাব এন্ট্রি',
                'account_report.php' => 'হিসাব রিপোর্ট',
            ],
        ],
    ];
}

/**
 * উপ-পাতা → তার গ্রুপ-কী। `admin_nav_group_of()` (হাইলাইটের জন্য) এবং
 * তাম্বীহ-সহ সব উপ-পাতার উৎস।
 */
function admin_nav_group_of(): array
{
    $map = [];
    foreach (admin_nav_groups() as $key => $g) {
        foreach ($g['items'] as $file => $_) {
            if (substr((string)$file, 0, 2) === '--') {
                continue;
            }
            $map[$file] = $key;
        }
    }
    // উপ-পাতা (মেনুতে নেই, কিন্তু গ্রুপের অংশ — এদের জন্যই গ্রুপ খোলা থাকবে)
    $map += [
        'student.php'         => 'students',
        'report_form.php'     => 'students',
        'syllabus_view.php'   => 'academic',
        'teacher_docs.php'    => 'manage',
        'user_profile.php'    => 'account',
        'change_password.php' => 'account',
    ];
    // তাম্বীহের সব পাতা → 'tambih' (আলাদা ড্রপডাউন)
    foreach ([
        'tambih.php', 'tambih_new.php', 'tambih_followups.php', 'tambih_sms.php',
        'tambih_report.php', 'tambih_settings.php', 'tambih_view.php',
    ] as $f) {
        $map[$f] = 'tambih';
    }
    return $map;
}

/** শিক্ষক-রোলের অনুমোদিত পাতা (আগের তালিকা অপরিবর্তিত)। */
function admin_nav_teacher_allowed(): array
{
    return [
        'tambih.php', 'tambih_new.php', 'tambih_followups.php',
        'tambih_sms.php', 'tambih_report.php', 'profile.php',
    ];
}

function layout_header(string $title, ?array $user = null): void
{
    // তাম্বীহ — সব তাম্বীহ-পেজ এক ড্রপডাউন মেনুর অধীনে
    $tambihItems = [
        'tambih.php'            => 'তাম্বীহ তালিকা',
        'tambih_new.php'        => 'নতুন এন্ট্রি',
        'tambih_followups.php'  => 'ফলো-আপ',
        'tambih_sms.php'        => 'SMS লগ',
        'tambih_report.php'     => 'রিপোর্ট',
        'tambih_settings.php'   => '⚙ সেটিংস',
    ];
    $groups = admin_nav_groups();
    $groupOf = admin_nav_group_of();
    $isTeacher = (($user['role'] ?? '') === 'teacher');

    // ustaz (teacher) পাবে শুধু তাম্বীহ মেনু — বাকি অ্যাডমিন-পেজে যাবে না
    if ($isTeacher) {
        $allowed = admin_nav_teacher_allowed();
        $tambihItems = array_intersect_key($tambihItems, array_flip($allowed));
        $teacherGroups = [];
        foreach ($groups as $k => $g) {
            $kept = [];
            foreach ($g['items'] as $file => $label) {
                if (substr((string)$file, 0, 2) === '--') {
                    continue;
                }
                if (in_array($file, $allowed, true)) {
                    $kept[$file] = $label;
                }
            }
            if ($kept) {
                $g['items'] = $kept;
                $teacherGroups[$k] = $g;
            }
        }
        $groups = $teacherGroups;
    }

    $cur = basename((string)($_SERVER['SCRIPT_NAME'] ?? ''));
    $tambihOn = isset($tambihItems[$cur]);
    $activeGroup = $groupOf[$cur] ?? null;
    $dashOn = ($cur === 'index.php');
    ?><!doctype html>
<html lang="bn">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title><?= h($title) ?> · Jamiatussunnah Apps Admin</title>
<link rel="stylesheet" href="style.css?v=<?= (int)@filemtime(__DIR__ . '/style.css') ?>">
</head>
<body>
<header class="top">
  <div class="brand">📸 Jamiatussunnah Apps <span>Admin</span></div>
  <nav aria-label="প্রধান মেনু">
    <?php if (!$isTeacher): ?>
      <a href="index.php"<?= $dashOn ? ' class="on" aria-current="page"' : '' ?>>🏠 ড্যাশবোর্ড</a>
    <?php endif; ?>
    <?php if ($tambihItems): ?>
      <details class="dd"<?= $tambihOn ? ' open' : '' ?>>
        <summary class="dd-btn<?= $tambihOn ? ' on' : '' ?>"
                 aria-haspopup="true">📝 তাম্বীহ</summary>
        <div class="dd-menu">
          <?php foreach ($tambihItems as $file => $label): ?>
            <a href="<?= h($file) ?>"<?= $cur === $file ? ' class="on" aria-current="page"' : '' ?>><?= h($label) ?></a>
          <?php endforeach; ?>
        </div>
      </details>
    <?php endif; ?>
    <?php foreach ($groups as $gkey => $g): ?>
      <?php $gOn = ($activeGroup === $gkey); ?>
      <details class="dd"<?= $gOn ? ' open' : '' ?>>
        <summary class="dd-btn<?= $gOn ? ' on' : '' ?>"
                 aria-haspopup="true"><?= h($g['icon'] . ' ' . $g['label']) ?></summary>
        <div class="dd-menu">
          <?php foreach ($g['items'] as $file => $label): ?>
            <?php if (substr((string)$file, 0, 2) === '--'): ?>
              <div class="gh"><?= h($label) ?></div>
            <?php else: ?>
              <a href="<?= h($file) ?>"<?= $cur === $file ? ' class="on" aria-current="page"' : '' ?>><?= h($label) ?></a>
            <?php endif; ?>
          <?php endforeach; ?>
        </div>
      </details>
    <?php endforeach; ?>
  </nav>
  <div class="me">
    <?php if ($user): ?>
      <span class="who"><?= h((string)($user['full_name'] ?? '')) ?></span>
      <span class="role"><?= h((string)($user['role'] ?? '')) ?></span>
      <a class="logout" href="logout.php">লগআউট</a>
    <?php endif; ?>
  </div>
</header>
<main>
<?php
    $f = take_flash();
    if ($f !== null && ($f['m'] ?? '') !== '') {
        $cls = ($f['t'] ?? 'ok') === 'err' ? 'flash err' : 'flash ok';
        echo '<div class="' . $cls . '">' . h((string)$f['m']) . '</div>';
    }
    echo '<h1>' . h($title) . '</h1>';
}

function layout_footer(): void
{
    ?>
</main>
<footer class="foot">
  Jamiatussunnah Apps — অফলাইন অ্যাপের সার্ভার-সাইড (XAMPP/MySQL) · এই প্যানেল কেবল <b>admin</b>-এর জন্য
</footer>
<script>
/* ৬টি ড্রপডাউন — একটাই খোলা থাকবে; বাইরে-ক্লিক ও Esc-এ বন্ধ।
   `<details>`-এর ডিফল্ট আচরণ (ক্লিকে টগল) অটুট থাকে, তাই JS না চললেও মেনু কাজ করে। */
(function () {
  var nav = document.querySelector('header.top nav');
  if (!nav) return;
  var dds = [].slice.call(nav.querySelectorAll('details.dd'));
  function closeAll(except) {
    dds.forEach(function (d) { if (d !== except) d.open = false; });
  }
  dds.forEach(function (d) {
    d.addEventListener('toggle', function () { if (d.open) closeAll(d); });
  });
  document.addEventListener('click', function (e) {
    if (!nav.contains(e.target)) closeAll(null);
  });
  document.addEventListener('keydown', function (e) {
    if (e.key === 'Escape') closeAll(null);
  });
})();
</script>
</body>
</html>
<?php
}
