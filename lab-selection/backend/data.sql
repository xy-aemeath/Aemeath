-- =============================================================
-- 师生双向选择管理系统 - 第三阶段：触发器校验脚本
-- 文件：triggers.sql
-- 执行顺序：schema.sql -> constraints.sql -> triggers.sql
--           （必须先建表、再加约束与生成列，最后建触发器）
-- 目标库：MySQL 8.0.28（SIGNAL SQLSTATE '45000' 为 8.0 标准语法）
-- -------------------------------------------------------------
-- 【定位】本脚本共 13 个触发器对象（8 个校验 + 5 个删除守卫），全部只做静态校验：
--   * 只允许 SELECT ... INTO / SELECT COUNT(*) INTO 读取其他表；
--   * 只允许 SIGNAL SQLSTATE '45000' 抛错（中文错误信息，便于后端转换）；
--   * 绝不 INSERT / UPDATE / DELETE 任何业务行；
--   * 绝不修改 mentor.used_quota、lab.used_quota、mentor.confirmed_count；
--   * 绝不读写触发器自身所在的表（规避 Error 1442）：
--     行内新旧值只用 OLD/NEW，跨行判断只读其他表。
-- -------------------------------------------------------------
-- 【不在本脚本职责内，交后端事务】
--   名额增减与并发控制（行锁 / 条件更新）、随机调剂、offer 批量处理、
--   公示结算、原因码白名单、operation_log 审计写入。
-- -------------------------------------------------------------
-- 【BEFORE UPDATE 校验时机口径】
--   仅当参与校验的关键列发生变化时才做跨表校验；
--   只改状态 / 时间 / 原因等列时（quota_hold 置 RELEASED、
--   final_assignment 置 EFFECTIVE 或 REVOKED、adjustment 置 CANCELLED、
--   publicity_item 改 objection_status）不做跨表校验，
--   避免历史记录被“外部已变化的引用数据”反向卡死。
-- -------------------------------------------------------------
-- 【BEFORE DELETE 守卫说明】
--   五个 BEFORE DELETE 触发器无条件拒绝物理删除（quota_hold、final_assignment、
--   adjustment、offer、publicity_item，含 RELEASED / REVOKED / CANCELLED / EXPIRED 历史）。
--   注意：外键的级联动作不会激活触发器，本守卫只拦截直接 DELETE。
-- =============================================================

USE `mentor_selection`;
SET NAMES utf8mb4;

DELIMITER $$


-- -------------------------------------------------------------
-- 1/13 quota_hold BEFORE INSERT
-- 校验：导师存在且 lab_id 与导师一致；offer / adjustment 来源存在且一致
-- 说明：该表无 student_id 列，故不校验学生
-- -------------------------------------------------------------
DROP TRIGGER IF EXISTS `trg_quota_hold_bi`$$
CREATE TRIGGER `trg_quota_hold_bi`
BEFORE INSERT ON `quota_hold`
FOR EACH ROW
BEGIN
  DECLARE v_cnt       INT DEFAULT 0;
  DECLARE v_lab_id    BIGINT UNSIGNED DEFAULT NULL;
  DECLARE v_mentor_id BIGINT UNSIGNED DEFAULT NULL;
  DECLARE v_to_lab_id BIGINT UNSIGNED DEFAULT NULL;

  -- 1) 导师必须存在，且 NEW.lab_id 等于该导师所属实训室
  SELECT COUNT(*) INTO v_cnt FROM `mentor` WHERE `id` = NEW.`mentor_id`;
  IF v_cnt = 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '名额占用校验失败：导师不存在';
  END IF;

  SELECT `lab_id` INTO v_lab_id FROM `mentor` WHERE `id` = NEW.`mentor_id`;
  IF NOT (NEW.`lab_id` <=> v_lab_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '名额占用校验失败：lab_id 必须等于该导师所属实训室';
  END IF;

  -- 2) offer 来源：先判存在，再取值，避免取到 NULL 误判
  IF NEW.`offer_id` IS NOT NULL THEN
    SELECT COUNT(*) INTO v_cnt FROM `offer` WHERE `id` = NEW.`offer_id`;
    IF v_cnt = 0 THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '名额占用校验失败：来源 offer 不存在';
    END IF;

    SELECT `mentor_id` INTO v_mentor_id FROM `offer` WHERE `id` = NEW.`offer_id`;
    IF NOT (NEW.`mentor_id` <=> v_mentor_id) THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '名额占用校验失败：mentor_id 与来源 offer 的导师不一致';
    END IF;
  END IF;

  -- 3) adjustment 来源
  IF NEW.`adjustment_id` IS NOT NULL THEN
    SELECT COUNT(*) INTO v_cnt FROM `adjustment` WHERE `id` = NEW.`adjustment_id`;
    IF v_cnt = 0 THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '名额占用校验失败：来源 adjustment 不存在';
    END IF;

    SELECT `to_mentor_id`, `to_lab_id` INTO v_mentor_id, v_to_lab_id
      FROM `adjustment` WHERE `id` = NEW.`adjustment_id`;
    IF NOT (NEW.`mentor_id` <=> v_mentor_id) THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '名额占用校验失败：mentor_id 与来源 adjustment 的目标导师不一致';
    END IF;
    IF NOT (NEW.`lab_id` <=> v_to_lab_id) THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '名额占用校验失败：lab_id 与来源 adjustment 的目标实训室不一致';
    END IF;
  END IF;
