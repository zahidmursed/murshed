/// এক্সেল-ফাইলের কলাম-সংজ্ঞা — কোন হেডার কোন DB-কলাম (মাল্টি-মাদ্রাসা ইমপোর্টের জন্য)
/// ডেটা-ভিত্তিক, তাই কোডে কোনো প্রতিষ্ঠানের নাম নেই।
library;
  /// একটি ফাইল-কলামের সংজ্ঞা — **ডেটা-নির্ভর** (কোডে হার্ডকোড নয়)।
class FieldDef {
  const FieldDef({
    required this.key,
    required this.aliases,
    this.required = false,
    this.label = '',
  });

  /// DB-র কলামের নাম (যেমন `stu_name`)।
  final String key;

  /// ফাইলে এই কলামটির যেকোনো নাম (বড় হাতের, আন্ডারস্কোর/স্পেস যেকোনো রকমে)।
  final List<String> aliases;

  /// ফাইলে এটি না থাকলে রো-টি বাদ যাবে (যেমন দাখিলা)।
  final bool required;

  /// UI-তে দেখানোর সুন্দর নাম।
  final String label;

  /// সব অ্যালিয়াস ও লেবেল মিলিয়ে খোঁজার কী (নরমালাইজ করা)।
  List<String> get searchKeys => [
        ...aliases,
        key,
        if (label.isNotEmpty) label,
      ].map(normalizeHeader).toList();
}

/// হেডার-টেক্সট নরমালাইজ: ছোট হাত, স্পেস/ডট/ড্যাশ → আন্ডারস্কোর, বাংলা-স্পেস ট্রিম।
String normalizeHeader(String s) {
  final t = s.trim().toLowerCase().replaceAll('ঃ', ':');
  return t
      .replaceAll(RegExp(r'[\s\-_.\/\\]+'), '_')
      .replaceAll(RegExp(r'_+'), '_')
      .replaceAll(RegExp(r'^_|_$'), '');
}

/// একটি শিটের সংজ্ঞা (কোন শিটে কী কলাম খুঁজবে)।
class SheetDef {
  const SheetDef({
    required this.names,
    required this.fields,
    this.keyColumn,
  });

  /// শিটের নাম (হেডার-অ্যালিয়াস — `Students`/`students`/`ছাত্র`…)।
  final List<String> names;

  /// এই শিটে কোন কলামটি শনাক্তকারী (আগে পাওয়া যায় এমন)।
  final FieldDef? keyColumn;

  /// শিটের কলাম-সংজ্ঞা।
  final List<FieldDef> fields;

  List<String> get nameKeys => names.map(normalizeHeader).toList();
}

