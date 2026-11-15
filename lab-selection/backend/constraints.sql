-- =============================================================
-- 师生双向选择管理系统 - 第二阶段：约束与索引脚本（修正版）
-- 文件：constraints.sql
-- 前置：先执行 schema.sql（第一阶段 14 张表）
-- 目标库：MySQL 8.0.16 及以上（CHECK 约束自 8.0.16 起真正生效）
-- -------------------------------------------------------------
-- 【本脚本内容】
--   1) 4 个虚拟生成列（VIRTUAL）+ 对应唯一索引
--   2) 唯一索引、普通索引
--   3) CHECK 约束（单表、行内可判定）
--   4) 外键（ON DELETE RESTRICT / ON UPDATE RESTRICT）
-- 不含：触发器、存储过程、函数、INSERT 初始化数据、任何后端代码；
--       不修改已确认的字段名/类型/可空性/默认值/含义，不增删表。
-- -------------------------------------------------------------
-- 【枚举字段处理口径】
--   A. 状态字段：凡取值已明确的，用数据库 CHECK 白名单约束。
--   B. 原因字段：offer.cancel_reason、quota_hold.release_reason、
--      final_assignment.revoke_reason —— 本脚本刻意不建 CHECK，
--      由后端做白名单校验，并把最终原因与说明写入 operation_log.detail。
--      原因码未来可能扩展，放在数据库层会带来迁移成本。
--   C. 单值状态字段：lab.status、mentor.status、sys_account.status 保留为恒单值
--      （ENABLED / ENABLED / ACTIVE），本脚本不为其加 CHECK，也不新增状态值。
--      以下三个字段的取值已确认，已按白名单加 CHECK（默认值沿用第一阶段）：
--        selection_round.status（CLOSED / OPEN，DEFAULT 'CLOSED'）
--        publicity.status（PENDING / ONGOING / FINISHED，DEFAULT 'PENDING'）
--        publicity_item.objection_status（NONE / PENDING / VALID / INVALID，DEFAULT 'NONE'）
-- -------------------------------------------------------------
-- 【本脚本不覆盖、交由后端事务保证的业务规则（跨行/跨表，不伪装成单表 CHECK）】
--   * 名额占用以 quota_hold.hold_status='ACTIVE' 为唯一口径；
--   * mentor.used_quota / lab.used_quota 由后端事务维护，触发器不计数；
--   * mentor.confirmed_count 只统计 final_assignment.status='EFFECTIVE'；
--   * 第 1 轮填 3 个志愿，第 2、3 轮 1–3 个，第 4 轮不填报；
--   * adjustment.adjust_scope 与 final_assignment.source 的一致性（跨表）；
--   * 一名学生最终只能有一条有效 final_assignment（由生成列唯一索引兜底）。
-- =============================================================

-- -------------------------------------------------------------
-- 选库（与 schema.sql 保持一致，避免客户端未选库报 1044/1046）
-- 若已有目标库，可删掉下面两条语句，手动选中该库后再执行本脚本
-- -------------------------------------------------------------
CREATE DATABASE IF NOT EXISTS `mentor_selection`
  DEFAULT CHARACTER SET utf8mb4
  DEFAULT COLLATE utf8mb4_0900_ai_ci;

USE `mentor_selection`;

SET NAMES utf8mb4;


-- =============================================================
-- 第 0 部分：生成列（全部 VIRTUAL）
--   理由：这些列是纯派生值，仅用于唯一索引兜底“同一主体仅一条有效记录”，
--         不参与业务读取；VIRTUAL 不占行内存储，值在二级索引中落地；
--         MySQL 8.0 InnoDB 支持在虚拟生成列上建二级索引（含 UNIQUE）。
-- =============================================================

-- 规则：同一申请单内，同一位导师最多只能有一条 ACTIVE 志愿
ALTER TABLE `application_choice`
  ADD COLUMN `active_mentor_id` BIGINT UNSIGNED
    GENERATED ALWAYS AS (CASE WHEN `status` = 'ACTIVE' THEN `mentor_id` ELSE NULL END) VIRTUAL;

