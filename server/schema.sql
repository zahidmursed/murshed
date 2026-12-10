-- ============================================================================
-- Dakhila Camera — সার্ভার স্কিমা (MySQL / MariaDB — XAMPP/phpMyAdmin-এর জন্য)
-- তারিখ: 2026-11-18 (নতুন) • আগের: 2026-09-19 • ভিত্তি: SQLite v30
--
-- **এই ফাইলটিই ক্যানোনিক্যাল** — রুটের `schema.sql` বাতিল (DEPRECATED)।
--
-- ২০২৬-১১-১৮ (ফেজ ০) সংযোজন:
--   * লাইভ DB-র অনুপস্থিত ১০টি টেবিল (announcements, feedbacks, class_routines,
--     class_routine_time, routine_periods, student_audit, app_settings,
--     admin_saved_views, daily_stats, call_hides) — SHOW CREATE TABLE থেকে হুবহু
--   * একাডেমিক কোর ৯ টেবিল (সেশন/ডিভিশন/ক্লাস/সেকশন/সাবজেক্ট/পরীক্ষা-মাস্টার/
--     এনরোলমেন্ট) + সেশন ২০২৬ ও ৫ বিভাগের idempotent সিড
--   * students-এ status/status_date/status_note + division_id/class_id/section_id
--     এবং idx_dash_* ও স্ট্যাটাস/ক্লাস-আইডি ইনডেক্স (মোট ৪৯ টেবিল)
-- পুরোনো ইনস্টলে নতুন কলাম/টেবিল লাগলে `tool/deploy/migration-academic-core-20261118.sql`
-- চালান — সেটি idempotent এবং এই ফাইল দ্বিতীয়বার চালালেও কিছু ভাঙে না।
--
-- চালানো: phpMyAdmin → "Import" → এই ফাইল সিলেক্ট → Go  (DB সিলেক্ট করার দরকার নেই)
--   অথবা SQL ট্যাবে পুরো কনটেন্ট পেস্ট → Go
--   অথবা কমান্ড-লাইন: mysql -u root < server/schema.sql
-- এই ফাইলটি **পুনরায় চালানো নিরাপদ** (idempotent) — টেবিল/ইনডেক্স সব
-- CREATE TABLE IF NOT EXISTS-এর ভেতরে, তাই দ্বিতীয়বার চালালেও কিছু ভাঙে না।
-- যাচাই করা প্ল্যাটফর্ম: MariaDB 10.4 (XAMPP-এর ডিফল্ট) — MySQL 5.7+/8-ও চলবে।
--
-- নিরাপত্তা:
--   * শিক্ষক-লগইন = ইমেইল + bcrypt পাসওয়ার্ড → সেশন-টোকেন (auth_tokens)
--   * API ছাড়া কেউ টেবিলে ঢুকতে পারবে না — DB-ইউজার dakhila_app-এর পাসওয়ার্ড
--     কেবল api/config.php-তে (ওয়েবরুটের বাইরে রাখা ভালো)
-- ============================================================================

CREATE DATABASE IF NOT EXISTS dakhila_camera
  CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
USE dakhila_camera;

