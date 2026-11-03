<?php
/**
 * বাংলা নাম থেকে ইংরেজি + আরবি অটো কনভার্সন - PHP Backend
 * For: StudentList-2026_Original.json batch processing
 * Usage: php transliterate.php
 */

class BanglaTransliterator {
    
    private static $bnToEn = [
        // Title & Common - Longest first is important
        'মোসাঃ' => 'Mst.','মোসা:' => 'Mst.','মোছাঃ' => 'Mst.', 'মোঃ' => 'Md.', 
		'মো:' => 'Md.', 'মুহা:' => 'Md.', 'মুহাঃ' => 'Md.','মোহা:' => 'Md.', 'মোহাঃ' => 'Md.',
        'মোহাম্মদ' => 'Mohammad', 'মুহাম্মদ' => 'Muhammad', 'মুহা' => 'Md.',
        'আব্দুল্লাহ' => 'Abdullah', 'আবদুল্লাহ' => 'Abdullah', 'আল' => 'Al',
        'আব্দুর' => 'Abdur', 'আবদুর' => 'Abdur', 'আবু' => 'Abu', 'বিন' => 'Bin',
        
        // Popular names - Add more as you find
        'সালিম' => 'Salim', 'মাহমুদ' => 'Mahmud', 'মাহমুদুল' => 'Mahmudul',
        'আওয়াল' => 'Awal', 'মোল্লা' => 'Molla', 'জোনায়েত' => 'Jonayet',
        'হোসেন' => 'Hossain', 'হোসাইন' => 'Hossain', 'হাসান' => 'Hasan',
        'বায়জিত' => 'Bayazid', 'বাইজিদ' => 'Bayzid', 'মুন্সী' => 'Munshi',
        'খান' => 'Khan', 'এনামুল' => 'Enamul', 'হক' => 'Haque',
        'মিরাজুল' => 'Mirajul', 'ইসলাম' => 'Islam', 'রিয়াজুল' => 'Riyazul',
        'কবির' => 'Kabir', 'আলেয়া' => 'Aleya', 'সেলিনা' => 'Selina',
        'বেগম' => 'Begum', 'রশিদা' => 'Rashida', 'হাসিনা' => 'Hasina',
        'খানম' => 'Khanam', 'আক্তার' => 'Akter', 'ফাতেমা' => 'Fatema',
        'ছাত্তার' => 'Sattar', 'হেমায়েত' => 'Hemayet', 'মোশারফ' => 'Mosharraf',
        'পিয়ারী' => 'Piyari', 'তাছলিমা' => 'Taslima', 'মুনসুর' => 'Monsur',
        'হাওলাদার' => 'Howlader', 'মাতুব্বর' => 'Matubbar', 'মোল্লা' => 'Molla',
        'শিকদার' => 'Shikder', 'মাঝি' => 'Majhi', 'ব্যাপারী' => 'Bepari',
        
        // Single letters
        'অ' => 'A', 'আ' => 'A', 'ই' => 'I', 'ঈ' => 'I', 'উ' => 'U', 'ঊ' => 'U',
        'এ' => 'E', 'ঐ' => 'Oi', 'ও' => 'O', 'ঔ' => 'Ou',
        'ক' => 'K', 'খ' => 'Kh', 'গ' => 'G', 'ঘ' => 'Gh', 'ঙ' => 'Ng',
        'চ' => 'Ch', 'ছ' => 'Chh', 'জ' => 'J', 'ঝ' => 'Jh',
        'ট' => 'T', 'ঠ' => 'Th', 'ড' => 'D', 'ঢ' => 'Dh', 'ণ' => 'N',
        'ত' => 'T', 'থ' => 'Th', 'দ' => 'D', 'ধ' => 'Dh', 'ন' => 'N',
        'প' => 'P', 'ফ' => 'F', 'ব' => 'B', 'ভ' => 'Bh', 'ম' => 'M',
        'য' => 'Z', 'র' => 'R', 'ল' => 'L', 'শ' => 'Sh', 'ষ' => 'Sh',
        'স' => 'S', 'হ' => 'H', 'ড়' => 'R', 'ঢ়' => 'Rh', 'য়' => 'Y',
        'া' => 'a', 'ি' => 'i', 'ী' => 'i', 'ু' => 'u', 'ূ' => 'u',
        'ে' => 'e', 'ৈ' => 'oi', 'ো' => 'o', 'ৌ' => 'ou', '্' => '',
    ];