-- 规则：同一学生最多只能有一条 CONFIRMED 的 offer
ALTER TABLE `offer`
  ADD COLUMN `active_confirmed_student` BIGINT UNSIGNED
    GENERATED ALWAYS AS (CASE WHEN `status` = 'CONFIRMED' THEN `student_id` ELSE NULL END) VIRTUAL;

-- 规则：同一学生最多只能有一条 EFFECTIVE 的调剂记录
ALTER TABLE `adjustment`
  ADD COLUMN `active_adjust_student` BIGINT UNSIGNED
    GENERATED ALWAYS AS (CASE WHEN `status` = 'EFFECTIVE' THEN `student_id` ELSE NULL END) VIRTUAL;

-- 规则：一名学生最终只能有一条有效（非 REVOKED）录取结果
ALTER TABLE `final_assignment`
  ADD COLUMN `active_assignment_student` BIGINT UNSIGNED
    GENERATED ALWAYS AS (CASE WHEN `status` <> 'REVOKED' THEN `student_id` ELSE NULL END) VIRTUAL;


-- =============================================================
-- 第 1 部分：唯一索引（含依赖生成列的唯一索引）
--   说明：UNIQUE 索引允许多个 NULL，因此“有效记录唯一”只需单列即可成立。
-- =============================================================

-- 实验室名称唯一（全局按名称唯一）；mentor.name、student.name 明确不建唯一
ALTER TABLE `lab`
  ADD UNIQUE KEY `uq_lab_name` (`name`);

-- 学号唯一
ALTER TABLE `student`
  ADD UNIQUE KEY `uq_student_sno` (`sno`);

-- 登录名唯一
ALTER TABLE `sys_account`
  ADD UNIQUE KEY `uq_sys_account_username` (`username`);

-- 轮次号唯一（同时作为 1~4 取值依据）
ALTER TABLE `selection_round`
  ADD UNIQUE KEY `uq_selection_round_no` (`round_no`);

-- 同一学生在同一轮只能有一张申请单
ALTER TABLE `application`
  ADD UNIQUE KEY `uq_application_student_round` (`student_id`, `round_id`);

-- 同一申请单内同一导师只能有一条有效志愿；
-- 注意：唯一索引必须包含 application_id，不能只对生成列单列建唯一索引
ALTER TABLE `application_choice`
  ADD UNIQUE KEY `uq_application_choice_app_active` (`application_id`, `active_mentor_id`),
  -- 同一申请单内志愿序号唯一（preference_no 仅作标识，不参与录取排序）
  ADD UNIQUE KEY `uq_application_choice_app_pref` (`application_id`, `preference_no`);

-- 同一学生最多一条 CONFIRMED offer
ALTER TABLE `offer`
  ADD UNIQUE KEY `uq_offer_active_confirmed_student` (`active_confirmed_student`);

-- 同一条 offer / 调剂记录最多产生一条名额占用（NULL 可重复）
ALTER TABLE `quota_hold`
  ADD UNIQUE KEY `uq_quota_hold_offer` (`offer_id`),
  ADD UNIQUE KEY `uq_quota_hold_adjustment` (`adjustment_id`);

-- 同一学生最多一条 EFFECTIVE 调剂
ALTER TABLE `adjustment`
  ADD UNIQUE KEY `uq_adjustment_active_student` (`active_adjust_student`);

-- 同一学生最多一条有效录取；offer / 调剂来源各自只能产生一条录取记录
ALTER TABLE `final_assignment`
  ADD UNIQUE KEY `uq_final_assignment_active_student` (`active_assignment_student`),
  ADD UNIQUE KEY `uq_final_assignment_offer` (`offer_id`),
  ADD UNIQUE KEY `uq_final_assignment_adjustment` (`adjustment_id`);

-- 同一轮只能公示一次
ALTER TABLE `publicity`
  ADD UNIQUE KEY `uq_publicity_round` (`round_id`);


-- =============================================================
-- 第 2 部分：普通索引（外键列 / 常用状态列 / 时间列 / 配额统计列）
--   原则：已被唯一索引最左前缀覆盖的列不再重复建单列索引。
-- =============================================================