-- ---------------------------------------------------------------------------
-- ০. ইউজার (শিক্ষক/admin) ও টোকেন
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS users (
  id            CHAR(36)     NOT NULL PRIMARY KEY,   -- UUID টেক্সট
  email         VARCHAR(190) NOT NULL UNIQUE,
  username      VARCHAR(64)  NULL UNIQUE,
  full_name     VARCHAR(190) NOT NULL,
  role          ENUM('teacher','admin') NOT NULL DEFAULT 'teacher',
  is_suspended  TINYINT(1)   NOT NULL DEFAULT 0,     -- admin/users.php: 1 = লগইন বন্ধ
  last_login_at DATETIME     NULL,                   -- সফল লগইনের সময়
  last_login_ip VARCHAR(45)  NULL,
  must_change_password TINYINT(1) NOT NULL DEFAULT 0, -- অস্থায়ী পাসওয়ার্ড → বদলাতে হবে
  suspend_reason VARCHAR(255) NULL,
  suspended_at  DATETIME     NULL,
  suspended_by  CHAR(36)     NULL,
  archived_at   DATETIME     NULL,                   -- "মুছুন" = আর্কাইভ (attribution থাকে)
  password_hash VARCHAR(255) NOT NULL,               -- PHP password_hash() (bcrypt)
  -- P0: প্লেইন-কপি কলাম আর নেই; লগইন শুধু হ্যাশ দিয়ে যাচাই হয়।
  created_at    DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY idx_users_archived (archived_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- পুরোনো DB-তে is_suspended না থাকলে যোগ (লাইভে আছে; নতুন DB-র জন্য নয়)
SET @add := IF((SELECT COUNT(*) FROM information_schema.COLUMNS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'users'
                   AND COLUMN_NAME = 'is_suspended') = 0,
               'ALTER TABLE users ADD COLUMN is_suspended TINYINT(1) NOT NULL DEFAULT 0 AFTER role',
               'DO 0');
PREPARE mig FROM @add; EXECUTE mig; DEALLOCATE PREPARE mig;

-- ইউজার-প্রোফাইল (২০২৬-১১-১৮): পুরোনো DB-তে না থাকলে যোগ — ইডেমপোটেন্ট
SET @add := IF((SELECT COUNT(*) FROM information_schema.COLUMNS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'users'
                   AND COLUMN_NAME = 'last_login_at') = 0,
               'ALTER TABLE users ADD COLUMN last_login_at DATETIME NULL AFTER is_suspended',
               'DO 0');
PREPARE mig FROM @add; EXECUTE mig; DEALLOCATE PREPARE mig;

SET @add := IF((SELECT COUNT(*) FROM information_schema.COLUMNS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'users'
                   AND COLUMN_NAME = 'last_login_ip') = 0,
               'ALTER TABLE users ADD COLUMN last_login_ip VARCHAR(45) NULL AFTER last_login_at',
               'DO 0');
PREPARE mig FROM @add; EXECUTE mig; DEALLOCATE PREPARE mig;

SET @add := IF((SELECT COUNT(*) FROM information_schema.COLUMNS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'users'
                   AND COLUMN_NAME = 'must_change_password') = 0,
               'ALTER TABLE users ADD COLUMN must_change_password TINYINT(1) NOT NULL DEFAULT 0 AFTER last_login_ip',
               'DO 0');
PREPARE mig FROM @add; EXECUTE mig; DEALLOCATE PREPARE mig;

SET @add := IF((SELECT COUNT(*) FROM information_schema.COLUMNS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'users'
                   AND COLUMN_NAME = 'suspend_reason') = 0,
               'ALTER TABLE users ADD COLUMN suspend_reason VARCHAR(255) NULL AFTER must_change_password',
               'DO 0');
PREPARE mig FROM @add; EXECUTE mig; DEALLOCATE PREPARE mig;

SET @add := IF((SELECT COUNT(*) FROM information_schema.COLUMNS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'users'
                   AND COLUMN_NAME = 'suspended_at') = 0,
               'ALTER TABLE users ADD COLUMN suspended_at DATETIME NULL AFTER suspend_reason',
               'DO 0');
PREPARE mig FROM @add; EXECUTE mig; DEALLOCATE PREPARE mig;

SET @add := IF((SELECT COUNT(*) FROM information_schema.COLUMNS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'users'
                   AND COLUMN_NAME = 'suspended_by') = 0,
               'ALTER TABLE users ADD COLUMN suspended_by CHAR(36) NULL AFTER suspended_at',
               'DO 0');
PREPARE mig FROM @add; EXECUTE mig; DEALLOCATE PREPARE mig;

SET @add := IF((SELECT COUNT(*) FROM information_schema.COLUMNS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'users'
                   AND COLUMN_NAME = 'archived_at') = 0,
               'ALTER TABLE users ADD COLUMN archived_at DATETIME NULL AFTER suspended_by',
               'DO 0');
PREPARE mig FROM @add; EXECUTE mig; DEALLOCATE PREPARE mig;

SET @idx := IF((SELECT COUNT(*) FROM information_schema.STATISTICS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'users'
                   AND INDEX_NAME = 'idx_users_archived') = 0,
               'ALTER TABLE users ADD KEY idx_users_archived (archived_at)',
               'DO 0');
PREPARE mig FROM @idx; EXECUTE mig; DEALLOCATE PREPARE mig;

CREATE TABLE IF NOT EXISTS registration_requests (
  id            CHAR(36) NOT NULL PRIMARY KEY,
  email         VARCHAR(190) NOT NULL,
  username      VARCHAR(64) NOT NULL,
  full_name     VARCHAR(190) NOT NULL,
  password_hash VARCHAR(255) NOT NULL,
  request_ip    VARCHAR(45) NOT NULL DEFAULT '',
  created_at    DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY idx_registration_created (created_at),
  UNIQUE KEY uq_registration_email (email),
  UNIQUE KEY uq_registration_username (username),
  KEY idx_registration_ip_created (request_ip, created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS registration_attempts (
  id         BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
  request_ip VARCHAR(45) NOT NULL,
  created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY idx_reg_attempt_ip (request_ip, created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

SET @add := IF((SELECT COUNT(*) FROM information_schema.COLUMNS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'users'
                   AND COLUMN_NAME = 'username') = 0,
               'ALTER TABLE users ADD COLUMN username VARCHAR(64) NULL UNIQUE AFTER email',
               'DO 0');
PREPARE mig FROM @add; EXECUTE mig; DEALLOCATE PREPARE mig;

CREATE TABLE IF NOT EXISTS auth_tokens (
  token      CHAR(64)  NOT NULL PRIMARY KEY,         -- PHP bin2hex(random_bytes(32))
  user_id    CHAR(36)  NOT NULL,
  device_id  VARCHAR(190) NOT NULL DEFAULT '',
  created_at DATETIME  NOT NULL DEFAULT CURRENT_TIMESTAMP,
  expires_at DATETIME  NOT NULL,
  CONSTRAINT fk_token_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ---------------------------------------------------------------------------
-- ১. students — লোকাল SQLite-এর হুবহু প্রতিচ্ছবি (dakhila = স্থায়ী পরিচয়)
--    একই দাখিলা ভিন্ন বছর = একই ব্যক্তি; বছর মাত্র তথ্য-কলাম
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS students (
  dakhila              VARCHAR(64)  NOT NULL PRIMARY KEY,
  stu_name             VARCHAR(190) NULL,
  class_name           VARCHAR(190) NULL,
  forik_no             VARCHAR(32)  NULL,
  father_name          VARCHAR(190) NULL,
  guardian_mobile      VARCHAR(32)  NULL,
  dakhila_year         VARCHAR(16)  NULL,
  class_level          VARCHAR(64)  NULL,
  marhala              VARCHAR(190) NULL,
  exam_year            VARCHAR(16)  NULL,
  mother_name          VARCHAR(190) NULL,
  birth_date           VARCHAR(32)  NULL,
  birth_certificate_no VARCHAR(64)  NULL,
  stu_name_en          VARCHAR(190) NULL,
  stu_name_ar          VARCHAR(190) NULL,
  father_name_en       VARCHAR(190) NULL,
  father_name_ar       VARCHAR(190) NULL,
  mother_name_en       VARCHAR(190) NULL,
  mother_name_ar       VARCHAR(190) NULL,
  is_edited            TINYINT      NOT NULL DEFAULT 0,
  avg_num_month        VARCHAR(32)  NULL,
  avg_num_1st          VARCHAR(32)  NULL,
  avg_num_2nd          VARCHAR(32)  NULL,
  avg_num_final        VARCHAR(32)  NULL,
  address_vill         VARCHAR(190) NULL,
  address_po           VARCHAR(190) NULL,
  address_ps           VARCHAR(190) NULL,
  address_dist         VARCHAR(190) NULL,
  is_captured          TINYINT      NOT NULL DEFAULT 0,
  total_docs           INT          NOT NULL DEFAULT 0,
  updated_at           DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP
                     ON UPDATE CURRENT_TIMESTAMP,
  deleted_at           DATETIME     NULL,
  -- ফেজ ১ (status) + ফেজ ২ (current class/section pointer) — additive
  status               ENUM('active','inactive','left','graduated','transferred','suspended')
                       NOT NULL DEFAULT 'active',
  status_date          DATE         NULL,
  status_note          VARCHAR(255) NULL,
  division_id          INT UNSIGNED NULL,
  class_id             INT UNSIGNED NULL,
  section_id           INT UNSIGNED NULL,
  KEY idx_students_class (class_name),
  KEY idx_students_forik (class_name, forik_no),
  KEY idx_students_year  (dakhila_year),
  KEY idx_students_status     (status),
  KEY idx_students_class_id   (class_id, section_id),
  KEY idx_dash_class    (deleted_at, class_name, class_level),
  KEY idx_dash_captured (deleted_at, is_captured),
  KEY idx_dash_level    (deleted_at, class_level)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ---------------------------------------------------------------------------
-- ২. documents — PHOTO/BIRTH/FORM স্লট (লোকাল UNIQUE(dakhila,doc_type) মতো)
--    ছবি-ফাইল সার্ভারের uploads/ ফোল্ডারে; DB-তে শুধু পথ
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS documents (
  id            BIGINT       NOT NULL AUTO_INCREMENT PRIMARY KEY,
  dakhila       VARCHAR(64)  NOT NULL,
  doc_type      ENUM('PHOTO','BIRTH','FORM') NOT NULL,
  storage_path  VARCHAR(255) NOT NULL,               -- uploads/docs/554/BIRTH.jpg
  mime_type     VARCHAR(64)  NOT NULL DEFAULT 'image/jpeg',
  file_size     BIGINT       NULL,
  file_sha256   CHAR(64)     NULL,                  -- ডুপ্লিকেট-আপলোড এড়াতে
  captured_by   CHAR(36)     NULL,
  captured_at   DATETIME     NULL,
  is_verified   TINYINT      NOT NULL DEFAULT 0,    -- admin approve
  verified_by   CHAR(36)     NULL,
  updated_at    DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP
              ON UPDATE CURRENT_TIMESTAMP,
  deleted_at    DATETIME     NULL,
  UNIQUE KEY uq_doc (dakhila, doc_type),             -- push_doc-এর ON DUPLICATE KEY-র ভিত্তি
  KEY idx_doc_captured (captured_by),
  KEY idx_doc_verified (dakhila, is_verified),
  KEY idx_dash_docs (deleted_at, doc_type, captured_at), -- ড্যাশবোর্ড: টাইপ-ভিত্তিক কাউন্ট
  CONSTRAINT fk_doc_student FOREIGN KEY (dakhila) REFERENCES students(dakhila)
    ON DELETE CASCADE,
  CONSTRAINT fk_doc_captor FOREIGN KEY (captured_by) REFERENCES users(id) ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ---------------------------------------------------------------------------
-- ৩. case_notes — কেস নোট (সংবেদনশীল)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS case_notes (
  id         BIGINT       NOT NULL AUTO_INCREMENT PRIMARY KEY,
  dakhila    VARCHAR(64)  NOT NULL,
  note_date  VARCHAR(32)  NOT NULL,
  category   VARCHAR(64)  NULL,
  title      VARCHAR(190) NULL,
  details    TEXT         NOT NULL,
  created_by CHAR(36)     NULL,
  created_at DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP
           ON UPDATE CURRENT_TIMESTAMP,
  deleted_at DATETIME     NULL,
  KEY idx_notes_dakhila (dakhila),
  CONSTRAINT fk_note_student FOREIGN KEY (dakhila) REFERENCES students(dakhila)
    ON DELETE CASCADE,
  CONSTRAINT fk_note_user FOREIGN KEY (created_by) REFERENCES users(id) ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ---------------------------------------------------------------------------
-- ৪. sync_log — প্রতি ডিভাইস-সিঙ্কের হিসাব
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS sync_log (
  id            BIGINT      NOT NULL AUTO_INCREMENT PRIMARY KEY,
  user_id       CHAR(36)    NULL,
  device_id     VARCHAR(190) NOT NULL,
  students_rev  INT         NOT NULL DEFAULT 0,
  documents_rev INT         NOT NULL DEFAULT 0,
  failures      INT         NOT NULL DEFAULT 0,
  synced_at     DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY idx_sync_time (synced_at),
  CONSTRAINT fk_sync_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ---------------------------------------------------------------------------
-- ৫. teachers — শিক্ষক-তালিকা ও তাঁদের ছবি (অ্যাপ থেকে sync, 2026-09-26)
--    * কী = (class_name, forik) — অ্যাপের `teachers` টেবিলের natural key-ই
--      (forik খালি = পুরো ক্লাসের শিক্ষক)।
--    * ছবি `uploads/teachers/<ক্লাস>/<ফরিক>/photo.jpg`-এ, DB-তে শুধু পথ।
--    * `photo_sha256` — একই ছবি বারবার আপলোড না হয় (push_doc-এর মতো dedup)
--      ও অ্যাপের ডাউনলোড-যাচাইয়ের হিসাব।
--    * টেবিলটি ফোনের বান্ডল এক্সেল-সিড থেকে তৈরি হয় (push/pull দিয়ে)।
--    * class_name 150 রাখা হয়েছে যাতে utf8mb4-তে কম্পোজিট কী 767 বাইটের
--      পুরনো InnoDB সীমার মধ্যে থাকে (MariaDB 10.4/XAMPP নিরাপদ)।
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS teachers (
  class_name   VARCHAR(150) NOT NULL,
  forik        VARCHAR(32)  NOT NULL DEFAULT '',
  name_bn      VARCHAR(190) NULL,
  name_en      VARCHAR(190) NULL,
  mobile       VARCHAR(32)  NULL,
  uid          INT          NULL,          -- প্রাতিষ্ঠানিক UID (১–৫০০)
  department   VARCHAR(190) NULL,          -- বিভাগ (কিতাব বিভাগ, হিফজ বিভাগ…)
  designation  VARCHAR(190) NULL,          -- পদবি (মুহতামিম, মুহাদ্দিস…)
  photo_path   VARCHAR(255) NULL,          -- uploads/teachers/…/photo.jpg
  mime_type    VARCHAR(64)  NULL,
  file_size    BIGINT       NULL,
  file_sha256  CHAR(64)     NULL,
  photo_at     DATETIME     NULL,          -- ছবি কখন তোলা হয়েছে
  photo_by     CHAR(36)     NULL,          -- কে তুলেছেন (users.id)
  updated_at   DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP
               ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (class_name, forik),
  KEY idx_teacher_photo (file_sha256),
  CONSTRAINT fk_teacher_photo_user FOREIGN KEY (photo_by) REFERENCES users(id)
    ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- শিক্ষকের ডকুমেন্ট (ভোটার আইডি / ফরম) — ছবি teachers.photo_path-এ থাকে,

-- শিক্ষকের ডকুমেন্ট (ভোটার আইডি / ফরম) — ছবি teachers.photo_path-এ থাকে,
-- তাই এখানে শুধু বাকি দুটো স্লট (একই ছবি দুই জায়গায় রাখা হয় না)।
CREATE TABLE IF NOT EXISTS teacher_docs (
  class_name   VARCHAR(150) NOT NULL,
  forik        VARCHAR(32)  NOT NULL DEFAULT '',
  doc_type     VARCHAR(16)  NOT NULL,     -- VOTER_ID | FORM
  storage_path VARCHAR(255) NULL,         -- uploads/teacher_docs/…
  file_ext     VARCHAR(8)   NULL,
  mime_type    VARCHAR(64)  NULL,
  file_size    BIGINT       NULL,
  file_sha256  CHAR(64)     NULL,         -- আপলোড-ডেডাপ + ডাউনলোড-যাচাই
  captured_at  DATETIME     NULL,
  captured_by  CHAR(36)     NULL,
  updated_at   DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP
               ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (class_name, forik, doc_type),
  KEY idx_tdoc_sha (file_sha256),
  CONSTRAINT fk_tdoc_teacher FOREIGN KEY (class_name, forik)
    REFERENCES teachers(class_name, forik) ON DELETE CASCADE,
  CONSTRAINT fk_tdoc_user FOREIGN KEY (captured_by) REFERENCES users(id)
    ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ---------------------------------------------------------------------------
-- ৮-ব. ডকুমেন্ট-আমন্ত্রণ (টোকেন-ভিত্তিক, অ্যাপ ছাড়াই শিক্ষক নিজে আপলোড করবে)
--
-- admin/teacher_invite.php এই টোকেন বানায়, admin/teacher_upload.php (পাবলিক)
-- সেটি দিয়ে ফাইল নেয়। টোকেনেই পরিচয় — URL-এ ক্লাস/ফরিক/নাম নেই, তাই লিংক
-- ফাঁসলেও কারো পরিচয় বেরোয় না।
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS teacher_invites (
  token        CHAR(32)     NOT NULL PRIMARY KEY,  -- bin2hex(random_bytes(16))
  class_name   VARCHAR(150) NOT NULL,
  forik        VARCHAR(32)  NOT NULL DEFAULT '',
  created_by   CHAR(36)     NULL,
  created_at   DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  expires_at   DATETIME     NOT NULL,
  used_count   INT          NOT NULL DEFAULT 0,
  last_used_at DATETIME     NULL,
  used_ip      VARCHAR(45)  NULL,
  revoked      TINYINT(1)   NOT NULL DEFAULT 0,
  KEY idx_invite_t (class_name, forik),
  KEY idx_invite_exp (expires_at),
  CONSTRAINT fk_invite_user FOREIGN KEY (created_by) REFERENCES users(id)
    ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ---------------------------------------------------------------------------
-- ৯. পুরনো ইনস্টলের মাইগ্রেশন (idempotent) — কলাম আগে থেকে থাকলে কিছুই হয় না
--    teachers-এ v18: uid / department / designation (প্রাতিষ্ঠানিক স্টাফ-তথ্য)।
--    MariaDB ও MySQL দুইটাতেই চলে (information_schema দেখে সিদ্ধান্ত)।
-- ---------------------------------------------------------------------------
SET @add := IF((SELECT COUNT(*) FROM information_schema.COLUMNS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'teachers'
                   AND COLUMN_NAME = 'uid') = 0,
               'ALTER TABLE teachers ADD COLUMN uid INT NULL AFTER mobile',
               'DO 0');
PREPARE mig FROM @add; EXECUTE mig; DEALLOCATE PREPARE mig;

SET @add := IF((SELECT COUNT(*) FROM information_schema.COLUMNS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'teachers'
                   AND COLUMN_NAME = 'department') = 0,
               'ALTER TABLE teachers ADD COLUMN department VARCHAR(190) NULL AFTER uid',
               'DO 0');
PREPARE mig FROM @add; EXECUTE mig; DEALLOCATE PREPARE mig;

SET @add := IF((SELECT COUNT(*) FROM information_schema.COLUMNS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'teachers'
                   AND COLUMN_NAME = 'designation') = 0,
               'ALTER TABLE teachers ADD COLUMN designation VARCHAR(190) NULL AFTER department',
               'DO 0');
PREPARE mig FROM @add; EXECUTE mig; DEALLOCATE PREPARE mig;

-- ---------------------------------------------------------------------------
-- ১০. ডিভাইস-বিবরণী (অ্যাপ ইউজার কোন ফোন ব্যবহার করে)
--
-- ফোনের ব্যক্তিগত শনাক্তকারী (IMEI/ফোন-নম্বর) কখনোই সংগ্রহ করা হয় না —
-- শুধু মডেল-নাম ও সিস্টেম-তথ্য, যা সহজে বের হয় এবং ব্যক্তিগত শনাক্ত
-- করে না। অ্যাপ এগুলো MethodChannel-এ পাঠায় (MainActivity.deviceInfo)।
-- পুরোনো সারি-গুলো NULL থাকবে, তাই কোনো ডেটা নষ্ট হয় না।
-- ---------------------------------------------------------------------------
SET @add := IF((SELECT COUNT(*) FROM information_schema.COLUMNS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'auth_tokens'
                   AND COLUMN_NAME = 'device_model') = 0,
               'ALTER TABLE auth_tokens
                  ADD COLUMN device_manufacturer VARCHAR(90)  NULL AFTER device_id,
                  ADD COLUMN device_model        VARCHAR(120) NULL AFTER device_manufacturer,
                  ADD COLUMN android_version     VARCHAR(24)  NULL AFTER device_model,
                  ADD COLUMN sdk_int             INT          NULL AFTER android_version,
                  ADD COLUMN app_version        VARCHAR(40)  NULL AFTER sdk_int,
                  ADD COLUMN abi                 VARCHAR(40)  NULL AFTER app_version,
                  ADD COLUMN last_seen_at        DATETIME     NULL AFTER abi',
               'DO 0');
PREPARE mig FROM @add; EXECUTE mig; DEALLOCATE PREPARE mig;

SET @add := IF((SELECT COUNT(*) FROM information_schema.COLUMNS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'sync_log'
                   AND COLUMN_NAME = 'device_model') = 0,
               'ALTER TABLE sync_log
                  ADD COLUMN device_manufacturer VARCHAR(90)  NULL AFTER device_id,
                  ADD COLUMN device_model        VARCHAR(120) NULL AFTER device_manufacturer,
                  ADD COLUMN android_version     VARCHAR(24)  NULL AFTER device_model,
                  ADD COLUMN sdk_int             INT          NULL AFTER android_version,
                  ADD COLUMN app_version        VARCHAR(40)  NULL AFTER sdk_int,
                  ADD COLUMN abi                 VARCHAR(40)  NULL AFTER app_version,
                  ADD COLUMN ip                  VARCHAR(45)  NULL AFTER abi',
               'DO 0');
PREPARE mig FROM @add; EXECUTE mig; DEALLOCATE PREPARE mig;

-- ইনডেক্স-অস্তিত্ব যাচাই কলাম-নয়, INDEX_NAME দিয়ে করতে হয় (ইনডেক্সটি
-- device_id+synced_at-এর উপর, তাই device_model দেখলে ভুল হিসাব হতো)।
SET @idx := IF((SELECT COUNT(*) FROM information_schema.STATISTICS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'sync_log'
                   AND INDEX_NAME = 'idx_sync_device') = 0,
               'ALTER TABLE sync_log ADD KEY idx_sync_device (device_id, synced_at)',
               'DO 0');
PREPARE mig FROM @idx; EXECUTE mig; DEALLOCATE PREPARE mig;

-- ---------------------------------------------------------------------------
-- ১১. attendance — ছাত্রদের ম্যনুয়াল হাজিরা (দৈনিক; পরিকল্পনা: PLAN-ATTENDANCE.md)
--
--   * এক ছাত্র × এক দিন × এক period = এক সারি (UNIQUE) → পুনরায় মার্ক করলে
--     `INSERT … ON DUPLICATE KEY UPDATE` দিয়ে হালনাগাদ হয়, ডুপ্লিকেট হয় না।
--   * class_name/forik_no **স্ন্যাপশট** (মার্ক করার সময়ের) — পরে ছাত্র ক্লাস
--     বদলালেও পুরনো রিপোর্ট/আর্কাইভ অক্ষত থাকে।
--   * period কলাম ভবিষ্যতের জন্য (সকাল/বিকাল/পিরিয়ড) — v1-এ সবসময় ''।
--   * status: P=উপস্থিত, A=অনুপস্থিত, L=ছুটি
--   * idx_att_scope → ক্লাস>ফরিক রিপোর্ট, idx_att_student → ছাত্রের ম্যাট্রিক্স।
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS attendance (
  id          BIGINT      NOT NULL AUTO_INCREMENT PRIMARY KEY,
  att_date    DATE        NOT NULL,
  period      VARCHAR(32) NOT NULL DEFAULT '',
  dakhila     VARCHAR(64) NOT NULL,
  class_name  VARCHAR(190) NOT NULL DEFAULT '',
  forik_no    VARCHAR(32)  NOT NULL DEFAULT '',
  status      ENUM('P','A','L') NOT NULL DEFAULT 'P',
  note        VARCHAR(190) NULL,
  marked_by   CHAR(36)   NULL,
  marked_at   DATETIME   NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at  DATETIME   NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  UNIQUE KEY uq_att_day (att_date, period, dakhila),
  KEY idx_att_scope (att_date, class_name, forik_no),
  KEY idx_att_student (dakhila, att_date),
  CONSTRAINT fk_att_student FOREIGN KEY (dakhila)
    REFERENCES students(dakhila) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ---------------------------------------------------------------------------
-- ১২. conversations — চ্যাটের কথোপকথন (পরিকল্পনা: PLAN-MESSAGING-CALL.md, P১)
--
--   * kind='direct' → user_a/user_b বসে, **always user_a < user_b** (lexical)।
--     সেই নর্মালাইজেশনই এক জোড়ার দুই সমান্তরাল thread হওয়া আটকায় (UNIQUE)।
--   * kind='group'  → user_a/user_b NULL, নাম `title`, খোলার অনুমতি
--     admin + শিক্ষক (সিদ্ধান্ত N-৮)। সদস্যতা শুধু conversation_members-এ।
--   * last_msg_seq — প্রতি conv-এর সর্বশেষ seq; `messages_send.php` এক
--     ট্রানজেকশনে `SELECT … FOR UPDATE` করে এটি বাড়ে, তাই seq কখনো ফাঁকে না।
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS conversations (
  id           CHAR(36)    NOT NULL PRIMARY KEY,
  kind         ENUM('direct','group') NOT NULL DEFAULT 'direct',
  user_a       CHAR(36)    NULL,
  user_b       CHAR(36)    NULL,
  title        VARCHAR(120) NULL,
  is_announcement_only TINYINT(1) NOT NULL DEFAULT 0, -- 1 = শুধু owner/admin লিখতে পারে
  created_by   CHAR(36)    NULL,
  created_at   DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP,
  last_msg_seq BIGINT      NOT NULL DEFAULT 0,
  UNIQUE KEY uq_conv_pair (user_a, user_b),
  KEY idx_conv_kind (kind, last_msg_seq),
  CONSTRAINT fk_conv_a FOREIGN KEY (user_a) REFERENCES users(id) ON DELETE CASCADE,
  CONSTRAINT fk_conv_b FOREIGN KEY (user_b) REFERENCES users(id) ON DELETE CASCADE,
  CONSTRAINT fk_conv_by FOREIGN KEY (created_by) REFERENCES users(id) ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- পুরোনো DB-তে is_announcement_only না থাকলে যোগ (লাইভে আছে)
SET @add := IF((SELECT COUNT(*) FROM information_schema.COLUMNS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'conversations'
                   AND COLUMN_NAME = 'is_announcement_only') = 0,
               'ALTER TABLE conversations ADD COLUMN is_announcement_only TINYINT(1) NOT NULL DEFAULT 0 AFTER title',
               'DO 0');
PREPARE mig FROM @add; EXECUTE mig; DEALLOCATE PREPARE mig;

-- ---------------------------------------------------------------------------
-- ১৩. conversation_members — কে কোন কথোপকথনে আছে (direct-এও ২টি সারি)
--
--   * member_role: owner (গ্রুপ খোলার ব্যক্তি) / admin (সদস্য যোগ-বাদ দেয়) /
--     member। direct-এ দুজনেই 'member' — অর্থ নেই, কলামটি একই।
--   * joined_at / left_at — সদস্য বের হলে সারি **মোছা হয় না**, left_at বসে;
--     আবার এলে joined_at নতুন করে বসে। ফলে "কে কখন থেকে কী দেখতে পায়"
--     প্রশ্নের উত্তর সবসময় টেবিলেই থাকে (সিদ্ধান্ত N-৯/N-১০)।
--   * visible_from_seq — **যোগ দেওয়ার সময়কার** conv.last_msg_seq-এর স্ন্যাপশট।
--     পুল-কোয়েরি `seq > visible_from_seq` (strict) → নতুন সদস্য
--     অতীত বার্তা পায় না (N-৯ ডিফল্ট b), আর ইনডেক্স-স্কানেই চলে (created_at
--     দিয়ে ফিল্টার করলে প্রতিবার টেবিল-স্ক্যান লাগত)।
--   * last_notified_seq — নোটিফিকেশন-স্ক্রোল; conversation_reads.read_seq
--     ("পড়েছি") থেকে আলাদা, কারণ "বিজ্ঞপ্তি গেছে" ≠ "পড়া হয়েছে"।
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS conversation_members (
  conversation_id   CHAR(36)  NOT NULL,
  user_id           CHAR(36)  NOT NULL,
  member_role       ENUM('owner','admin','member') NOT NULL DEFAULT 'member',
  joined_at         DATETIME  NOT NULL DEFAULT CURRENT_TIMESTAMP,
  left_at           DATETIME  NULL,
  visible_from_seq  BIGINT    NOT NULL DEFAULT 0,
  last_notified_seq BIGINT    NOT NULL DEFAULT 0,
  muted_until       DATETIME  NULL,
  PRIMARY KEY (conversation_id, user_id),
  KEY idx_member_user (user_id, conversation_id),
  CONSTRAINT fk_mem_conv FOREIGN KEY (conversation_id)
    REFERENCES conversations(id) ON DELETE CASCADE,
  CONSTRAINT fk_mem_user FOREIGN KEY (user_id)
    REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ---------------------------------------------------------------------------
-- ১৪. messages — বার্তা; seq কথোপকথন-প্রতি একক ও ক্রমধারা
--
--   * seq সার্ভার-নির্ধারিত (ক্লায়েন্ট টাইমস্ট্যাম্পে কখনো সাজানো হয় না —
--     ফোনের ঘড় ভুল হলে কথোপকথনের ক্রম উল্টে যায়)।
--   * client_msg_id UNIQUE → অফলাইন কিউ/রিট্রাইতে একই বার্তা দুবার যায় না।
--     ডুপ এলে `messages_send.php` 200-এ আগে-যা-লেখা সারিটাই ফেরত দেয়।
--   * kind='attachment' P৭-এ; `attachment_id` এখন শুধু Nullable কলাম
--     (attachments টেবিল P৭-এর সঙ্গে আসবে, তখন FK যোগ হবে)।
--   * deleted_at soft-delete — অ্যাডমিন অডিটে রেকর্ড থাকে (সিদ্ধান্ত N-৪)।
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS messages (
  id              BIGINT      NOT NULL AUTO_INCREMENT PRIMARY KEY,
  conversation_id CHAR(36)    NOT NULL,
  seq             BIGINT      NOT NULL,
  author_user_id  CHAR(36)    NOT NULL,
  client_msg_id   CHAR(36)    NOT NULL,
  kind            ENUM('text','system','attachment') NOT NULL DEFAULT 'text',
  body            TEXT        NULL,
  attachment_id   CHAR(36)    NULL,
  reply_to_seq    BIGINT      NULL,
  created_at      DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP,
  edited_at       DATETIME    NULL,
  deleted_at      DATETIME    NULL,
  UNIQUE KEY uq_msg_conv_seq (conversation_id, seq),
  UNIQUE KEY uq_msg_client (client_msg_id),
  KEY idx_msg_conv_created (conversation_id, created_at),
  KEY idx_msg_author (author_user_id),
  CONSTRAINT fk_msg_conv FOREIGN KEY (conversation_id)
    REFERENCES conversations(id) ON DELETE CASCADE,
  CONSTRAINT fk_msg_author FOREIGN KEY (author_user_id)
    REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ---------------------------------------------------------------------------
-- ১৪-ক. attachments — চ্যাটের ফাইল (P৭; পরিকল্পনা: PLAN-MESSAGING-CALL-V4 §ধাপ ৪)
--
--   * ফাইল টুকরো-টুকরো (`chunk_count` × `chunk_size`) আপলোদ হয়, তাই **একই
--     id দিয়ে মাঝপথে থেমে গেলে বাকি টুকরো থেকে আবার চালু করা যায়** (resume)।
--     টুকরোগুলো `uploads/attachments/<id>/00000.part` … ; চূড়ান্ত ফাইল `blob`।
--   * `declared_sha256` = ক্লায়েন্ট যে পুরো-ফাইলের হ্যাশ জানিয়েছিল, `sha256` =
--     সার্ভার মিলিয়ে পাওয়া মান (commit-এ স্ট্রিম-হ্যাশ)। দুটি না মিললে ফাইল কখনো
--     `ready` হয় না — অর্ধেক-লেখা/ছুটো-টুকরো ব্রাউজারে ক্যাশ হয়ে ভুল ডেটা দেয় না।
--   * কলাম **`messages.attachment_id`**-এর সাথে মিলিয়ে রাখা হয়েছে; messages-এ
--     FK-টি নিচে ইডেম্পোটেন্ট মাইগ্রেশনে যোগ হয়েছে (পুরোনো ইনস্টলে টেবিলের
--     ক্রম ভিন্ন হতে পারে, তাই CREATE-এর ভেতরে নয়)।
--   * `state='uploading'` সারি ২৪ ঘণ্টা পর `file_init.php`-এর আমর্টাইজড ক্লিনআপে
--     মুছে যায় (ডিস্ক-লিক ভেজানো যাবে না)। `deleted` শুধু soft-delete-এর জন্য।
--   * ডিস্ক-পথ কখনো URL-এ প্রকাশ পায় না; ডাউনলোড শুধু `file_get.php?id=` —
--     সেখানে **সদস্যপদ** না থাকলে 403 (ফাইল-URL জানা = অনুমতি নয়)।
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS attachments (
  id               CHAR(36)     NOT NULL PRIMARY KEY,
  conversation_id  CHAR(36)     NOT NULL,
  uploader_user_id CHAR(36)     NOT NULL,
  kind             ENUM('image','video','audio','document') NOT NULL DEFAULT 'document',
  file_name        VARCHAR(190) NOT NULL,
  mime_type        VARCHAR(120) NOT NULL,
  size_bytes       BIGINT       NOT NULL,
  chunk_size       INT          NOT NULL DEFAULT 1048576,
  chunk_count      INT          NOT NULL,
  declared_sha256  CHAR(64)     NULL,
  sha256           CHAR(64)     NULL,
  storage_path     VARCHAR(255) NULL,
  state            ENUM('uploading','ready','failed','deleted') NOT NULL DEFAULT 'uploading',
  created_at       DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at       DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP
                                ON UPDATE CURRENT_TIMESTAMP,
  committed_at     DATETIME     NULL,
  KEY idx_att_conv (conversation_id, created_at),
  KEY idx_att_uploader (uploader_user_id, state, size_bytes),
  KEY idx_att_state (state, created_at),
  CONSTRAINT fk_att_conv FOREIGN KEY (conversation_id)
    REFERENCES conversations(id) ON DELETE CASCADE,
  CONSTRAINT fk_att_user FOREIGN KEY (uploader_user_id)
    REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ---------------------------------------------------------------------------
-- ১৫. conversation_reads — "এই ইউজার এই conv-এর krome seq পর্যন্ত পড়েছে"
--     প্রতি-মেসেজ receipt নয় (সেটা গ্রুপে O(N²) লেখা লাগাত); একটি সারি/ইউজার।
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS conversation_reads (
  conversation_id CHAR(36)  NOT NULL,
  user_id         CHAR(36)  NOT NULL,
  read_seq        BIGINT    NOT NULL DEFAULT 0,
  updated_at      DATETIME  NOT NULL DEFAULT CURRENT_TIMESTAMP
                            ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (conversation_id, user_id),
  CONSTRAINT fk_read_conv FOREIGN KEY (conversation_id)
    REFERENCES conversations(id) ON DELETE CASCADE,
  CONSTRAINT fk_read_user FOREIGN KEY (user_id)
    REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ---------------------------------------------------------------------------
-- ১৭. call_sessions — অডিও কলের জীবনচক্র (P৪)
--
--   * **সিগন্যালিং ডেটা (SDP/ICE) এখানে যায় না** — সেটি WebSocket-এর ভেতরেই
--     ক্ষণস্থায়ী; এখানে শুধু "কে কাকে ডাকলো, কখন ধরলো, কতক্ষণ চললো"।
--   * state: ringing → active (ধরা) | declined | missed (টাইমআউট) |
--     canceled (ডাকিনী নিজেই বন্ধ) | ended (হ্যাংআপ) | failed (মিডিয়া/নেট)
--   * duration_s শুধু ended/failed-এ connected_at থেকে গণনা হয় — ফোনের ঘড়ি
--     ব্যবহার হয় না (দুই ফোনের ঘড় ভিন্ন)।
--   * idx_cs_open: "এই ইউজারের এখন চলমান কল আছে?" (ALREADY_CALLING) জিজ্ঞাসা।
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS call_sessions (
  id              CHAR(36)    NOT NULL PRIMARY KEY,
  conversation_id CHAR(36)    NOT NULL,
  caller_user_id  CHAR(36)    NOT NULL,
  -- গ্রুপ কলে (P৯) নির্দিষ্ট এক "প্রতিপক্ষ" থাকে না — তাই NULL-যোগ্য।
  -- ১-to-১ কলে মান সবসময় বসেই থাকে (§২০ মাইগ্রেশন পুরোনো ইনস্টলে এটিই করে)।
  callee_user_id  CHAR(36)    NULL,
  mode            ENUM('audio','video') NOT NULL DEFAULT 'audio',
  state           ENUM('ringing','active','declined','missed','canceled','ended','failed')
                              NOT NULL DEFAULT 'ringing',
  started_at      DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP,
  connected_at    DATETIME    NULL,
  ended_at        DATETIME    NULL,
  duration_s      INT         NOT NULL DEFAULT 0,
  avg_rtt_ms      INT         NULL,
  max_jitter_ms   INT         NULL,
  packet_loss     INT         NULL,
  end_reason      VARCHAR(40) NULL,
  KEY idx_cs_conv (conversation_id, started_at),
  KEY idx_cs_open (caller_user_id, state),
  CONSTRAINT fk_call_conv FOREIGN KEY (conversation_id)
    REFERENCES conversations(id) ON DELETE CASCADE,
  CONSTRAINT fk_call_from FOREIGN KEY (caller_user_id)
    REFERENCES users(id) ON DELETE CASCADE,
  CONSTRAINT fk_call_to FOREIGN KEY (callee_user_id)
    REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ---------------------------------------------------------------------------
-- ১৮. call_events — প্রতি অবস্থা-পরিবর্তনের ছাপ (ডিবাগ + অডিট)
--     "কল কাটলো কেন" প্রশ্নের উত্তর এখানে; বার্তার মতো কনটেন্ট নেই।
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS call_events (
  id         BIGINT      NOT NULL AUTO_INCREMENT PRIMARY KEY,
  call_id    CHAR(36)    NOT NULL,
  from_state VARCHAR(16) NOT NULL,
  to_state   VARCHAR(16) NOT NULL,
  by_user_id CHAR(36)    NULL,
  at         DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY idx_ev_call (call_id, at),
  CONSTRAINT fk_ev_call FOREIGN KEY (call_id)
    REFERENCES call_sessions(id) ON DELETE CASCADE,
  CONSTRAINT fk_ev_user FOREIGN KEY (by_user_id)
    REFERENCES users(id) ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ---------------------------------------------------------------------------
-- ১৮-ক. call_participants — গ্রুপ কলের প্রতি-ব্যক্তির অবস্থা (P৯, mesh ≤৪)
--
--   * `call_sessions` = কলটির পরিচয়/সামগ্রিক অবস্থা (audit এক-ই সিকোয়েন্স);
--     এই টেবিল = কে ডাকা হয়েছে, কে ধরেছে, কে অস্বীকার/ছাড় করেছে।
--   * গ্রুপে callee_user_id NULL থাকে, তাই "কে এই কলের পক্ষ" জিজ্ঞাসা এখানেই।
--   * role='creator' = যিনি ডেকেছেন (তাঁর ছাড়লে পুরো কল শেষ); 'invited' = বাকিরা।
--   * কোনো কনটেন্ট/SDP/ICE নেই — শুধু মেটাডেটা (N-১৩/N-৪ নীতির সঙ্গে সামঞ্জস্য)।
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS call_participants (
  call_id     CHAR(36) NOT NULL,
  user_id     CHAR(36) NOT NULL,
  role        ENUM('creator','invited') NOT NULL DEFAULT 'invited',
  state       ENUM('ringing','active','declined','missed','left') NOT NULL DEFAULT 'ringing',
  joined_at   DATETIME NULL,
  left_at     DATETIME NULL,
  end_reason  VARCHAR(40) NULL,
  PRIMARY KEY (call_id, user_id),
  KEY idx_cp_user (user_id, state),
  KEY idx_cp_call (call_id, state),
  CONSTRAINT fk_cp_call FOREIGN KEY (call_id)
    REFERENCES call_sessions(id) ON DELETE CASCADE,
  CONSTRAINT fk_cp_user FOREIGN KEY (user_id)
    REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
-- ---------------------------------------------------------------------------
-- ১৬. login_attempts — API লগইনে ব্রুট-ফোর্স থ্রোটল (ফিক্স F4, P০)
--
--   * ওয়েব-প্যানেলের নীতিরই অনুরূপ (`admin/_guard.php`: ৫ ভুল → ৫ মিনিট),
--     আগের বার `api/login.php`-এ কিছুই ছিল না — চ্যাট যোগ হওয়ায় লগইন-টোকেনের
--     মূল্য বেড়েছে (টোকেন-স্নিফ/গেস = সব বার্তা)।
--   * কী = (email, ip): একই ব্যক্তির ভুল টাইপ অন্য IP-কে শাস্তি দেয় না, আর
--     একই IP ভিন্ন অ্যাকাউন্টে গেস করলেও আটকায়।
--   * সফল লগইনে ওই জোড়ার হিসাব মুছে যায়। পুরোনো সারি প্রতি কলে হালকাভাবে
--     পরিষ্কার হয় (আলাদা ক্রন লাগে না)।
--   * টেবিল না থাকলে কোড নীরবে থ্রোটল বাদ দেয় — পুরোনো সার্ভার ভাঙে না।
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS login_attempts (
  id        BIGINT      NOT NULL AUTO_INCREMENT PRIMARY KEY,
  email     VARCHAR(190) NOT NULL,
  ip        VARCHAR(45)  NOT NULL,
  failed_at DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY idx_la_pair (email, ip, failed_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ---------------------------------------------------------------------------
-- ১৯. attachments ↔ messages FK (ইডেম্পোটেন্ট) — পুরোনো ইনস্টলে টেবিল তৈরির
--     ক্রম আলাদা হতে পারে, তাই messages CREATE-এর ভেতরে নয়, এখানে।
--     ON DELETE SET NULL: ফাইল সরালে বার্তার রেকর্ড থাকে (অ্যাডমিন অডিট N-৪),
--     শুধু `attachment_id` খালি হয় → "ফাইলটি আর নেই" দেখানো যায়।
-- ---------------------------------------------------------------------------
SET @idx := IF((SELECT COUNT(*) FROM information_schema.STATISTICS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'messages'
                   AND INDEX_NAME = 'idx_msg_att') = 0,
               'ALTER TABLE messages ADD KEY idx_msg_att (attachment_id)',
               'DO 0');
PREPARE mig FROM @idx; EXECUTE mig; DEALLOCATE PREPARE mig;

SET @fk := IF((SELECT COUNT(*) FROM information_schema.TABLE_CONSTRAINTS
                WHERE CONSTRAINT_SCHEMA = DATABASE() AND TABLE_NAME = 'messages'
                  AND CONSTRAINT_NAME = 'fk_msg_attachment') = 0,
              'ALTER TABLE messages ADD CONSTRAINT fk_msg_attachment
                 FOREIGN KEY (attachment_id) REFERENCES attachments(id)
                 ON DELETE SET NULL',
              'DO 0');
PREPARE mig FROM @fk; EXECUTE mig; DEALLOCATE PREPARE mig;

-- ---------------------------------------------------------------------------
-- ২০. গ্রুপ কল (P৯, mesh ≤৪) — পুরোনো ইনস্টলের জন্য ইডেম্পোটেন্ট মাইগ্রেশন
--
--   * `call_participants` টেবিলটি উপরে §১৮-ক-এর `CREATE TABLE IF NOT EXISTS`-এই
--     আছে — এই ফাইল পুনরায় চালালে সেটিই তৈরি হয়, তাই এখানে ডুপ্লিকেট CREATE নেই।
--   * বাকিটা শুধু `callee_user_id NOT NULL` সরানো: গ্রুপ কলে একক "প্রতিপক্ষ"
--     থাকে না (§১-এর সিদ্ধান্তক)। ১-to-১ সারির মান অক্ষত থাকে — NULL-যোগ্য করা
--     শুধু বাধ্যবাধকতা কমায়, কোনো রো/অবস্থান নড়ে না।
--   * চালানোর নিয়ম (আপনার নিয়মই): আগে ব্যাকআপ, তারপর `--dry-run`, তারপর
--     `--apply`, শেষে `SHOW COLUMNS` + COUNT মিলিয়ে যাচাই →
--       `php tool/mesh-migrate.php --dry-run` → `php tool/mesh-migrate.php --apply`
-- ---------------------------------------------------------------------------
SET @callee_null := IF((SELECT COUNT(*) FROM information_schema.COLUMNS
                         WHERE TABLE_SCHEMA = DATABASE()
                           AND TABLE_NAME = 'call_sessions'
                           AND COLUMN_NAME = 'callee_user_id'
                           AND IS_NULLABLE = 'NO') = 1,
  'ALTER TABLE call_sessions MODIFY COLUMN callee_user_id CHAR(36) NULL',
  'DO 0');
PREPARE mig FROM @callee_null; EXECUTE mig; DEALLOCATE PREPARE mig;

-- ---------------------------------------------------------------------------
-- ২১. বার্তা-নিয়ন্ত্রণ ও কল-সিগন্যালের আউটবক্স (তিনটি টেবিল)
--
--   এই তিনটি টেবিল আগে শুধু মাইগ্রেশন-টুলে তৈরি হতো (`tool/message-controls-
--   migrate.php`, `tool/signal-payload-migrate.php`),canonical স্কিমায় ছিল না —
--   মানে নতুন সার্ভার `schema.sql` থেকে বানালে এডিট/রি-কল আর কল-সিগন্যাল
--   নীরবে অচল হতো। এখন এখানেই সংজ্ঞা (লাইভ DB-এর SHOW CREATE TABLE থেকে হুবহু)।
--
--   নীতি তিনটিই এক: **আউটবক্স-সারি কার্সর-ভিত্তিক, পড়া মানে মোছা নয়**, এবং
--   কনটেন্ট নয় শুধু কি বদলেছে/কাকে ডাকা হয়েছে।
--     * `message_events` — সংশোধন/রি-কল (টাইপ: edited | deleted)
--     * `message_hides`  — "শুধু এই ফোনে লুকান" (প্রতি-বার্তা প্রতি-ইউজার)
--     * `call_signals`   — কল-সিগন্যালের আউটবক্স। আগে কেবল অ্যাডমিনের
--       «জোর করে শেষ» এখানে লিখত; `payload` কলাম (+৮২, টাস্ক #৮৭) আসায়
--       ws-বিহীন ফোনও এখন নিজের ring/offer/answer/ice/hangup HTTP-পথে পাঠাতে
--       পারে (`api/call_signal_send.php`)। NULL মানে পেলোড-বিহিন ইভেন্ট
--       (पुरোনো আচরণ অক্ষুণ্ণ)।
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS message_events (
  id              BIGINT      NOT NULL AUTO_INCREMENT PRIMARY KEY,
  conversation_id CHAR(36)    NOT NULL,
  message_seq     BIGINT      NOT NULL,
  message_client  CHAR(36)    NULL,
  type            ENUM('edited','deleted') NOT NULL,
  actor_user_id   CHAR(36)    NOT NULL,
  created_at      DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY idx_evt_conv_seq (conversation_id, message_seq),
  KEY idx_evt_author (actor_user_id),
  CONSTRAINT fk_evt_conv  FOREIGN KEY (conversation_id) REFERENCES conversations(id) ON DELETE CASCADE,
  CONSTRAINT fk_evt_actor FOREIGN KEY (actor_user_id)   REFERENCES users(id)          ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS message_hides (
  message_id   BIGINT   NOT NULL,
  user_id      CHAR(36) NOT NULL,
  created_at   DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (message_id, user_id),
  KEY idx_hides_user (user_id),
  CONSTRAINT fk_hides_msg  FOREIGN KEY (message_id) REFERENCES messages(id) ON DELETE CASCADE,
  CONSTRAINT fk_hides_user FOREIGN KEY (user_id)    REFERENCES users(id)    ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS call_signals (
  id              BIGINT      NOT NULL AUTO_INCREMENT PRIMARY KEY,
  call_id         CHAR(36)    NOT NULL,
  conversation_id CHAR(36)    NOT NULL,
  to_user_id      CHAR(36)    NOT NULL,
  event           VARCHAR(16) NOT NULL,
  actor_user_id   CHAR(36)    NOT NULL,
  created_at      DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP,
  payload         MEDIUMTEXT  NULL,
  KEY idx_sig_to (to_user_id, id),
  KEY idx_sig_conv (conversation_id),
  KEY fk_sig_actor (actor_user_id),
  CONSTRAINT fk_sig_conv  FOREIGN KEY (conversation_id) REFERENCES conversations(id) ON DELETE CASCADE,
  CONSTRAINT fk_sig_to    FOREIGN KEY (to_user_id)      REFERENCES users(id)         ON DELETE CASCADE,
  CONSTRAINT fk_sig_actor FOREIGN KEY (actor_user_id)   REFERENCES users(id)         ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- পুরোনো ইনস্টল (টেবিল আছে, `payload` নেই) — ইডেম্পোটেন্ট, `IF NOT EXISTS` নয়
-- বলে information_schema থেকে মপতে হয় (mesh-migrate-এর নমুনা অনুসরণ)।
SET @sig_payload := IF((SELECT COUNT(*) FROM information_schema.COLUMNS
                         WHERE TABLE_SCHEMA = DATABASE()
                           AND TABLE_NAME = 'call_signals'
                           AND COLUMN_NAME = 'payload') = 0,
  'ALTER TABLE call_signals ADD COLUMN payload MEDIUMTEXT NULL',
  'DO 0');
PREPARE mig FROM @sig_payload; EXECUTE mig; DEALLOCATE PREPARE mig;
-- ---------------------------------------------------------------------------
-- ১২. (বাদ) হিসাব ও চাঁদা মডিউল — ২০২৬-১১-১৯-এ সম্পূর্ণ মুছে ফেলা হয়েছে।
--     acc_* টেবিল আর তৈরি হয় না; পুরোনো ইনস্টল থেকে DROP TABLE IF EXISTS
--     দিয়ে সরানো হয় (tool/deploy/remove-accounts-20261119.sql)।
-- ---------------------------------------------------------------------------

-- ---------------------------------------------------------------------------
-- ১৪. লাইভ বেসলাইন টেবিল (ফেজ ০ — ২০২৬-১১-১৮) — আগে schema.sql-এ ছিল না,
--     তাই ফ্রেশ ইনস্টলে অ্যানাউন্সমেন্ট/ফিডব্যাক/রুটিন/অডিট ইত্যাদি অনুপস্থিত
--     থেকে যেত। DDL লাইভ DB-র `SHOW CREATE TABLE` থেকে হুবহু নেওয়া।
-- ---------------------------------------------------------------------------

-- অ্যানাউন্সমেন্ট (app banner + admin)
CREATE TABLE IF NOT EXISTS announcements (
  id         INT          NOT NULL AUTO_INCREMENT,
  title      VARCHAR(190) NOT NULL,
  body       TEXT         NOT NULL,
  priority   ENUM('normal','urgent') NOT NULL DEFAULT 'normal',
  is_active  TINYINT(1)   NOT NULL DEFAULT 1,
  created_by CHAR(36)     DEFAULT NULL,
  created_at DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (id),
  KEY idx_active (is_active, priority)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ফিডব্যাক/অভিযোগ (অ্যাপ → admin, tracking code সহ)
CREATE TABLE IF NOT EXISTS feedbacks (
  id              INT          NOT NULL AUTO_INCREMENT,
  tracking_code   VARCHAR(32)  NOT NULL,
  type            VARCHAR(20)  NOT NULL DEFAULT 'complaint',
  category        VARCHAR(50)  NOT NULL DEFAULT 'general',
  is_anonymous    TINYINT(1)   NOT NULL DEFAULT 0,
  user_id         VARCHAR(64)  DEFAULT NULL,
  user_name       VARCHAR(190) DEFAULT NULL,
  user_phone      VARCHAR(32)  DEFAULT NULL,
  title           VARCHAR(190) NOT NULL,
  description     TEXT         NOT NULL,
  attachment_path VARCHAR(255) DEFAULT NULL,
  status          VARCHAR(20)  NOT NULL DEFAULT 'pending',
  admin_note      TEXT         DEFAULT NULL,
  created_at      DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at      DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (id),
  UNIQUE KEY tracking_code (tracking_code),
  KEY idx_fb_user (user_id),
  KEY idx_fb_status (status),
  KEY idx_fb_created (created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- রুটিন: স্লট (ক্লাস × ফরিক × পিরিয়ড)
CREATE TABLE IF NOT EXISTS class_routines (
  id            INT          NOT NULL AUTO_INCREMENT,
  day_of_week   VARCHAR(16)  NOT NULL DEFAULT 'all',
  class_name    VARCHAR(150) NOT NULL,
  forik_no      VARCHAR(32)  NOT NULL DEFAULT '',
  period_id     INT          NOT NULL,
  subject_name  VARCHAR(190) NOT NULL,
  teacher_name  VARCHAR(190) NOT NULL DEFAULT '',
  teacher_phone VARCHAR(32)  DEFAULT NULL,
  room_no       VARCHAR(32)  DEFAULT NULL,
  note          VARCHAR(255) DEFAULT NULL,
  created_at    DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at    DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (id),
  UNIQUE KEY uniq_class_forik_period (class_name, forik_no, period_id),
  KEY idx_cr_lookup (day_of_week, class_name, forik_no),
  KEY idx_cr_teacher (teacher_name)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- রুটিন: সময়সূচি (পুরোনো ইমপোর্ট-টেবিল — লাইভ সংস্করণের হুবহু কপি)
CREATE TABLE IF NOT EXISTS class_routine_time (
  id                 INT         NOT NULL AUTO_INCREMENT,
  routine_time_start TIME        DEFAULT NULL,
  routine_time_end   TIME        DEFAULT NULL,
  routine_bell       VARCHAR(50) NOT NULL DEFAULT '',
  sl                 INT         NOT NULL,
  admissionyear      YEAR(4)     NOT NULL,
  madrasa_code       TINYINT(1)  NOT NULL DEFAULT 1,
  gender             TINYINT(1)  NOT NULL DEFAULT 0,
  PRIMARY KEY (id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8 COLLATE=utf8_unicode_ci;

-- রুটিন: পিরিয়ড-মাস্টার
CREATE TABLE IF NOT EXISTS routine_periods (
  id           INT         NOT NULL AUTO_INCREMENT,
  period_no    INT         NOT NULL,
  period_name  VARCHAR(64) NOT NULL,
  start_time   VARCHAR(10) NOT NULL,
  end_time     VARCHAR(10) NOT NULL,
  is_break     TINYINT(1)  NOT NULL DEFAULT 0,
  sort_order   INT         NOT NULL DEFAULT 0,
  PRIMARY KEY (id),
  KEY idx_rp_sort (sort_order)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ---------------------------------------------------------------------------
-- পাঠ্যসূচি (সিলেবাস) — ক্লাসভিত্তিক PDF (২০২৬-১২-১০)
--
--   অ্যাডমিন প্যানেল থেকে প্রতি শ্রেণির (এবং ঐচ্ছিকভাবে ফরিক) সিলেবাস PDF
--   আপলোড করা হয়; অ্যাপের "পাঠ্যসূচি" স্ক্রিন সেটি তালিকায় দেখিয়ে ডাউনলোড
--   করে (ফাইল `uploads/syllabus/`-এ, URL-থেকে ব্লকড — কেবল API দিয়ে)।
--
--   * `scope_key` — UNIQUE-এর জন্য হিসাব করা কী: `class|forik`। খালি forik
--     থাকলে `class|` — ফলে একই ক্লাসে ফরিক-ভিত্তিক ও সামগ্রিক PDF দুটোই থাকতে
--     পারে, অথচ একই জোড়ায় দ্বিতীয়বার আপলোড হলে পুরনোটি প্রতিস্থাপিত হয়।
--   * `class_name` **স্ন্যাপশট** — পরে শ্রেণির নাম বদলালেও পুরনো ফাইলের
--     মালিকানা অটুট (রুটিন/হাজিরার মতোই নীতি)।
--   * `file_sha256` — অ্যাপ ডাউনলোডের পরে যাচাই করে (নষ্ট/অর্ধেক ফাইল ধরা পড়ে)।
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS syllabus_files (
  id           INT          NOT NULL AUTO_INCREMENT,
  class_name   VARCHAR(150) NOT NULL,
  forik_no     VARCHAR(32)  NOT NULL DEFAULT '',
  scope_key    VARCHAR(190) NOT NULL,
  title        VARCHAR(190) NOT NULL DEFAULT '',
  storage_path VARCHAR(255) NOT NULL,
  mime_type    VARCHAR(64)  NOT NULL DEFAULT 'application/pdf',
  file_size    BIGINT       NOT NULL DEFAULT 0,
  file_sha256  CHAR(64)     NOT NULL DEFAULT '',
  uploaded_by  CHAR(36)     DEFAULT NULL,
  uploaded_at  DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at   DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP
               ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (id),
  UNIQUE KEY uq_syllabus_scope (scope_key),
  KEY idx_syllabus_class (class_name, forik_no),
  KEY idx_syllabus_time (uploaded_at),
  CONSTRAINT fk_syllabus_user FOREIGN KEY (uploaded_by) REFERENCES users(id)
    ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ছাত্র-অডিট (admin-এর প্রতিটি পরিবর্তনের লগ; status অন/অফ সহ)
CREATE TABLE IF NOT EXISTS student_audit (
  id         BIGINT       NOT NULL AUTO_INCREMENT,
  dakhila    VARCHAR(64)  NOT NULL,
  action     VARCHAR(32)  NOT NULL,
  field      VARCHAR(64)  DEFAULT NULL,
  old_value  TEXT         DEFAULT NULL,
  new_value  TEXT         DEFAULT NULL,
  actor_id   CHAR(36)     DEFAULT NULL,
  actor_name VARCHAR(190) DEFAULT NULL,
  ip         VARCHAR(45)  DEFAULT NULL,
  created_at DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (id),
  KEY idx_sa_dakhila (dakhila, created_at),
  KEY idx_sa_created (created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- অ্যাপ-সেটিংস (key → value)
CREATE TABLE IF NOT EXISTS app_settings (
  skey       VARCHAR(64)  NOT NULL,
  svalue     VARCHAR(255) NOT NULL,
  updated_at DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (skey)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- admin-এর সেভ করা ফিল্টার/ভিউ
CREATE TABLE IF NOT EXISTS admin_saved_views (
  id         INT         NOT NULL AUTO_INCREMENT,
  user_id    CHAR(36)    NOT NULL,
  page       VARCHAR(32) NOT NULL,
  name       VARCHAR(80) NOT NULL,
  query      TEXT        NOT NULL,
  created_at DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (id),
  KEY idx_sv_user (user_id, page)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- দৈনিক পরিসংখ্যান (ড্যাশবোর্ড গ্রাফ)
CREATE TABLE IF NOT EXISTS daily_stats (
  stat_date         DATE     NOT NULL,
  students_total    INT      NOT NULL DEFAULT 0,
  captured          INT      NOT NULL DEFAULT 0,
  complete          INT      NOT NULL DEFAULT 0,
  docs_total        INT      NOT NULL DEFAULT 0,
  docs_verified     INT      NOT NULL DEFAULT 0,
  attendance_marked INT      NOT NULL DEFAULT 0,
  photos_added      INT      NOT NULL DEFAULT 0,
  docs_added        INT      NOT NULL DEFAULT 0,
  updated_at        DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (stat_date)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- কল-লুকানো (প্রতি ইউজারের জন্য) — FK: call_sessions/users (উপরে তৈরি)
CREATE TABLE IF NOT EXISTS call_hides (
  call_id    CHAR(36) NOT NULL,
  user_id    CHAR(36) NOT NULL,
  created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (call_id, user_id),
  KEY idx_call_hides_user (user_id),
  CONSTRAINT fk_ch_call FOREIGN KEY (call_id) REFERENCES call_sessions (id) ON DELETE CASCADE,
  CONSTRAINT fk_ch_user FOREIGN KEY (user_id) REFERENCES users (id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ---------------------------------------------------------------------------
-- ১৫. একাডেমিক কোর (ফেজ ১–২) — migration-academic-core-20261118.sql-এর
--     হুবহু DDL; ফ্রেশ ইনস্টলেও যাতে একই কাঠামো তৈরি হয়।
--     নতুন DB-তে ক্লাস/সেকশন ব্যাকফিল পরে চলে (শিক্ষার্থী থাকলে)।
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

-- সেশন ও ৫ বিভাগের অনুমোদিত সিড (২০২৬-১১-১৮ সিদ্ধান্ত) — idempotent,
-- ব্যবহারকারীর বদলানো মান চাপা দেয় না (`name = VALUES(name)`)
INSERT INTO academic_sessions
  (name, academic_year, starts_on, ends_on, is_current, is_active, note)
VALUES
  ('২০২৬', 2026, '2026-01-01', '2026-12-31', 1, 1, 'চলমান শিক্ষাবর্ষ')
ON DUPLICATE KEY UPDATE name = VALUES(name);

INSERT INTO divisions (name, name_en, code, sort) VALUES
  ('কিতাব বিভাগ',             'Kitab',           'KITAB',  10),
  ('হিফজ বিভাগ',              'Hifz',            'HIFZ',   20),
  ('নাযেরা ও ক্বিরাআত বিভাগ', 'Nazira & Qiraat', 'NAZIRA', 30),
  ('বোর্ড বিভাগ',             'Board',           'BOARD',  40),
  ('বিশেষ জামাত',             'Special Jamaat',  'SPECIAL',50)
ON DUPLICATE KEY UPDATE name = VALUES(name);

-- ---------------------------------------------------------------------------
-- ১৬. ব্যবহারকারী ও প্রোফাইল (২০২৬-১১-১৮)
--   * user_audit — ইউজার-অ্যাকাউন্ট সংশ্লিষ্ট প্রতিটি কাজের লগ
--   * password_reset_requests — SMTP নেই, তাই অ্যাডমিন-ইস্যুড রিসেট-আবেদন
--     (`user_id NULL` = ওই ইমেইলে অ্যাকাউন্ট নেই; enumeration এড়াতে)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS user_audit (
  id         BIGINT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  actor_id   CHAR(36) NULL,
  target_id  CHAR(36) NULL,
  action     ENUM('create','approve','reject','password_set','password_self',
                  'role','suspend','unsuspend','profile','archive','restore',
                  'session_revoke','login','login_fail','logout','reset_issue')
             NOT NULL,
  detail     VARCHAR(255) NULL,
  ip         VARCHAR(45) NULL,
  created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY idx_ua_target (target_id, id),
  KEY idx_ua_actor (actor_id, id),
  KEY idx_ua_action (action, created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS password_reset_requests (
  id         CHAR(36) NOT NULL PRIMARY KEY,
  user_id    CHAR(36) NULL,
  email      VARCHAR(190) NOT NULL,
  request_ip VARCHAR(45) NOT NULL DEFAULT '',
  status     ENUM('pending','issued','rejected','expired') NOT NULL DEFAULT 'pending',
  issued_by  CHAR(36) NULL,
  issued_at  DATETIME NULL,
  created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY idx_prr_status (status, created_at),
  KEY idx_prr_email (email, created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS password_reset_attempts (
  id         BIGINT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  request_ip VARCHAR(45) NOT NULL,
  created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY idx_pra_ip (request_ip, created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ---------------------------------------------------------------------------
-- ১৭. হিসাব ও চাঁদা (২০২৬-১১-১৯) — জমা · খরচ · ব্যালেন্স
--   * acc_accounts  — টাকার খাতা: room (ক্লাস·ফরিক) বা fund (কেন্দ্রীয় তহবিল)।
--                     ব্যালেন্স-কলাম নেই — Σ(income) − Σ(expense), void বাদ।
--   * acc_categories— আয়/ব্যয় খাত (kind দিয়ে আলাদা তালিকা)।
--   * acc_campaigns — নির্দিষ্ট সময়ের চাঁদা (ঈদ/ভর্তি/খাবার…), scope=all|class|room।
--   * acc_campaign_students — চাঁদায় প্রতি-ছাত্র ব্যতিক্রম হার।
--   * acc_entries   — এক সারি = এক জমা বা এক খরচ; void করলে ব্যালেন্স থেকে বাদ
--                     (সারি মোছা হয় না)। FK নেই — ইনডেক্সে নির্ভর (attendance-র নীতি)।
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS acc_accounts (
  id             INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  kind           ENUM('room','fund') NOT NULL DEFAULT 'room',
  class_name     VARCHAR(150) NOT NULL DEFAULT '',
  forik_no       VARCHAR(32)  NOT NULL DEFAULT '',
  name           VARCHAR(190) NOT NULL,
  custodian_name VARCHAR(190) NULL,
  is_active      TINYINT NOT NULL DEFAULT 1,
  created_at     DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at     DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  UNIQUE KEY uq_acc_room (kind, class_name, forik_no),
  UNIQUE KEY uq_acc_name (name),
  KEY idx_acc_kind (kind, is_active)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS acc_categories (
  id         INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  kind       ENUM('income','expense') NOT NULL,
  name       VARCHAR(150) NOT NULL,
  is_active  TINYINT NOT NULL DEFAULT 1,
  sort       INT NOT NULL DEFAULT 0,
  created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE KEY uq_acc_cat (kind, name)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS acc_campaigns (
  id             INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  title          VARCHAR(190) NOT NULL,
  category_id    INT UNSIGNED NOT NULL,
  default_amount DECIMAL(10,2) NOT NULL DEFAULT 0,
  scope          ENUM('all','class','room') NOT NULL DEFAULT 'all',
  class_name     VARCHAR(150) NOT NULL DEFAULT '',
  forik_no       VARCHAR(32)  NOT NULL DEFAULT '',
  starts_on      DATE NULL,
  ends_on        DATE NULL,
  is_closed      TINYINT NOT NULL DEFAULT 0,
  created_at     DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY idx_acc_camp_cat (category_id),
  KEY idx_acc_camp_scope (scope, class_name, forik_no)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS acc_campaign_students (
  campaign_id     INT UNSIGNED NOT NULL,
  dakhila         VARCHAR(64) NOT NULL,
  expected_amount DECIMAL(10,2) NOT NULL DEFAULT 0,
  PRIMARY KEY (campaign_id, dakhila)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS acc_entries (
  id          BIGINT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  entry_date  DATE NOT NULL,
  kind        ENUM('income','expense') NOT NULL,
  category_id INT UNSIGNED NOT NULL,
  campaign_id INT UNSIGNED NULL,
  dakhila     VARCHAR(64) NOT NULL DEFAULT '',
  account_id  INT UNSIGNED NOT NULL,
  amount      DECIMAL(10,2) NOT NULL DEFAULT 0,
  note        VARCHAR(190) NULL,
  created_by  CHAR(36) NULL,
  created_at  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  voided_at   DATETIME NULL,
  voided_by   CHAR(36) NULL,
  void_reason VARCHAR(190) NULL,
  KEY idx_acc_e_date (entry_date),
  KEY idx_acc_e_acct (account_id, entry_date),
  KEY idx_acc_e_cat (category_id, entry_date),
  KEY idx_acc_e_camp (campaign_id, dakhila),
  KEY idx_acc_e_stu (dakhila, entry_date)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ডিফল্ট খাত (idempotent) — প্যানেলের «খাত যোগ» থেকে আরও যোগ করা যায়
INSERT INTO acc_categories (kind, name, sort) VALUES
  ('income','মাসিক ফি',10),('income','ভর্তি ফি',20),('income','খাবার চাঁদা',30),
  ('income','ঈদ/উৎসব চাঁদা',40),('income','দান/সদকা',50),('income','অন্যান্য জমা',60),
  ('expense','বিদ্যুৎ',10),('expense','খাবার',20),('expense','নির্মাণ/মেরামত',30),
  ('expense','শিক্ষা-সামগ্রী',40),('expense','যাতায়াত',50),('expense','বেতন',60),
  ('expense','অন্যান্য খরচ',70)
ON DUPLICATE KEY UPDATE name = VALUES(name);

-- কেন্দ্রীয় তহবিল (রুম-বহির্ভূত খরচের জন্য) — একটি মাত্র
INSERT INTO acc_accounts (kind, class_name, forik_no, name)
VALUES ('fund','','','কেন্দ্রীয় তহবিল')
ON DUPLICATE KEY UPDATE name = VALUES(name);

-- ---------------------------------------------------------------------------
-- ১৭. তাম্বীহ — ছাত্রের আচরণ ও শৃঙ্খলা ব্যবস্থাপনা (২০২৬-১১-১৯)
--     পরিকল্পনা: tambih_module_final_plan_report.docx
--     * ঘটনার ধরন (warning_categories) ও গৃহীত ব্যবস্থা (warning_actions)
--       আলাদা ডেটা — একই ঘটনা ভিন্ন ব্যবস্থায় নথিভুক্ত হতে পারে।
--     * ustaz (role='teacher') শুধু নিজের অ্যাসাইন করা ক্লাসের (class_id)
--       ছাত্রদের তাম্বীহ দিতে পারবে — অ্যাসাইনমেন্ট
--       teacher_class_assignments-এ; সার্ভার-সাইডে যাচাই বাধ্যতামূলক।
--     * ২৪ ঘণ্টার মুছে-ফেলার নীতি: created_by + created_at যাচাই
--       সার্ভারেই হয়; nore_time() ডেডলাইন গণনা।
--     *Soft Delete (deleted_at) — অডিট/পুনরুদ্ধার সম্ভব থাকে।
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS warning_categories (
  id         INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  name_bn    VARCHAR(150) NOT NULL,
  name_en    VARCHAR(150) NULL,
  sort       INT          NOT NULL DEFAULT 0,
  is_active  TINYINT      NOT NULL DEFAULT 1,
  created_at DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE KEY uq_wcat_name (name_bn)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS warning_actions (
  id          INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  name_bn     VARCHAR(150) NOT NULL,
  needs_admin TINYINT      NOT NULL DEFAULT 0,  -- ১ = চূড়ান্ত করতে admin অনুমোদন লাগবে
  sort        INT          NOT NULL DEFAULT 0,
  is_active   TINYINT      NOT NULL DEFAULT 1,
  created_at  DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE KEY uq_wact_name (name_bn)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ustaz → দায়িত্বপ্রাপ্ত ক্লাস/সেকশন (admin নির্ধারণ করে; খালি section_id = পুরো ক্লাস)
CREATE TABLE IF NOT EXISTS teacher_class_assignments (
  id         BIGINT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  user_id    CHAR(36)     NOT NULL,
  class_id   INT UNSIGNED NOT NULL,
  section_id INT UNSIGNED NULL,
  note       VARCHAR(190) NULL,
  created_at DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE KEY uq_tca (user_id, class_id, section_id),
  KEY idx_tca_user (user_id),
  CONSTRAINT fk_tca_user   FOREIGN KEY (user_id)   REFERENCES users(id)    ON DELETE CASCADE,
  CONSTRAINT fk_tca_class  FOREIGN KEY (class_id)  REFERENCES classes(id),
  CONSTRAINT fk_tca_section FOREIGN KEY (section_id) REFERENCES sections(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS student_warnings (
  id               BIGINT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  dakhila          VARCHAR(64)  NOT NULL,
  class_id         INT UNSIGNED NULL,
  section_id       INT UNSIGNED NULL,
  teacher_id       CHAR(36)     NULL,             -- দায়িত্বপ্রাপ্ত ustaz (users.id)
  warning_date     DATE         NOT NULL,
  category_id      INT UNSIGNED NOT NULL,
  severity         ENUM('light','medium','serious') NOT NULL DEFAULT 'light',
  description      TEXT         NOT NULL,          -- প্রকাশযোগ্য বিবরণ
  action_id        INT UNSIGNED NULL,
  action_details   TEXT         NULL,
  internal_note    TEXT         NULL,              -- গোপনীয় — ছাত্র/অভিভাবক দেখবে না
  followup_date    DATE         NULL,
  followup_status  ENUM('none','pending','done','cancelled') NOT NULL DEFAULT 'none',
  sms_status       ENUM('none','pending','sent','failed') NOT NULL DEFAULT 'none',
  wa_status        ENUM('none','shared') NOT NULL DEFAULT 'none',
  created_by       CHAR(36)     NULL,
  created_at       DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at       DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP
                   ON UPDATE CURRENT_TIMESTAMP,
  deleted_at       DATETIME     NULL,
  KEY idx_sw_date (warning_date, deleted_at),
  KEY idx_sw_dakhila (dakhila, warning_date),
  KEY idx_sw_class (class_id, section_id, warning_date),
  KEY idx_sw_creator (created_by, created_at),
  KEY idx_sw_follow (followup_status, followup_date),
  KEY idx_sw_sev (severity, warning_date),
  CONSTRAINT fk_sw_student  FOREIGN KEY (dakhila)     REFERENCES students(dakhila),
  CONSTRAINT fk_sw_class    FOREIGN KEY (class_id)    REFERENCES classes(id),
  CONSTRAINT fk_sw_section  FOREIGN KEY (section_id)  REFERENCES sections(id) ON DELETE SET NULL,
  CONSTRAINT fk_sw_teacher  FOREIGN KEY (teacher_id)  REFERENCES users(id)    ON DELETE SET NULL,
  CONSTRAINT fk_sw_cat      FOREIGN KEY (category_id) REFERENCES warning_categories(id),
  CONSTRAINT fk_sw_action   FOREIGN KEY (action_id)   REFERENCES warning_actions(id)  ON DELETE SET NULL,
  CONSTRAINT fk_sw_creator  FOREIGN KEY (created_by)  REFERENCES users(id)    ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS warning_sms_logs (
  id                BIGINT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  warning_id        BIGINT UNSIGNED NOT NULL,
  dakhila           VARCHAR(64)  NOT NULL,
  mobile            VARCHAR(32)  NOT NULL,
  message           TEXT         NOT NULL,
  provider_response TEXT         NULL,
  status            ENUM('sent','failed','preview') NOT NULL DEFAULT 'sent',
  sent_by           CHAR(36)     NULL,
  sent_at           DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY idx_wsl_warning (warning_id),
  KEY idx_wsl_time (sent_at),
  CONSTRAINT fk_wsl_warning FOREIGN KEY (warning_id) REFERENCES student_warnings(id) ON DELETE CASCADE,
  CONSTRAINT fk_wsl_sender  FOREIGN KEY (sent_by)    REFERENCES users(id)           ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS warning_followups (
  id         BIGINT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  warning_id BIGINT UNSIGNED NOT NULL,
  due_date   DATE         NOT NULL,
  status     ENUM('pending','done','cancelled') NOT NULL DEFAULT 'pending',
  note       VARCHAR(255) NULL,
  done_by    CHAR(36)     NULL,
  done_at    DATETIME     NULL,
  created_at DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY idx_wf_due (status, due_date),
  CONSTRAINT fk_wf_warning FOREIGN KEY (warning_id) REFERENCES student_warnings(id) ON DELETE CASCADE,
  CONSTRAINT fk_wf_doneby FOREIGN KEY (done_by)    REFERENCES users(id)           ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS warning_audit_logs (
  id         BIGINT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  warning_id BIGINT UNSIGNED NULL,
  actor_id   CHAR(36)     NULL,
  action     VARCHAR(32)  NOT NULL,   -- create|update|delete|restore|approve|sms|followup|settings
  detail     VARCHAR(255) NULL,
  ip         VARCHAR(45)  NULL,
  created_at DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY idx_wal_warning (warning_id, id),
  KEY idx_wal_actor (actor_id, id),
  KEY idx_wal_time (created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- পুরোনো DB-তে wa_status না থাকলে যোগ (idempotent)
SET @add := IF((SELECT COUNT(*) FROM information_schema.COLUMNS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'student_warnings'
                   AND COLUMN_NAME = 'wa_status') = 0,
               'ALTER TABLE student_warnings ADD COLUMN wa_status ENUM(\'none\',\'shared\') NOT NULL DEFAULT \'none\' AFTER sms_status',
               'DO 0');
PREPARE mig FROM @add; EXECUTE mig; DEALLOCATE PREPARE mig;

-- ঘটনার ধরন (পরিকল্পনা §৩ — SEED; অ্যাডমিন পরে বদলাতে/যোগ করতে পারবেন)
INSERT INTO warning_categories (name_bn, name_en, sort) VALUES
  ('দেরিতে আসা',            'Late arrival',          10),
  ('অনুপস্থিতি',             'Absence',               20),
  ('পড়া প্রস্তুত না করা',     'Unprepared lesson',     30),
  ('অমনোযোগ',               'Inattentiveness',       40),
  ('নিয়ম ভঙ্গ',              'Rule violation',        50),
  ('অসদাচরণ',               'Misconduct',            60),
  ('নির্দেশ অমান্য',          'Disobedience',          70),
  ('অন্যান্য',                'Other',                 80)
ON DUPLICATE KEY UPDATE name_bn = VALUES(name_bn);

-- গৃহীত ব্যবস্থা (পরিকল্পনা §৪ — SEED; needs_admin=১ = জরিমানা/বরখাস্ত/বহিষ্কার — admin অনুমোদন লাগবে)
INSERT INTO warning_actions (name_bn, needs_admin, sort) VALUES
  ('মৌখিক সতর্কতা',        0, 10),
  ('লিখিত সতর্কতা',         0, 20),
  ('অভিভাবককে অবহিত',      0, 30),
  ('অভিভাবক তলব',          0, 40),
  ('জরিমানা',               1, 50),
  ('সাময়িক বরখাস্ত',        1, 60),
  ('বহিষ্কার',              1, 70),
  ('প্রশাসনিক পর্যালোচনা',   1, 80),
  ('অন্যান্য',               0, 90)
ON DUPLICATE KEY UPDATE name_bn = VALUES(name_bn);

-- ---------------------------------------------------------------------------
-- ১৮. পাসওয়ার্ড OTP রিসেট (২০২৬-১১-১৯)
--     * ৬-ডিজিট OTP (hash) — ১০ মিনিট মেয়াদ, ৫ বার ভুলে invalidate
--     * ইমেইল mail() + admin প্যানেলে pending তালিকা (ফ্রি WhatsApp-এ push নেই)
CREATE TABLE IF NOT EXISTS password_reset_otps (
  id          BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  email       VARCHAR(190) NOT NULL,
  otp_hash    VARCHAR(255) NOT NULL,
  otp_code    VARCHAR(6) NULL,               -- admin-সহায়তার জন্য plain (১০ মিনিট মেয়াদ)
  expires_at  DATETIME NOT NULL,
  attempts    TINYINT UNSIGNED NOT NULL DEFAULT 0,
  used        TINYINT(1) NOT NULL DEFAULT 0,
  request_ip  VARCHAR(45) NOT NULL DEFAULT '',
  created_at  TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (id),
  KEY idx_email (email, used, expires_at),
  KEY idx_ip_time (request_ip, created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
