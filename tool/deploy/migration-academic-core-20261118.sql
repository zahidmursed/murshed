-- ============================================================================
-- মাইগ্রেশন: একাডেমিক কোর (ডিভিশন → ক্লাস → সেকশন) + ছাত্র-স্টাটাস + পরীক্ষা-মাস্টার
-- তারিখ: ২০২৬-১১-১৮
-- DB: dakhila_camera (MariaDB 10.4 / MySQL 5.7+)
--
-- ⚠️ এই ফাইল **এখনো চালানো হয়নি**। আগে phpMyAdmin → Export দিয়ে পূর্ণ ব্যাকআপ
--    নিন, তারপর Import করুন। ক্রেডেনশিয়াল/লাইভ-রান আপনার সিদ্ধান্ত।
--
-- নিরাপত্তা-নীতি:
--   * সব টেবিল `CREATE TABLE IF NOT EXISTS`
--   * কলাম/ইনডেক্স `information_schema` গার্ডে — আগে থাকলে কিছুই হয় না
--   * কোনো পুরোনো টেবিল/কলাম/ডেটা মুছে না, rename করে না
--   * সিড `ON DUPLICATE KEY UPDATE` — দুইবার চালালেও ডুপ্লিকেট হয় না
--   * `is_active`/`is_current` পুনরায় চালালে জোর করে বদলায় না
--
-- সিদ্ধান্ত (২০২৬-১১-১৮):
--   * ডিভিশন: কিতাব, হিফজ, নাযেরা ও ক্বিরাআত, বোর্ড, বিশেষ জামাত
--   * চলমান সেশন: ২০২৬ (ছাত্রদের dakhila_year)
--   * পরীক্ষা: এই ধাপে শুধু মাস্টার (exams, exam_subjects) —
--     নম্বর/ফলাফল (exam_marks, exam_results) পরের ধাপে।
--
-- চালানোর পর যাচাই: `php tool/edu-core-check.php`
--
-- রিভিশন (২০২৬-১১-১৮): INSERT … SELECT-এর `ON DUPLICATE KEY UPDATE`-এ
--   টার্গেট টেবিলের নাম দিয়ে কলাম কোয়ালিফাই করা হয়েছে — `id = id` প্রভৃতি
--   MySQL/MariaDB ত্রুটি #1052 ("Column … in UPDATE is ambiguous") দিত, কারণ
--   SELECT-এর join-টেবিলেও একই কলাম ছিল।
-- ============================================================================

SET NAMES utf8mb4;