-- mentor：按实验室筛选导师并带状态（左前缀覆盖外键 mentor.lab_id）
ALTER TABLE `mentor`
  ADD KEY `idx_mentor_lab_status` (`lab_id`, `status`);

-- student：状态筛选
ALTER TABLE `student`
  ADD KEY `idx_student_status` (`status`);

-- sys_account：按角色+业务主体反查账号（左前缀覆盖 role）
ALTER TABLE `sys_account`
  ADD KEY `idx_sys_account_role_ref` (`role`, `ref_id`);

-- application：按轮次+状态检索（round_id 外键索引；student_id 已由唯一索引最左前缀覆盖）
ALTER TABLE `application`
  ADD KEY `idx_application_round_status` (`round_id`, `status`);

-- application_choice：按导师反查志愿（application_id 已由两个唯一索引最左前缀覆盖）
ALTER TABLE `application_choice`
  ADD KEY `idx_application_choice_mentor_status` (`mentor_id`, `status`);

-- offer：学生/导师/轮次检索 + 超时扫描
ALTER TABLE `offer`
  ADD KEY `idx_offer_student_status` (`student_id`, `status`),
  ADD KEY `idx_offer_mentor_status` (`mentor_id`, `status`),
  ADD KEY `idx_offer_round_status` (`round_id`, `status`),
  ADD KEY `idx_offer_status_expires` (`status`, `expires_at`);

-- quota_hold：名额占用统计口径（offer_id / adjustment_id 已由唯一索引覆盖）
ALTER TABLE `quota_hold`
  ADD KEY `idx_quota_hold_mentor_status` (`mentor_id`, `hold_status`),
  ADD KEY `idx_quota_hold_lab_status` (`lab_id`, `hold_status`);

-- adjustment：学生/申请/轮次/来源/目标/批次检索
ALTER TABLE `adjustment`
  ADD KEY `idx_adjustment_student_status` (`student_id`, `status`),
  ADD KEY `idx_adjustment_application` (`application_id`),
  ADD KEY `idx_adjustment_round_status` (`round_id`, `status`),
  ADD KEY `idx_adjustment_from_lab` (`from_lab_id`),
  ADD KEY `idx_adjustment_from_mentor` (`from_mentor_id`),
  ADD KEY `idx_adjustment_to_mentor_status` (`to_mentor_id`, `status`),
  ADD KEY `idx_adjustment_to_lab` (`to_lab_id`),
  ADD KEY `idx_adjustment_batch_no` (`batch_no`);

-- final_assignment：学生检索 + mentor.confirmed_count 统计（mentor_id + EFFECTIVE）+ 实验室统计
ALTER TABLE `final_assignment`
  ADD KEY `idx_final_assignment_student` (`student_id`),
  ADD KEY `idx_final_assignment_mentor_status` (`mentor_id`, `status`),
  ADD KEY `idx_final_assignment_lab_status` (`lab_id`, `status`);

-- publicity_item：按公示批次+异议状态检索，及各方反查
-- 说明：新增 UNIQUE(publicity_id, assignment_id) 的最左前缀是 publicity_id，
--       但它不能服务“按异议状态过滤”，故保留 (publicity_id, objection_status) 复合索引；
--       两者不是互为前缀，不构成重复索引。
ALTER TABLE `publicity_item`
  ADD KEY `idx_publicity_item_publicity_status` (`publicity_id`, `objection_status`),
  ADD KEY `idx_publicity_item_assignment` (`assignment_id`),
  ADD KEY `idx_publicity_item_student` (`student_id`),
  ADD KEY `idx_publicity_item_mentor` (`mentor_id`),
  ADD KEY `idx_publicity_item_lab` (`lab_id`);

-- operation_log：操作人+对象检索，以及按时间检索
-- 说明：idx_operation_log_operator_target 的最左前缀 operator_id 可直接服务新加的操作人外键，
--       不需要再为 operator_id 单独建索引。
ALTER TABLE `operation_log`
  ADD KEY `idx_operation_log_operator_target` (`operator_id`, `target_type`, `target_id`),
  ADD KEY `idx_operation_log_created_at` (`created_at`);

