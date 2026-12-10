
/*!40101 SET @OLD_CHARACTER_SET_CLIENT=@@CHARACTER_SET_CLIENT */;
/*!40101 SET @OLD_CHARACTER_SET_RESULTS=@@CHARACTER_SET_RESULTS */;
/*!40101 SET @OLD_COLLATION_CONNECTION=@@COLLATION_CONNECTION */;
/*!40101 SET NAMES utf8mb4 */;
/*!40103 SET @OLD_TIME_ZONE=@@TIME_ZONE */;
/*!40103 SET TIME_ZONE='+00:00' */;
/*!40014 SET @OLD_UNIQUE_CHECKS=@@UNIQUE_CHECKS, UNIQUE_CHECKS=0 */;
/*!40014 SET @OLD_FOREIGN_KEY_CHECKS=@@FOREIGN_KEY_CHECKS, FOREIGN_KEY_CHECKS=0 */;
/*!40101 SET @OLD_SQL_MODE=@@SQL_MODE, SQL_MODE='NO_AUTO_VALUE_ON_ZERO' */;
/*!40111 SET @OLD_SQL_NOTES=@@SQL_NOTES, SQL_NOTES=0 */;
DROP TABLE IF EXISTS `admin_saved_views`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8 */;
CREATE TABLE `admin_saved_views` (
  `id` int(11) NOT NULL AUTO_INCREMENT,
  `user_id` char(36) NOT NULL,
  `page` varchar(32) NOT NULL,
  `name` varchar(80) NOT NULL,
  `query` text NOT NULL,
  `created_at` datetime NOT NULL DEFAULT current_timestamp(),
  PRIMARY KEY (`id`),
  KEY `idx_sv_user` (`user_id`,`page`)
) ENGINE=InnoDB AUTO_INCREMENT=2 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `announcements`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8 */;
CREATE TABLE `announcements` (
  `id` int(11) NOT NULL AUTO_INCREMENT,
  `title` varchar(190) NOT NULL,
  `body` text NOT NULL,
  `priority` enum('normal','urgent') NOT NULL DEFAULT 'normal',
  `is_active` tinyint(1) NOT NULL DEFAULT 1,
  `created_by` char(36) DEFAULT NULL,
  `created_at` datetime NOT NULL DEFAULT current_timestamp(),
  `updated_at` datetime NOT NULL DEFAULT current_timestamp() ON UPDATE current_timestamp(),
  PRIMARY KEY (`id`),
  KEY `idx_active` (`is_active`,`priority`)
) ENGINE=InnoDB AUTO_INCREMENT=3 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `app_settings`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8 */;
CREATE TABLE `app_settings` (
  `skey` varchar(64) NOT NULL,
  `svalue` varchar(255) NOT NULL,
  `updated_at` datetime NOT NULL DEFAULT current_timestamp() ON UPDATE current_timestamp(),
  PRIMARY KEY (`skey`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `attachments`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8 */;
CREATE TABLE `attachments` (
  `id` char(36) NOT NULL,
  `conversation_id` char(36) NOT NULL,
  `uploader_user_id` char(36) NOT NULL,
  `kind` enum('image','video','audio','document') NOT NULL DEFAULT 'document',
  `file_name` varchar(190) NOT NULL,
  `mime_type` varchar(120) NOT NULL,
  `size_bytes` bigint(20) NOT NULL,
  `chunk_size` int(11) NOT NULL DEFAULT 1048576,
  `chunk_count` int(11) NOT NULL,
  `declared_sha256` char(64) DEFAULT NULL,
  `sha256` char(64) DEFAULT NULL,
  `storage_path` varchar(255) DEFAULT NULL,
  `state` enum('uploading','ready','failed','deleted') NOT NULL DEFAULT 'uploading',
  `created_at` datetime NOT NULL DEFAULT current_timestamp(),
  `updated_at` datetime NOT NULL DEFAULT current_timestamp() ON UPDATE current_timestamp(),
  `committed_at` datetime DEFAULT NULL,
  PRIMARY KEY (`id`),
  KEY `idx_att_conv` (`conversation_id`,`created_at`),
  KEY `idx_att_uploader` (`uploader_user_id`,`state`,`size_bytes`),
  KEY `idx_att_state` (`state`,`created_at`),
  CONSTRAINT `fk_att_conv` FOREIGN KEY (`conversation_id`) REFERENCES `conversations` (`id`) ON DELETE CASCADE,
  CONSTRAINT `fk_att_user` FOREIGN KEY (`uploader_user_id`) REFERENCES `users` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `attendance`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8 */;
CREATE TABLE `attendance` (
  `id` bigint(20) NOT NULL AUTO_INCREMENT,
  `att_date` date NOT NULL,
  `period` varchar(32) NOT NULL DEFAULT '',
  `dakhila` varchar(64) NOT NULL,
  `class_name` varchar(190) NOT NULL DEFAULT '',
  `forik_no` varchar(32) NOT NULL DEFAULT '',
  `status` enum('P','A','L') NOT NULL DEFAULT 'P',
  `note` varchar(190) DEFAULT NULL,
  `marked_by` char(36) DEFAULT NULL,
  `marked_at` datetime NOT NULL DEFAULT current_timestamp(),
  `updated_at` datetime NOT NULL DEFAULT current_timestamp() ON UPDATE current_timestamp(),
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_att_day` (`att_date`,`period`,`dakhila`),
  KEY `idx_att_scope` (`att_date`,`class_name`,`forik_no`),
  KEY `idx_att_student` (`dakhila`,`att_date`),
  CONSTRAINT `fk_att_student` FOREIGN KEY (`dakhila`) REFERENCES `students` (`dakhila`) ON DELETE CASCADE
) ENGINE=InnoDB AUTO_INCREMENT=193 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `auth_tokens`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8 */;
CREATE TABLE `auth_tokens` (
  `token` char(64) NOT NULL,
  `user_id` char(36) NOT NULL,
  `device_id` varchar(190) NOT NULL DEFAULT '',
  `device_manufacturer` varchar(90) DEFAULT NULL,
  `device_model` varchar(120) DEFAULT NULL,
  `android_version` varchar(24) DEFAULT NULL,
  `sdk_int` int(11) DEFAULT NULL,
  `app_version` varchar(40) DEFAULT NULL,
  `abi` varchar(40) DEFAULT NULL,
  `last_seen_at` datetime DEFAULT NULL,
  `created_at` datetime NOT NULL DEFAULT current_timestamp(),
  `expires_at` datetime NOT NULL,
  PRIMARY KEY (`token`),
  KEY `fk_token_user` (`user_id`),
  CONSTRAINT `fk_token_user` FOREIGN KEY (`user_id`) REFERENCES `users` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `call_events`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8 */;
CREATE TABLE `call_events` (
  `id` bigint(20) NOT NULL AUTO_INCREMENT,
  `call_id` char(36) NOT NULL,
  `from_state` varchar(16) NOT NULL,
  `to_state` varchar(16) NOT NULL,
  `by_user_id` char(36) DEFAULT NULL,
  `at` datetime NOT NULL DEFAULT current_timestamp(),
  PRIMARY KEY (`id`),
  KEY `idx_ev_call` (`call_id`,`at`),
  KEY `fk_ev_user` (`by_user_id`),
  CONSTRAINT `fk_ev_call` FOREIGN KEY (`call_id`) REFERENCES `call_sessions` (`id`) ON DELETE CASCADE,
  CONSTRAINT `fk_ev_user` FOREIGN KEY (`by_user_id`) REFERENCES `users` (`id`) ON DELETE SET NULL
) ENGINE=InnoDB AUTO_INCREMENT=2771 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `call_hides`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8 */;
CREATE TABLE `call_hides` (
  `call_id` char(36) NOT NULL,
  `user_id` char(36) NOT NULL,
  `created_at` datetime NOT NULL DEFAULT current_timestamp(),
  PRIMARY KEY (`call_id`,`user_id`),
  KEY `idx_call_hides_user` (`user_id`),
  CONSTRAINT `fk_ch_call` FOREIGN KEY (`call_id`) REFERENCES `call_sessions` (`id`) ON DELETE CASCADE,
  CONSTRAINT `fk_ch_user` FOREIGN KEY (`user_id`) REFERENCES `users` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `call_participants`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8 */;
CREATE TABLE `call_participants` (
  `call_id` char(36) NOT NULL,
  `user_id` char(36) NOT NULL,
  `role` enum('creator','invited') NOT NULL DEFAULT 'invited',
  `state` enum('ringing','active','declined','missed','left') NOT NULL DEFAULT 'ringing',
  `joined_at` datetime DEFAULT NULL,
  `left_at` datetime DEFAULT NULL,
  `end_reason` varchar(40) DEFAULT NULL,
  PRIMARY KEY (`call_id`,`user_id`),
  KEY `idx_cp_user` (`user_id`,`state`),
  KEY `idx_cp_call` (`call_id`,`state`),
  CONSTRAINT `fk_cp_call` FOREIGN KEY (`call_id`) REFERENCES `call_sessions` (`id`) ON DELETE CASCADE,
  CONSTRAINT `fk_cp_user` FOREIGN KEY (`user_id`) REFERENCES `users` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `call_sessions`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8 */;
CREATE TABLE `call_sessions` (
  `id` char(36) NOT NULL,
  `conversation_id` char(36) NOT NULL,
  `caller_user_id` char(36) NOT NULL,
  `callee_user_id` char(36) DEFAULT NULL,
  `mode` enum('audio','video') NOT NULL DEFAULT 'audio',
  `state` enum('ringing','active','declined','missed','canceled','ended','failed') NOT NULL DEFAULT 'ringing',
  `started_at` datetime NOT NULL DEFAULT current_timestamp(),
  `connected_at` datetime DEFAULT NULL,
  `ended_at` datetime DEFAULT NULL,
  `duration_s` int(11) NOT NULL DEFAULT 0,
  `avg_rtt_ms` int(11) DEFAULT NULL,
  `max_jitter_ms` int(11) DEFAULT NULL,
  `packet_loss` int(11) DEFAULT NULL,
  `end_reason` varchar(40) DEFAULT NULL,
  PRIMARY KEY (`id`),
  KEY `idx_cs_conv` (`conversation_id`,`started_at`),
  KEY `idx_cs_open` (`caller_user_id`,`state`),
  KEY `fk_call_to` (`callee_user_id`),
  CONSTRAINT `fk_call_conv` FOREIGN KEY (`conversation_id`) REFERENCES `conversations` (`id`) ON DELETE CASCADE,
  CONSTRAINT `fk_call_from` FOREIGN KEY (`caller_user_id`) REFERENCES `users` (`id`) ON DELETE CASCADE,
  CONSTRAINT `fk_call_to` FOREIGN KEY (`callee_user_id`) REFERENCES `users` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `call_signals`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8 */;
CREATE TABLE `call_signals` (
  `id` bigint(20) NOT NULL AUTO_INCREMENT,
  `call_id` char(36) NOT NULL,
  `conversation_id` char(36) NOT NULL,
  `to_user_id` char(36) NOT NULL,
  `event` varchar(16) NOT NULL,
  `actor_user_id` char(36) NOT NULL,
  `created_at` datetime NOT NULL DEFAULT current_timestamp(),
  `payload` mediumtext DEFAULT NULL,
  PRIMARY KEY (`id`),
  KEY `idx_sig_to` (`to_user_id`,`id`),
  KEY `idx_sig_conv` (`conversation_id`),
  KEY `fk_sig_actor` (`actor_user_id`),
  CONSTRAINT `fk_sig_actor` FOREIGN KEY (`actor_user_id`) REFERENCES `users` (`id`) ON DELETE CASCADE,
  CONSTRAINT `fk_sig_conv` FOREIGN KEY (`conversation_id`) REFERENCES `conversations` (`id`) ON DELETE CASCADE,
  CONSTRAINT `fk_sig_to` FOREIGN KEY (`to_user_id`) REFERENCES `users` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB AUTO_INCREMENT=188 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `case_notes`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8 */;
CREATE TABLE `case_notes` (
  `id` bigint(20) NOT NULL AUTO_INCREMENT,
  `dakhila` varchar(64) NOT NULL,
  `note_date` varchar(32) NOT NULL,
  `category` varchar(64) DEFAULT NULL,
  `title` varchar(190) DEFAULT NULL,
  `details` text NOT NULL,
  `created_by` char(36) DEFAULT NULL,
  `created_at` datetime NOT NULL DEFAULT current_timestamp(),
  `updated_at` datetime NOT NULL DEFAULT current_timestamp() ON UPDATE current_timestamp(),
  `deleted_at` datetime DEFAULT NULL,
  PRIMARY KEY (`id`),
  KEY `idx_notes_dakhila` (`dakhila`),
  KEY `fk_note_user` (`created_by`),
  CONSTRAINT `fk_note_student` FOREIGN KEY (`dakhila`) REFERENCES `students` (`dakhila`) ON DELETE CASCADE,
  CONSTRAINT `fk_note_user` FOREIGN KEY (`created_by`) REFERENCES `users` (`id`) ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `conversation_members`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8 */;
CREATE TABLE `conversation_members` (
  `conversation_id` char(36) NOT NULL,
  `user_id` char(36) NOT NULL,
  `member_role` enum('owner','admin','member') NOT NULL DEFAULT 'member',
  `joined_at` datetime NOT NULL DEFAULT current_timestamp(),
  `left_at` datetime DEFAULT NULL,
  `visible_from_seq` bigint(20) NOT NULL DEFAULT 0,
  `last_notified_seq` bigint(20) NOT NULL DEFAULT 0,
  `muted_until` datetime DEFAULT NULL,
  PRIMARY KEY (`conversation_id`,`user_id`),
  KEY `idx_member_user` (`user_id`,`conversation_id`),
  CONSTRAINT `fk_mem_conv` FOREIGN KEY (`conversation_id`) REFERENCES `conversations` (`id`) ON DELETE CASCADE,
  CONSTRAINT `fk_mem_user` FOREIGN KEY (`user_id`) REFERENCES `users` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `conversation_reads`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8 */;
CREATE TABLE `conversation_reads` (
  `conversation_id` char(36) NOT NULL,
  `user_id` char(36) NOT NULL,
  `read_seq` bigint(20) NOT NULL DEFAULT 0,
  `updated_at` datetime NOT NULL DEFAULT current_timestamp() ON UPDATE current_timestamp(),
  PRIMARY KEY (`conversation_id`,`user_id`),
  KEY `fk_read_user` (`user_id`),
  CONSTRAINT `fk_read_conv` FOREIGN KEY (`conversation_id`) REFERENCES `conversations` (`id`) ON DELETE CASCADE,
  CONSTRAINT `fk_read_user` FOREIGN KEY (`user_id`) REFERENCES `users` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `conversations`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8 */;
CREATE TABLE `conversations` (
  `id` char(36) NOT NULL,
  `kind` enum('direct','group') NOT NULL DEFAULT 'direct',
  `user_a` char(36) DEFAULT NULL,
  `user_b` char(36) DEFAULT NULL,
  `title` varchar(120) DEFAULT NULL,
  `is_announcement_only` tinyint(1) NOT NULL DEFAULT 0,
  `created_by` char(36) DEFAULT NULL,
  `created_at` datetime NOT NULL DEFAULT current_timestamp(),
  `last_msg_seq` bigint(20) NOT NULL DEFAULT 0,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_conv_pair` (`user_a`,`user_b`),
  KEY `idx_conv_kind` (`kind`,`last_msg_seq`),
  KEY `fk_conv_b` (`user_b`),
  KEY `fk_conv_by` (`created_by`),
  CONSTRAINT `fk_conv_a` FOREIGN KEY (`user_a`) REFERENCES `users` (`id`) ON DELETE CASCADE,
  CONSTRAINT `fk_conv_b` FOREIGN KEY (`user_b`) REFERENCES `users` (`id`) ON DELETE CASCADE,
  CONSTRAINT `fk_conv_by` FOREIGN KEY (`created_by`) REFERENCES `users` (`id`) ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `daily_stats`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8 */;
CREATE TABLE `daily_stats` (
  `stat_date` date NOT NULL,
  `students_total` int(11) NOT NULL DEFAULT 0,
  `captured` int(11) NOT NULL DEFAULT 0,
  `complete` int(11) NOT NULL DEFAULT 0,
  `docs_total` int(11) NOT NULL DEFAULT 0,
  `docs_verified` int(11) NOT NULL DEFAULT 0,
  `attendance_marked` int(11) NOT NULL DEFAULT 0,
  `photos_added` int(11) NOT NULL DEFAULT 0,
  `docs_added` int(11) NOT NULL DEFAULT 0,
  `updated_at` datetime NOT NULL DEFAULT current_timestamp() ON UPDATE current_timestamp(),
  PRIMARY KEY (`stat_date`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `documents`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8 */;
CREATE TABLE `documents` (
  `id` bigint(20) NOT NULL AUTO_INCREMENT,
  `dakhila` varchar(64) NOT NULL,
  `doc_type` enum('PHOTO','BIRTH','FORM') NOT NULL,
  `storage_path` varchar(255) NOT NULL,
  `mime_type` varchar(64) NOT NULL DEFAULT 'image/jpeg',
  `file_size` bigint(20) DEFAULT NULL,
  `file_sha256` char(64) DEFAULT NULL,
  `captured_by` char(36) DEFAULT NULL,
  `captured_at` datetime DEFAULT NULL,
  `is_verified` tinyint(4) NOT NULL DEFAULT 0,
  `verified_by` char(36) DEFAULT NULL,
  `updated_at` datetime NOT NULL DEFAULT current_timestamp() ON UPDATE current_timestamp(),
  `deleted_at` datetime DEFAULT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_doc` (`dakhila`,`doc_type`),
  KEY `idx_doc_captured` (`captured_by`),
  KEY `idx_doc_verified` (`dakhila`,`is_verified`),
  KEY `idx_dash_docs` (`deleted_at`,`doc_type`,`captured_at`),
  KEY `idx_dash_dakhila` (`dakhila`,`doc_type`),
  CONSTRAINT `fk_doc_captor` FOREIGN KEY (`captured_by`) REFERENCES `users` (`id`) ON DELETE SET NULL,
  CONSTRAINT `fk_doc_student` FOREIGN KEY (`dakhila`) REFERENCES `students` (`dakhila`) ON DELETE CASCADE
) ENGINE=InnoDB AUTO_INCREMENT=5187 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `login_attempts`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8 */;
CREATE TABLE `login_attempts` (
  `id` bigint(20) NOT NULL AUTO_INCREMENT,
  `email` varchar(190) NOT NULL,
  `ip` varchar(45) NOT NULL,
  `failed_at` datetime NOT NULL DEFAULT current_timestamp(),
  PRIMARY KEY (`id`),
  KEY `idx_la_pair` (`email`,`ip`,`failed_at`)
) ENGINE=InnoDB AUTO_INCREMENT=146 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `message_events`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8 */;
CREATE TABLE `message_events` (
  `id` bigint(20) NOT NULL AUTO_INCREMENT,
  `conversation_id` char(36) NOT NULL,
  `message_seq` bigint(20) NOT NULL,
  `message_client` char(36) DEFAULT NULL,
  `type` enum('edited','deleted') NOT NULL,
  `actor_user_id` char(36) NOT NULL,
  `created_at` datetime NOT NULL DEFAULT current_timestamp(),
  PRIMARY KEY (`id`),
  KEY `idx_evt_conv_seq` (`conversation_id`,`message_seq`),
  KEY `idx_evt_author` (`actor_user_id`),
  CONSTRAINT `fk_evt_actor` FOREIGN KEY (`actor_user_id`) REFERENCES `users` (`id`) ON DELETE CASCADE,
  CONSTRAINT `fk_evt_conv` FOREIGN KEY (`conversation_id`) REFERENCES `conversations` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB AUTO_INCREMENT=544 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `message_hides`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8 */;
CREATE TABLE `message_hides` (
  `message_id` bigint(20) NOT NULL,
  `user_id` char(36) NOT NULL,
  `created_at` datetime NOT NULL DEFAULT current_timestamp(),
  PRIMARY KEY (`message_id`,`user_id`),
  KEY `idx_hides_user` (`user_id`),
  CONSTRAINT `fk_hides_msg` FOREIGN KEY (`message_id`) REFERENCES `messages` (`id`) ON DELETE CASCADE,
  CONSTRAINT `fk_hides_user` FOREIGN KEY (`user_id`) REFERENCES `users` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `messages`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8 */;
CREATE TABLE `messages` (
  `id` bigint(20) NOT NULL AUTO_INCREMENT,
  `conversation_id` char(36) NOT NULL,
  `seq` bigint(20) NOT NULL,
  `author_user_id` char(36) NOT NULL,
  `client_msg_id` char(36) NOT NULL,
  `kind` enum('text','system','attachment') NOT NULL DEFAULT 'text',
  `body` text DEFAULT NULL,
  `attachment_id` char(36) DEFAULT NULL,
  `reply_to_seq` bigint(20) DEFAULT NULL,
  `created_at` datetime NOT NULL DEFAULT current_timestamp(),
  `edited_at` datetime DEFAULT NULL,
  `deleted_at` datetime DEFAULT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_msg_conv_seq` (`conversation_id`,`seq`),
  UNIQUE KEY `uq_msg_client` (`client_msg_id`),
  KEY `idx_msg_conv_created` (`conversation_id`,`created_at`),
  KEY `idx_msg_author` (`author_user_id`),
  KEY `idx_msg_att` (`attachment_id`),
  CONSTRAINT `fk_msg_attachment` FOREIGN KEY (`attachment_id`) REFERENCES `attachments` (`id`) ON DELETE SET NULL,
  CONSTRAINT `fk_msg_author` FOREIGN KEY (`author_user_id`) REFERENCES `users` (`id`) ON DELETE CASCADE,
  CONSTRAINT `fk_msg_conv` FOREIGN KEY (`conversation_id`) REFERENCES `conversations` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB AUTO_INCREMENT=2524 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `registration_attempts`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8 */;
CREATE TABLE `registration_attempts` (
  `id` bigint(20) NOT NULL AUTO_INCREMENT,
  `request_ip` varchar(45) NOT NULL,
  `created_at` datetime NOT NULL DEFAULT current_timestamp(),
  PRIMARY KEY (`id`),
  KEY `idx_reg_attempt_ip` (`request_ip`,`created_at`)
) ENGINE=InnoDB AUTO_INCREMENT=398 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `registration_requests`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8 */;
CREATE TABLE `registration_requests` (
  `id` char(36) NOT NULL,
  `email` varchar(190) NOT NULL,
  `username` varchar(64) NOT NULL,
  `full_name` varchar(190) NOT NULL,
  `password_hash` varchar(255) NOT NULL,
  `request_ip` varchar(45) NOT NULL DEFAULT '',
  `created_at` datetime NOT NULL DEFAULT current_timestamp(),
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_registration_email` (`email`),
  UNIQUE KEY `uq_registration_username` (`username`),
  KEY `idx_registration_created` (`created_at`),
  KEY `idx_registration_ip_created` (`request_ip`,`created_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `student_audit`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8 */;
CREATE TABLE `student_audit` (
  `id` bigint(20) NOT NULL AUTO_INCREMENT,
  `dakhila` varchar(64) NOT NULL,
  `action` varchar(32) NOT NULL,
  `field` varchar(64) DEFAULT NULL,
  `old_value` text DEFAULT NULL,
  `new_value` text DEFAULT NULL,
  `actor_id` char(36) DEFAULT NULL,
  `actor_name` varchar(190) DEFAULT NULL,
  `ip` varchar(45) DEFAULT NULL,
  `created_at` datetime NOT NULL DEFAULT current_timestamp(),
  PRIMARY KEY (`id`),
  KEY `idx_sa_dakhila` (`dakhila`,`created_at`),
  KEY `idx_sa_created` (`created_at`)
) ENGINE=InnoDB AUTO_INCREMENT=3 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `students`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8 */;
CREATE TABLE `students` (
  `dakhila` varchar(64) NOT NULL,
  `stu_name` varchar(190) DEFAULT NULL,
  `class_name` varchar(190) DEFAULT NULL,
  `forik_no` varchar(32) DEFAULT NULL,
  `father_name` varchar(190) DEFAULT NULL,
  `guardian_mobile` varchar(32) DEFAULT NULL,
  `dakhila_year` varchar(16) DEFAULT NULL,
  `class_level` varchar(64) DEFAULT NULL,
  `marhala` varchar(190) DEFAULT NULL,
  `exam_year` varchar(16) DEFAULT NULL,
  `mother_name` varchar(190) DEFAULT NULL,
  `birth_date` varchar(32) DEFAULT NULL,
  `birth_certificate_no` varchar(64) DEFAULT NULL,
  `stu_name_en` varchar(190) DEFAULT NULL,
  `stu_name_ar` varchar(190) DEFAULT NULL,
  `father_name_en` varchar(190) DEFAULT NULL,
  `father_name_ar` varchar(190) DEFAULT NULL,
  `mother_name_en` varchar(190) DEFAULT NULL,
  `mother_name_ar` varchar(190) DEFAULT NULL,
  `is_edited` tinyint(4) NOT NULL DEFAULT 0,
  `avg_num_month` varchar(32) DEFAULT NULL,
  `avg_num_1st` varchar(32) DEFAULT NULL,
  `avg_num_2nd` varchar(32) DEFAULT NULL,
  `avg_num_final` varchar(32) DEFAULT NULL,
  `address_vill` varchar(190) DEFAULT NULL,
  `address_po` varchar(190) DEFAULT NULL,
  `address_ps` varchar(190) DEFAULT NULL,
  `address_dist` varchar(190) DEFAULT NULL,
  `is_captured` tinyint(4) NOT NULL DEFAULT 0,
  `total_docs` int(11) NOT NULL DEFAULT 0,
  `updated_at` datetime NOT NULL DEFAULT current_timestamp() ON UPDATE current_timestamp(),
  `deleted_at` datetime DEFAULT NULL,
  PRIMARY KEY (`dakhila`),
  KEY `idx_students_class` (`class_name`),
  KEY `idx_students_forik` (`class_name`,`forik_no`),
  KEY `idx_students_year` (`dakhila_year`),
  KEY `idx_dash_class` (`deleted_at`,`class_name`,`class_level`),
  KEY `idx_dash_captured` (`deleted_at`,`is_captured`),
  KEY `idx_dash_level` (`deleted_at`,`class_level`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `sync_log`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8 */;
CREATE TABLE `sync_log` (
  `id` bigint(20) NOT NULL AUTO_INCREMENT,
  `user_id` char(36) DEFAULT NULL,
  `device_id` varchar(190) NOT NULL,
  `device_manufacturer` varchar(90) DEFAULT NULL,
  `device_model` varchar(120) DEFAULT NULL,
  `android_version` varchar(24) DEFAULT NULL,
  `sdk_int` int(11) DEFAULT NULL,
  `app_version` varchar(40) DEFAULT NULL,
  `abi` varchar(40) DEFAULT NULL,
  `ip` varchar(45) DEFAULT NULL,
  `students_rev` int(11) NOT NULL DEFAULT 0,
  `documents_rev` int(11) NOT NULL DEFAULT 0,
  `failures` int(11) NOT NULL DEFAULT 0,
  `synced_at` datetime NOT NULL DEFAULT current_timestamp(),
  PRIMARY KEY (`id`),
  KEY `idx_sync_time` (`synced_at`),
  KEY `fk_sync_user` (`user_id`),
  KEY `idx_sync_device` (`device_id`,`synced_at`),
  KEY `idx_dash_sync` (`synced_at`),
  CONSTRAINT `fk_sync_user` FOREIGN KEY (`user_id`) REFERENCES `users` (`id`) ON DELETE SET NULL
) ENGINE=InnoDB AUTO_INCREMENT=270 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `teacher_docs`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8 */;
CREATE TABLE `teacher_docs` (
  `class_name` varchar(150) NOT NULL,
  `forik` varchar(32) NOT NULL DEFAULT '',
  `doc_type` varchar(16) NOT NULL,
  `storage_path` varchar(255) DEFAULT NULL,
  `file_ext` varchar(8) DEFAULT NULL,
  `mime_type` varchar(64) DEFAULT NULL,
  `file_size` bigint(20) DEFAULT NULL,
  `file_sha256` char(64) DEFAULT NULL,
  `captured_at` datetime DEFAULT NULL,
  `captured_by` char(36) DEFAULT NULL,
  `updated_at` datetime NOT NULL DEFAULT current_timestamp() ON UPDATE current_timestamp(),
  PRIMARY KEY (`class_name`,`forik`,`doc_type`),
  KEY `idx_tdoc_sha` (`file_sha256`),
  KEY `fk_tdoc_user` (`captured_by`),
  CONSTRAINT `fk_tdoc_teacher` FOREIGN KEY (`class_name`, `forik`) REFERENCES `teachers` (`class_name`, `forik`) ON DELETE CASCADE,
  CONSTRAINT `fk_tdoc_user` FOREIGN KEY (`captured_by`) REFERENCES `users` (`id`) ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `teacher_invites`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8 */;
CREATE TABLE `teacher_invites` (
  `token` char(32) NOT NULL,
  `class_name` varchar(150) NOT NULL,
  `forik` varchar(32) NOT NULL DEFAULT '',
  `created_by` char(36) DEFAULT NULL,
  `created_at` datetime NOT NULL DEFAULT current_timestamp(),
  `expires_at` datetime NOT NULL,
  `used_count` int(11) NOT NULL DEFAULT 0,
  `last_used_at` datetime DEFAULT NULL,
  `used_ip` varchar(45) DEFAULT NULL,
  `revoked` tinyint(1) NOT NULL DEFAULT 0,
  PRIMARY KEY (`token`),
  KEY `idx_invite_t` (`class_name`,`forik`),
  KEY `idx_invite_exp` (`expires_at`),
  KEY `fk_invite_user` (`created_by`),
  CONSTRAINT `fk_invite_user` FOREIGN KEY (`created_by`) REFERENCES `users` (`id`) ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `teachers`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8 */;
CREATE TABLE `teachers` (
  `class_name` varchar(150) NOT NULL,
  `forik` varchar(32) NOT NULL DEFAULT '',
  `name_bn` varchar(190) DEFAULT NULL,
  `name_en` varchar(190) DEFAULT NULL,
  `mobile` varchar(32) DEFAULT NULL,
  `uid` int(11) DEFAULT NULL,
  `department` varchar(190) DEFAULT NULL,
  `designation` varchar(190) DEFAULT NULL,
  `photo_path` varchar(255) DEFAULT NULL,
  `mime_type` varchar(64) DEFAULT NULL,
  `file_size` bigint(20) DEFAULT NULL,
  `file_sha256` char(64) DEFAULT NULL,
  `photo_at` datetime DEFAULT NULL,
  `photo_by` char(36) DEFAULT NULL,
  `updated_at` datetime NOT NULL DEFAULT current_timestamp() ON UPDATE current_timestamp(),
  PRIMARY KEY (`class_name`,`forik`),
  KEY `idx_teacher_photo` (`file_sha256`),
  KEY `fk_teacher_photo_user` (`photo_by`),
  CONSTRAINT `fk_teacher_photo_user` FOREIGN KEY (`photo_by`) REFERENCES `users` (`id`) ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `users`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8 */;
CREATE TABLE `users` (
  `id` char(36) NOT NULL,
  `email` varchar(190) NOT NULL,
  `username` varchar(64) DEFAULT NULL,
  `full_name` varchar(190) NOT NULL,
  `role` enum('teacher','admin') NOT NULL DEFAULT 'teacher',
  `is_suspended` tinyint(1) NOT NULL DEFAULT 0,
  `password_hash` varchar(255) NOT NULL,
  `created_at` datetime NOT NULL DEFAULT current_timestamp(),
  PRIMARY KEY (`id`),
  UNIQUE KEY `email` (`email`),
  UNIQUE KEY `username` (`username`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
-- ---------------------------------------------------------------------------
-- হিসাব ও চাঁদা (২০২৬-১১-১৯) — জমা · খরচ · ব্যালেন্স (বিস্তারিত: server/schema.sql §১৭)
--   নতুন ও পুরোনো দুই ইনস্টলেই idempotent (CREATE ... IF NOT EXISTS + সিড)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `acc_accounts` (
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

CREATE TABLE IF NOT EXISTS `acc_categories` (
  `id` int UNSIGNED NOT NULL AUTO_INCREMENT,
  `kind` enum('income','expense') NOT NULL,
  `name` varchar(150) NOT NULL,
  `is_active` tinyint NOT NULL DEFAULT 1,
  `sort` int NOT NULL DEFAULT 0,
  `created_at` datetime NOT NULL DEFAULT current_timestamp(),
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_acc_cat` (`kind`,`name`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `acc_campaigns` (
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

CREATE TABLE IF NOT EXISTS `acc_campaign_students` (
  `campaign_id` int UNSIGNED NOT NULL,
  `dakhila` varchar(64) NOT NULL,
  `expected_amount` decimal(10,2) NOT NULL DEFAULT 0.00,
  PRIMARY KEY (`campaign_id`,`dakhila`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `acc_entries` (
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

INSERT INTO `acc_categories` (`kind`,`name`,`sort`) VALUES
  ('income','মাসিক ফি',10),('income','ভর্তি ফি',20),('income','খাবার চাঁদা',30),
  ('income','ঈদ/উৎসব চাঁদা',40),('income','দান/সদকা',50),('income','অন্যান্য জমা',60),
  ('expense','বিদ্যুৎ',10),('expense','খাবার',20),('expense','নির্মাণ/মেরামত',30),
  ('expense','শিক্ষা-সামগ্রী',40),('expense','যাতায়াত',50),('expense','বেতন',60),
  ('expense','অন্যান্য খরচ',70)
ON DUPLICATE KEY UPDATE `name` = VALUES(`name`);

INSERT INTO `acc_accounts` (`kind`,`class_name`,`forik_no`,`name`)
VALUES ('fund','','','কেন্দ্রীয় তহবিল')
ON DUPLICATE KEY UPDATE `name` = VALUES(`name`);

/*!40103 SET TIME_ZONE=@OLD_TIME_ZONE */;

/*!40101 SET SQL_MODE=@OLD_SQL_MODE */;
/*!40014 SET FOREIGN_KEY_CHECKS=@OLD_FOREIGN_KEY_CHECKS */;
/*!40014 SET UNIQUE_CHECKS=@OLD_UNIQUE_CHECKS */;
/*!40101 SET CHARACTER_SET_CLIENT=@OLD_CHARACTER_SET_CLIENT */;
/*!40101 SET CHARACTER_SET_RESULTS=@OLD_CHARACTER_SET_RESULTS */;
/*!40101 SET COLLATION_CONNECTION=@OLD_COLLATION_CONNECTION */;
/*!40111 SET SQL_NOTES=@OLD_SQL_NOTES */;

