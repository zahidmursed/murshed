-- ---------------------------------------------------------------------------
-- remove-accounts-20261119.sql — হিসাব ও চাঁদা মডিউল সম্পূর্ণ বাদ (DB পক্ষ)
--
-- ⚠️ ধ্বংসাত্মক: নিচের ছয়টি টেবিল ও তাদের সব ডেটা স্থায়ীভাবে মুছে যায়।
--    চালানোর আগে অবশ্যই ব্যাকআপ নিন (phpMyAdmin → Export → এই ৬টি টেবিল:
--    acc_accounts, acc_categories, acc_campaigns, acc_campaign_students,
--    acc_entries, acc_seq → SQL ফরম্যাটে Go)। ব্যাকআপ ফাইল নিরাপদে রাখুন।
--
-- ইডেম্পোটেন্ট: DROP TABLE IF EXISTS — একাধিকবার চালালেও ক্ষতি নেই।
-- FK-নির্ভরতা এড়াতে child→parent ক্রমে মোছা হয়; FOREIGN_KEY_CHECKS সাময়িক বন্ধ।
--
-- চালানো (লাইভ cPanel → phpMyAdmin → SQL ট্যাব → এই ফাইলের বিষয়বস্তু → Go):
--   ব্যবহারকারী নিজে চালাবেন। কোনো অ্যাপ/স্ক্রিপ্ট লাইভে এটি চালায় না।
--
-- ফাইল-পক্ষ (আলাদা ধাপ, cPanel File Manager): নিচের ফাইলগুলো মুছুন —
--   admin/accounts.php
--   admin/account_entry.php
--   admin/account_entry-2.php        (যদি থাকে)
--   admin/account_report.php
--   admin/_accounts_query.php
--   api/accounts_pull.php
--   api/account_entry_save.php
-- এবং আপলোড করুন হালনাগাদ admin/index.php, admin/_layout.php, admin/style.css
-- (হোস্টিং-জিপ থেকে; হিসাব-KPI/নেভ/CSS বাদ)। পুরো জিপ Extract করলেই হয়।
-- ---------------------------------------------------------------------------

SET @OLD_FOREIGN_KEY_CHECKS = @@FOREIGN_KEY_CHECKS;
SET FOREIGN_KEY_CHECKS = 0;

DROP TABLE IF EXISTS `acc_entries`;
DROP TABLE IF EXISTS `acc_campaign_students`;
DROP TABLE IF EXISTS `acc_campaigns`;
DROP TABLE IF EXISTS `acc_categories`;
DROP TABLE IF EXISTS `acc_accounts`;
DROP TABLE IF EXISTS `acc_seq`;

SET FOREIGN_KEY_CHECKS = @OLD_FOREIGN_KEY_CHECKS;

-- যাচাই (প্রত্যাশিত: ০টি সারি):
--   SHOW TABLES LIKE 'acc\_%';
-- অথবা:
--   SELECT TABLE_NAME FROM information_schema.TABLES
--    WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME LIKE 'acc\_%';