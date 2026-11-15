-- =============================================================
-- 师生双向选择管理系统 - MySQL 8.0 建表脚本（第一阶段）
-- 文件：schema.sql
-- 范围：仅 14 张表的 CREATE TABLE（字段定义 / 类型 / 可空性 / 默认值 / 主键）
-- -------------------------------------------------------------
-- 【第一阶段刻意不含、留待第二阶段用 ALTER 添加的内容】
--   1) 外键（FOREIGN KEY）——全表均未定义
--   2) 唯一索引（UNIQUE INDEX / UNIQUE KEY）——全表均未定义
--   3) 普通索引（INDEX / KEY）——全表均未定义
--   4) 生成列（GENERATED ALWAYS AS ...）——以下字段留待第二阶段：
--        application_choice.active_mentor_id
--        offer.active_confirmed_student
--        adjustment.active_adjust_student
--        final_assignment.active_assignment_student
--   5) CHECK 约束（状态类字段的枚举取值校验）——全部留待第二阶段
--   6) 触发器、存储过程、INSERT 数据——一律不包含
-- -------------------------------------------------------------
-- 【业务口径（注释说明，不用触发器或代码实现）】
--   * 名额占用以 quota_hold.hold_status = 'ACTIVE' 为唯一口径；
--     mentor.used_quota、lab.used_quota 由后端事务维护，触发器不计数。
--   * mentor.confirmed_count 只统计 final_assignment.status = 'EFFECTIVE'；
--     lab 不设 confirmed_count。
--   * 第 1 轮填报 3 个志愿，第 2、3 轮填 1–3 个，第 4 轮不填报。
--   * 一名学生最终只能有一条有效 final_assignment。
-- -------------------------------------------------------------
-- 约定：所有 id 均为 BIGINT UNSIGNED NOT NULL AUTO_INCREMENT；
--       状态类字段用 VARCHAR（枚举值第二阶段用 CHECK 限定），不使用 ENUM；
--       时间字段用 DATETIME；表选项统一 ENGINE=InnoDB DEFAULT CHARSET=utf8mb4。
-- =============================================================

-- -------------------------------------------------------------
-- 建库并切换数据库（避免客户端未选库时报 ERROR 1046 No database selected）
-- 若已有目标库，可删掉下面两条语句，手动选中该库后再执行本脚本
-- -------------------------------------------------------------
CREATE DATABASE IF NOT EXISTS `mentor_selection`
  DEFAULT CHARACTER SET utf8mb4
  DEFAULT COLLATE utf8mb4_0900_ai_ci;

USE `mentor_selection`;

SET NAMES utf8mb4;