END$$


-- -------------------------------------------------------------
-- 2/13 quota_hold BEFORE UPDATE
-- 校验：仅当 mentor_id / lab_id / offer_id / adjustment_id 变化时重跑同一套校验
-- 说明：hold_status 置 RELEASED 不触发跨表校验
-- -------------------------------------------------------------
DROP TRIGGER IF EXISTS `trg_quota_hold_bu`$$
CREATE TRIGGER `trg_quota_hold_bu`
BEFORE UPDATE ON `quota_hold`
FOR EACH ROW
BEGIN
  DECLARE v_cnt       INT DEFAULT 0;
  DECLARE v_lab_id    BIGINT UNSIGNED DEFAULT NULL;
  DECLARE v_mentor_id BIGINT UNSIGNED DEFAULT NULL;
  DECLARE v_to_lab_id BIGINT UNSIGNED DEFAULT NULL;

  IF NOT (OLD.`mentor_id` <=> NEW.`mentor_id`)
     OR NOT (OLD.`lab_id` <=> NEW.`lab_id`)
     OR NOT (OLD.`offer_id` <=> NEW.`offer_id`)
     OR NOT (OLD.`adjustment_id` <=> NEW.`adjustment_id`) THEN

    SELECT COUNT(*) INTO v_cnt FROM `mentor` WHERE `id` = NEW.`mentor_id`;
    IF v_cnt = 0 THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '名额占用校验失败：导师不存在';
    END IF;

    SELECT `lab_id` INTO v_lab_id FROM `mentor` WHERE `id` = NEW.`mentor_id`;
    IF NOT (NEW.`lab_id` <=> v_lab_id) THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '名额占用校验失败：lab_id 必须等于该导师所属实训室';
    END IF;

    IF NEW.`offer_id` IS NOT NULL THEN
      SELECT COUNT(*) INTO v_cnt FROM `offer` WHERE `id` = NEW.`offer_id`;
      IF v_cnt = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '名额占用校验失败：来源 offer 不存在';
      END IF;

      SELECT `mentor_id` INTO v_mentor_id FROM `offer` WHERE `id` = NEW.`offer_id`;
      IF NOT (NEW.`mentor_id` <=> v_mentor_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '名额占用校验失败：mentor_id 与来源 offer 的导师不一致';
      END IF;
    END IF;

    IF NEW.`adjustment_id` IS NOT NULL THEN
      SELECT COUNT(*) INTO v_cnt FROM `adjustment` WHERE `id` = NEW.`adjustment_id`;
      IF v_cnt = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '名额占用校验失败：来源 adjustment 不存在';
      END IF;

      SELECT `to_mentor_id`, `to_lab_id` INTO v_mentor_id, v_to_lab_id
        FROM `adjustment` WHERE `id` = NEW.`adjustment_id`;
      IF NOT (NEW.`mentor_id` <=> v_mentor_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '名额占用校验失败：mentor_id 与来源 adjustment 的目标导师不一致';
      END IF;
      IF NOT (NEW.`lab_id` <=> v_to_lab_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '名额占用校验失败：lab_id 与来源 adjustment 的目标实训室不一致';
      END IF;
    END IF;
  END IF;
END$$


-- -------------------------------------------------------------
-- 3/13 quota_hold BEFORE DELETE
-- 校验：无条件拒绝物理删除（含 RELEASED 历史）
-- -------------------------------------------------------------
DROP TRIGGER IF EXISTS `trg_quota_hold_bd`$$
CREATE TRIGGER `trg_quota_hold_bd`
BEFORE DELETE ON `quota_hold`
FOR EACH ROW
BEGIN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '禁止物理删除：名额占用流水为历史数据，只能置 RELEASED';
END$$


-- -------------------------------------------------------------
-- 4/13 final_assignment BEFORE INSERT
-- 校验：lab_id 与导师一致；source=OFFER 时学生/导师与 offer 一致；
--       source in (INNER_ADJUST, CROSS_ADJUST) 时与 adjustment 一致且范围对应
-- 说明：本触发器刻意不做任何 status 判断，
--       以保证 PENDING_EFFECTIVE -> EFFECTIVE / -> REVOKED 流转不被拦截
-- -------------------------------------------------------------
DROP TRIGGER IF EXISTS `trg_final_assignment_bi`$$
CREATE TRIGGER `trg_final_assignment_bi`
BEFORE INSERT ON `final_assignment`
FOR EACH ROW
BEGIN
  DECLARE v_cnt              INT DEFAULT 0;
  DECLARE v_lab_id           BIGINT UNSIGNED DEFAULT NULL;
  DECLARE v_stu_id           BIGINT UNSIGNED DEFAULT NULL;
  DECLARE v_men_id           BIGINT UNSIGNED DEFAULT NULL;
  DECLARE v_adj_stu_id       BIGINT UNSIGNED DEFAULT NULL;
  DECLARE v_adj_to_men_id    BIGINT UNSIGNED DEFAULT NULL;
  DECLARE v_adj_to_lab_id    BIGINT UNSIGNED DEFAULT NULL;
  DECLARE v_adjust_scope     VARCHAR(16) DEFAULT NULL;

  -- 1) 导师存在，且 lab_id 与导师所属实训室一致
  SELECT COUNT(*) INTO v_cnt FROM `mentor` WHERE `id` = NEW.`mentor_id`;
  IF v_cnt = 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '最终录取校验失败：导师不存在';
  END IF;

  SELECT `lab_id` INTO v_lab_id FROM `mentor` WHERE `id` = NEW.`mentor_id`;
  IF NOT (NEW.`lab_id` <=> v_lab_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '最终录取校验失败：lab_id 必须等于该导师所属实训室';
  END IF;

  IF NEW.`source` = 'OFFER' THEN
    -- 2) offer 来源
    IF NEW.`offer_id` IS NULL THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '最终录取校验失败：来源为 OFFER 时必须提供 offer_id';
    END IF;

    SELECT COUNT(*) INTO v_cnt FROM `offer` WHERE `id` = NEW.`offer_id`;
    IF v_cnt = 0 THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '最终录取校验失败：来源 offer 不存在';
    END IF;

    SELECT `student_id`, `mentor_id` INTO v_stu_id, v_men_id
      FROM `offer` WHERE `id` = NEW.`offer_id`;
    IF NOT (NEW.`student_id` <=> v_stu_id) THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '最终录取校验失败：student_id 与来源 offer 的学生不一致';
    END IF;
    IF NOT (NEW.`mentor_id` <=> v_men_id) THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '最终录取校验失败：mentor_id 与来源 offer 的导师不一致';
    END IF;

  ELSEIF NEW.`source` IN ('INNER_ADJUST', 'CROSS_ADJUST') THEN
    -- 3) 调剂来源
    IF NEW.`adjustment_id` IS NULL THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '最终录取校验失败：来源为调剂时必须提供 adjustment_id';
    END IF;

    SELECT COUNT(*) INTO v_cnt FROM `adjustment` WHERE `id` = NEW.`adjustment_id`;
    IF v_cnt = 0 THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '最终录取校验失败：来源 adjustment 不存在';
    END IF;

    SELECT `student_id`, `to_mentor_id`, `to_lab_id`, `adjust_scope`
      INTO v_adj_stu_id, v_adj_to_men_id, v_adj_to_lab_id, v_adjust_scope
      FROM `adjustment` WHERE `id` = NEW.`adjustment_id`;

    IF NOT (NEW.`student_id` <=> v_adj_stu_id) THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '最终录取校验失败：student_id 与来源 adjustment 的学生不一致';
    END IF;
    IF NOT (NEW.`mentor_id` <=> v_adj_to_men_id) THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '最终录取校验失败：mentor_id 与来源 adjustment 的目标导师不一致';
    END IF;
    IF NOT (NEW.`lab_id` <=> v_adj_to_lab_id) THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '最终录取校验失败：lab_id 与来源 adjustment 的目标实训室不一致';
    END IF;

    IF NEW.`source` = 'INNER_ADJUST' AND NOT (v_adjust_scope <=> 'INNER') THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '最终录取校验失败：INNER_ADJUST 必须对应 adjust_scope=INNER';
    END IF;
    IF NEW.`source` = 'CROSS_ADJUST' AND NOT (v_adjust_scope <=> 'CROSS') THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '最终录取校验失败：CROSS_ADJUST 必须对应 adjust_scope=CROSS';
    END IF;

  ELSE
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '最终录取校验失败：source 取值非法';
  END IF;
END$$


-- -------------------------------------------------------------
-- 5/13 final_assignment BEFORE UPDATE
-- 校验：仅当 student_id / mentor_id / lab_id / offer_id / adjustment_id / source 变化时
--       重跑同一套校验；只改 status / effective_at / revoke_reason 不校验
-- 说明：本触发器刻意不做任何 status 判断
-- -------------------------------------------------------------
DROP TRIGGER IF EXISTS `trg_final_assignment_bu`$$
CREATE TRIGGER `trg_final_assignment_bu`
BEFORE UPDATE ON `final_assignment`
FOR EACH ROW
BEGIN
  DECLARE v_cnt              INT DEFAULT 0;
  DECLARE v_lab_id           BIGINT UNSIGNED DEFAULT NULL;
  DECLARE v_stu_id           BIGINT UNSIGNED DEFAULT NULL;
  DECLARE v_men_id           BIGINT UNSIGNED DEFAULT NULL;
  DECLARE v_adj_stu_id       BIGINT UNSIGNED DEFAULT NULL;
  DECLARE v_adj_to_men_id    BIGINT UNSIGNED DEFAULT NULL;
  DECLARE v_adj_to_lab_id    BIGINT UNSIGNED DEFAULT NULL;
  DECLARE v_adjust_scope     VARCHAR(16) DEFAULT NULL;

  IF NOT (OLD.`student_id` <=> NEW.`student_id`)
     OR NOT (OLD.`mentor_id` <=> NEW.`mentor_id`)
     OR NOT (OLD.`lab_id` <=> NEW.`lab_id`)
     OR NOT (OLD.`offer_id` <=> NEW.`offer_id`)
     OR NOT (OLD.`adjustment_id` <=> NEW.`adjustment_id`)
     OR NOT (OLD.`source` <=> NEW.`source`) THEN

    SELECT COUNT(*) INTO v_cnt FROM `mentor` WHERE `id` = NEW.`mentor_id`;
    IF v_cnt = 0 THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '最终录取校验失败：导师不存在';
    END IF;

    SELECT `lab_id` INTO v_lab_id FROM `mentor` WHERE `id` = NEW.`mentor_id`;
    IF NOT (NEW.`lab_id` <=> v_lab_id) THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '最终录取校验失败：lab_id 必须等于该导师所属实训室';
    END IF;

    IF NEW.`source` = 'OFFER' THEN
      IF NEW.`offer_id` IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '最终录取校验失败：来源为 OFFER 时必须提供 offer_id';
      END IF;

      SELECT COUNT(*) INTO v_cnt FROM `offer` WHERE `id` = NEW.`offer_id`;
      IF v_cnt = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '最终录取校验失败：来源 offer 不存在';
      END IF;

      SELECT `student_id`, `mentor_id` INTO v_stu_id, v_men_id
        FROM `offer` WHERE `id` = NEW.`offer_id`;
      IF NOT (NEW.`student_id` <=> v_stu_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '最终录取校验失败：student_id 与来源 offer 的学生不一致';
      END IF;
      IF NOT (NEW.`mentor_id` <=> v_men_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '最终录取校验失败：mentor_id 与来源 offer 的导师不一致';
      END IF;

    ELSEIF NEW.`source` IN ('INNER_ADJUST', 'CROSS_ADJUST') THEN
      IF NEW.`adjustment_id` IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '最终录取校验失败：来源为调剂时必须提供 adjustment_id';
      END IF;

      SELECT COUNT(*) INTO v_cnt FROM `adjustment` WHERE `id` = NEW.`adjustment_id`;
      IF v_cnt = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '最终录取校验失败：来源 adjustment 不存在';
      END IF;

      SELECT `student_id`, `to_mentor_id`, `to_lab_id`, `adjust_scope`
        INTO v_adj_stu_id, v_adj_to_men_id, v_adj_to_lab_id, v_adjust_scope
        FROM `adjustment` WHERE `id` = NEW.`adjustment_id`;

      IF NOT (NEW.`student_id` <=> v_adj_stu_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '最终录取校验失败：student_id 与来源 adjustment 的学生不一致';
      END IF;
      IF NOT (NEW.`mentor_id` <=> v_adj_to_men_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '最终录取校验失败：mentor_id 与来源 adjustment 的目标导师不一致';
      END IF;
      IF NOT (NEW.`lab_id` <=> v_adj_to_lab_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '最终录取校验失败：lab_id 与来源 adjustment 的目标实训室不一致';
      END IF;

      IF NEW.`source` = 'INNER_ADJUST' AND NOT (v_adjust_scope <=> 'INNER') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '最终录取校验失败：INNER_ADJUST 必须对应 adjust_scope=INNER';
      END IF;
      IF NEW.`source` = 'CROSS_ADJUST' AND NOT (v_adjust_scope <=> 'CROSS') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '最终录取校验失败：CROSS_ADJUST 必须对应 adjust_scope=CROSS';
      END IF;

    ELSE
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '最终录取校验失败：source 取值非法';
    END IF;
  END IF;
END$$


-- -------------------------------------------------------------
-- 6/13 final_assignment BEFORE DELETE
-- 校验：无条件拒绝物理删除（含 REVOKED 历史）
-- -------------------------------------------------------------
DROP TRIGGER IF EXISTS `trg_final_assignment_bd`$$
CREATE TRIGGER `trg_final_assignment_bd`
BEFORE DELETE ON `final_assignment`
FOR EACH ROW
BEGIN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '禁止物理删除：最终录取为历史数据，只能置 REVOKED';
END$$


-- -------------------------------------------------------------
-- 7/13 adjustment BEFORE INSERT
-- 校验：学生与申请单一致；to_lab_id 与目标导师一致；
--       from_lab_id / from_mentor_id 同空或同非空且与导师一致；
--       范围与来源实训室关系；调剂意愿；轮次与“最近一次有效申请”
-- -------------------------------------------------------------
DROP TRIGGER IF EXISTS `trg_adjustment_bi`$$
CREATE TRIGGER `trg_adjustment_bi`
BEFORE INSERT ON `adjustment`
FOR EACH ROW
BEGIN
  DECLARE v_cnt           INT DEFAULT 0;
  DECLARE v_lab_id        BIGINT UNSIGNED DEFAULT NULL;
  DECLARE v_stu_id        BIGINT UNSIGNED DEFAULT NULL;
  DECLARE v_from_lab_id   BIGINT UNSIGNED DEFAULT NULL;
  DECLARE v_accept_inner  TINYINT DEFAULT NULL;
  DECLARE v_accept_cross  TINYINT DEFAULT NULL;
  DECLARE v_app_status    VARCHAR(16) DEFAULT NULL;
  DECLARE v_app_round_no  TINYINT UNSIGNED DEFAULT NULL;
  DECLARE v_app_submitted_at DATETIME DEFAULT NULL;
  DECLARE v_round_no      TINYINT UNSIGNED DEFAULT NULL;
  DECLARE v_newer_cnt     INT DEFAULT 0;

  -- 1) 申请单必须存在，且学生与申请单一致
  SELECT COUNT(*) INTO v_cnt FROM `application` WHERE `id` = NEW.`application_id`;
  IF v_cnt = 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：申请单不存在';
  END IF;

  SELECT `student_id`, `accept_inner`, `accept_cross`, `status`, `submitted_at`
    INTO v_stu_id, v_accept_inner, v_accept_cross, v_app_status, v_app_submitted_at
    FROM `application` WHERE `id` = NEW.`application_id`;
  IF NOT (NEW.`student_id` <=> v_stu_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：student_id 与申请单的学生不一致';
  END IF;

  -- 所有轮次（1~4）：申请单必须为已提交或已锁定 —— 单一检查点
  IF v_app_status NOT IN ('SUBMITTED', 'LOCKED') THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：申请单状态必须为已提交或已锁定';
  END IF;

  -- 2) 目标导师存在，且 to_lab_id 等于目标导师所属实训室
  SELECT COUNT(*) INTO v_cnt FROM `mentor` WHERE `id` = NEW.`to_mentor_id`;
  IF v_cnt = 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：目标导师不存在';
  END IF;

  SELECT `lab_id` INTO v_lab_id FROM `mentor` WHERE `id` = NEW.`to_mentor_id`;
  IF NOT (NEW.`to_lab_id` <=> v_lab_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：to_lab_id 必须等于目标导师所属实训室';
  END IF;

  -- 3) from_lab_id 与 from_mentor_id 必须同为空或同非空
  IF (NEW.`from_lab_id` IS NULL) <> (NEW.`from_mentor_id` IS NULL) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：from_lab_id 与 from_mentor_id 必须同时为空或同时非空';
  END IF;

  IF NEW.`from_mentor_id` IS NOT NULL THEN
    SELECT COUNT(*) INTO v_cnt FROM `mentor` WHERE `id` = NEW.`from_mentor_id`;
    IF v_cnt = 0 THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：来源导师不存在';
    END IF;

    SELECT `lab_id` INTO v_from_lab_id FROM `mentor` WHERE `id` = NEW.`from_mentor_id`;
    IF NOT (NEW.`from_lab_id` <=> v_from_lab_id) THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：from_lab_id 必须等于来源导师所属实训室';
    END IF;
  END IF;

  -- 4) 调剂范围与来源/目标实训室关系 + 学生调剂意愿
  IF NEW.`adjust_scope` = 'INNER' THEN
    IF NEW.`from_lab_id` IS NOT NULL AND NOT (NEW.`from_lab_id` <=> NEW.`to_lab_id`) THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：INNER 调剂的来源与目标实训室必须相同';
    END IF;
    IF NOT (v_accept_inner <=> 1) THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：该学生未接受实训室内部调剂';
    END IF;

  ELSEIF NEW.`adjust_scope` = 'CROSS' THEN
    IF NEW.`from_lab_id` IS NOT NULL AND (NEW.`from_lab_id` <=> NEW.`to_lab_id`) THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：CROSS 调剂的来源与目标实训室必须不同';
    END IF;
    IF NOT (v_accept_cross <=> 1) THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：该学生未接受全院跨实训室调剂';
    END IF;

  ELSE
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：adjust_scope 取值非法';
  END IF;

  -- 5) 轮次：按 round_no 分支，不要求两个 round_id 相等
  SELECT COUNT(*) INTO v_cnt FROM `selection_round` WHERE `id` = NEW.`round_id`;
  IF v_cnt = 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：调剂轮次不存在';
  END IF;

  SELECT `round_no` INTO v_round_no FROM `selection_round` WHERE `id` = NEW.`round_id`;
  IF NOT (v_round_no BETWEEN 1 AND 4) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：调剂轮次 round_no 必须在 1-4 之间';
  END IF;

  SELECT r.`round_no` INTO v_app_round_no
    FROM `application` a JOIN `selection_round` r ON r.`id` = a.`round_id`
    WHERE a.`id` = NEW.`application_id`;

  IF v_round_no BETWEEN 1 AND 3 THEN
    IF NOT (v_app_round_no <=> v_round_no) THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：申请单轮次与本轮调剂轮次不一致';
    END IF;

  ELSEIF v_round_no = 4 THEN
    IF v_app_round_no NOT IN (1, 2, 3) THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：第 4 轮调剂必须关联第 1-3 轮的申请单';
    END IF;

    -- 最近一次有效申请：不得存在同一学生、有效状态，且
    --   (A) round_no 更大，或 (B) round_no 相同但 submitted_at 严格更晚 的申请单
    -- NULL 口径：submitted_at 任一侧为 NULL 时无法判定“更晚”，
    --            同轮次且 submitted_at 相等也不算更晚；此类情形放行，由后端裁决
    SELECT COUNT(*) INTO v_newer_cnt
      FROM `application` a JOIN `selection_round` r ON r.`id` = a.`round_id`
      WHERE a.`student_id` = NEW.`student_id`
        AND a.`status` IN ('SUBMITTED', 'LOCKED')
        AND (
          r.`round_no` > v_app_round_no
          OR (
            r.`round_no` = v_app_round_no
            AND a.`submitted_at` IS NOT NULL
            AND v_app_submitted_at IS NOT NULL
            AND a.`submitted_at` > v_app_submitted_at
          )
        );
    IF v_newer_cnt > 0 THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：第 4 轮调剂必须使用该学生最近一次有效申请';
    END IF;
  END IF;
END$$


-- -------------------------------------------------------------
-- 8/13 adjustment BEFORE UPDATE
-- 校验：仅当 student_id / application_id / round_id / adjust_scope /
--       from_lab_id / from_mentor_id / to_mentor_id / to_lab_id 变化时重跑
-- 说明：只改 status / cancelled_at（置 CANCELLED）不做跨表校验
-- -------------------------------------------------------------
DROP TRIGGER IF EXISTS `trg_adjustment_bu`$$
CREATE TRIGGER `trg_adjustment_bu`
BEFORE UPDATE ON `adjustment`
FOR EACH ROW
BEGIN
  DECLARE v_cnt           INT DEFAULT 0;
  DECLARE v_lab_id        BIGINT UNSIGNED DEFAULT NULL;
  DECLARE v_stu_id        BIGINT UNSIGNED DEFAULT NULL;
  DECLARE v_from_lab_id   BIGINT UNSIGNED DEFAULT NULL;
  DECLARE v_accept_inner  TINYINT DEFAULT NULL;
  DECLARE v_accept_cross  TINYINT DEFAULT NULL;
  DECLARE v_app_status    VARCHAR(16) DEFAULT NULL;
  DECLARE v_app_round_no  TINYINT UNSIGNED DEFAULT NULL;
  DECLARE v_app_submitted_at DATETIME DEFAULT NULL;
  DECLARE v_round_no      TINYINT UNSIGNED DEFAULT NULL;
  DECLARE v_newer_cnt     INT DEFAULT 0;

  IF NOT (OLD.`student_id` <=> NEW.`student_id`)
     OR NOT (OLD.`application_id` <=> NEW.`application_id`)
     OR NOT (OLD.`round_id` <=> NEW.`round_id`)
     OR NOT (OLD.`adjust_scope` <=> NEW.`adjust_scope`)
     OR NOT (OLD.`from_lab_id` <=> NEW.`from_lab_id`)
     OR NOT (OLD.`from_mentor_id` <=> NEW.`from_mentor_id`)
     OR NOT (OLD.`to_mentor_id` <=> NEW.`to_mentor_id`)
     OR NOT (OLD.`to_lab_id` <=> NEW.`to_lab_id`) THEN

    SELECT COUNT(*) INTO v_cnt FROM `application` WHERE `id` = NEW.`application_id`;
    IF v_cnt = 0 THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：申请单不存在';
    END IF;

    SELECT `student_id`, `accept_inner`, `accept_cross`, `status`, `submitted_at`
      INTO v_stu_id, v_accept_inner, v_accept_cross, v_app_status, v_app_submitted_at
      FROM `application` WHERE `id` = NEW.`application_id`;
    IF NOT (NEW.`student_id` <=> v_stu_id) THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：student_id 与申请单的学生不一致';
    END IF;

    -- 所有轮次（1~4）：申请单必须为已提交或已锁定 —— 单一检查点
    IF v_app_status NOT IN ('SUBMITTED', 'LOCKED') THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：申请单状态必须为已提交或已锁定';
    END IF;

    SELECT COUNT(*) INTO v_cnt FROM `mentor` WHERE `id` = NEW.`to_mentor_id`;
    IF v_cnt = 0 THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：目标导师不存在';
    END IF;

    SELECT `lab_id` INTO v_lab_id FROM `mentor` WHERE `id` = NEW.`to_mentor_id`;
    IF NOT (NEW.`to_lab_id` <=> v_lab_id) THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：to_lab_id 必须等于目标导师所属实训室';
    END IF;

    IF (NEW.`from_lab_id` IS NULL) <> (NEW.`from_mentor_id` IS NULL) THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：from_lab_id 与 from_mentor_id 必须同时为空或同时非空';
    END IF;

    IF NEW.`from_mentor_id` IS NOT NULL THEN
      SELECT COUNT(*) INTO v_cnt FROM `mentor` WHERE `id` = NEW.`from_mentor_id`;
      IF v_cnt = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：来源导师不存在';
      END IF;

      SELECT `lab_id` INTO v_from_lab_id FROM `mentor` WHERE `id` = NEW.`from_mentor_id`;
      IF NOT (NEW.`from_lab_id` <=> v_from_lab_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：from_lab_id 必须等于来源导师所属实训室';
      END IF;
    END IF;

    IF NEW.`adjust_scope` = 'INNER' THEN
      IF NEW.`from_lab_id` IS NOT NULL AND NOT (NEW.`from_lab_id` <=> NEW.`to_lab_id`) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：INNER 调剂的来源与目标实训室必须相同';
      END IF;
      IF NOT (v_accept_inner <=> 1) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：该学生未接受实训室内部调剂';
      END IF;

    ELSEIF NEW.`adjust_scope` = 'CROSS' THEN
      IF NEW.`from_lab_id` IS NOT NULL AND (NEW.`from_lab_id` <=> NEW.`to_lab_id`) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：CROSS 调剂的来源与目标实训室必须不同';
      END IF;
      IF NOT (v_accept_cross <=> 1) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：该学生未接受全院跨实训室调剂';
      END IF;

    ELSE
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：adjust_scope 取值非法';
    END IF;

    SELECT COUNT(*) INTO v_cnt FROM `selection_round` WHERE `id` = NEW.`round_id`;
    IF v_cnt = 0 THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：调剂轮次不存在';
    END IF;

    SELECT `round_no` INTO v_round_no FROM `selection_round` WHERE `id` = NEW.`round_id`;
    IF NOT (v_round_no BETWEEN 1 AND 4) THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：调剂轮次 round_no 必须在 1-4 之间';
    END IF;

    SELECT r.`round_no` INTO v_app_round_no
      FROM `application` a JOIN `selection_round` r ON r.`id` = a.`round_id`
      WHERE a.`id` = NEW.`application_id`;

    IF v_round_no BETWEEN 1 AND 3 THEN
      IF NOT (v_app_round_no <=> v_round_no) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：申请单轮次与本轮调剂轮次不一致';
      END IF;

    ELSEIF v_round_no = 4 THEN
      IF v_app_round_no NOT IN (1, 2, 3) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：第 4 轮调剂必须关联第 1-3 轮的申请单';
      END IF;

      -- 最近一次有效申请：不得存在同一学生、有效状态，且
      --   (A) round_no 更大，或 (B) round_no 相同但 submitted_at 严格更晚 的申请单
      -- NULL 口径：submitted_at 任一侧为 NULL 时无法判定“更晚”，
      --            同轮次且 submitted_at 相等也不算更晚；此类情形放行，由后端裁决
      SELECT COUNT(*) INTO v_newer_cnt
        FROM `application` a JOIN `selection_round` r ON r.`id` = a.`round_id`
        WHERE a.`student_id` = NEW.`student_id`
          AND a.`status` IN ('SUBMITTED', 'LOCKED')
          AND (
            r.`round_no` > v_app_round_no
            OR (
              r.`round_no` = v_app_round_no
              AND a.`submitted_at` IS NOT NULL
              AND v_app_submitted_at IS NOT NULL
              AND a.`submitted_at` > v_app_submitted_at
            )
          );
      IF v_newer_cnt > 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '调剂校验失败：第 4 轮调剂必须使用该学生最近一次有效申请';
      END IF;
    END IF;
  END IF;
END$$


-- -------------------------------------------------------------
-- 9/13 adjustment BEFORE DELETE
-- 校验：无条件拒绝物理删除（含 CANCELLED 历史）
-- -------------------------------------------------------------
DROP TRIGGER IF EXISTS `trg_adjustment_bd`$$
CREATE TRIGGER `trg_adjustment_bd`
BEFORE DELETE ON `adjustment`
FOR EACH ROW
BEGIN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '禁止物理删除：统筹调剂记录为历史数据，只能置 CANCELLED';
END$$


-- -------------------------------------------------------------
-- 10/13 offer BEFORE DELETE
-- 校验：无条件拒绝物理删除（含 PENDING / CANCELLED / EXPIRED 历史）
-- -------------------------------------------------------------
DROP TRIGGER IF EXISTS `trg_offer_bd`$$
CREATE TRIGGER `trg_offer_bd`
BEFORE DELETE ON `offer`
FOR EACH ROW
BEGIN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '禁止物理删除：录取意向为历史数据，只能置 CANCELLED 或 EXPIRED';
END$$


-- -------------------------------------------------------------
-- 11/13 publicity_item BEFORE INSERT
-- 校验：三列快照与 final_assignment 一致；且该录取不得为 REVOKED
-- -------------------------------------------------------------
DROP TRIGGER IF EXISTS `trg_publicity_item_bi`$$
CREATE TRIGGER `trg_publicity_item_bi`
BEFORE INSERT ON `publicity_item`
FOR EACH ROW
BEGIN
  DECLARE v_cnt      INT DEFAULT 0;
  DECLARE v_stu_id   BIGINT UNSIGNED DEFAULT NULL;
  DECLARE v_men_id   BIGINT UNSIGNED DEFAULT NULL;
  DECLARE v_lab_id   BIGINT UNSIGNED DEFAULT NULL;
  DECLARE v_fa_status VARCHAR(24) DEFAULT NULL;

  SELECT COUNT(*) INTO v_cnt FROM `final_assignment` WHERE `id` = NEW.`assignment_id`;
  IF v_cnt = 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '公示明细校验失败：录取记录不存在';
  END IF;

  SELECT `student_id`, `mentor_id`, `lab_id`, `status`
    INTO v_stu_id, v_men_id, v_lab_id, v_fa_status
    FROM `final_assignment` WHERE `id` = NEW.`assignment_id`;

  IF NOT (NEW.`student_id` <=> v_stu_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '公示明细校验失败：student_id 与录取记录不一致';
  END IF;
  IF NOT (NEW.`mentor_id` <=> v_men_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '公示明细校验失败：mentor_id 与录取记录不一致';
  END IF;
  IF NOT (NEW.`lab_id` <=> v_lab_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '公示明细校验失败：lab_id 与录取记录不一致';
  END IF;

  IF v_fa_status = 'REVOKED' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '公示明细校验失败：已撤销的录取记录不得进入公示';
  END IF;
END$$


-- -------------------------------------------------------------
-- 12/13 publicity_item BEFORE UPDATE
-- 校验：仅当 assignment_id / student_id / mentor_id / lab_id 变化时校验快照一致
-- 说明：刻意不校验 final_assignment.status='REVOKED'，
--       否则异议撤销流程（录取随后被撤销）会被挡住
-- -------------------------------------------------------------
DROP TRIGGER IF EXISTS `trg_publicity_item_bu`$$
CREATE TRIGGER `trg_publicity_item_bu`
BEFORE UPDATE ON `publicity_item`
FOR EACH ROW
BEGIN
  DECLARE v_cnt      INT DEFAULT 0;
  DECLARE v_stu_id   BIGINT UNSIGNED DEFAULT NULL;
  DECLARE v_men_id   BIGINT UNSIGNED DEFAULT NULL;
  DECLARE v_lab_id   BIGINT UNSIGNED DEFAULT NULL;

  IF NOT (OLD.`assignment_id` <=> NEW.`assignment_id`)
     OR NOT (OLD.`student_id` <=> NEW.`student_id`)
     OR NOT (OLD.`mentor_id` <=> NEW.`mentor_id`)
     OR NOT (OLD.`lab_id` <=> NEW.`lab_id`) THEN

    SELECT COUNT(*) INTO v_cnt FROM `final_assignment` WHERE `id` = NEW.`assignment_id`;
    IF v_cnt = 0 THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '公示明细校验失败：录取记录不存在';
    END IF;

    SELECT `student_id`, `mentor_id`, `lab_id`
      INTO v_stu_id, v_men_id, v_lab_id
      FROM `final_assignment` WHERE `id` = NEW.`assignment_id`;

    IF NOT (NEW.`student_id` <=> v_stu_id) THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '公示明细校验失败：student_id 与录取记录不一致';
    END IF;
    IF NOT (NEW.`mentor_id` <=> v_men_id) THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '公示明细校验失败：mentor_id 与录取记录不一致';
    END IF;
    IF NOT (NEW.`lab_id` <=> v_lab_id) THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '公示明细校验失败：lab_id 与录取记录不一致';
    END IF;
  END IF;
END$$


-- -------------------------------------------------------------
-- 13/13 publicity_item BEFORE DELETE
-- 校验：无条件拒绝物理删除
-- -------------------------------------------------------------
DROP TRIGGER IF EXISTS `trg_publicity_item_bd`$$
CREATE TRIGGER `trg_publicity_item_bd`
BEFORE DELETE ON `publicity_item`
FOR EACH ROW
BEGIN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '禁止物理删除：公示明细为历史数据';
END$$


DELIMITER ;

-- =============================================================
-- 第三阶段脚本结束：共 13 个触发器对象（8 个校验 + 5 个删除守卫）。
-- 纯校验：无任何 INSERT / UPDATE / DELETE 业务写入，不触碰名额计数列。
-- =============================================================
