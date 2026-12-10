"""
tool/import_routine_excel.py
===========================
assets/class_Rutine.xlsx ফাইলটি সরাসরি অ্যানালাইজ করে এবং class_routine_time ও class_routines টেবিলে সিঙ্ক করে।
ব্যবহার: python tool/import_routine_excel.py
"""
import openpyxl
import json
import subprocess
import os
import sys

EXCEL_PATH = os.path.join(os.path.dirname(__file__), '..', 'assets', 'class_Rutine.xlsx')

if not os.path.exists(EXCEL_PATH):
    print(f"Error: {EXCEL_PATH} not found!")
    sys.exit(1)

wb = openpyxl.load_workbook(EXCEL_PATH, data_only=True)
sheet = wb['Sheet1']
rows = list(sheet.iter_rows(values_only=True))[1:]

period_map = {
    1: 10,   # ১ম ঘণ্টা
    2: 11,   # ২য় ঘণ্টা
    3: 12,   # ৩য় ঘণ্টা
    4: 13,   # ৪র্থ ঘণ্টা
    5: 14,   # ৫ম ঘণ্টা
    6: 15,   # ৬ষ্ঠ ঘণ্টা
    7: 21,   # ৬ষ্ঠ ঘণ্টা ও ৭ম ঘণ্টা
    8: 16,   # ৭ম ঘণ্টা
    9: 17,   # ৮ম ঘণ্টা
    10: 18,  # ৯ম ঘণ্টা
    11: 19,  # ১০ম ঘণ্টা (রাত)
    12: 20,  # ১১তম ঘণ্টা
    21: 22,  # ১ বাদ মাগরিব
    22: 23,  # ২ বাদ এশা
    23: 24,  # ৩ বাদ ফজর
    24: 25,  # ৪ বাদ ফজর
    25: 26,  # ৫ বাদ যোহর
    38: 27,  # বাদ মাগরিব
    39: 28,  # বাদ ফজর
    40: 29,  # বেলা
    41: 30,  # বাদ যোহর
    42: 31,  # বিকাল
}

slots = []
for r in rows:
    if not any(r): continue
    sl, cls, grp, sl_time, cls_time, subj, teach = r[:7]
    if cls is None: continue
    
    forik = str(grp).strip() if grp is not None else ''
    pid = period_map.get(sl_time)
    if pid is None:
        continue
    
    tname = ' '.join(teach.split()) if teach else ''
    
    slots.append({
        "class_name": cls.strip(),
        "forik_no": forik,
        "period_id": pid,
        "subject_name": subj.strip() if subj else '',
        "teacher_name": tname,
    })

print(f"Parsed {len(slots)} valid slots from {EXCEL_PATH}")

# Call PHP importer
php_script = os.path.join(os.path.dirname(__file__), 'import_routine_json_to_db.php')
json_file = os.path.join(os.path.dirname(__file__), 'routine_excel_data.json')

with open(json_file, 'w', encoding='utf-8') as f:
    json.dump({"slots": slots}, f, ensure_ascii=False, indent=2)

subprocess.run(['php', php_script], check=True)
print("Sync completed successfully.")
