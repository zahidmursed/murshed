-- ============================================================================
-- মাইগ্রেশন: ব্যবহারকারী ও প্রোফাইল ব্যবস্থাপনা (User & Profile Management)
-- তারিখ: ২০২৬-১১-১৮ · DB: dakhila_camera (MariaDB 10.4 / MySQL 5.7+)
--
-- ⚠️ আগে DB-এর পূর্ণ ব্যাকআপ নিন। লাইভে চালাবেন আপনি।
--
-- যোগ হচ্ছে (সব additive — কোনো পুরোনো ডেটা/কলাম মোছে না):
--   users.last_login_at / last_login_ip / must_change_password
--   users.suspend_reason / suspended_at / suspended_by / archived_at
--   user_audit              — কে কখন কার অ্যাকাউন্টে কী করল
--   password_reset_requests — SMTP নেই, তাই অ্যাডমিন-ইস্যুড রিসেট-আবেদন
--
-- দুইবার চালালেও নিরাপদ: কলাম/ইনডেক্স information_schema-গার্ডে,
-- টেবিল CREATE TABLE IF NOT EXISTS।
-- চালানোর পর যাচাই: php tool/user-mgmt-check.php
-- ============================================================================

SET NAMES utf8mb4;

-- ---------------------------------------------------------------------------
-- ১. users — লগইন/সাসপেনশন/আর্কাইভ/বাধ্যতামূলক-পরিবর্তন
-- ---------------------------------------------------------------------------
SET @add := IF((SELECT COUNT(*) FROM information_schema.COLUMNS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'users'
                   AND COLUMN_NAME = 'last_login_at') = 0,
  "ALTER TABLE users ADD COLUMN last_login_at DATETIME NULL AFTER is_suspended",
  'DO 0');
PREPARE st FROM @add; EXECUTE st; DEALLOCATE PREPARE st;

SET @add := IF((SELECT COUNT(*) FROM information_schema.COLUMNS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'users'
                   AND COLUMN_NAME = 'last_login_ip') = 0,
  "ALTER TABLE users ADD COLUMN last_login_ip VARCHAR(45) NULL AFTER last_login_at",
  'DO 0');
PREPARE st FROM @add; EXECUTE st; DEALLOCATE PREPARE st;

SET @add := IF((SELECT COUNT(*) FROM information_schema.COLUMNS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'users'
                   AND COLUMN_NAME = 'must_change_password') = 0,
  "ALTER TABLE users ADD COLUMN must_change_password TINYINT(1) NOT NULL DEFAULT 0 AFTER last_login_ip",
  'DO 0');
PREPARE st FROM @add; EXECUTE st; DEALLOCATE PREPARE st;

SET @add := IF((SELECT COUNT(*) FROM information_schema.COLUMNS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'users'
                   AND COLUMN_NAME = 'suspend_reason') = 0,
  "ALTER TABLE users ADD COLUMN suspend_reason VARCHAR(255) NULL AFTER must_change_password",
  'DO 0');
PREPARE st FROM @add; EXECUTE st; DEALLOCATE PREPARE st;

SET @add := IF((SELECT COUNT(*) FROM information_schema.COLUMNS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'users'
                   AND COLUMN_NAME = 'suspended_at') = 0,
  "ALTER TABLE users ADD COLUMN suspended_at DATETIME NULL AFTER suspend_reason",
  'DO 0');
PREPARE st FROM @add; EXECUTE st; DEALLOCATE PREPARE st;

SET @add := IF((SELECT COUNT(*) FROM information_schema.COLUMNS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'users'
                   AND COLUMN_NAME = 'suspended_by') = 0,
  "ALTER TABLE users ADD COLUMN suspended_by CHAR(36) NULL AFTER suspended_at",
  'DO 0');
PREPARE st FROM @add; EXECUTE st; DEALLOCATE PREPARE st;

SET @add := IF((SELECT COUNT(*) FROM information_schema.COLUMNS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'users'
                   AND COLUMN_NAME = 'archived_at') = 0,
  "ALTER TABLE users ADD COLUMN archived_at DATETIME NULL AFTER suspended_by",
  'DO 0');
PREPARE st FROM @add; EXECUTE st; DEALLOCATE PREPARE st;

SET @idx := IF((SELECT COUNT(*) FROM information_schema.STATISTICS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'users'
                   AND INDEX_NAME = 'idx_users_archived') = 0,
  'ALTER TABLE users ADD KEY idx_users_archived (archived_at)',
  'DO 0');
PREPARE st FROM @idx; EXECUTE st; DEALLOCATE PREPARE st;

-- ---------------------------------------------------------------------------
-- ২. user_audit — ইউজার-অ্যাকশনের অডিট (ছাত্র-অডিট `student_audit` আলাদা)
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

-- ---------------------------------------------------------------------------
-- ৩. password_reset_requests — SMTP-বিহীন রিসেট-আবেদন-কিউ
--    user_id NULL = ওই ইমেইলে অ্যাকাউন্ট নেই (enumeration ঠেকাতে একই উত্তর)
-- ---------------------------------------------------------------------------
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

-- IP-ভিত্তিক থ্রোটল (ঘণ্টায় ৫টি আবেদন) — অজানা ইমেইলও আবেদন-সারি পায় না,
-- তাই ইমেইল-ছাড়া হালকা কাউন্টার আলাদা রাখা হলো।
CREATE TABLE IF NOT EXISTS password_reset_attempts (
  id         BIGINT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  request_ip VARCHAR(45) NOT NULL,
  created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY idx_pra_ip (request_ip, created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ============================================================================
-- প্রত্যাশিত: users-এ ৭ নতুন কলাম + ১ ইনডেক্স; ২টি নতুন টেবিল।
-- গেট: php tool/user-mgmt-check.php
-- ============================================================================
