-- ===========================================================================
-- migration-accounts-full-install.sql — হিসাব ও চাঁদা মডিউলের সম্পূর্ণ ইনস্টল
--
-- ব্যবহারের নিয়ম (cPanel → phpMyAdmin → আপনার ডাটাবেজ → SQL ট্যাব → Paste → Go):
--   ১. পুরোনো কোনো অসঙ্গতিপূর্ণ acc_* টেবিল থাকলে তা নিরাপদে সরিয়ে নতুন স্কিমা বসায়।
--   ২. ৫টি প্রয়োজনীয় টেবিল তৈরি করে:
--      - acc_accounts (রুম ও কেন্দ্রীয় তহবিল)
--      - acc_categories (আদায় ও ব্যয়ের খাত)
--      - acc_campaigns (চাঁদা/ফি ক্যাম্পেইন)
--      - acc_campaign_students (ছাত্রভিত্তিক চাঁদার হার)
--      - acc_entries (দৈনন্দিন জমা ও খরচের মূল লেজার)
--   ৩. ১৩টি ডিফল্ট খাত ও ১টি কেন্দ্রীয় তহবিল সিড করে।
-- ===========================================================================

SET NAMES utf8mb4;
SET @OLD_FOREIGN_KEY_CHECKS = @@FOREIGN_KEY_CHECKS;
SET FOREIGN_KEY_CHECKS = 0;

-- পুরোনো টেবিল অপসারণ
DROP TABLE IF EXISTS `acc_entries`;
DROP TABLE IF EXISTS `acc_campaign_students`;
DROP TABLE IF EXISTS `acc_campaigns`;
DROP TABLE IF EXISTS `acc_categories`;
DROP TABLE IF EXISTS `acc_accounts`;
DROP TABLE IF EXISTS `acc_seq`;

SET FOREIGN_KEY_CHECKS = @OLD_FOREIGN_KEY_CHECKS;

-- ১. রুম ও কেন্দ্রীয় তহবিল
CREATE TABLE `acc_accounts` (
  `id` int UNSIGNED NOT NULL AUTO_INCREMENT,
  `kind` enum('room','fund') NOT NULL DEFAULT 'room',
  `class_name` varchar(150) NOT NULL DEFAULT '',
  `forik_no` varchar(32) NOT NULL DEFAULT '',
  `name` varchar(190) NOT NULL,
  `custodian_name` varchar(190) DEFAULT NULL,
  `is_active` tinyint NOT NULL DEFAULT 1,
  `created_at` datetime NOT NULL DEFAULT current_timestamp(),
  `updated_at` datetime NOT NULL DEFAULT current_timestamp() ON UPDATE current_timestamp(),
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_acc_room` (`kind`,`class_name`,`forik_no`),
  UNIQUE KEY `uq_acc_name` (`name`),
  KEY `idx_acc_kind` (`kind`,`is_active`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ২. আদায় ও ব্যয়ের খাত
CREATE TABLE `acc_categories` (
  `id` int UNSIGNED NOT NULL AUTO_INCREMENT,
  `kind` enum('income','expense') NOT NULL,
  `name` varchar(150) NOT NULL,
  `is_active` tinyint NOT NULL DEFAULT 1,
  `sort` int NOT NULL DEFAULT 0,
  `created_at` datetime NOT NULL DEFAULT current_timestamp(),
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_acc_cat` (`kind`,`name`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ৩. চাঁদা/ফি ক্যাম্পেইন
CREATE TABLE `acc_campaigns` (
  `id` int UNSIGNED NOT NULL AUTO_INCREMENT,
  `title` varchar(190) NOT NULL,
  `category_id` int UNSIGNED NOT NULL,
  `default_amount` decimal(10,2) NOT NULL DEFAULT 0.00,
  `scope` enum('all','class','room') NOT NULL DEFAULT 'all',
  `class_name` varchar(150) NOT NULL DEFAULT '',
  `forik_no` varchar(32) NOT NULL DEFAULT '',
  `starts_on` date DEFAULT NULL,
  `ends_on` date DEFAULT NULL,
  `is_closed` tinyint NOT NULL DEFAULT 0,
  `created_at` datetime NOT NULL DEFAULT current_timestamp(),
  PRIMARY KEY (`id`),
  KEY `idx_acc_camp_cat` (`category_id`),
  KEY `idx_acc_camp_scope` (`scope`,`class_name`,`forik_no`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ৪. ছাত্রভিত্তিক চাঁদার হার
CREATE TABLE `acc_campaign_students` (
  `campaign_id` int UNSIGNED NOT NULL,
  `dakhila` varchar(64) NOT NULL,
  `expected_amount` decimal(10,2) NOT NULL DEFAULT 0.00,
  PRIMARY KEY (`campaign_id`,`dakhila`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ৫. মূল লেজার / এন্ট্রি
CREATE TABLE `acc_entries` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `entry_date` date NOT NULL,
  `kind` enum('income','expense') NOT NULL,
  `category_id` int UNSIGNED NOT NULL,
  `campaign_id` int UNSIGNED DEFAULT NULL,
  `dakhila` varchar(64) NOT NULL DEFAULT '',
  `account_id` int UNSIGNED NOT NULL,
  `amount` decimal(10,2) NOT NULL DEFAULT 0.00,
  `note` varchar(190) DEFAULT NULL,
  `created_by` char(36) DEFAULT NULL,
  `created_at` datetime NOT NULL DEFAULT current_timestamp(),
  `voided_at` datetime DEFAULT NULL,
  `voided_by` char(36) DEFAULT NULL,
  `void_reason` varchar(190) DEFAULT NULL,
  PRIMARY KEY (`id`),
  KEY `idx_acc_e_date` (`entry_date`),
  KEY `idx_acc_e_acct` (`account_id`,`entry_date`),
  KEY `idx_acc_e_cat` (`category_id`,`entry_date`),
  KEY `idx_acc_e_camp` (`campaign_id`,`dakhila`),
  KEY `idx_acc_e_stu` (`dakhila`,`entry_date`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ডিফল্ট খাতসমূহ সিড
INSERT INTO `acc_categories` (`kind`,`name`,`sort`) VALUES
  ('income','মাসিক ফি',10),
  ('income','ভর্তি ফি',20),
  ('income','খাবার চাঁদা',30),
  ('income','ঈদ/উৎসব চাঁদা',40),
  ('income','দান/সদকা',50),
  ('income','অন্যান্য জমা',60),
  ('expense','বিদ্যুৎ',10),
  ('expense','খাবার',20),
  ('expense','নির্মাণ/মেরামত',30),
  ('expense','শিক্ষা-সামগ্রী',40),
  ('expense','যাতায়াত',50),
  ('expense','বেতন',60),
  ('expense','অন্যান্য খরচ',70)
ON DUPLICATE KEY UPDATE `name` = VALUES(`name`);

-- কেন্দ্রীয় তহবিল সিড
INSERT INTO `acc_accounts` (`kind`,`class_name`,`forik_no`,`name`)
VALUES ('fund','','','কেন্দ্রীয় তহবিল')
ON DUPLICATE KEY UPDATE `name` = VALUES(`name`);

-- যাচাই (প্রত্যাশিত: ৫টি টেবিল)
SHOW TABLES LIKE 'acc\_%';
