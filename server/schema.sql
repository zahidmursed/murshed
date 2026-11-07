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
  username      VARCHAR(64)  NULL UNIQUE,
  full_name     VARCHAR(190) NOT NULL,
  role          ENUM('teacher','admin') NOT NULL DEFAULT 'teacher',
  password_hash VARCHAR(255) NOT NULL,               -- PHP password_hash() (bcrypt)
  -- ⚠️ PASSWORD_STORAGE='plain' হলে এখানে মানুষ-পাঠ্য কপিও রাখা হয় (অফিস থেকে
  -- শিক্ষককে দেখানোর সুবিধা); সেটি বন্ধ থাকলে এই কলাম NULL-ই থাকে।
  password_plain VARCHAR(190) NULL,
  created_at    DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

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
  created_by   CHAR(36)    NULL,
  created_at   DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP,
  last_msg_seq BIGINT      NOT NULL DEFAULT 0,
  UNIQUE KEY uq_conv_pair (user_a, user_b),
  KEY idx_conv_kind (kind, last_msg_seq),
  CONSTRAINT fk_conv_a FOREIGN KEY (user_a) REFERENCES users(id) ON DELETE CASCADE,
  CONSTRAINT fk_conv_b FOREIGN KEY (user_b) REFERENCES users(id) ON DELETE CASCADE,
  CONSTRAINT fk_conv_by FOREIGN KEY (created_by) REFERENCES users(id) ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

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