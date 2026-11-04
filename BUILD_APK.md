# Release APK তৈরি
> ℹ️ **ভার্সন/বিল্ড নম্বর কীভাবে বাড়ে (সংক্ষেপে):**
> * রুটের `build_*.bat` স্ক্রিপ্ট এবং `tool/build-apk.ps1` — **বিল্ড নম্বর (+N) নিজে থেকেই ১ বাড়ায়**, সেই নম্বরই APK-তে বসে।
>   `tool/build-apk.ps1 -VersionBump patch` দিলে **version-name-ও** বাড়ে (যেমন `2.1.1 → 2.1.2`)।
> * সরাসরি `flutter build apk` (টার্মিনাল/IDE) চালালে **কিছুই বাড়ে না** — প্রতিবার একই নম্বর থেকে যায়,
>   ফলে সাইডলোড/Play আপডেট-ইনস্টল ব্যর্থ হতে পারে। তাই নিচের স্ক্রিপ্ট বা VS Code টাস্ক দিয়ে বিল্ড করুন।

## পদ্ধতি ১ — `tool/build-apk.ps1` (টার্মিনাল + VS Code, সুপারিশকৃত)

```powershell
pwsh -File tool/build-apk.ps1                       # build+1 · split-per-abi
pwsh -File tool/build-apk.ps1 -VersionBump patch     # build+1 · version 2.1.1 → 2.1.2
pwsh -File tool/build-apk.ps1 -Universal             # build+1 · এক ফাইল, সব ABI
pwsh -File tool/build-apk.ps1 -Trial -TrialDays 30   # build+1 · ৩০ দিনের ট্রায়াল
pwsh -File tool/build-apk.ps1 -NoBump                # নম্বর না বাড়িয়ে বিল্ড
pwsh -File tool/build-apk.ps1 -DryRun                # কিছু বিল্ড না করে শুধু হিসাব দেখায়
```

ক্রমে যা করে: `pubspec.yaml`-এর `version: x.y.z+N` পড়ে → build+1 (ও চাইলে version-bump) → **শুধু ওই একটি লাইন**
লেখে (বাকি ফাইল এক বিটও নড়ে না; লেখার পর লাইন-সংখ্যা মিলিয়ে যাচাই) → `flutter clean` + `pub get` →
`flutter build apk --release --build-number=N --build-name=X.Y.Z` → `updates/jamiatussunnah-apps-latest.apk` ও
`server/updates/`-এ কপি + পুরনো `.apk_hash.json` মুছে দেয় (অ্যাপের "অ্যাপস আপডেট" বোতাম যেন নতুন APK-ই পায়)।
split মোডে সঙ্গে সঙ্গে ভ্যারিয়েন্টও বসে: `jamiatussunnah-apps-latest-arm64-v8a.apk`,
`…-armeabi-v7a.apk` (সার্ভার ফোনের ABI দেখে এগুলো থেকেই বাঁচে — `server/api/_apk_abi.php`)।

**VS Code:** `Ctrl+Shift+B` → টাস্ক-তালিকা (`.vscode/tasks.json`) — "APK: বিল্ড (build+1)", "APK: বিল্ড (build+1 · patch+1)",
"APK: ইউনিভার্সাল (build+1)", "APK: ট্রায়াল ৩০/৬০ দিন", "APK: বিল্ড (নম্বর না বাড়িয়ে)",
"বিল্ড: শুধু হিসাব দেখাও (DryRun)", "যাচাই: analyze / test / analyze+test"।

## পদ্ধতি ২ — রুটের `.bat` বিল্ডার (ডাবল-ক্লিক) = পাতলা ASCII লঞ্চার

প্রজেক্টের মূল ফোল্ডারে থাকা `build_release_apk.bat` ফাইলটিতে **ডাবল-ক্লিক** করুন (অথবা Windows CMD/PowerShell-র নিজস্ব কনসোল থেকে):

```bat
build_release_apk.bat
```

