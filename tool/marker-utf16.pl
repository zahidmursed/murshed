# UTF-16LE মার্কার-গণনা — Dart স্ন্যাপশটে বাংলা লিটারেল UTF-16-এ থাকে,
# তাই সাধারণ `grep` (UTF-8) শূন্য দেখায়। এই স্ক্রিপ্ট সেই একই লক্ষণকে
# UTF-16LE বাইট হিসেবে গুনে। ব্যবহার:
#   perl tool/marker-utf16.pl <libapp.so> "<লিটারেল ১>" "<লিটারেল ২>" ...
# ASCII লিটারেলের জন্যও একই নিয়ম (Dart ASCII-কেও UTF-16 রাখতে পারে) —
# তাই প্রতিটি লক্ষণ UTF-8 ও UTF-16LE দুইভাবেই গোনা হয়।
use strict;
use warnings;
use Encode qw(encode decode);

my $file = shift or die "usage: marker-utf16.pl <libapp.so> [literal...]\n";
open(my $fh, '<:raw', $file) or die "open $file: $!\n";
local $/;
my $blob = <$fh>;
close($fh);

for my $lit (@ARGV) {
    my $utf8 = $lit;
    my $u16  = encode('UTF-16LE', decode('UTF-8', $lit));
    my $n8   = () = $blob =~ /\Q$utf8\E/g;
    my $n16  = () = $blob =~ /\Q$u16\E/g;
    printf("%-34s utf8=%d utf16le=%d\n", $lit, $n8, $n16);
}
