#!/usr/bin/env bash
# tool/gate-chain.sh — চ্যাট/কল/মেসেজ-কন্ট্রোল গেটগুলোর **ক্রমসহ** দৌড়।
#
# কেন স্ক্রিপ্ট: প্রতিটি `tool/*-check.php` আলাদাভাবে সবুজ হলেও চেইনে লাল হত,
# কারণ ক্রমটা গুরুত্বপূর্ণ (মাপা ২০২৬-১১-০৪):
#   * `realtime-check.js`/`browser-call-check.php`/`message-controls-check.php`
#     শেষে নিজের টেস্ট-ইউজার মোছে (CASCADE: conv/msg/events/tokens) —
#     তাই `chat-smoke.php` চলাতে **আবার** ইউজার বানাতে হয়, নইলে GATE0 লাল।
#   * `chat-test-users.php extra` ছাড়া গ্রুপ-গেট (G1–G17) অর্ধেক কাজ করে না।
#   * নোটিফিকেশন-আউটবক্সের গেট ME12 লাইভ Node টেইল চেয়ে থাকে → /health আগে
#     দেখে না-নিলে `--no-tail`-এ নামিয়ে দেয় (লাল নয়, বাদ — আর তা ছাপে)।
#   * `ws-origin`-এর L1–L5 লাইভ টোকেন চায় → অবশ্যই `mkusers`-এর পরে (আলাদা
#     দৌড়ে টোকেন বাতিল থাকলে ৪টি লাইন `401 BAD_TOKEN`-এ লাল হত; L0b সেটি
#     এখন এক লাইনে বলে)।
#
# ক্রম (১৬ স্যুট): প্রিফ্লাইট → লেখার গেট → টেস্ট-ইউজার → realtime (R0–R30) →
# টেস্ট-ইউজার → ws-origin (O · L0b–L5) + realtime-sweep (S1–S4) → browser-call
# (B1–B19) → message-controls (ME1–ME14) → admin-inbox (A1–A29) → chat-view
# (CV1–CV10) → file-check (A1–A26c) → teachers-panel (TP1–TP8) → call-check
# (K0–K28) → call-ice (I1–I8) → group-call (G1–G17) → registration (G0–G12) →
# pull-cursor (C1–C6) → টেস্ট-ইউজার → chat-smoke → ক্লিনআপ (`test_users_বাকি = 0`)।
#
# চালানো:  bash tool/gate-chain.sh          (রুট থেকে)
#          NO_TAIL=1 bash tool/gate-chain.sh  (Node বন্ধ থাকলে ME12 বাদ)
# নির্গমন: সবুজ ০; যে-কোনো লালে ১ (প্রতিটি লাইনের শেষ টিকিট ছাপা হয়, আর লাল
# স্যুটের **পুরো** আউটপুট `tool/.gate-fail-<label>.log`-এ থাকে)।
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
fails=0
note() { printf '\n=== %s ===\n' "$1"; }
run() {   # run <label> <cmd...>
  local label="$1"; shift
  local out last rc
  out=$("$@" 2>&1); local rc=$?
  last=$(printf '%s\n' "$out" | tail -1)
  if [ $rc -eq 0 ]; then printf 'PASS  %-22s | %s\n' "$label" "$last"
  else
    # লাল হলে **পুরো** আউটপুট ফাইলে থাকে — না-হলে কোন গেট ভেঙেছে (ME12-এর
    # মতো টেইল-রেস) জানা যায় না, শুধু শেষ টিকিটই ছাপা হত (০৫/Nov ১৪:০৫-এ মিলেছে)।
    printf '%s\n' "$out" > "tool/.gate-fail-$label.log"
    printf 'FAIL  %-22s | %s\n' "$label" "$last"
    printf '      ↳ পুরো আউটপুট: tool/.gate-fail-%s.log\n' "$label"
    fails=$((fails + 1))
  fi
}

