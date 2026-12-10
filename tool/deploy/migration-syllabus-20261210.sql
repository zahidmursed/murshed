-- =============================================================================
-- মাইগ্রেশন: পাঠ্যসূচি (সিলেবাস) — ক্লাসভিত্তিক PDF
-- তারিখ: ২০২৬-১২-১০
--
-- চালানো (পুরনো ইনস্টলে):  mysql -u root dakhila_camera < tool/deploy/migration-syllabus-20261210.sql
-- অথবা phpMyAdmin → Import। **idempotent** — দ্বিতীয়বার চালালে কিছুই ভাঙে না।
--
-- ⚠️ ক্যানোনিক্যাল `server/schema.sql`-এ টেবিলটি ইতিমধ্যে যোগ করা হয়েছে
--    (ফ্রেশ ইনস্টলে এই ফাইল লাগবে না)। শুধু লাইভ/পুরনো ইনস্টলের জন্য।
-- =============================================================================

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

-- আপলোড-ফোল্ডার (PHP নিজেও বানায়, তবে আগে থেকে থাকলে সুবিধা)
-- নোট: MySQL ডিস্কে ফোল্ডার বানাতে পারে না — `admin/syllabus.php` প্রথম
-- আপলোডেই `uploads/syllabus/` তৈরি করে নেয়। কিছু করার দরকার নেই।