-- publicity_item：同一公示批次内，同一条录取结果不得重复出现
-- 说明：唯一索引左前缀 publicity_id 同时可服务外键 fk_publicity_item_publicity；
--       assignment_id 单列索引仍需保留（用于 fk_publicity_item_assignment 与按录取反查）。
ALTER TABLE `publicity_item`
  ADD UNIQUE KEY `uq_publicity_item_publicity_assignment` (`publicity_id`, `assignment_id`);


-- =============================================================
-- 第 3 部分：CHECK 约束（仅单表、行内可判定；跨表规则不伪装成 CHECK）
-- =============================================================

-- lab：已用名额下界与非负、且不得超过容量。
-- 仅作最后数据防线，不替代后端事务、行锁与条件更新。
ALTER TABLE `lab`
  ADD CONSTRAINT `chk_lab_used_quota`
    CHECK (`used_quota` >= 0 AND `used_quota` <= `capacity`);

-- mentor：已用名额下界与非负、且不得超过个人名额。
-- 仅作最后数据防线，不替代后端事务、行锁与条件更新。
ALTER TABLE `mentor`
  ADD CONSTRAINT `chk_mentor_used_quota`
    CHECK (`used_quota` >= 0 AND `used_quota` <= `quota`);

-- student：在册状态
ALTER TABLE `student`
  ADD CONSTRAINT `chk_student_status` CHECK (`status` IN ('ACTIVE', 'WITHDRAWN'));

-- sys_account：角色白名单（已明确为 ADMIN / STUDENT / MENTOR）
ALTER TABLE `sys_account`
  ADD CONSTRAINT `chk_sys_account_role`
    CHECK (`role` IN ('ADMIN', 'STUDENT', 'MENTOR')),
  -- 多重引用规则：ADMIN 不挂业务主体，STUDENT/MENTOR 必挂
  ADD CONSTRAINT `chk_sys_account_ref_role` CHECK (
    (`role` = 'ADMIN' AND `ref_id` IS NULL)
    OR (`role` IN ('STUDENT', 'MENTOR') AND `ref_id` IS NOT NULL)
  );

-- selection_round：轮次号 1~4（1–3 填报选拔轮，4 统筹调剂阶段）
-- status：CLOSED / OPEN（默认 'CLOSED'，沿用第一阶段字段默认值）
ALTER TABLE `selection_round`
  ADD CONSTRAINT `chk_selection_round_no` CHECK (`round_no` BETWEEN 1 AND 4),
  ADD CONSTRAINT `chk_selection_round_status` CHECK (`status` IN ('CLOSED', 'OPEN'));

-- application：状态与两类调剂意向
ALTER TABLE `application`
  ADD CONSTRAINT `chk_application_status`
    CHECK (`status` IN ('DRAFT', 'SUBMITTED', 'LOCKED', 'CANCELLED')),
  ADD CONSTRAINT `chk_application_accept_inner` CHECK (`accept_inner` IN (0, 1)),
  ADD CONSTRAINT `chk_application_accept_cross` CHECK (`accept_cross` IN (0, 1));

-- application_choice：志愿状态
ALTER TABLE `application_choice`
  ADD CONSTRAINT `chk_application_choice_status` CHECK (`status` IN ('ACTIVE', 'WITHDRAWN'));

