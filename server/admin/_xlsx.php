<?php
/**
 * admin/_xlsx.php — ছোট xlsx-পড়ক (CSV ছাড়া আর কোনো লাইব্রেরি ছাড়াই)।
 *
 * .xlsx আসলে একটি ZIP যার ভেতরে XML — তাই `ZipArchive` + `SimpleXML` দিয়েই
 * পড়া যায় (Composer/PhpSpreadsheet লাগে না, তাই cPanel-এ কোনো `composer
 * install` করতে হবে না)।
 *
 * সমর্থিত: .xlsx ও .xlsm (ম্যাক্রো-ফ্রি)। **পুরনো .xls (BIFF) নয়** — সেটি
 * আলাদা ফরম্যাট, আপলোড করলে বোঝানো হবে।
 *
 * ফাংশন:
 *   xlsx_rows(string $path, int $sheetIndex = 0): array
 *       → [['A1 মান', 'B1 মান'], …]  (খালি ঘর বাদ, কলাম-স্থান ধরে)
 */
declare(strict_types=1);

/** অক্ষ-সংখ্যা → কলাম-ইনডেক্স (A=0, Z=25, AA=26 …) */
function xlsx_col_index(string $ref): int
{
    $n = 0;
    $len = strlen($ref);
    for ($i = 0; $i < $len; $i++) {
        $c = ord($ref[$i]);
        // অ-জিপিসি অক্ষরের শেষে সংখ্যা শুরু হয়
        if ($c >= 65 && $c <= 90) {           // A-Z
            $n = $n * 26 + ($c - 64);
        } elseif ($c >= 97 && $c <= 122) {    // a-z
            $n = $n * 26 + ($c - 96);
        } else {
            break;
        }
    }
    return max(0, $n - 1);
}

/** সেল-এর মান (টাইপ-অনুযায়ী) */
function xlsx_cell_value(SimpleXMLElement $c, array $shared): string
{
    $t = (string)($c['t'] ?? 'n');
    if ($t === 's') {                          // shared string
        $i = (int)(string)$c->v;
        return (string)($shared[$i] ?? '');
    }
    if ($t === 'inlineStr') {                  // সরাসরি লেখা লেখা
        return (string)($c->is->t ?? '');
    }
    if ($t === 'b') {
        return ((string)$c->v) === '1' ? 'TRUE' : 'FALSE';
    }
    return trim((string)$c->v);                // n (সংখ্যা) ও d (তারিখ)
}

/**
 * xlsx ফাইলের সারি পড়ে ফেরত দেয়।
 *
 * @return array<int, array<int, string>>  সারি-ভিত্তিক, কলাম-ভিত্তিক
 * @throws RuntimeException  ফাইল নষ্ট/অসমর্থিত হলে
 */
function xlsx_rows(string $path, int $sheetIndex = 0): array
{
    if (!class_exists('ZipArchive')) {
        throw new RuntimeException('এই সার্ভারে zip extension নেই (php.ini-তে extension=zip চালু করুন)।');
    }
    $zip = new ZipArchive();
    if ($zip->open($path) !== true) {
        throw new RuntimeException('ফাইলটি .xlsx ফরম্যাটে খোলা যায়নি। পুরনো .xls হলে "CSV হিসেবে সেভ করুন"।');
    }
    try {
        // shared strings
        $shared = [];
        $ss = $zip->getFromName('xl/sharedStrings.xml');
        if ($ss !== false && $ss !== '') {
            $xml = @simplexml_load_string($ss);
            if ($xml !== false) {
                foreach ($xml->si as $si) {
                    // একটি si-তে একাধিক <t> থাকতে পারে (rich text)
                    $shared[] = trim((string)$si->t);
                }
            }
        }

        // শিটের তালিকা থেকে নির্বাচিত শিটের ফাইল-নাম
        $sheetFile = 'xl/worksheets/sheet' . ($sheetIndex + 1) . '.xml';
        $wb = $zip->getFromName('xl/workbook.xml');
        if ($wb !== false && $wb !== '') {
            $wbx = @simplexml_load_string($wb);
            if ($wbx !== false) {
                // শিটের নামস্থান (r:id) — SimpleXML-এ নামস্থানযুক্ত অ্যাট্রিবিউট
                // `attributes('r', true)` দিয়ে নিতে হয়
                $idx = 0;
                foreach ($wbx->sheets as $sh) {
                    if ($idx !== $sheetIndex) { $idx++; continue; }
                    $rid = (string)($sh->attributes('r', true)->id ?? '');
                    if ($rid !== '') {
                        $rels = $zip->getFromName('xl/_rels/workbook.xml.rels');
                        if ($rels !== false && $rels !== '') {
                            $rx = @simplexml_load_string($rels);
                            if ($rx !== false) {
                                foreach ($rx->Relationship as $rel) {
                                    if ((string)$rel['Id'] === $rid) {
                                        $t = ltrim((string)$rel['Target'], '/');
                                        $sheetFile = strpos($t, 'xl/') === 0 ? $t : 'xl/' . $t;
                                    }
                                }
                            }
                        }
                    }
                    break;
                }
            }
        }

        $data = $zip->getFromName($sheetFile);
        if ($data === false && $sheetIndex > 0) {
            $data = $zip->getFromName('xl/worksheets/sheet' . ($sheetIndex + 1) . '.xml');
        }
        if ($data === false) {
            throw new RuntimeException('এক্সেল ফাইলে কোনো শিট পাওয়া যায়নি।');
        }

        $sx = @simplexml_load_string($data);
        if ($sx === false) {
            throw new RuntimeException('শিটের ডেটা পড়া যায়নি (ফাইল কি সত্যিই .xlsx?)।');
        }

        $sheetData = $sx->sheetData;
        if ($sheetData === null) {
            // কিছু ফাইলে নেমস্পেস-চিহ্নিত হয়
            $nsS = $sx->getNamespaces(true);
            foreach ($nsS as $k => $v) {
                $sheetData = $sx->children($v)->sheetData;
                if ($sheetData !== null) break;
            }
        }
        if ($sheetData === null) {
            throw new RuntimeException('শিটের সারি পাওয়া যায়নি।');
        }

        $rows = [];
        foreach ($sheetData->row as $row) {
            $cells = [];
            $maxCol = -1;
            foreach ($row->c as $c) {
                $ref = (string)$c['r'];
                $col = $ref !== '' ? xlsx_col_index($ref) : 0;
                $val = xlsx_cell_value($c, $shared);
                $cells[$col] = $val;
                if ($col > $maxCol) $maxCol = $col;
            }
            if ($maxCol < 0) continue;              // পুরো খালি সারি
            $line = [];
            for ($i = 0; $i <= $maxCol; $i++) {
                $line[] = $cells[$i] ?? '';
            }
            $rows[] = $line;
        }
        return $rows;
    } finally {
        $zip->close();
    }
}