-- -------------------------------------------------------------
-- 1. lab：实验室（招生单位），承载实验室总名额与已用名额
-- -------------------------------------------------------------
CREATE TABLE `lab` (
  `id`         BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `name`       VARCHAR(64)     NOT NULL,
  `capacity`   INT UNSIGNED    NOT NULL,
  `used_quota` INT UNSIGNED    NOT NULL DEFAULT 0,
  `status`     VARCHAR(16)     NOT NULL DEFAULT 'ENABLED',
  `created_at` TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- -------------------------------------------------------------
-- 2. mentor：导师，承载个人招生名额、已用名额与已确认人数
-- -------------------------------------------------------------
CREATE TABLE `mentor` (
  `id`              BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `name`            VARCHAR(64)     NOT NULL,
  `lab_id`          BIGINT UNSIGNED NOT NULL,
  `quota`           INT UNSIGNED    NOT NULL,
  `used_quota`      INT UNSIGNED    NOT NULL DEFAULT 0,
  `confirmed_count` INT UNSIGNED    NOT NULL DEFAULT 0,
  `status`          VARCHAR(16)     NOT NULL DEFAULT 'ENABLED',
  `created_at`      TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- -------------------------------------------------------------
-- 3. student：学生基本信息
-- -------------------------------------------------------------
CREATE TABLE `student` (
  `id`         BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `sno`        VARCHAR(32)     NOT NULL,
  `name`       VARCHAR(64)     NOT NULL,
  `major`      VARCHAR(64)     NULL,
  `class_name` VARCHAR(64)     NULL,
  `status`     VARCHAR(16)     NOT NULL DEFAULT 'ACTIVE',
  `created_at` TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- -------------------------------------------------------------
-- 4. sys_account：系统账号（管理员 / 导师 / 学生），ref_id 指向前述业务主体
-- -------------------------------------------------------------
CREATE TABLE `sys_account` (
  `id`            BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `username`      VARCHAR(64)     NOT NULL,
  `password_hash` VARCHAR(255)    NOT NULL,
  `role`          VARCHAR(16)     NOT NULL,
  `ref_id`        BIGINT UNSIGNED NULL,
  `status`        VARCHAR(16)     NOT NULL DEFAULT 'ACTIVE',
  `last_login_at` TIMESTAMP       NULL DEFAULT NULL,
  `created_at`    TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- -------------------------------------------------------------
-- 5. selection_round：选拔轮次（1–3 为填报选拔轮，4 为统筹调剂阶段）
-- -------------------------------------------------------------
CREATE TABLE `selection_round` (
  `id`                 BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `round_no`           TINYINT UNSIGNED NOT NULL,
  `name`               VARCHAR(64)     NOT NULL,
  `status`             VARCHAR(16)     NOT NULL DEFAULT 'CLOSED',
  `fill_start`         DATETIME        NULL,
  `fill_end`           DATETIME        NULL,
  `confirm_started_at` DATETIME        NULL,
  `confirm_deadline`   DATETIME        NULL,
  `created_at`         TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- -------------------------------------------------------------
-- 6. application：学生在某一轮的申请单（含实训室内部 / 全院跨实训室调剂意向与个人简介）
-- -------------------------------------------------------------
CREATE TABLE `application` (
  `id`           BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `student_id`   BIGINT UNSIGNED NOT NULL,
  `round_id`     BIGINT UNSIGNED NOT NULL,
  `accept_inner` TINYINT(1)      NOT NULL DEFAULT 1,
  `accept_cross` TINYINT(1)      NOT NULL DEFAULT 1,
  `bio`          VARCHAR(1000)   NULL,
  `status`       VARCHAR(16)     NOT NULL DEFAULT 'DRAFT',
  `submitted_at` DATETIME        NULL,
  `created_at`   TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- -------------------------------------------------------------
-- 7. application_choice：申请单下的志愿明细
--    preference_no 仅作标识，不参与排序录取
--    （生成列 active_mentor_id 留到第二阶段）
-- -------------------------------------------------------------
CREATE TABLE `application_choice` (
  `id`             BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `application_id` BIGINT UNSIGNED NOT NULL,
  `mentor_id`      BIGINT UNSIGNED NOT NULL,
  `preference_no`  TINYINT UNSIGNED NOT NULL,
  `status`         VARCHAR(16)     NOT NULL DEFAULT 'ACTIVE',
  `created_at`     TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- -------------------------------------------------------------
-- 8. offer：导师向学生发出的录取意向（待确认 / 已确认 / 过期 / 取消 / 撤销）
--    （生成列 active_confirmed_student 留到第二阶段）
-- -------------------------------------------------------------
CREATE TABLE `offer` (
  `id`            BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `student_id`    BIGINT UNSIGNED NOT NULL,
  `mentor_id`     BIGINT UNSIGNED NOT NULL,
  `round_id`      BIGINT UNSIGNED NOT NULL,
  `status`        VARCHAR(16)     NOT NULL DEFAULT 'PENDING',
  `confirm_mode`  VARCHAR(16)     NULL,
  `cancel_reason` VARCHAR(32)     NULL,
  `expires_at`    DATETIME        NULL,
  `confirmed_at`  DATETIME        NULL,
  `cancelled_at`  DATETIME        NULL,
  `created_at`    TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- -------------------------------------------------------------
-- 9. quota_hold：名额占用流水，hold_status='ACTIVE' 为名额占用唯一口径
-- -------------------------------------------------------------
CREATE TABLE `quota_hold` (
  `id`             BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `offer_id`       BIGINT UNSIGNED NULL,
  `adjustment_id`  BIGINT UNSIGNED NULL,
  `mentor_id`      BIGINT UNSIGNED NOT NULL,
  `lab_id`         BIGINT UNSIGNED NOT NULL,
  `hold_status`    VARCHAR(16)     NOT NULL DEFAULT 'ACTIVE',
  `release_reason` VARCHAR(32)     NULL,
  `released_at`    DATETIME        NULL,
  `created_at`     TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- -------------------------------------------------------------
-- 10. adjustment：统筹调剂记录（实训室内部 / 全院跨实训室，自动 / 人工），无 FAILED 状态
--     （生成列 active_adjust_student 留到第二阶段）
-- -------------------------------------------------------------
CREATE TABLE `adjustment` (
  `id`               BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `student_id`       BIGINT UNSIGNED NOT NULL,
  `application_id`   BIGINT UNSIGNED NOT NULL,
  `round_id`         BIGINT UNSIGNED NOT NULL,
  `adjust_scope`     VARCHAR(16)     NOT NULL,
  `handling_method`  VARCHAR(16)     NOT NULL,
  `status`           VARCHAR(16)     NOT NULL DEFAULT 'EFFECTIVE',
  `from_lab_id`      BIGINT UNSIGNED NULL,
  `from_mentor_id`   BIGINT UNSIGNED NULL,
  `to_mentor_id`     BIGINT UNSIGNED NOT NULL,
  `to_lab_id`        BIGINT UNSIGNED NOT NULL,
  `batch_no`         VARCHAR(32)     NULL,
  `cancelled_at`     DATETIME        NULL,
  `created_at`       TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- -------------------------------------------------------------
-- 11. final_assignment：最终录取结果（一名学生最终只能有一条有效记录）
--     （生成列 active_assignment_student 留到第二阶段）
-- -------------------------------------------------------------
CREATE TABLE `final_assignment` (
  `id`             BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `student_id`     BIGINT UNSIGNED NOT NULL,
  `mentor_id`      BIGINT UNSIGNED NOT NULL,
  `lab_id`         BIGINT UNSIGNED NOT NULL,
  `offer_id`       BIGINT UNSIGNED NULL,
  `adjustment_id`  BIGINT UNSIGNED NULL,
  `source`         VARCHAR(16)     NOT NULL,
  `status`         VARCHAR(24)     NOT NULL DEFAULT 'PENDING_EFFECTIVE',
  `effective_at`   DATETIME        NULL,
  `revoke_reason`  VARCHAR(32)     NULL,
  `created_at`     TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- -------------------------------------------------------------
-- 12. publicity：录取结果公示批次
-- -------------------------------------------------------------
CREATE TABLE `publicity` (
  `id`         BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `round_id`   BIGINT UNSIGNED NOT NULL,
  `start_at`   DATETIME        NOT NULL,
  `end_at`     DATETIME        NOT NULL,
  `status`     VARCHAR(16)     NOT NULL DEFAULT 'PENDING',
  `created_at` TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- -------------------------------------------------------------
-- 13. publicity_item：公示明细（逐条对应录取记录及异议状态）
-- -------------------------------------------------------------
CREATE TABLE `publicity_item` (
  `id`               BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `publicity_id`     BIGINT UNSIGNED NOT NULL,
  `assignment_id`    BIGINT UNSIGNED NOT NULL,
  `student_id`       BIGINT UNSIGNED NOT NULL,
  `mentor_id`        BIGINT UNSIGNED NOT NULL,
  `lab_id`           BIGINT UNSIGNED NOT NULL,
  `objection_status` VARCHAR(16)     NOT NULL DEFAULT 'NONE',
  `created_at`       TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- -------------------------------------------------------------
-- 14. operation_log：后台操作审计日志
-- -------------------------------------------------------------
CREATE TABLE `operation_log` (
  `id`          BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `operator_id` BIGINT UNSIGNED NULL,
  `action`      VARCHAR(64)     NOT NULL,
  `target_type` VARCHAR(32)     NULL,
  `target_id`   BIGINT UNSIGNED NULL,
  `detail`      TEXT            NULL,
  `created_at`  TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- =============================================================
-- 第一阶段脚本结束：共 14 张表，无外键 / 索引 / 生成列 / CHECK / 触发器 / INSERT。
-- =============================================================