-- offer：状态白名单（无 DECLINED）
ALTER TABLE `offer`
  ADD CONSTRAINT `chk_offer_status`
    CHECK (`status` IN ('PENDING', 'CONFIRMED', 'EXPIRED', 'CANCELLED', 'REVOKED')),
  -- 状态与确认方式联动：
  --   PENDING    -> confirm_mode 必须为 NULL
  --   CONFIRMED  -> confirm_mode 必须非 NULL，且为 AUTO / MANUAL
  --   REVOKED    -> confirm_mode 必须非 NULL，且保留 AUTO / MANUAL
  --   CANCELLED  -> confirm_mode 必须为 NULL
  --   EXPIRED    -> confirm_mode 必须为 NULL
  -- 注意：confirm_mode 允许 NULL，而 CHECK 结果为 UNKNOWN 时按通过处理，
  --       所以 CONFIRMED / REVOKED 分支必须显式写 IS NOT NULL，
  --       否则 NULL IN ('AUTO','MANUAL') 得到 UNKNOWN，会被放行。
  -- 该联动同时约束了 confirm_mode 的取值域（NULL 或 AUTO/MANUAL），故不再单列 CHECK。
  ADD CONSTRAINT `chk_offer_status_confirm_mode` CHECK (
    (`status` = 'PENDING' AND `confirm_mode` IS NULL)
    OR (`status` = 'CONFIRMED'
        AND `confirm_mode` IS NOT NULL
        AND `confirm_mode` IN ('AUTO', 'MANUAL'))
    OR (`status` = 'REVOKED'
        AND `confirm_mode` IS NOT NULL
        AND `confirm_mode` IN ('AUTO', 'MANUAL'))
    OR (`status` IN ('CANCELLED', 'EXPIRED') AND `confirm_mode` IS NULL)
  );

-- quota_hold：占用状态 + 来源互斥（offer_id 与 adjustment_id 恰好一个非空）
ALTER TABLE `quota_hold`
  ADD CONSTRAINT `chk_quota_hold_status` CHECK (`hold_status` IN ('ACTIVE', 'RELEASED')),
  ADD CONSTRAINT `chk_quota_hold_source_xor` CHECK (
    (`offer_id` IS NULL AND `adjustment_id` IS NOT NULL)
    OR (`offer_id` IS NOT NULL AND `adjustment_id` IS NULL)
  );

-- adjustment：调剂范围/处理方式/状态（无 FAILED）
ALTER TABLE `adjustment`
  ADD CONSTRAINT `chk_adjustment_scope` CHECK (`adjust_scope` IN ('INNER', 'CROSS')),
  ADD CONSTRAINT `chk_adjustment_handling_method` CHECK (`handling_method` IN ('AUTO', 'MANUAL')),
  ADD CONSTRAINT `chk_adjustment_status` CHECK (`status` IN ('EFFECTIVE', 'CANCELLED'));

-- final_assignment：状态、来源互斥、来源与来源字段的对应关系
ALTER TABLE `final_assignment`
  ADD CONSTRAINT `chk_final_assignment_status`
    CHECK (`status` IN ('PENDING_EFFECTIVE', 'EFFECTIVE', 'REVOKED')),
  ADD CONSTRAINT `chk_final_assignment_origin_xor` CHECK (
    (`offer_id` IS NULL AND `adjustment_id` IS NOT NULL)
    OR (`offer_id` IS NOT NULL AND `adjustment_id` IS NULL)
  ),
  ADD CONSTRAINT `chk_final_assignment_source_origin` CHECK (
    (`source` = 'OFFER' AND `offer_id` IS NOT NULL AND `adjustment_id` IS NULL)
    OR (`source` IN ('INNER_ADJUST', 'CROSS_ADJUST')
        AND `adjustment_id` IS NOT NULL AND `offer_id` IS NULL)
  );

-- publicity：公示批次状态（默认 'PENDING'，沿用第一阶段字段默认值）
ALTER TABLE `publicity`
  ADD CONSTRAINT `chk_publicity_status`
    CHECK (`status` IN ('PENDING', 'ONGOING', 'FINISHED'));

-- publicity_item：异议状态（默认 'NONE'，沿用第一阶段字段默认值）
ALTER TABLE `publicity_item`
  ADD CONSTRAINT `chk_publicity_item_objection_status`
    CHECK (`objection_status` IN ('NONE', 'PENDING', 'VALID', 'INVALID'));

-- 原因字段不做 CHECK（交后端白名单校验，并通过 operation_log.detail 记录）：
--   offer.cancel_reason、quota_hold.release_reason、final_assignment.revoke_reason


-- =============================================================
-- 第 4 部分：外键（子列与被引用列均为 BIGINT UNSIGNED，类型/符号一致）
--   策略统一：ON DELETE RESTRICT / ON UPDATE RESTRICT
--   理由：均为业务历史数据，禁止级联删除；主键为自增代理键，正常流程不会更新，
--         若被引用键被改动应显式报错而不是静默传播。
-- =============================================================

