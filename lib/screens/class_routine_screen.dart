import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/routine_models.dart';
import '../services/routine_service.dart';

/// **ক্লাসের সময়-সূচী স্ক্রিন** — শ্রেণিভিত্তিক অটো ব্যাচ রুটিন ও উস্তাদভিত্তিক রুটিন।
class ClassRoutineScreen extends StatefulWidget {
  const ClassRoutineScreen({super.key});

  @override
  State<ClassRoutineScreen> createState() => _ClassRoutineScreenState();
}

class _ClassRoutineScreenState extends State<ClassRoutineScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  RoutineService? _service;

  bool _loading = false;
  String? _errorMsg;
  List<ClassRoutineItem> _routines = [];

  // ফিল্টারসমূহ
  String _selectedClass = '';
  String _selectedForik = '';
  final _teacherSearchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _initService();
  }

  Future<void> _initService() async {
    final prefs = await SharedPreferences.getInstance();
    final svc = RoutineService(prefs);
    // ক্যাশ থেকে আগে লোড করি
    final cached = svc.getCachedRoutines();
    setState(() {
      _service = svc;
      if (cached.isNotEmpty) {
        _routines = cached;
        _autoSelectClass();
      }
    });
    // তারপর সার্ভার সিঙ্ক
    await _syncRoutines();
  }

  /// রুটিন থেকে সরাসরি ক্লাস লিস্ট বের করে প্রথমটি সিলেক্ট করে।
  void _autoSelectClass() {
    if (_selectedClass.isEmpty) {
      final cls = _classesFromRoutines();
      if (cls.isNotEmpty) {
        _selectedClass = cls.first;
      }
    }
  }

  Future<void> _syncRoutines() async {
    if (_service == null) return;
    setState(() {
      _loading = true;
      _errorMsg = null;
    });

    final res = await _service!.fetchRoutines();
    if (!mounted) return;

    setState(() {
      _loading = false;
      if (res.routines.isNotEmpty) {
        _routines = res.routines;
        _autoSelectClass();
      } else if (!res.ok) {
        _errorMsg = res.message;
      }
    });
  }

  /// রুটিন ডাটা থেকে ক্লাস লিস্ট বের করা (StudentProvider নির্ভরশীলতা নেই)
  List<String> _classesFromRoutines() {
    final seen = <String>{};
    final list = <String>[];
    for (final r in _routines) {
      if (r.className.isNotEmpty && seen.add(r.className)) {
        list.add(r.className);
      }
    }
    list.sort();
    return list;
  }

  /// নির্বাচিত ক্লাসের ফরিক লিস্ট বের করা
  List<String> _foriksForClass(String className) {
    final seen = <String>{};
    final list = <String>[];
    for (final r in _routines) {
      if (r.className == className &&
          r.forikNo.isNotEmpty &&
          seen.add(r.forikNo)) {
        list.add(r.forikNo);
      }
    }
    list.sort((a, b) =>
        (int.tryParse(a) ?? 9999).compareTo(int.tryParse(b) ?? 9999));
    return list;
  }

  @override
  void dispose() {
    _tabController.dispose();
    _teacherSearchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final classes = _classesFromRoutines();
    // নতুন ক্লাস লিস্টে _selectedClass না থাকলে রিসেট
    if (_selectedClass.isNotEmpty && !classes.contains(_selectedClass)) {
      _selectedClass = classes.isNotEmpty ? classes.first : '';
      _selectedForik = '';
    }
    if (_selectedClass.isEmpty && classes.isNotEmpty) {
      _selectedClass = classes.first;
    }
    final foriks = _foriksForClass(_selectedClass);

    return Scaffold(
      appBar: AppBar(
        title: const Text('ক্লাসের সময়-সূচী'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'রিফ্রেশ',
            onPressed: _syncRoutines,
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          tabs: const [
            Tab(
              icon: Icon(Icons.calendar_view_week),
              text: 'শ্রেণিভিত্তিক রুটিন',
            ),
            Tab(
              icon: Icon(Icons.person_search),
              text: 'উস্তাদভিত্তিক রুটিন',
            ),
          ],
        ),
      ),
      body: _loading && _routines.isEmpty
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                if (_errorMsg != null)
                  Material(
                    color: Colors.orange.shade100,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 8),
                      child: Row(
                        children: [
                          const Icon(Icons.wifi_off,
                              size: 18, color: Colors.orange),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _errorMsg!,
                              style:
                                  const TextStyle(fontSize: 12.5),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                Expanded(
                  child: TabBarView(
                    controller: _tabController,
                    children: [
                      _buildClassRoutineTab(classes, foriks),
                      _buildTeacherSearchTab(),
                    ],
                  ),
                ),
              ],
            ),
    );
  }

  /// ১. শ্রেণিভিত্তিক রুটিন ট্যাব (বার কন্ট্রোল মুক্ত, সরাসরি ঘণ্টার সময়সূচী)
  Widget _buildClassRoutineTab(List<String> classes, List<String> foriks) {
    final classRoutines = _routines.where((r) {
      if (r.className != _selectedClass) return false;
      if (_selectedForik.isNotEmpty && r.forikNo != _selectedForik) {
        return false;
      }
      return true;
    }).toList();

    // ঘণ্টার ক্রম (sl) অনুসারে সাজানো
    classRoutines.sort((a, b) {
      final s = a.sl.compareTo(b.sl);
      if (s != 0) return s;
      return a.periodId.compareTo(b.periodId);
    });

    return Column(
      children: [
        // শ্রেণি ও ফরিক ড্রপডাউন সিলেক্টর
        Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
          decoration: BoxDecoration(
            color: Theme.of(context).cardColor,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.04),
                blurRadius: 4,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Row(
            children: [
              Expanded(
                flex: 3,
                child: classes.isEmpty
                    ? const Text(
                        'ক্লাস লোড হচ্ছে...',
                        style: TextStyle(color: Colors.grey),
                      )
                    : DropdownButtonFormField<String>(
                        key: ValueKey('routine-cls-$_selectedClass'),
                        initialValue: _selectedClass.isNotEmpty &&
                                classes.contains(_selectedClass)
                            ? _selectedClass
                            : (classes.isNotEmpty ? classes.first : null),
                        decoration: const InputDecoration(
                          labelText: 'শ্রেণি (Class)',
                          border: OutlineInputBorder(),
                          isDense: true,
                          contentPadding:
                              EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                        ),
                        items: [
                          for (final c in classes)
                            DropdownMenuItem(
                                value: c,
                                child: Text(c,
                                    overflow: TextOverflow.ellipsis)),
                        ],
                        onChanged: (v) {
                          setState(() {
                            _selectedClass = v ?? '';
                            _selectedForik = '';
                          });
                        },
                      ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: DropdownButtonFormField<String>(
                  key: ValueKey('routine-frk-$_selectedClass-$_selectedForik'),
                  initialValue: _selectedForik,
                  decoration: const InputDecoration(
                    labelText: 'ফরিক',
                    border: OutlineInputBorder(),
                    isDense: true,
                    contentPadding:
                        EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                  ),
                  items: [
                    const DropdownMenuItem(value: '', child: Text('সব ফরিক')),
                    for (final f in foriks)
                      DropdownMenuItem(value: f, child: Text('ফরিক $f')),
                  ],
                  onChanged: (v) => setState(() => _selectedForik = v ?? ''),
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),

        // লোডিং ইন্ডিকেটর (রিফ্রেশের সময়)
        if (_loading && _routines.isNotEmpty)
          const LinearProgressIndicator(minHeight: 2),

        // ক্লাসের সময়সূচী তালিকা
        Expanded(
          child: RefreshIndicator(
            onRefresh: _syncRoutines,
            child: classRoutines.isEmpty
                ? ListView(
                    padding: const EdgeInsets.all(32),
                    children: [
                      const Icon(Icons.calendar_today_outlined,
                          size: 48, color: Colors.grey),
                      const SizedBox(height: 14),
                      Text(
                        _selectedClass.isEmpty
                            ? 'শ্রেণি নির্বাচন করুন।'
                            : '$_selectedClass শ্রেণির জন্য এখনো কোনো ক্লাসের রুটিন যোগ করা হয়নি।\nঅ্যাডমিন প্যানেল থেকে ঘণ্টার কিতাব ও উস্তাদ নির্ধারণ করুন।',
                        textAlign: TextAlign.center,
                        style:
                            const TextStyle(color: Colors.grey, height: 1.4),
                      ),
                    ],
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(12),
                    itemCount: classRoutines.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (ctx, i) =>
                        _buildRoutineCard(classRoutines[i]),
                  ),
          ),
        ),
      ],
    );
  }

  /// ২. উস্তাদভিত্তিক সার্চ ট্যাব
  Widget _buildTeacherSearchTab() {
    final query = _teacherSearchController.text.trim().toLowerCase();
    final filtered = _routines.where((r) {
      if (query.isEmpty) return true;
      return r.teacherName.toLowerCase().contains(query) ||
          r.subjectName.toLowerCase().contains(query) ||
          r.className.toLowerCase().contains(query);
    }).toList();

    filtered.sort((a, b) {
      final c = a.className.compareTo(b.className);
      if (c != 0) return c;
      return a.sl.compareTo(b.sl);
    });

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
          child: TextField(
            controller: _teacherSearchController,
            decoration: InputDecoration(
              hintText: 'উস্তাদের নাম, কিতাব বা শ্রেণি লিখে খুঁজুন...',
              prefixIcon: const Icon(Icons.search, size: 20),
              suffixIcon: query.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear, size: 18),
                      onPressed: () {
                        _teacherSearchController.clear();
                        setState(() {});
                      },
                    )
                  : null,
              border: const OutlineInputBorder(),
              isDense: true,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            ),
            onChanged: (_) => setState(() {}),
          ),
        ),
        if (_loading && _routines.isNotEmpty)
          const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _syncRoutines,
            child: filtered.isEmpty
                ? ListView(
                    padding: const EdgeInsets.all(32),
                    children: [
                      const Icon(Icons.person_search_outlined,
                          size: 48, color: Colors.grey),
                      const SizedBox(height: 12),
                      Text(
                        query.isEmpty
                            ? 'সব উস্তাদের রুটিন দেখতে উপরে সার্চ করুন।'
                            : '"$query" — কোনো তথ্য পাওয়া যায়নি।',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.grey),
                      ),
                    ],
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(12),
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (ctx, i) => _buildRoutineCard(filtered[i]),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildRoutineCard(ClassRoutineItem item) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: Colors.teal.shade200),
      ),
      color: Colors.teal.withValues(alpha: 0.03),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ঘণ্টা ও সময় (12-hour AM/PM)
            Container(
              width: 92,
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
              decoration: BoxDecoration(
                color: Colors.teal.shade700,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                children: [
                  Text(
                    item.displayName,
                    style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: Colors.white),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${item.displayStartTime}\n${item.displayEndTime}',
                    style: const TextStyle(
                        fontSize: 10,
                        color: Colors.white70,
                        fontWeight: FontWeight.w600),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            // কিতাব ও উস্তাদ
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.subjectName,
                    style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: Colors.black87),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      const Icon(Icons.person_outline,
                          size: 16, color: Colors.teal),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          item.teacherName.isNotEmpty
                              ? item.teacherName
                              : 'উস্তাদ নির্ধারিত নয়',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: item.teacherName.isNotEmpty
                                ? Colors.black87
                                : Colors.grey,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 8,
                    children: [
                      Text(
                        '${item.className}${item.forikNo.isNotEmpty ? ' · ফরিক ${item.forikNo}' : ''}',
                        style: const TextStyle(
                            fontSize: 11.5, color: Colors.black54),
                      ),
                      if (item.roomNo.isNotEmpty)
                        Text('রুম: ${item.roomNo}',
                            style: const TextStyle(
                                fontSize: 11.5, color: Colors.teal)),
                      if (item.note.isNotEmpty)
                        Text('(${item.note})',
                            style: const TextStyle(
                                fontSize: 11.5, color: Colors.black45)),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
