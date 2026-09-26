<?php
/**
 * বাংলা নাম → ইংরেজি/আরবি লুকআপ।
 *
 * ফলাফল ফোনের NameTransliterator-এর হুবহু — টেবিলটি ঐ অ্যালগরিদম
 * চালিয়ে বিল্ড-টাইমে তৈরি (tool/build_php_translit.dart), তাই দুই
 * প্ল্যাটফর্মে নাম মেলে কিনা তা নিশ্চিত।
 *
 * স্তর ১: নরমালাইজড নাম-ভান্ডার (সব নামই আগে থেকে গণনা করা)
 * স্তর ২: উপসর্গ/প্রত্যয়-স্ট্রিপ করে পুরো নামের সাধারণ মূল অংশ
 *         (যেমন "মুশফিকুর রহমান (আতিফ)" → "মুশফিকুর")
 */
final class NameTranslit
{
    private static ?array $t = null;
    private static int $mtime = 0;

    private const FILE = __DIR__ . '/data/name_translit.json';

    /** ফোনের BengaliText.normalize-এর হুবহু সমতুল্য */
    public static function normalize(string $s): string
    {
        return strtr($s, [
            "\u{09DF}" => "\u{09AF}\u{09BC}",  // ় → য + ়
            "\u{09DC}" => "\u{09A1}\u{09BC}",  // ড় → ড + ়
            "\u{09DD}" => "\u{09A2}\u{09BC}",  // ঢ় → ঢ + ়
            "\u{0981}" => "\u{0982}",          // ঁ → ং
            "\u{200D}" => '',                 // ZWJ
            "\u{200C}" => '',                 // ZWNJ
        ]);
    }

    private static function table(): array
    {
        $mt = @filemtime(self::FILE) ?: 0;
        if (self::$t === null || $mt !== self::$mtime) {
            $raw = @file_get_contents(self::FILE);
            self::$t = $raw === false
                ? ['en' => [], 'ar' => [], 'count' => 0]
                : (json_decode($raw, true) ?: ['en' => [], 'ar' => [], 'count' => 0]);
            self::$mtime = $mt;
        }
        return self::$t;
    }

    /**
     * অচেনা নামের জন্য নিয়ম-ভিত্তিক ফলব্যাক।
     *
     * মোবাইলের ICU/CLDR টেবিলের সরকারি নিয়ম (Unicode License):
     * বাংলা → InterIndic → আরবি, এবং বাংলা → ল্যাটিন। ফোনের
     * নাম-ভান্ডারে নেই এমন নামের জন্য এখানে গণনা হয় — তাই ফোনের
     * সীমা ছাড়িয়েও ওয়েবে ফল পাওয়া যায়।
     *
     * @return array{en:string,ar:string}
     */
    public static function rules(string $name): array
    {
        $n = self::normalize(trim($name));
        if ($n === '') {
            return ['en' => '', 'ar' => ''];
        }
        // বাংলা অক্ষরের বাইরে যা আছে (যতিচিহ্ন, খাঁচি) বাদ
        $s = preg_replace('/[^\x{0980}-\x{09FF}]+/u', ' ', $n) ?? '';
        $s = trim(preg_replace('/\s+/u', ' ', $s) ?? '');

        $en = '';
        $ar = '';
        // শব্দে শব্দে আলাদা করে চলি — নাহলে "আব্দুল করিম" → "Abdulkarim"
        // হয়ে যায় (দুই নামের মাঝে ফাঁকা থাকে না)।
        foreach (preg_split('/\s+/u', $s, -1, PREG_SPLIT_NO_EMPTY) ?: [] as $w) {
            $we = '';
            $wa = '';
            foreach (preg_split('//u', $w, -1, PREG_SPLIT_NO_EMPTY) ?: [] as $c) {
                $cp  = self::U[$c] ?? null;
                $we .= $cp[0] ?? '';
                $wa .= $cp[1] ?? '';
            }
            $en .= ($en === '' ? '' : ' ') . $we;
            $ar .= ($ar === '' ? '' : ' ') . $wa;
        }
        return [
            'en' => mb_convert_case(
                trim(preg_replace('/\s+/', ' ', $en) ?? ''),
                MB_CASE_TITLE,
                'UTF-8'
            ),
            'ar' => trim($ar),
        ];
    }