এই চারটি `.bat` (`build_release_apk`, `build_universal_apk`, `build_trial_apk`,
`build_trial_universal_apk`) এখন **শুধু লঞ্চার** — আসল কাজ এক জায়গায়,
`tool/build-apk.ps1`-এ। কেন (প্রমাণিত ২০২৬-১১-০৩): বাংলা-লেখা `.bat`-এ
`chcp 65001` চালানোর পর cmd কিছু কনসোলে ব্যাচ-ফাইল **ভুল বাইট-অফসেট** থেকে পড়া শুরু
করে — লাইন ভেঙে `'ho.'`, `'/Y'`, `'destination.'` এরর আসে এবং **`:copy_apk`
লেবেল-রুটিন একেবারেই চলে না**। ফলে বিল্ড সফল, `latest.apk` নতুন, কিন্তু ABI-নামের
ফাইল পুরোনো থেকে যায় → ফোন পুরোনো বিল্ডই ডাউনলোড করে (গেট **B15** এটিই ধরে)।
লাঞ্চরে আর লেবেল/বাংলা নেই (ASCII + CRLF), আর একই পুরোনো কনসোলে
(`cmd //c build_release_apk.bat …`) ২০২৬-১১-০৪ ০৯:০৪-এ রান করে **শেষ পর্যন্ত** চলতে
দেখা হয়েছে।

**`tool/build-apk.ps1`-এর কাজ:** pubspec build number +১ → `flutter clean` + `pub get`
→ `flutter build apk --release --split-per-abi --build-number=… --build-name=…` →
`updates/` ও `server/updates/` **দুই জায়গায় চারটি নাম** (`latest` = arm64,
`-arm64-v8a`, `-armeabi-v7a`, `-x86_64`) → **প্রতিটি কপির সাইজ + sha256 মিলিয়ে দেখা**
(না-মিললে `Die` — "সফল" বলে চুপ করে না) → পুরোনো `.apk_hash.json` মুছে দেওয়া →
**`updates/.apk_provenance.json`** লেখা (`trial_days`, `build_number`, `script`,
`abi_files_promoted`); গেট **B16** এটি পড়ে, তাই মেয়াদ-সহ ট্রায়াল আর "সাধারণ আপডেট"
নামে লুকাতে পারে না।

| ফ্ল্যাগ | কী |
|---|---|
| `-NoBump` | নম্বর না বাড়িয়ে বিল্ড/প্রমোশন |
| `-DryRun` | কিছু না লিখে পরিকল্পনা ছাপে (`-NoBump`-এর সঙ্গে নিরাপদ) |
| `-CopyOnly` | **রিকভারি:** বিল্ড বাদ — `build/app/outputs/`-এর তৈরি APK শুধু প্রমোশন + sha256 যাচাই (গত রাতে দেখা ঠিক সেই অবস্থা) |
| `-Universal` | এক ফাইলে সব ABI (পুরোনো ভ্যারিয়েন্ট ফাইলগুলো মুছে যায় — নাহলে ফোনে ভুল ফাইল যেত) |
| `-Trial -TrialDays 30\|60` | মেয়াদ-সহ বিল্ড; প্রমাণপত্রে `trial_days>0`, B16 তখন `latest.apk` প্রত্যাখ্যান করে |
| `NO_PAUSE=1` | শেষের `pause` বাদ (এজেন্ট-রান; লঞ্চার আর্গুমেন্ট পেলে নিজেই স্কিপ করে) |

যেকোনো প্রমোশনের পর যাচাই: `php tool/apk-abi-check.php` (**B1–B16**,
`APK_ABI_GATES_PASS`)। প্রথমবার রিলিজের আগে `create_release_keystore.bat` — এটিও এখন
ASCII + CRLF (আগে বাংলা + **LF-only**, অর্থাৎ `goto :end` আটকানোর ঝুঁকি), keytool-এর পর
**দুটো ফাইল সত্যিই লেখা হয়েছে কি না** দেখে এবং keystore-এর ফিঙ্গারপ্রিন্ট (SHA256/SHA1) ছাপে।
`android\key\upload-keystore.jks` ও `android\key.properties` Git-এ নয়, নিরাপদ ব্যাকআপে রাখুন।

স্ক্রিপ্টটি pubspec.yaml-এর build number (যেমন version: 2.1.1+22-এর +22) স্বয়ংক্রিয়ভাবে ১ বাড়িয়ে সেটি APK-তে ব্যবহার করে — কোনো সংখ্যা টাইপ করতে হয় না। তারপর dependency নেয়, পুরনো build পরিষ্কার করে, এবং বর্তমান কোড দিয়ে signed release APK তৈরি করে। নতুন APK পাওয়া যাবে build\app\outputs\flutter-apk ফোল্ডারে।

বেশিরভাগ নতুন Android ফোনে `app-arm64-v8a-release.apk` ইনস্টল করুন।