note 'preflight'
code=$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1/Jamiatussunnah_apps/api/conversations_list.php || echo 000)
printf 'served API  = HTTP %s (401/400 প্রত্যাশিত — পাবলিক নয়)\n' "$code"
[ "$code" = "401" ] || [ "$code" = "400" ] || fails=$((fails + 1))
h=$(curl -s --max-time 3 http://127.0.0.1:8090/health || echo '')
if printf '%s' "$h" | grep -q '"ok":true'; then
  printf 'realtime      = %s\n' "$(printf '%s' "$h" | head -c 160)"
  node_up=1
else
  printf 'realtime      = NOT UP (ME12 বাদ দেওয়া হবে: --no-tail)\n'
  node_up=0
fi

# ⚠️ তিনটি কমান্ডই লাগে: `extra` ছাড়া গ্রুপ-গেট (G1–G17/R২৩) অসম্পূর্ণ, আর
# `--dump-tokens` ছাড়া `tool/.chat-tokens.json` **পূর্ব-রানের পুরোনো টোকেনে**
# থাকে — তাহলে realtime গেট `wait('ready')`-এ টাইমআউট হত (গেট R0 এখন সেটি
# স্পষ্ট বার্তাসহ ধরে)। প্রতিটি স্যুট শেষে নিজের ইউজার মোছে, তাই বারবার।
mkusers() {
  php tool/chat-test-users.php >/dev/null 2>&1
  php tool/chat-test-users.php extra >/dev/null 2>&1
  php tool/chat-test-users.php --dump-tokens >/dev/null 2>&1
}

note 'লেখার গেট'
run 'bangla-text' php tool/bangla-text-check.php

note 'টেস্ট-ইউজার'
mkusers
printf 'chat-test-users + tokens = ready\n'

if [ "$node_up" = "1" ]; then
  note 'রিয়েলটাইম (R0–R30)'
  run 'realtime-check' node tool/realtime-check.js
else
  note 'রিয়েলটাইম — বাদ (Node চালু নয়)'
fi

note 'টেস্ট-ইউজার (আবার — আগের স্যুট মোছে ফেলে)'
mkusers

# `ws-origin`-এর L1–L5 লাইভ টোকেন চায় → **অবশ্যই mkusers-এর পরে** (আগে অন্য
# গেট ইউজার মোছার পর আলাদা চালালে ৪টি লাইন `401 BAD_TOKEN`-এ লাল হত; এখন
# লাইনের ভেতরের L0b প্রিফ্লাইট সেটি এক লাইনে বলে দেয়)।
note 'Origin + সুইপ (O1–O13 · L0b–L5 · S1–S4)'
run 'ws-origin' php tool/ws-origin-check.php
if [ "$node_up" = "1" ]; then
  run 'realtime-sweep' php tool/realtime-sweep-check.php
else
  note 'realtime-sweep — বাদ (Node চালু নয়)'
fi

note 'ব্রাউজার-কল (B1–B19)'
run 'browser-call' php tool/browser-call-check.php

note 'বার্তা-কন্ট্রোল (ME1–ME14)'
if [ "$node_up" = "1" ]; then
  run 'message-controls' php tool/message-controls-check.php
else
  run 'message-controls' php tool/message-controls-check.php --no-tail
fi

note 'অ্যাডমিন ইনবক্স (A1–A29)'
run 'admin-inbox' php tool/admin-inbox-check.php

# লাইভ চ্যাট-ভিউ (chat.php): দুই-দিকের রাউন্ডট্রিপ + N-১৩ অটুট + ws-পুশ।
# নিজের cvchat_* ইউজার বানায়/মোছে → ক্রম-নিরপেক্ষ; Node বন্ধে CV7 বাদ (--no-ws)।
note 'লাইভ চ্যাট-ভিউ (CV1–CV10)'
if [ "$node_up" = "1" ]; then
  run 'chat-view' php tool/chat-view-check.php
else
  run 'chat-view' php tool/chat-view-check.php --no-ws
fi

# ফাইল-লাইফসাইকেল ও শিক্ষক-প্যানেল দুটোই নিজের সাময়িক ইউজার বানায়/মোছে →
# ক্রম-নিরপেক্ষ; চেইনের বাইরে রাখলে "সবুজ" দাবি অসম্পূর্ণ হত (এই রাউন্ডে যুক্ত)।
note 'ফাইল আদান-প্রদান (A1–A26c)'
run 'file-check' php tool/file-check.php

note 'শিক্ষক প্যানেল (TP1–TP8)'
run 'teachers-panel' php tool/teachers-panel-check.php

note 'কল-স্টেট (K0–K28)'
run 'call-check' php tool/call-check.php

# STUN/TURN ইনজেকশন (ইন্টারনেট/শেয়ার্ড-হোস্টিং কলের ভিত্তি): call_ice.php
# টোকেন-গার্ড + config-সম মান + rtc.js/chat_live.js/call.php/chat.php ওয়্যারিং +
# মিরর। নিজের icegate_* ইউজার বানায়/মোছে → ক্রম-নিরপেক্ষ; Node-নিরপেক্ষ।
note 'কল-ICE/STUN-TURN (I1–I8)'
run 'call-ice' php tool/call-ice-check.php

# mesh-এর সার্ভার-পক্ষ (আলাদা ৫ সাময়িক ইউজার বানায়, নিজেই মোছে) — `call_peer.php`
# বা `_call_lib.php` ছুঁলে এই স্যুটটিই প্রমাণ। নোট: registration-গেটও নিজের
# লাইনগুলোতে G-প্রিফিক্স ব্যবহার করে (সংখ্যা মিলিয়ে পড়ুন)।
note 'গ্রুপ কল mesh (G1–G17)'
run 'group-call' php tool/group-call-check.php

note 'রেজিস্ট্রেশন/লগইন (G0–G12)'
run 'registration' php tool/registration-check.php

note 'পুল-কার্সর (C1–C6)'
run 'pull-cursor' php tool/pull-cursor-check.php

note 'টেস্ট-ইউজার (তৃতীয়বার — chat-smoke-এর আগে)'
mkusers

note 'chat-smoke (মূল চ্যাট স্মোক)'
run 'chat-smoke' php tool/chat-smoke.php

note 'ক্লিনআপ'
php tool/chat-test-users.php --cleanup >/dev/null 2>&1
# ⚠️ `php -r '…'` লেখা যায় না: SQL-এর single quote শেলের single-quote-এর ভেতর
# বসলে bash পুরো স্ক্রিপ্টটাই ভাঙে (`unexpected EOF while looking for matching "`)।
# heredoc-ই নিরাপদ — কোনো কোট-স্কেপিং লাগে না।
left=$(php <<'PHPEOF'
<?php
$m = new mysqli('127.0.0.1', 'root', '', 'dakhila_camera');
$m->set_charset('utf8mb4');
$r = $m->query("SELECT COUNT(*) c FROM users WHERE email LIKE '%\\_test@invalid.local'");
echo (int)($r ? $r->fetch_assoc()['c'] : -1);
PHPEOF
)
printf 'test_users_বাকি = %s (০ প্রত্যাশিত)\n' "$left"
[ "$left" = "0" ] || fails=$((fails + 1))

note 'সারসংক্ষেপ'
if [ "$fails" -eq 0 ]; then echo 'GATE_CHAIN_ALL_GREEN'; else echo "GATE_CHAIN_FAILURES=$fails"; fi
exit $((fails > 0 ? 1 : 0))
