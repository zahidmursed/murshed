-- ═══════════════════════════════════════════════════════
-- Jamiatussunnah Apps — Patch 2026-11-16 to 2026-11-18
-- লাইভ DB-তে রান করুন (phpMyAdmin বা CLI)
-- ═══════════════════════════════════════════════════════


-- ── migration-accounts-20261116.sql ──
-- ===========================================================================
-- migration-accounts-20261116.sql — ধাপ ২: হিসাব ও চাঁদা (নতুন টেবিল)
--
-- কোথায় চালাবেন: phpMyAdmin → লাইভ ডাটাবেজ → Import (এই ফাইল)।
-- কতটা নিরাপদ: সব `CREATE TABLE IF NOT EXISTS` — আগে থেকে থাকলে কিছু বদলায়
--   না; কোনো পুরোনো টেবিল/কলাম মোছে না। খাত-সিড `ON DUPLICATE KEY` — দুইবার
--   চালালেও ডুপ্লিকেট হয় না। কোনো ডেটা মুছে না।
--
-- ⚠️ এই ফাইল **আমি চালাইনি** — ক্রেডেনশিয়াল/অপরিবর্তনীয় কাজ আপনার হাতে।
--
-- চালানোর পর যাচাই (phpMyAdmin → SQL):
--   SHOW TABLES LIKE 'acc_%';
--   SELECT kind, COUNT(*) FROM acc_categories GROUP BY kind;
-- প্রত্যাশিত: ৬টি টেবিল (acc_accounts, acc_categories, acc_campaigns,
--   acc_campaign_students, acc_entries, acc_seq) ও ১৩টি ডিফল্ট খাত।
-- ===========================================================================

SET NAMES utf8mb4;

