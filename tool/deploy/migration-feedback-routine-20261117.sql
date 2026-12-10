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