-- mentor -> lab
ALTER TABLE `mentor`
  ADD CONSTRAINT `fk_mentor_lab`
    FOREIGN KEY (`lab_id`) REFERENCES `lab` (`id`)
    ON DELETE RESTRICT ON UPDATE RESTRICT;

-- application -> student / selection_round
ALTER TABLE `application`
  ADD CONSTRAINT `fk_application_student`
    FOREIGN KEY (`student_id`) REFERENCES `student` (`id`)
    ON DELETE RESTRICT ON UPDATE RESTRICT,
  ADD CONSTRAINT `fk_application_round`
    FOREIGN KEY (`round_id`) REFERENCES `selection_round` (`id`)
    ON DELETE RESTRICT ON UPDATE RESTRICT;

-- application_choice -> application / mentor
ALTER TABLE `application_choice`
  ADD CONSTRAINT `fk_application_choice_application`
    FOREIGN KEY (`application_id`) REFERENCES `application` (`id`)
    ON DELETE RESTRICT ON UPDATE RESTRICT,
  ADD CONSTRAINT `fk_application_choice_mentor`
    FOREIGN KEY (`mentor_id`) REFERENCES `mentor` (`id`)
    ON DELETE RESTRICT ON UPDATE RESTRICT;

-- offer -> student / mentor / selection_round
ALTER TABLE `offer`
  ADD CONSTRAINT `fk_offer_student`
    FOREIGN KEY (`student_id`) REFERENCES `student` (`id`)
    ON DELETE RESTRICT ON UPDATE RESTRICT,
  ADD CONSTRAINT `fk_offer_mentor`
    FOREIGN KEY (`mentor_id`) REFERENCES `mentor` (`id`)
    ON DELETE RESTRICT ON UPDATE RESTRICT,
  ADD CONSTRAINT `fk_offer_round`
    FOREIGN KEY (`round_id`) REFERENCES `selection_round` (`id`)
    ON DELETE RESTRICT ON UPDATE RESTRICT;

-- quota_hold -> offer / adjustment / mentor / lab
ALTER TABLE `quota_hold`
  ADD CONSTRAINT `fk_quota_hold_offer`
    FOREIGN KEY (`offer_id`) REFERENCES `offer` (`id`)
    ON DELETE RESTRICT ON UPDATE RESTRICT,
  ADD CONSTRAINT `fk_quota_hold_adjustment`
    FOREIGN KEY (`adjustment_id`) REFERENCES `adjustment` (`id`)
    ON DELETE RESTRICT ON UPDATE RESTRICT,
  ADD CONSTRAINT `fk_quota_hold_mentor`
    FOREIGN KEY (`mentor_id`) REFERENCES `mentor` (`id`)
    ON DELETE RESTRICT ON UPDATE RESTRICT,
  ADD CONSTRAINT `fk_quota_hold_lab`
    FOREIGN KEY (`lab_id`) REFERENCES `lab` (`id`)
    ON DELETE RESTRICT ON UPDATE RESTRICT;

-- adjustment -> student / application / selection_round / lab(来源) / mentor(来源/目标) / lab(目标)
ALTER TABLE `adjustment`
  ADD CONSTRAINT `fk_adjustment_student`
    FOREIGN KEY (`student_id`) REFERENCES `student` (`id`)
    ON DELETE RESTRICT ON UPDATE RESTRICT,
  ADD CONSTRAINT `fk_adjustment_application`
    FOREIGN KEY (`application_id`) REFERENCES `application` (`id`)
    ON DELETE RESTRICT ON UPDATE RESTRICT,
  ADD CONSTRAINT `fk_adjustment_round`
    FOREIGN KEY (`round_id`) REFERENCES `selection_round` (`id`)
    ON DELETE RESTRICT ON UPDATE RESTRICT,
  ADD CONSTRAINT `fk_adjustment_from_lab`
    FOREIGN KEY (`from_lab_id`) REFERENCES `lab` (`id`)
    ON DELETE RESTRICT ON UPDATE RESTRICT,
  ADD CONSTRAINT `fk_adjustment_from_mentor`
    FOREIGN KEY (`from_mentor_id`) REFERENCES `mentor` (`id`)
    ON DELETE RESTRICT ON UPDATE RESTRICT,
  ADD CONSTRAINT `fk_adjustment_to_mentor`
    FOREIGN KEY (`to_mentor_id`) REFERENCES `mentor` (`id`)
    ON DELETE RESTRICT ON UPDATE RESTRICT,
  ADD CONSTRAINT `fk_adjustment_to_lab`
    FOREIGN KEY (`to_lab_id`) REFERENCES `lab` (`id`)
    ON DELETE RESTRICT ON UPDATE RESTRICT;

