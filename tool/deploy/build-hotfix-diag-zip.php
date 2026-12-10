<?php
/**
 * build-hotfix-diag-zip.php — শুধু diag-register.php নিয়ে ছোট zip।
 */
declare(strict_types=1);
$root = dirname(__DIR__, 2);
$out  = __DIR__ . '/jamiatussunnah-hotfix-diag.zip';
@unlink($out);
$z = new ZipArchive();
$z->open($out, ZipArchive::CREATE | ZipArchive::OVERWRITE);
$z->addFile($root . '/server/api/diag-register.php', 'api/diag-register.php');
$z->addFile($root . '/server/api/register.php',      'api/register.php');
$z->close();
echo "ZIP: $out · " . round(filesize($out)/1024) . " KB\n";
echo "PASS config.php নেই: " . (!(new ZipArchive())->open($out) || (new ZipArchive())->open($out) && (function() use($out){$z=new ZipArchive();$z->open($out);$r=$z->locateName('api/config.php')===false;$z->close();return $r;})() ? 'হ্যাঁ ✓' : 'না ✗') . "\n";