    /**
     * বাংলা অক্ষর → [ল্যাটিন, আরবি]। মূলে মোবাইলের ICU/CLDR টেবিল
     * (Unicode License-এর অধীনে)। হসন্ত (্) বাদ দেওয়া হয়নি — নামে
     * এটি থাকে না, আর কঙ্ক-ভিত্তিক মিলের সময় নুকতা-সহ রূপ দরকার।
     */
    private const U = [
        'অ' => ['O', 'ا'],  'আ' => ['A', 'ا'],  'ই' => ['I', 'إ'],
        'ঈ' => ['Ii', 'إ'],  'উ' => ['U', 'و'],  'ঊ' => ['Uu', 'و'],
        'ঋ' => ['Ri', 'ر'],  'এ' => ['E', 'ي'],  'ঐ' => ['Oi', 'اي'],
        'ও' => ['O', 'او'],  'ঔ' => ['Ou', 'او'],
        'ক' => ['K', 'ك'],  'খ' => ['Kh', 'كه'], 'গ' => ['G', 'ج'],
        'ঘ' => ['Gh', 'جه'], 'ঙ' => ['Ng', 'نج'], 'চ' => ['Ch', 'تش'],
        'ছ' => ['Chh', 'تشه'], 'জ' => ['J', 'ج'], 'ঝ' => ['Zh', 'جه'],
        'ঞ' => ['N', 'ن'],  'ট' => ['T', 'ط'],  'ঠ' => ['Th', 'طه'],
        'ড' => ['D', 'د'],  'ঢ' => ['Dh', 'ده'], 'ণ' => ['N', 'ن'],
        'ত' => ['T', 'ت'],  'থ' => ['Th', 'ته'], 'দ' => ['D', 'د'],
        'ধ' => ['Dh', 'ده'], 'ন' => ['N', 'ن'],  'প' => ['P', 'ب'],
        'ফ' => ['F', 'ف'],  'ব' => ['B', 'ب'],  'ভ' => ['Bh', 'به'],
        'ম' => ['M', 'م'],  'য' => ['Y', 'ز'],  'র' => ['R', 'ر'],
        'ল' => ['L', 'ل'],  'শ' => ['Sh', 'ش'], 'ষ' => ['Sh', 'ش'],
        'স' => ['S', 'س'],  'হ' => ['H', 'ه'],  'ড়' => ['R', 'ر'],
        'ঢ়' => ['Rh', 'ره'], 'য়' => ['Y', 'ي'], 'ৎ' => ['T', 'ت'],
        'ঃ' => ['', ''],
        'া' => ['a', 'ا'],  'ি' => ['i', 'ي'],  'ী' => ['i', 'ي'],
        'ু' => ['u', 'و'],  'ূ' => ['u', 'و'],  'ৃ' => ['ri', ''],
        'ে' => ['e', ''],   'ৈ' => ['oi', 'ي'],  'ো' => ['o', 'و'],
        'ৌ' => ['ou', 'و'], 'ং' => ['ng', 'ن'],  'ঃ' => ['', ''],
        'ঁ' => ['', ''],     'ঃ' => ['', ''],
    ];

    /**
     * @return array{en:string,ar:string,hit:string,source:string}
     *   hit: exact | root | rules | none
     */
    public static function lookup(string $name): array
    {
        $t   = self::table();
        $key = self::normalize(trim($name));
        if ($key === '') {
            return ['en' => '', 'ar' => '', 'hit' => 'none', 'source' => 'empty'];
        }

        // স্তর ১ — হুবহু মিল (ফোনের নাম-ভান্ডার)
        if (isset($t['en'][$key])) {
            return [
                'en'     => $t['en'][$key],
                'ar'     => $t['ar'][$key] ?? '',
                'hit'    => 'exact',
                'source' => 'corpus',
            ];
        }

        // স্তর ২ — প্রতিটি শব্দ আলাদা করে মিলিয়ে জোড়া লাগানো
        $words = preg_split('/\s+/u', $key, -1, PREG_SPLIT_NO_EMPTY) ?: [];
        if (count($words) > 1) {
            $en = [];
            $ar = [];
            $got = 0;
            foreach ($words as $w) {
                if (isset($t['en'][$w])) {
                    $en[] = $t['en'][$w];
                    $ar[] = $t['ar'][$w] ?? '';
                    $got++;
                }
            }
            // সব শব্দ না পেলে আংশিক ফল দিই না — ভুল নাম লেখা ভয়ংকর
            if ($got === count($words) && $got > 0) {
                return [
                    'en'     => implode(' ', $en),
                    'ar'     => implode(' ', $ar),
                    'hit'    => 'root',
                    'source' => "$got/" . count($words),
                ];
            }
        }

        // স্তর ৩ — নিয়ম-ভিত্তিক (ফোনের ভান্ডারের বাইরে)
        $r = self::rules($key);
        if ($r['en'] !== '') {
            return [
                'en'     => $r['en'],
                'ar'     => $r['ar'],
                'hit'    => 'rules',
                'source' => 'icu-rules',
            ];
        }

        return ['en' => '', 'ar' => '', 'hit' => 'none', 'source' => '0/0'];
    }

    /** টেবিলে কতগুলো নাম আছে (ডায়াগনস্টিক) */
    public static function count(): int
    {
        $t = self::table();
        return (int)($t['count'] ?? 0);
    }

    /** একটি নাম টেবিলে আছে কি না — ডায়াগনস্টিক/টেস্টের জন্য */
    public static function has(string $name): bool
    {
        $t   = self::table();
        $key = self::normalize(trim($name));
        return $key !== '' && isset($t['en'][$key]);
    }
}