-- final_assignment -> student / mentor / lab / offer / adjustment
ALTER TABLE `final_assignment`
  ADD CONSTRAINT `fk_final_assignment_student`
    FOREIGN KEY (`student_id`) REFERENCES `student` (`id`)
    ON DELETE RESTRICT ON UPDATE RESTRICT,
  ADD CONSTRAINT `fk_final_assignment_mentor`
    FOREIGN KEY (`mentor_id`) REFERENCES `mentor` (`id`)
    ON DELETE RESTRICT ON UPDATE RESTRICT,
  ADD CONSTRAINT `fk_final_assignment_lab`
    FOREIGN KEY (`lab_id`) REFERENCES `lab` (`id`)
    ON DELETE RESTRICT ON UPDATE RESTRICT,
  ADD CONSTRAINT `fk_final_assignment_offer`
    FOREIGN KEY (`offer_id`) REFERENCES `offer` (`id`)
    ON DELETE RESTRICT ON UPDATE RESTRICT,
  ADD CONSTRAINT `fk_final_assignment_adjustment`
    FOREIGN KEY (`adjustment_id`) REFERENCES `adjustment` (`id`)
    ON DELETE RESTRICT ON UPDATE RESTRICT;

-- publicity -> selection_round
ALTER TABLE `publicity`
  ADD CONSTRAINT `fk_publicity_round`
    FOREIGN KEY (`round_id`) REFERENCES `selection_round` (`id`)
    ON DELETE RESTRICT ON UPDATE RESTRICT;

-- publicity_item -> publicity / final_assignment / student / mentor / lab
ALTER TABLE `publicity_item`
  ADD CONSTRAINT `fk_publicity_item_publicity`
    FOREIGN KEY (`publicity_id`) REFERENCES `publicity` (`id`)
    ON DELETE RESTRICT ON UPDATE RESTRICT,
  ADD CONSTRAINT `fk_publicity_item_assignment`
    FOREIGN KEY (`assignment_id`) REFERENCES `final_assignment` (`id`)
    ON DELETE RESTRICT ON UPDATE RESTRICT,
  ADD CONSTRAINT `fk_publicity_item_student`
    FOREIGN KEY (`student_id`) REFERENCES `student` (`id`)
    ON DELETE RESTRICT ON UPDATE RESTRICT,
  ADD CONSTRAINT `fk_publicity_item_mentor`
    FOREIGN KEY (`mentor_id`) REFERENCES `mentor` (`id`)
    ON DELETE RESTRICT ON UPDATE RESTRICT,
  ADD CONSTRAINT `fk_publicity_item_lab`
    FOREIGN KEY (`lab_id`) REFERENCES `lab` (`id`)
    ON DELETE RESTRICT ON UPDATE RESTRICT;

-- operation_log -> sys_account（已确认 operator_id 指向登录账号）
-- 保持 operator_id 可空，以支持系统自动操作（无操作人）。
-- 索引复用 idx_operation_log_operator_target 的最左前缀 operator_id，无需新建索引。
ALTER TABLE `operation_log`
  ADD CONSTRAINT `fk_operation_log_operator`
    FOREIGN KEY (`operator_id`) REFERENCES `sys_account` (`id`)
    ON DELETE RESTRICT ON UPDATE RESTRICT;

-- =============================================================
-- 第二阶段脚本结束。未包含触发器、存储过程、函数、INSERT。
-- =============================================================