-- ---------------------------------------------------------------------------
-- ১. academic_sessions — শিক্ষাবর্ষ/সেশন
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS academic_sessions (
  id            INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  name          VARCHAR(64)  NOT NULL,
  academic_year INT          NOT NULL,
  starts_on     DATE         NULL,
  ends_on       DATE         NULL,
  is_current    TINYINT      NOT NULL DEFAULT 0,
  is_active     TINYINT      NOT NULL DEFAULT 1,
  note          VARCHAR(255) NULL,
  created_at    DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at    DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP
                ON UPDATE CURRENT_TIMESTAMP,
  UNIQUE KEY uq_session_name (name),
  KEY idx_session_current (is_current, is_active)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- চলমান সেশন সিড: শুধু প্রথমবার is_current=1; পরে ব্যবহারকারী বদলালে ছোঁয়া হয় না
INSERT INTO academic_sessions
  (name, academic_year, starts_on, ends_on, is_current, is_active, note)
VALUES
  ('২০২৬', 2026, '2026-01-01', '2026-12-31', 1, 1, 'চলমান শিক্ষাবর্ষ (২০২৬-১১-১৮ সিদ্ধান্ত)')
ON DUPLICATE KEY UPDATE name = VALUES(name);

-- ---------------------------------------------------------------------------
-- ২. divisions — বিভাগ (৫টি অনুমোদিত সিড)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS divisions (
  id         INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  name       VARCHAR(150) NOT NULL,
  name_en    VARCHAR(150) NULL,
  code       VARCHAR(32)  NULL,
  sort       INT          NOT NULL DEFAULT 0,
  is_active  TINYINT      NOT NULL DEFAULT 1,
  created_at DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP
             ON UPDATE CURRENT_TIMESTAMP,
  UNIQUE KEY uq_div_name (name),
  UNIQUE KEY uq_div_code (code)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

INSERT INTO divisions (name, name_en, code, sort) VALUES
  ('কিতাব বিভাগ',              'Kitab',            'KITAB', 10),
  ('হিফজ বিভাগ',               'Hifz',             'HIFZ',  20),
  ('নাযেরা ও ক্বিরাআত বিভাগ',  'Nazira & Qiraat',  'NAZIRA',30),
  ('বোর্ড বিভাগ',              'Board',            'BOARD', 40),
  ('বিশেষ জামাত',              'Special Jamaat',   'SPECIAL',50)
ON DUPLICATE KEY UPDATE name = VALUES(name);

-- ---------------------------------------------------------------------------
-- ৩. classes — ক্লাস (students.class_name থেকে, ক্রম class_level থেকে)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS classes (
  id           INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  division_id  INT UNSIGNED NOT NULL,
  name         VARCHAR(150) NOT NULL,
  display_name VARCHAR(150) NULL,
  level        INT          NULL,
  sort         INT          NOT NULL DEFAULT 0,
  is_active    TINYINT      NOT NULL DEFAULT 1,
  created_at   DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at   DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP
               ON UPDATE CURRENT_TIMESTAMP,
  UNIQUE KEY uq_class_name (name),
  KEY idx_class_div (division_id, sort),
  KEY idx_class_level (level),
  CONSTRAINT fk_class_div FOREIGN KEY (division_id) REFERENCES divisions(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ক্লাস → বিভাগ ম্যাপিং (২৪টি বর্তমান ক্লাস; নতুন ক্লাস পরে অ্যাডমিন প্যানেল থেকে)
CREATE TEMPORARY TABLE IF NOT EXISTS tmp_edu_class_division (
  class_name    VARCHAR(150) NOT NULL PRIMARY KEY,
  division_name VARCHAR(150) NOT NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

INSERT INTO tmp_edu_class_division (class_name, division_name) VALUES
  ('আদব',                        'কিতাব বিভাগ'),
  ('ইফতা',                       'কিতাব বিভাগ'),
  ('ইয়াযদাহুম',                  'কিতাব বিভাগ'),
  ('উলূমুল হাদীস ১ম বর্ষ',       'কিতাব বিভাগ'),
  ('উলূমুল হাদীস ২য় বর্ষ',       'কিতাব বিভাগ'),
  ('কাফিয়া',                    'কিতাব বিভাগ'),
  ('জালালাইন',                   'কিতাব বিভাগ'),
  ('তাইসীর',                     'কিতাব বিভাগ'),
  ('তাকমিল',                     'কিতাব বিভাগ'),
  ('নাহবেমীর',                   'কিতাব বিভাগ'),
  ('মিযান',                      'কিতাব বিভাগ'),
  ('মিশকাত',                     'কিতাব বিভাগ'),
  ('শরহেজামী',                   'কিতাব বিভাগ'),
  ('শরহেবেকায়া',                'কিতাব বিভাগ'),
  ('হিদায়াতুন্নাহু',             'কিতাব বিভাগ'),
  ('হিফয খতমী',                 'হিফজ বিভাগ'),
  ('হিফয সবকী',                  'হিফজ বিভাগ'),
  ('নাযেরা',                     'নাযেরা ও ক্বিরাআত বিভাগ'),
  ('উচ্চতর ক্বিরাআত ও তাজভীদ',   'নাযেরা ও ক্বিরাআত বিভাগ'),
  ('বোর্ড',                      'বোর্ড বিভাগ'),
  ('বোর্ড বিশেষ',                'বোর্ড বিভাগ'),
  ('বোর্ড- জানুয়ারী',            'বোর্ড বিভাগ'),
  ('বোর্ড- প্রথম',               'বোর্ড বিভাগ'),
  ('বিশেষ জামাত',                'বিশেষ জামাত')
ON DUPLICATE KEY UPDATE division_name = VALUES(division_name);

INSERT INTO classes (division_id, name, display_name, level, sort)
SELECT d.id,
       s.class_name,
       s.class_name,
       MIN(CAST(NULLIF(s.class_level, '') AS UNSIGNED)),
       COALESCE(MIN(CAST(NULLIF(s.class_level, '') AS UNSIGNED)), 999)
FROM students s
JOIN tmp_edu_class_division m ON m.class_name = s.class_name
JOIN divisions d ON d.name = m.division_name
WHERE s.class_name IS NOT NULL AND s.class_name <> ''
GROUP BY d.id, s.class_name
ON DUPLICATE KEY UPDATE classes.name = classes.name;

-- ---------------------------------------------------------------------------
-- ৪. sections — সেকশন (বর্তমান forik_no-এর হুবহু মান)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS sections (
  id         INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  class_id   INT UNSIGNED NOT NULL,
  name       VARCHAR(64)  NOT NULL,
  name_en    VARCHAR(64)  NULL,
  capacity   INT          NULL,
  sort       INT          NOT NULL DEFAULT 0,
  is_active  TINYINT      NOT NULL DEFAULT 1,
  created_at DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP
             ON UPDATE CURRENT_TIMESTAMP,
  UNIQUE KEY uq_section (class_id, name),
  KEY idx_section_class (class_id, sort),
  CONSTRAINT fk_section_class FOREIGN KEY (class_id) REFERENCES classes(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

INSERT INTO sections (class_id, name, sort)
SELECT c.id,
       t.forik_no,
       CAST(t.forik_no AS UNSIGNED)
FROM (
  SELECT DISTINCT class_name, forik_no
  FROM students
  WHERE class_name <> '' AND forik_no IS NOT NULL AND forik_no <> ''
) t
JOIN classes c ON c.name = t.class_name
ON DUPLICATE KEY UPDATE sections.name = sections.name;

-- ---------------------------------------------------------------------------
-- ৫. students — status + বর্তমান class/section পয়েন্টার (nullable, additive)
-- ---------------------------------------------------------------------------
SET @add := IF((SELECT COUNT(*) FROM information_schema.COLUMNS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'students'
                   AND COLUMN_NAME = 'status') = 0,
  "ALTER TABLE students
     ADD COLUMN status ENUM('active','inactive','left','graduated','transferred','suspended')
       NOT NULL DEFAULT 'active' AFTER deleted_at",
  'DO 0');
PREPARE st FROM @add; EXECUTE st; DEALLOCATE PREPARE st;

SET @add := IF((SELECT COUNT(*) FROM information_schema.COLUMNS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'students'
                   AND COLUMN_NAME = 'status_date') = 0,
  "ALTER TABLE students ADD COLUMN status_date DATE NULL AFTER status",
  'DO 0');
PREPARE st FROM @add; EXECUTE st; DEALLOCATE PREPARE st;

SET @add := IF((SELECT COUNT(*) FROM information_schema.COLUMNS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'students'
                   AND COLUMN_NAME = 'status_note') = 0,
  "ALTER TABLE students ADD COLUMN status_note VARCHAR(255) NULL AFTER status_date",
  'DO 0');
PREPARE st FROM @add; EXECUTE st; DEALLOCATE PREPARE st;

SET @add := IF((SELECT COUNT(*) FROM information_schema.COLUMNS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'students'
                   AND COLUMN_NAME = 'division_id') = 0,
  "ALTER TABLE students ADD COLUMN division_id INT UNSIGNED NULL AFTER status_note",
  'DO 0');
PREPARE st FROM @add; EXECUTE st; DEALLOCATE PREPARE st;

SET @add := IF((SELECT COUNT(*) FROM information_schema.COLUMNS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'students'
                   AND COLUMN_NAME = 'class_id') = 0,
  "ALTER TABLE students ADD COLUMN class_id INT UNSIGNED NULL AFTER division_id",
  'DO 0');
PREPARE st FROM @add; EXECUTE st; DEALLOCATE PREPARE st;

SET @add := IF((SELECT COUNT(*) FROM information_schema.COLUMNS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'students'
                   AND COLUMN_NAME = 'section_id') = 0,
  "ALTER TABLE students ADD COLUMN section_id INT UNSIGNED NULL AFTER class_id",
  'DO 0');
PREPARE st FROM @add; EXECUTE st; DEALLOCATE PREPARE st;

SET @idx := IF((SELECT COUNT(*) FROM information_schema.STATISTICS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'students'
                   AND INDEX_NAME = 'idx_students_status') = 0,
  'ALTER TABLE students ADD KEY idx_students_status (status)',
  'DO 0');
PREPARE st FROM @idx; EXECUTE st; DEALLOCATE PREPARE st;

SET @idx := IF((SELECT COUNT(*) FROM information_schema.STATISTICS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'students'
                   AND INDEX_NAME = 'idx_students_class_id') = 0,
  'ALTER TABLE students ADD KEY idx_students_class_id (class_id, section_id)',
  'DO 0');
PREPARE st FROM @idx; EXECUTE st; DEALLOCATE PREPARE st;

-- ব্যাকফিল: class_id/division_id শুধু যেখানে এখনো বসেনি (পরে হাতে বদলালে ছোঁবে না)
UPDATE students s
JOIN classes c ON c.name = s.class_name
SET s.class_id = c.id,
    s.division_id = c.division_id
WHERE s.class_name IS NOT NULL AND s.class_name <> ''
  AND s.class_id IS NULL;

-- section_id: কেবল যেখানে মিল আছে; সেকশনহীন ক্লাসে NULL-ই থাকবে
UPDATE students s
JOIN classes c ON c.name = s.class_name
JOIN sections sec ON sec.class_id = c.id AND sec.name = s.forik_no
SET s.section_id = sec.id
WHERE s.class_name <> '' AND s.section_id IS NULL;

-- ---------------------------------------------------------------------------
-- ৬. student_enrollments — সেশনভিত্তিক শ্রেণি-ইতিহাস
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS student_enrollments (
  id         BIGINT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  dakhila    VARCHAR(64) NOT NULL,
  session_id INT UNSIGNED NOT NULL,
  class_id   INT UNSIGNED NOT NULL,
  section_id INT UNSIGNED NULL,
  roll_no    VARCHAR(32) NULL,
  status     ENUM('enrolled','promoted','repeated','left','graduated','transferred')
             NOT NULL DEFAULT 'enrolled',
  started_on DATE NULL,
  ended_on   DATE NULL,
  note       VARCHAR(255) NULL,
  created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP
             ON UPDATE CURRENT_TIMESTAMP,
  UNIQUE KEY uq_enroll (dakhila, session_id),
  KEY idx_enroll_class (session_id, class_id, section_id),
  CONSTRAINT fk_enroll_student FOREIGN KEY (dakhila)
    REFERENCES students(dakhila) ON DELETE CASCADE,
  CONSTRAINT fk_enroll_session FOREIGN KEY (session_id)
    REFERENCES academic_sessions(id),
  CONSTRAINT fk_enroll_class FOREIGN KEY (class_id)
    REFERENCES classes(id),
  CONSTRAINT fk_enroll_section FOREIGN KEY (section_id)
    REFERENCES sections(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- চলমান সেশনে বর্তমান শ্রেণি-বিন্যাসের এনরোলমেন্ট (inactive ছাত্রও থাকবে;
-- deleted_at (সিঙ্ক-টুম্বস্টোন) বাদ)
-- সেশন উল্লেখ ইচ্ছাকৃতভাবে নাম দিয়ে ('২০২৬'), is_current দিয়ে নয়:
--   পরে কেউ ২০২৭ চলমান করলে মাইগ্রেশন ২য়বার চালালে সবাই যেন ২০২৭-এ ঢুকে না যায়।
-- enrollment.status ছাত্রের status থেকে নেওয়া হয় (এখন সবাই active → সবাই 'enrolled')
INSERT INTO student_enrollments
  (dakhila, session_id, class_id, section_id, status, started_on)
SELECT s.dakhila, ses.id, s.class_id, s.section_id,
       CASE s.status
         WHEN 'left'        THEN 'left'
         WHEN 'graduated'   THEN 'graduated'
         WHEN 'transferred' THEN 'transferred'
         ELSE 'enrolled'          -- active, inactive, suspended
       END,
       ses.starts_on
FROM students s
JOIN academic_sessions ses ON ses.name = '২০২৬'
WHERE s.class_id IS NOT NULL
  AND s.deleted_at IS NULL
ON DUPLICATE KEY UPDATE student_enrollments.id = student_enrollments.id;

-- ---------------------------------------------------------------------------
-- ৭. subjects + class_subjects — সাবজেক্ট মাস্টার (টেবিল তৈরি, সিড পরে)
--    রুটিনের subject_name snapshot অপরিবর্তিত থাকবে; subject_id পরে যোগ হবে।
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS subjects (
  id         INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  name       VARCHAR(150) NOT NULL,
  name_en    VARCHAR(150) NULL,
  code       VARCHAR(32)  NULL,
  kind       ENUM('kitab','general','activity') NOT NULL DEFAULT 'kitab',
  sort       INT          NOT NULL DEFAULT 0,
  is_active  TINYINT      NOT NULL DEFAULT 1,
  created_at DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP
             ON UPDATE CURRENT_TIMESTAMP,
  UNIQUE KEY uq_subject_name (name)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS class_subjects (
  id          INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  class_id    INT UNSIGNED NOT NULL,
  subject_id  INT UNSIGNED NOT NULL,
  is_optional TINYINT      NOT NULL DEFAULT 0,
  full_marks  DECIMAL(6,2) NULL,
  pass_marks  DECIMAL(6,2) NULL,
  sort        INT          NOT NULL DEFAULT 0,
  created_at  DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at  DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP
              ON UPDATE CURRENT_TIMESTAMP,
  UNIQUE KEY uq_class_subject (class_id, subject_id),
  CONSTRAINT fk_cs_class   FOREIGN KEY (class_id)   REFERENCES classes(id),
  CONSTRAINT fk_cs_subject FOREIGN KEY (subject_id) REFERENCES subjects(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ---------------------------------------------------------------------------
-- ৮. পরীক্ষা-মাস্টার (শুধু exams + exam_subjects)
--    exam_marks / exam_results = পরের ধাপ (সিদ্ধান্ত ২০২৬-১১-১৮)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS exams (
  id                INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  session_id        INT UNSIGNED NOT NULL,
  name              VARCHAR(190) NOT NULL,
  type              ENUM('monthly','half_yearly_1','half_yearly_2','annual','board','model','other')
                    NOT NULL DEFAULT 'other',
  starts_on         DATE NULL,
  ends_on           DATE NULL,
  status            ENUM('draft','active','marks_entry','published','closed')
                    NOT NULL DEFAULT 'draft',
  legacy_avg_column ENUM('avg_num_month','avg_num_1st','avg_num_2nd','avg_num_final') NULL,
  note              VARCHAR(255) NULL,
  created_by        CHAR(36) NULL,
  created_at        DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at        DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP
                    ON UPDATE CURRENT_TIMESTAMP,
  UNIQUE KEY uq_exam (session_id, name),
  KEY idx_exam_status (status, starts_on),
  CONSTRAINT fk_exam_session FOREIGN KEY (session_id)
    REFERENCES academic_sessions(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS exam_subjects (
  id          BIGINT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  exam_id     INT UNSIGNED NOT NULL,
  class_id    INT UNSIGNED NOT NULL,
  subject_id  INT UNSIGNED NOT NULL,
  exam_date   DATE NULL,
  start_time  VARCHAR(10) NULL,
  full_marks  DECIMAL(6,2) NOT NULL DEFAULT 100,
  pass_marks  DECIMAL(6,2) NOT NULL DEFAULT 33,
  is_optional TINYINT NOT NULL DEFAULT 0,
  sort        INT NOT NULL DEFAULT 0,
  UNIQUE KEY uq_exam_class_subject (exam_id, class_id, subject_id),
  KEY idx_es_class (class_id, exam_id),
  CONSTRAINT fk_es_exam FOREIGN KEY (exam_id)
    REFERENCES exams(id) ON DELETE CASCADE,
  CONSTRAINT fk_es_class FOREIGN KEY (class_id)
    REFERENCES classes(id),
  CONSTRAINT fk_es_subject FOREIGN KEY (subject_id)
    REFERENCES subjects(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ---------------------------------------------------------------------------
-- ৯. অস্থায়ী ম্যাপিং পরিষ্কার
-- ---------------------------------------------------------------------------
DROP TEMPORARY TABLE IF EXISTS tmp_edu_class_division;

-- ============================================================================
-- চালানোর পর প্রত্যাশিত (লোকাল ডেটা অনুযায়ী):
--   divisions               = 5
--   classes                 = 24
--   sections                = 117
--   academic_sessions       = 1 (২০২৬, is_current=1)
--   student_enrollments     = 4237 (class_id আছে এমন সক্রিয় ছাত্র)
--   students.status فعال    = 4238
--   students.class_id NULL  = 1 (ফাঁকা ক্লাসের ছাত্র, dakhila=1000)
--
-- যাচাই:
--   php tool/edu-core-check.php
-- ============================================================================