    private static $bnToAr = [
		'মোঃ' => 'محمد', 
		'মো:' => 'محمد', 'মুহা:' => 'محمد', 'মুহাঃ' => 'محمد','মোহা:' => 'محمد', 'মোহাঃ' => 'محمد',
		
        'মোঃ' => 'محمد', 'মো:' => 'محمد', 'মোছাঃ' => 'مسماة', 'মোসাঃ' => 'مسماة','মোসা:' => 'مسماة','মোছা:' => 'مسماة',
        'মোহাম্মদ' => 'محمد', 'মুহাম্মদ' => 'محمد', 'মোহাম্মাদ' => 'محمد', 'মুহাম্মাদ' => 'محمد',
        'আব্দুল্লাহ' => 'عبد الله', 'আবদুল্লাহ' => 'عبد الله',
		 
        'আল্লাহ' => 'الله', 'আবু' => 'أبو', 'বিন' => 'بن',
        'সালিম' => 'سليم', 'মাহমুদ' => 'محمود', 'মাহমুদুল' => 'محمود ال',
        'আওয়াল' => 'أول', 'মোল্লা' => 'ملا', 'হোসেন' => 'حسين',
        'হাসান' => 'حسن', 'ইসলাম' => 'إسلام', 'বায়জিত' => 'بايزيد',
        'খান' => 'خان', 'এনামুল' => 'إنعام ال', 'হক' => 'حق',
        'বেগম' => 'بيغم', 'রিয়াজুল' => 'رياض ال', 'কবির' => 'كبير',
        'রশিদা' => 'رشيدة', 'সেলিনা' => 'سلينا', 'ফাতেমা' => 'فاطمة',
        // Letters
        'আ' => 'ا', 'অ' => 'ا', 'ই' => 'إ', 'উ' => 'أ', 'এ' => 'ا',
        'ক' => 'ك', 'খ' => 'خ', 'গ' => 'غ', 'চ' => 'چ', 'জ' => 'ج',
        'ট' => 'ٹ', 'ড' => 'ڈ', 'ত' => 'ت', 'থ' => 'ث', 'দ' => 'د',
        'ধ' => 'ذ', 'ন' => 'ن', 'প' => 'پ', 'ফ' => 'ف', 'ব' => 'ب',
        'ভ' => 'بھ', 'ম' => 'م', 'য' => 'ز', 'র' => 'ر', 'ল' => 'ل',
        'শ' => 'ش', 'স' => 'س', 'হ' => 'ح', 'ড়' => 'ڑ', 'য়' => 'ي',
    ];

    /** ফাইলে থাকা সব শব্দ-ম্যাপকে মূল lookup ফলের ওপর প্রয়োগ করি। */
    public static function applyMappings($bn, $en, $ar) {
        if (!class_exists('NameTranslit')) return ['en' => $en, 'ar' => $ar, 'changed' => false];
        $changed = false;
        $keys = array_unique(array_merge(array_keys(self::$bnToEn), array_keys(self::$bnToAr)));
        usort($keys, function ($a, $b) { return mb_strlen($b, 'UTF-8') <=> mb_strlen($a, 'UTF-8'); });
        foreach ($keys as $bnWord) {
            // একক অক্ষরের ধ্বনি-ম্যাপ নয়; শুধু সম্পূর্ণ শব্দ/উপাধি ম্যাপ।
            if (mb_strlen($bnWord, 'UTF-8') < 2) continue;
            $sourcePattern = '/(?<![\p{L}\p{M}])' . preg_quote($bnWord, '/') . '(?![\p{L}\p{M}])/u';
            if (!preg_match_all($sourcePattern, (string)$bn, $matches)) continue;

            $old = NameTranslit::lookup($bnWord);
            $targetEn = self::toEnglish($bnWord);
            $targetAr = self::toArabic($bnWord);
            $limit = count($matches[0]);
            foreach ([['en', $old['en'] ?? '', $targetEn], ['ar', $old['ar'] ?? '', $targetAr]] as $rule) {
                [$field, $from, $to] = $rule;
                if ($from === '' || $to === '' || $from === $to) continue;
                $pattern = '/(?<![\p{L}\p{M}])' . preg_quote($from, '/') . '(?![\p{L}\p{M}])/u';
                if ($field === 'en') {
                    $next = preg_replace($pattern, $to, (string)$en, $limit) ?? (string)$en;
                    $changed = $changed || $next !== $en;
                    $en = $next;
                } else {
                    $next = preg_replace($pattern, $to, (string)$ar, $limit) ?? (string)$ar;
                    $changed = $changed || $next !== $ar;
                    $ar = $next;
                }
            }
        }
        return ['en' => $en, 'ar' => $ar, 'changed' => $changed];
    }