CREATE TABLE IF NOT EXISTS acc_accounts (
  id             INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  kind           ENUM('room','person','treasury','bank') NOT NULL,
  name           VARCHAR(190) NOT NULL,
  class_name     VARCHAR(150) NULL,
  forik_no       VARCHAR(32)  NULL,
  custodian_name VARCHAR(190) NULL,
  custodian_mobile VARCHAR(32) NULL,
  person_mobile  VARCHAR(32)  NULL,
  teacher_uid    INT          NULL,
  opening_balance DECIMAL(12,2) NOT NULL DEFAULT 0,
  opening_date   DATE          NULL,
  is_active      TINYINT       NOT NULL DEFAULT 1,
  sort           INT           NOT NULL DEFAULT 0,
  note           VARCHAR(255)  NULL,
  created_at     DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at     DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP
                 ON UPDATE CURRENT_TIMESTAMP,
  UNIQUE KEY uq_acc_room (kind, class_name, forik_no),
  KEY idx_acc_kind (kind, is_active),
  KEY idx_acc_teacher (teacher_uid)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS acc_categories (
  id        INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  kind      ENUM('income','expense','transfer') NOT NULL,
  name      VARCHAR(190) NOT NULL,
  parent_id INT UNSIGNED NULL,
  is_system TINYINT NOT NULL DEFAULT 0,
  is_active TINYINT NOT NULL DEFAULT 1,
  sort      INT NOT NULL DEFAULT 0,
  note      VARCHAR(255) NULL,
  created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP
             ON UPDATE CURRENT_TIMESTAMP,
  UNIQUE KEY uq_acc_cat (kind, name),
  KEY idx_acc_cat_parent (parent_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS acc_campaigns (
  id             INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  title          VARCHAR(190) NOT NULL,
  category_id    INT UNSIGNED NOT NULL,
  scope          ENUM('all','class','room') NOT NULL DEFAULT 'all',
  class_name     VARCHAR(150) NULL,
  forik_no       VARCHAR(32)  NULL,
  default_amount DECIMAL(12,2) NOT NULL DEFAULT 0,
  starts_on      DATE NULL,
  ends_on        DATE NULL,
  is_closed      TINYINT NOT NULL DEFAULT 0,
  note           VARCHAR(255) NULL,
  created_by     CHAR(36) NULL,
  created_at     DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at     DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP
                 ON UPDATE CURRENT_TIMESTAMP,
  KEY idx_acc_camp_cat (category_id, is_closed),
  KEY idx_acc_camp_scope (scope, class_name, forik_no)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS acc_campaign_students (
  id          BIGINT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  campaign_id INT UNSIGNED NOT NULL,
  dakhila     VARCHAR(64) NOT NULL,
  expected_amount DECIMAL(12,2) NOT NULL,
  note        VARCHAR(255) NULL,
  created_at  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE KEY uq_acc_camp_stu (campaign_id, dakhila),
  KEY idx_acc_camp_stu_dk (dakhila),
  CONSTRAINT fk_acc_camp_stu_camp FOREIGN KEY (campaign_id)
    REFERENCES acc_campaigns(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS acc_entries (
  id              BIGINT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  entry_date      DATE NOT NULL,
  category_id     INT UNSIGNED NOT NULL,
  from_account_id INT UNSIGNED NULL,
  to_account_id   INT UNSIGNED NULL,
  campaign_id     INT UNSIGNED NULL,
  dakhila         VARCHAR(64) NULL,
  amount          DECIMAL(12,2) NOT NULL,
  method          ENUM('cash','bkash','bank','cheque','other') NOT NULL DEFAULT 'cash',
  ref_no          VARCHAR(64) NULL,
  receipt_no      VARCHAR(32) NULL,
  voucher_no      VARCHAR(32) NULL,
  note            VARCHAR(255) NULL,
  paid_to         VARCHAR(190) NULL,
  approved_by     VARCHAR(190) NULL,
  client_uuid     CHAR(36) NULL,
  created_by      CHAR(36) NULL,
  created_at      DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  voided_at       DATETIME NULL,
  voided_by       CHAR(36) NULL,
  void_reason     VARCHAR(255) NULL,
  UNIQUE KEY uq_acc_client (client_uuid),
  UNIQUE KEY uq_acc_receipt (receipt_no),
  UNIQUE KEY uq_acc_voucher (voucher_no),
  KEY idx_acc_entry_date (entry_date),
  KEY idx_acc_entry_cat (category_id, entry_date),
  KEY idx_acc_entry_to (to_account_id, entry_date),
  KEY idx_acc_entry_from (from_account_id, entry_date),
  KEY idx_acc_entry_camp (campaign_id),
  KEY idx_acc_entry_stu (dakhila, category_id),
  CONSTRAINT fk_acc_entry_cat  FOREIGN KEY (category_id)     REFERENCES acc_categories(id),
  CONSTRAINT fk_acc_entry_from FOREIGN KEY (from_account_id) REFERENCES acc_accounts(id),
  CONSTRAINT fk_acc_entry_to   FOREIGN KEY (to_account_id)   REFERENCES acc_accounts(id),
  CONSTRAINT fk_acc_entry_camp FOREIGN KEY (campaign_id)     REFERENCES acc_campaigns(id) ON DELETE SET NULL,
  CONSTRAINT fk_acc_entry_user FOREIGN KEY (created_by)      REFERENCES users(id) ON DELETE SET NULL,
  CONSTRAINT fk_acc_entry_vuser FOREIGN KEY (voided_by)      REFERENCES users(id) ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS acc_seq (
  ym           CHAR(6) NOT NULL PRIMARY KEY,
  receipt_last INT NOT NULL DEFAULT 0,
  voucher_last INT NOT NULL DEFAULT 0
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ডিফল্ট খাত (চাইলে পরে প্যানেল থেকে নিষ্ক্রিয়/নতুন যোগ করা যায়)
INSERT INTO acc_categories (kind, name, is_system, sort) VALUES
  ('income',  'মাসিক ফি',        1, 10),
  ('income',  'ভর্তি ফি',         1, 20),
  ('income',  'খাবার চাঁদা',      1, 30),
  ('income',  'ঈদ/উৎসব চাঁদা',   1, 40),
  ('income',  'দান/সদকা',         1, 50),
  ('income',  'অন্যান্য জমা',     1, 90),
  ('expense', 'শিক্ষক বেতন',      1, 10),
  ('expense', 'বিদ্যুৎ/ইউটিলিটি', 1, 20),
  ('expense', 'মেরামত/নির্মাণ',   1, 30),
  ('expense', 'খাবার/রান্না',     1, 40),
  ('expense', 'আনুষঙ্গিক',        1, 50),
  ('expense', 'অন্যান্য খরচ',     1, 90),
  ('transfer','হস্তান্তর',         1, 10)
ON DUPLICATE KEY UPDATE is_system = 1;

-- বিদ্যমান ডাটাবেজে paid_to এবং approved_by কলাম যোগ (যদি আগে না থাকে)
SET @has_paid_to = (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'acc_entries' AND COLUMN_NAME = 'paid_to');
SET @sql_pt = IF(@has_paid_to = 0, 'ALTER TABLE acc_entries ADD COLUMN paid_to VARCHAR(190) NULL AFTER note', 'SELECT 1');
PREPARE stmt_pt FROM @sql_pt; EXECUTE stmt_pt; DEALLOCATE PREPARE stmt_pt;

SET @has_appr = (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'acc_entries' AND COLUMN_NAME = 'approved_by');
SET @sql_ap = IF(@has_appr = 0, 'ALTER TABLE acc_entries ADD COLUMN approved_by VARCHAR(190) NULL AFTER paid_to', 'SELECT 1');
PREPARE stmt_ap FROM @sql_ap; EXECUTE stmt_ap; DEALLOCATE PREPARE stmt_ap;


-- ── migration-feedback-routine-20261117.sql ──
-- ============================================================================
-- মাইগ্রেশন: অভিযোগ ও পরামর্শ (feedbacks) এবং ক্লাসের সময়-সূচী (routines)
-- তারিখ: 2026-11-17
-- সেফটি: CREATE TABLE IF NOT EXISTS — কোনো পুরোনো ডেটা/টেবিল মুছে না।
-- ============================================================================

CREATE TABLE IF NOT EXISTS feedbacks (
  id              INT AUTO_INCREMENT PRIMARY KEY,
  tracking_code   VARCHAR(32)  NOT NULL UNIQUE,
  type            VARCHAR(20)  NOT NULL DEFAULT 'complaint', -- complaint | suggestion
  category        VARCHAR(50)  NOT NULL DEFAULT 'general',   -- academic | mess | discipline | admin | general
  is_anonymous    TINYINT(1)   NOT NULL DEFAULT 0,
  user_id         VARCHAR(64)  NULL,
  user_name       VARCHAR(190) NULL,
  user_phone      VARCHAR(32)  NULL,
  title           VARCHAR(190) NOT NULL,
  description     TEXT         NOT NULL,
  attachment_path VARCHAR(255) NULL,
  status          VARCHAR(20)  NOT NULL DEFAULT 'pending',   -- pending | in_review | resolved | closed
  admin_note      TEXT         NULL,
  created_at      DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at      DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  KEY idx_fb_user    (user_id),
  KEY idx_fb_status  (status),
  KEY idx_fb_created (created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `class_routine_time` (
  `id` int(11) NOT NULL AUTO_INCREMENT,
  `routine_time_start` time DEFAULT NULL,
  `routine_time_end` time DEFAULT NULL,
  `routine_bell` varchar(50) NOT NULL,
  `sl` int(11) NOT NULL,
  `admissionyear` year(4) NOT NULL DEFAULT 2027,
  `madrasa_code` tinyint(1) NOT NULL DEFAULT 1,
  `gender` tinyint(1) NOT NULL DEFAULT 0,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8 COLLATE=utf8_unicode_ci;

INSERT INTO `class_routine_time` (`id`, `routine_time_start`, `routine_time_end`, `routine_bell`, `sl`, `admissionyear`, `madrasa_code`, `gender`) VALUES
(10, '09:00:00', '09:45:00', '১ম ঘণ্টা', 1, '2027', 1, 0),
(11, '09:45:00', '10:30:00', '2য় ঘণ্টা', 2, '2027', 1, 0),
(12, '10:30:00', '11:15:00', '3য় ঘন্টা', 3, '2027', 1, 0),
(13, '11:15:00', '12:00:00', '৪র্থ ঘণ্টা', 4, '2027', 1, 0),
(14, '12:00:00', '12:45:00', '৫ম ঘণ্টা', 5, '2027', 1, 0),
(15, '14:15:00', '15:00:00', '৬ষ্ঠ ঘণ্টা', 6, '2027', 1, 0),
(16, '15:00:00', '15:45:00', '৭ম ঘণ্টা', 7, '2027', 1, 0),
(17, '15:45:00', '16:30:00', '8ম ঘণ্টা', 8, '2027', 1, 0),
(18, '19:00:00', '19:45:00', '9ম ঘণ্টা', 9, '2027', 1, 0),
(19, '19:45:00', '20:30:00', '10ম ঘণ্টা', 10, '2027', 1, 0),
(20, '20:30:00', '21:15:00', '১১তম ঘণ্টা', 11, '2027', 1, 0),
(21, '14:15:00', '15:45:00', '৬ষ্ঠ ঘণ্টা ও ৭ম ঘণ্টা', 12, '2027', 1, 0),
(22, '18:00:00', '19:30:00', '১ বাদ মাগরিব', 21, '2027', 1, 0),
(23, '20:00:00', '21:30:00', '২ বাদ এশা', 22, '2027', 1, 0),
(24, '06:00:00', '07:15:00', '৩ বাদ ফজর', 23, '2027', 1, 0),
(25, '07:15:00', '08:30:00', '৪ বাদ ফজর', 24, '2027', 1, 0),
(26, '14:00:00', '15:30:00', '৫ বাদ যোহর', 25, '2027', 1, 0),
(27, '18:00:00', '19:30:00', 'বাদ মাগরিব', 38, '2027', 1, 0),
(28, '06:00:00', '07:30:00', 'বাদ ফজর', 39, '2027', 1, 0),
(29, '09:00:00', '11:30:00', 'বেলা', 40, '2027', 1, 0),
(30, '14:00:00', '15:30:00', 'বাদ যোহর', 41, '2027', 1, 0),
(31, '15:45:00', '16:45:00', 'বিকাল', 42, '2027', 1, 0)
ON DUPLICATE KEY UPDATE routine_time_start=VALUES(routine_time_start), routine_time_end=VALUES(routine_time_end), routine_bell=VALUES(routine_bell), sl=VALUES(sl);

CREATE TABLE IF NOT EXISTS routine_periods (
  id          INT AUTO_INCREMENT PRIMARY KEY,
  period_no   INT         NOT NULL,
  period_name VARCHAR(64) NOT NULL,
  start_time  VARCHAR(10) NOT NULL,
  end_time    VARCHAR(10) NOT NULL,
  is_break    TINYINT(1)  NOT NULL DEFAULT 0,
  sort_order  INT         NOT NULL DEFAULT 0,
  KEY idx_rp_sort (sort_order)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS class_routines (
  id            INT AUTO_INCREMENT PRIMARY KEY,
  day_of_week   VARCHAR(16)  NOT NULL DEFAULT 'all',
  class_name    VARCHAR(150) NOT NULL,
  forik_no      VARCHAR(32)  NOT NULL DEFAULT '',
  period_id     INT          NOT NULL,
  subject_name  VARCHAR(190) NOT NULL,
  teacher_name  VARCHAR(190) NOT NULL DEFAULT '',
  teacher_phone VARCHAR(32)  NULL,
  room_no       VARCHAR(32)  NULL,
  note          VARCHAR(255) NULL,
  created_at    DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at    DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  UNIQUE KEY uniq_class_forik_period (class_name, forik_no, period_id),
  KEY idx_cr_lookup  (day_of_week, class_name, forik_no),
  KEY idx_cr_teacher (teacher_name)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ── v104 patch: routine_bell কলাম varchar(20) → varchar(50) [2026-11-18] ───
-- (পুরানো ইনস্টলে ALTER, নতুনে CREATE TABLE-এ সরাসরি varchar(50) থাকবে)
ALTER TABLE class_routine_time
  MODIFY COLUMN routine_bell varchar(50) NOT NULL DEFAULT '';

-- ৬ষ্ঠ ও ৭ম মিলিত পিরিয়ডের সংশোধিত নাম (id=21)
UPDATE class_routine_time
  SET routine_bell = '৬ষ্ঠ ঘণ্টা ও ৭ম ঘণ্টা'
  WHERE id = 21 AND char_length(routine_bell) < 10;

