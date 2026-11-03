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

## পদ্ধতি ২ — রুটের `.bat` বিল্ডার (ডাবল-ক্লিক)

প্রজেক্টের মূল ফোল্ডারে থাকা `build_release_apk.bat` ফাইলটিতে **ডাবল-ক্লিক** করুন (অথবা Windows CMD/PowerShell-র নিজস্ব কনসোল থেকে):

```bat
build_release_apk.bat
```

⚠️ **Git Bash/MSYS থেকে `cmd //c build_release_apk.bat` চালাবেন না** (প্রমাণিত ২০২৬-১১-০৩): স্ক্রিপ্টের `chcp 65001`-এর পর সেখানকার cmd ব্যাচ-ফাইলটি ভুল বাইট-অফসেট থেকে পড়া শুরু করে → `'ho.'`, `'/Y'`, `'destination.'` এরর আসে এবং **শেষের কপি-ধাপ (`:copy_apk`) মোটেই চলে না** — বিল্ড সফল হয়, কিন্তু `updates/`-এর ABI-ভ্যারিয়েন্ট পুরোনো থাকে (গেট **B15** সেটিই ধরে)। এজেন্ট/স্ক্রিপ্ট দিয়ে চালাতে হলে এই পথ ব্যবহার করুন:

```ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tool/build-apk.ps1
```

এটি কপি + হ্যাশ-ক্যাশ মোছার সঙ্গে সঙ্গে **`updates/.apk_provenance.json`**ও লেখে (`trial_days`, `build_number`), আর প্রতিবার প্রমোশনের পর যাচাই: `php tool/apk-abi-check.php` (**B1–B16**, `APK_ABI_GATES_PASS`)।

প্রথমবার release APK বিতরণের আগে `create_release_keystore.bat` একবার চালান। এটি আপনার password দিয়ে signing key তৈরি করবে। `android\app\upload-keystore.jks` এবং `android\key.properties` নিরাপদে backup রাখুন; এগুলো হারালে পরের APK পুরোনোটির update হিসেবে ইনস্টল হবে না।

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

