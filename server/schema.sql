-- ============================================================================
-- Dakhila Camera — সার্ভার স্কিমা (MySQL / MariaDB — XAMPP/phpMyAdmin-এর জন্য)
-- তারিখ: 2026-09-19 • ভিত্তি: SQLite v9 (lib/db/database_helper.dart)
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
  full_name     VARCHAR(190) NOT NULL,
  role          ENUM('teacher','admin') NOT NULL DEFAULT 'teacher',
  password_hash VARCHAR(255) NOT NULL,               -- PHP password_hash() (bcrypt)
  -- ⚠️ PASSWORD_STORAGE='plain' হলে এখানে মানুষ-পাঠ্য কপিও রাখা হয় (অফিস থেকে
  -- শিক্ষককে দেখানোর সুবিধা); সেটি বন্ধ থাকলে এই কলাম NULL-ই থাকে।
  password_plain VARCHAR(190) NULL,
  created_at    DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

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
  KEY idx_students_class (class_name),
  KEY idx_students_forik (class_name, forik_no),
  KEY idx_students_year  (dakhila_year)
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
