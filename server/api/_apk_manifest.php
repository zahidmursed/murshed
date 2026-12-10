<?php
/**
 * `_apk_manifest.php` — APK-এর binary `AndroidManifest.xml` (AXML) পাঠড়া।
 *
 * কেন আলাদা ফাইল: `version.php` ছাড়াও যেকোনো জায়গায় (ডায়াগনস্টিক স্ক্রিপ্ট,
 * টেস্ট) এই পার্সার সরাসরি কল করা যায় — `require_once` করলেই হবে।
 *
 * ⚠️ দুটোই **APK থেকেই** নেওয়া, কখনোই হাতে লেখা নয়:
 *   * `versionName` — যেমন "2.1.1" (সার্ভারের আপডেট-বার্তায় দেখানো হয়)
 *   * `versionCode` — `--split-per-abi` বিল্ডে 1000×abi যোগ হয়
 *     (build 47-এর arm64 = 2047, armv7 = 1047) — তাই `base_build_code()` দিয়ে
 *     অফসেট খুঁজে বাদ দিতে হয়, নইলে ফোনে আপডেট কখনোই দেখাবে না।
 */

if (!function_exists('apk_manifest_info')) {

    /** ZipArchive ছাড়া পিওর-পিএইচপিতে জিপ থেকে ফাইল পড়ার ফলব্যাক */
    function read_zip_entry_pure(string $zipPath, string $targetName): ?string
    {
        $f = @fopen($zipPath, 'rb');
        if (!$f) return null;

        for ($i = 0; $i < 1000 && !feof($f); $i++) {
            $sig = fread($f, 4);
            if ($sig !== "PK\x03\x04") break;
            $h = fread($f, 26);
            if (strlen($h) < 26) break;
            $info = unpack('vver/vflags/vmethod/vmtime/vmdate/Vcrc/Vcsize/Vusize/vfnlen/vextralen', $h);
            $fn = fread($f, $info['fnlen']);
            if ($info['extralen'] > 0) {
                fseek($f, $info['extralen'], SEEK_CUR);
            }
            if ($fn === $targetName) {
                $data = $info['csize'] > 0 ? fread($f, $info['csize']) : '';
                fclose($f);
                if ($info['method'] === 0) {
                    return $data;
                } elseif ($info['method'] === 8) {
                    return function_exists('gzinflate') ? @gzinflate($data) : null;
                }
                return null;
            }
            if ($info['csize'] > 0) {
                fseek($f, $info['csize'], SEEK_CUR);
            }
        }
        fclose($f);
        return null;
    }

    /** APK খুলে manifest-এর versionName/versionCode ফেরত দেয় (না পারলে [])। */
    function apk_manifest_info(string $apk): array
    {
        if (!is_file($apk)) return [];
        $raw = null;

        if (class_exists('ZipArchive')) {
            $z = new ZipArchive();
            if ($z->open($apk) === true) {
                $raw = $z->getFromName('AndroidManifest.xml');
                $z->close();
            }
        }

        if ($raw === false || $raw === null || $raw === '') {
            $raw = read_zip_entry_pure($apk, 'AndroidManifest.xml');
        }

        if ($raw === false || $raw === null || $raw === '') return [];
        return axml_manifest_info($raw);
    }

    /**
     * AXML-এর string-pool পড়া → [স্ট্রিং লিস্ট] (না পারলে null)।
     *
     * কাঠামো: chunk(0x0001) → stringCount · styleCount · flags · stringsStart ·
     * offset-টেবিল → UTF-16LE (বা UTF-8) স্ট্রিং ডেটা।
     */
    function axml_string_pool(string $raw, int $off): ?array
    {
        $len = strlen($raw);
        if ($off + 28 > $len) return null;
        $h = unpack(
            'vtype/vheaderSize/Vsize/VstringCount/VstyleCount/Vflags/VstringsStart',
            substr($raw, $off, 28)
        );
        if ((int)$h['type'] !== 0x0001) return null;   // RES_STRING_POOL_TYPE
        $isUtf8 = ($h['flags'] & 0x100) !== 0;         // UTF8_FLAG
        $offsets = [];
        $p = $off + 28;
        for ($i = 0, $n = (int)$h['stringCount']; $i < $n; $i++) {
            if ($p + 4 > $len) return null;
            $offsets[] = (int)unpack('V', substr($raw, $p, 4))[1];
            $p += 4;
        }
        $dataStart = $off + (int)$h['stringsStart'];
        $strings = [];
        foreach ($offsets as $so) {
            $q = $dataStart + $so;
            if ($q + 2 > $len) { $strings[] = ''; continue; }
            $chars = (int)unpack('v', substr($raw, $q, 2))[1];
            $q += 2;
            if ($chars & 0x8000) {                    // দীর্ঘ স্ট্রিং — উচ্চ ১৬ বিট পড়ে
                $hi = $chars & 0x7FFF;
                $lo = (int)unpack('v', substr($raw, $q, 2))[1];
                $q += 2;
                $chars = ($hi << 16) | $lo;
            }
            if ($isUtf8) {
                if ($q + 2 > $len) { $strings[] = ''; continue; }
                $bytes = (int)unpack('v', substr($raw, $q, 2))[1];
                $q += 2;
                if ($bytes & 0x8000) {                // byte-সংখ্যাও দীর্ঘ হতে পারে
                    $hi = $bytes & 0x7FFF;
                    $lo = (int)unpack('v', substr($raw, $q, 2))[1];
                    $q += 2;
                    $bytes = ($hi << 16) | $lo;
                }
                $strings[] = substr($raw, $q, $bytes);
            } else {
                $s = substr($raw, $q, $chars * 2);
                if (function_exists('mb_convert_encoding')) {
                    $strings[] = (string)mb_convert_encoding($s, 'UTF-8', 'UTF-16LE');
                } elseif (function_exists('iconv')) {
                    $strings[] = (string)@iconv('UTF-16LE', 'UTF-8//IGNORE', $s);
                } else {
                    $strings[] = str_replace("\0", '', $s);
                }
            }
        }
        return $strings;
    }

    /**
     * `<manifest>` এলিমেন্টের versionName (স্ট্রিং) ও versionCode (int) বের করে।
     *
     * এলিমেন্ট-চাঙ্ক: header(16) + attrExt(20) → তারপর attribute-টেবিল।
     * প্রতিটি attribute = ns(4) name(4) rawValue(4) + Res_value{size(2) res0(1)
     * type(1) data(4)} = ২০ বাইট; type 0x03 = TYPE_STRING, 0x10 = TYPE_INT_DEC।
     */
    function axml_manifest_info(string $raw): array
    {
        $len = strlen($raw);
        if ($len < 16) return [];
        if ((int)unpack('v', substr($raw, 0, 2))[1] !== 0x0003) {
            return [];                                // RES_XML_TYPE
        }
        $strings = axml_string_pool($raw, 8);
        if ($strings === null) return [];

        $out = ['versionName' => '', 'versionCode' => 0];
        $off = 8;
        while ($off + 16 <= $len) {
            $node = unpack('vtype/vheaderSize/Vsize', substr($raw, $off, 8));
            $chunkSize = (int)$node['size'];
            if ($chunkSize < 16) break;
            if ((int)$node['type'] === 0x0102) {       // RES_XML_START_ELEMENT_TYPE
                $nameIdx = (int)unpack('V', substr($raw, $off + 20, 4))[1];
                if (($strings[$nameIdx] ?? '') !== 'manifest') {
                    $off += $chunkSize;
                    continue;
                }
                $attrStart = (int)unpack('v', substr($raw, $off + 24, 2))[1];
                $attrSize = (int)unpack('v', substr($raw, $off + 26, 2))[1];
                $attrCount = (int)unpack('v', substr($raw, $off + 28, 2))[1];
                $base = $off + 16 + $attrStart;
                for ($i = 0; $i < $attrCount; $i++) {
                    $a = $base + $i * max($attrSize, 20);
                    if ($a + 20 > $len) break;
                    $aIdx = (int)unpack('V', substr($raw, $a + 4, 4))[1];
                    $aName = $strings[$aIdx] ?? '';
                    $dataType = (int)unpack('C', substr($raw, $a + 15, 1))[1];
                    $data = (int)unpack('V', substr($raw, $a + 16, 4))[1];
                    if ($aName === 'versionName' && $dataType === 0x03) {
                        $out['versionName'] = trim((string)($strings[$data] ?? ''));
                    } elseif ($aName === 'versionCode' && $dataType === 0x10) {
                        $out['versionCode'] = $data;
                    }
                }
                break;
            }
            $off += $chunkSize;
        }
        return $out;
    }

    /** ABI অফসেট (1000×abi) খুঁজে বাদ দিয়ে আসল build number। */
    function base_build_code(int $code): int
    {
        if ($code <= 0) return 0;
        return (($code % 1000) + 1000) % 1000;
    }
}