    public static function toEnglish($bn) {
        if (empty(trim($bn))) return "";
        // Sort by length desc
        $map = self::$bnToEn;
        uksort($map, fn($a,$b) => mb_strlen($b) <=> mb_strlen($a));
        $result = $bn;
        foreach ($map as $k => $v) {
            $result = str_replace($k, $v, $result);
        }
        // Remove remaining Bangla
        $result = preg_replace('/[\x{0980}-\x{09FF}]+/u', '', $result);
        $result = preg_replace('/\s+/', ' ', trim($result));
        // Title case
        return mb_convert_case($result, MB_CASE_TITLE, "UTF-8");
    }

    public static function toArabic($bn) {
        if (empty(trim($bn))) return "";
        $map = self::$bnToAr;
        uksort($map, fn($a,$b) => mb_strlen($b) <=> mb_strlen($a));
        $result = $bn;
        foreach ($map as $k => $v) {
            $result = str_replace($k, $v, $result);
        }
        $result = preg_replace('/[\x{0980}-\x{09FF}]+/u', '', $result);
        $result = preg_replace('/\s+/', ' ', trim($result));
        return $result;
    }

    public static function transliterate($bn) {
        return [
            'en' => self::toEnglish($bn),
            'ar' => self::toArabic($bn)
        ];
    }
}

// === API Mode: POST /transliterate.php ===
if (!defined('TRANSLIT_LIBRARY_ONLY') && php_sapi_name() !== 'cli' && $_SERVER['REQUEST_METHOD'] === 'POST') {
    header('Content-Type: application/json; charset=utf-8');
    $input = json_decode(file_get_contents('php://input'), true);
    $bnName = $input['name'] ?? $_POST['name'] ?? '';
    echo json_encode(BanglaTransliterator::transliterate($bnName), JSON_UNESCAPED_UNICODE);
    exit;
}

// === CLI Batch Mode: Process StudentList JSON ===
if (!defined('TRANSLIT_LIBRARY_ONLY') && php_sapi_name() === 'cli') {
    $file = __DIR__ . '/StudentList-2026_Original.json';
    if (!file_exists($file)) {
        echo "File not found: $file\n";
        exit(1);
    }
    $json = json_decode(file_get_contents($file), true);
    $count = 0;
    foreach ($json as &$stu) {
        foreach (['STU_NAME', 'FATHER_NAME', 'MOTHER_NAME'] as $field) {
            if (!empty($stu[$field])) {
                $enField = $field . '_ENG';
                $arField = $field . '_ARA';
                // Only fill if empty (preserve manual corrections)
                if (empty($stu[$enField])) {
                    $stu[$enField] = BanglaTransliterator::toEnglish($stu[$field]);
                }
                if (empty($stu[$arField])) {
                    $stu[$arField] = BanglaTransliterator::toArabic($stu[$field]);
                }
            }
        }
        $count++;
    }
    file_put_contents(__DIR__ . '/StudentList-2026_Converted.json', json_encode($json, JSON_UNESCAPED_UNICODE | JSON_PRETTY_PRINT));
    echo "✅ Done! $count students converted -> StudentList-2026_Converted.json\n";
    // Show sample
    echo json_encode(array_slice($json, 0, 2), JSON_UNESCAPED_UNICODE | JSON_PRETTY_PRINT) . "\n";
}
?>