## সময়সীমাবদ্ধ Trial APK

`build_trial_apk.bat` চালান। এটি ৩০ বা ৬০ দিনের মেয়াদ বেছে নিতে বলবে এবং মেয়াদসহ APK তৈরি করবে। APK প্রথমবার চালুর দিন থেকে মেয়াদ গণনা করে; মেয়াদ শেষ হলে অ্যাপের কাজের স্ক্রিনের বদলে expiry message দেখাবে।

Trial APK-ও signed release APK; তাই প্রথমে একবার create_release_keystore.bat চালানো আবশ্যক। Build number-ও release-এর মতোই pubspec.yaml থেকে স্বয়ংক্রিয়ভাবে ১ বাড়িয়ে নেওয়া হয়।

নতুন Android ফোনে `build\app\outputs\flutter-apk\trial-30-days` অথবা `trial-60-days` ফোল্ডারের `arm64-v8a` APK পাঠান।

### ইউনিভার্সাল Trial APK (এক ফাইল, সব ফোন)

ফোনের আর্কিটেকচার না জানা থাকলে `build_trial_universal_apk.bat`-এ ডাবল-ক্লিক করুন — ৩০/৬০ দিনের মেয়াদ বেছে নিতে বলবে, তারপর split ছাড়া বিল্ড করে একটাই ফাইল বানাবে (যেমন jamiatussunnah-apps-trial-30-days-v2.1.1+25-universal.apk)। Keystore, build number অটো-ইনক্রিমেন্ট, মেয়াদ-গণনা (TRIAL_DAYS) — সব build_trial_apk.bat-এর মতোই, শুধু ABI-ভাগ নেই।

## ইউনিভার্সাল APK (এক ফাইল, সব ফোন)

ফোনের আর্কিটেকচার (32-bit/64-bit) না জানা থাকলে বা একটাই ফাইল সবাইকে পাঠাতে চাইলে `build_universal_apk.bat`-এ ডাবল-ক্লিক করুন:

```bat
build_universal_apk.bat
```

এটি `--split-per-abi` ছাড়া বিল্ড করে, ফলে `build\\app\\outputs\\flutter-apk` ফোল্ডারে `jamiatussunnah-apps-v<version>-universal.apk` নামে একটাই APK তৈরি হয় (যেমন `jamiatussunnah-apps-v2.1.1+24-universal.apk`) — সব Android ফোনে ইনস্টল হবে। Keystore, build number অটো-ইনক্রিমেন্ট, clean/pub get ধাপগুলো `build_release_apk.bat`-এর মতোই।

| পদ্ধতি | ফাইল | কখন ব্যবহার করবেন |
|---|---|---|
| `build_release_apk.bat` (split) | প্রতি ABI আলাদা, ছোট ফাইল | ফোন 64-bit নিশ্চিত (বেশিরভাগ নতুন ফোন) — `app-arm64-v8a-release.apk` |
| `build_universal_apk.bat` | এক ফাইল, তুলনামূলক বড় | কোন ফোনে যাবে জানা নেই / একটাই ফাইল শেয়ার করতে চাইলে |

## কোনটা ডিফল্ট, আর সাইজ (নির্দেশ: "ছোট সাইজেরটা")

**ডিফল্ট = `build_release_apk.bat` (split-per-ABI)** — ২০২৬-১১-০৩ থেকে মাপা: **arm64 ৩৭.২ MB**, armv7 ২৯.৯ MB
(ইউনিভার্সাল ১০৪.৩ MB)। সার্ভার (`api/version.php` + `api/download_apk.php`) ফোনের ABI নিজে থেকেই বাছাই করে
(`?abi=` কুয়েরি বা `X-Device-Abi` হেডার — `server/api/_apk_abi.php`); ভ্যারিয়েন্ট না-থাকলে ৪০৪ নয়, ডিফল্ট ফাইলে ফেরে।
শূন্য-অবস্থায় split বিল্ড `latest.apk`-তে **arm64-টাই** বসায়, তাই ABI না-পাঠানো পুরোনো ইনস্টলও arm64 পাবে
— ৩২-বিট ফোন মিশ্র ফ্লিটে থাকলে সেই দিনের জন্য `build_universal_apk.bat` চালান (সেটি পুরোনো ভ্যারিয়েন্টগুলোও মুছে দেয়)।
গেট: `php tool/apk-abi-check.php` (B1–B১৪)।

