(function () {
  "use strict";

  const user = Auth.current();
  if (!user) {
    location.replace("login.html");
    return;
  }

  const PAGES = {
    apply: {
      label: "学生填报",
      group: "学生端",
      roles: ["student"],
      title: "填报平行导师意向",
      lead: "最多选择 3 个实训室，平行志愿不分先后。同时表明是否服从实训室内部调剂，以及是否服从全院实训室调剂。",
      pill: ["填报窗口", "11月2日 08:00–12:00"],
      tpl: "tpl-apply",
      view: "view-apply",
      init: initApply,
    },
    offers: {
      label: "收到 Offer",
      group: "学生端",
      roles: ["student"],
      title: "确认唯一去向",
      lead: "只收到 1 个拟录取时系统自动确认。收到 2 个及以上时，需要在窗口内自己选定一个。逾期未确认视为放弃，空出名额按递补顺位补充。",
      pill: ["确认窗口", "11月4日 08:00–12:00"],
      tpl: "tpl-offers",
      view: "view-offers",
      init: initOffers,
    },
    mentor: {
      label: "导师录取",
      group: "导师端",
      roles: ["mentor"],
      title: "确定拟录取与递补",
      lead: "不论报名是否满额，报名学生都参加面试。综合学习态度、逻辑思维、编程基础和时间投入，给出拟录取、递补或未通过。",
      pill: ["面试与初选", "11月2日 12:00 — 11月3日 17:00"],
      tpl: "tpl-mentor",
      view: "view-mentor",
      init: initMentor,
    },
    admin: {
      label: "管理员",
      group: "管理端",
      roles: ["admin"],
      title: "选拔进程与名额",
      lead: "查看八个阶段、各实训室剩余名额，并推进补录、调剂和公示。调剂按内部调剂、跨实训室调剂、约谈统筹这三档优先级安排。",
      pill: ["当前阶段", "拟录取与学生确认"],
      pillId: "phase-label",
      tpl: "tpl-admin",
      view: "view-admin",
      init: initAdmin,
    },
    notice: {
      label: "公示",
      group: "公共",
      roles: ["student", "mentor", "admin"],
      title: "最终录取名单公示",
      lead: "学院汇总第一轮确认、第二轮和第三轮补录，以及内部调剂、跨室调剂和统筹安置的结果。公示 1 天，无异议后学生正式加入实训室，开展 AI+PBL 项目实训。",
      pill: ["公示期", "公示 1 天"],
      tpl: "tpl-notice",
      view: "view-notice",
      init: initNotice,
    },
  };

  const ORDER = ["apply", "offers", "mentor", "admin", "notice"];
  const allowed = ORDER.filter((id) => PAGES[id].roles.includes(user.role));
  const PREFERRED = { student: "apply", mentor: "mentor", admin: "admin" };
  const home = allowed.includes(PREFERRED[user.role]) ? PREFERRED[user.role] : allowed[0];

  const select = document.getElementById("page-select");
  const hero = document.getElementById("hero");
  const denied = document.getElementById("denied");

  document.getElementById("user-name").textContent = user.name;
  document.getElementById("user-role").textContent = [Auth.label(user.role), user.klass || user.lab || ""]
    .filter(Boolean)
    .join(" · ");
  document.getElementById("user-avatar").textContent = user.name.slice(0, 1);

  document.getElementById("logout").addEventListener("click", () => {
    Auth.logout();
    location.href = "login.html";
  });

  select.innerHTML = (() => {
    const groups = new Map();
    allowed.forEach((id) => {
      const page = PAGES[id];
      if (!groups.has(page.group)) groups.set(page.group, []);
      groups.get(page.group).push(id);
    });
    return [...groups]
      .map(([group, ids]) =>
        `<optgroup label="${group}">${ids
          .map((id) => `<option value="${id}">${PAGES[id].label}</option>`)
          .join("")}</optgroup>`
      )
      .join("");
  })();

  select.addEventListener("change", () => {
    if (select.value) show(select.value);
  });

  document.getElementById("denied-back").addEventListener("click", () => show(home));

  function heroHTML(page) {
    return `
      <div>
        <h1>${page.title}</h1>
        <p class="lead">${page.lead}</p>
      </div>
      <div class="time-pill">
        <span>${page.pill[0]}</span>
        <strong${page.pillId ? ` id="${page.pillId}"` : ""}>${page.pill[1]}</strong>
      </div>`;
  }

  function clearViews() {
    ORDER.forEach((id) => {
      const view = document.getElementById(PAGES[id].view);
      view.hidden = true;
      view.innerHTML = "";
    });
  }

  function show(id) {
    if (!allowed.includes(id)) {
      block(id);
      return;
    }
    clearViews();
    denied.hidden = true;
    const page = PAGES[id];
    select.value = id;
    hero.innerHTML = heroHTML(page);
    const view = document.getElementById(page.view);
    view.innerHTML = document.getElementById(page.tpl).innerHTML;
    view.hidden = false;
    page.init(user);
    syncURL(id);
    window.scrollTo({ top: 0, behavior: "smooth" });
  }

  function block(id) {
    clearViews();
    const page = PAGES[id];
    if (!page) {
      show(home);
      return;
    }
    hero.innerHTML = `
      <div>
        <div class="kicker">访问受限</div>
        <h1>${page.title}</h1>
        <p class="lead">「${page.label}」只对${page.roles.map(Auth.label).join("、")}开放，当前登录身份是${Auth.label(
      user.role
    )}。请切换账号后再进入。</p>
      </div>
      <div class="time-pill"><span>当前身份</span><strong>${Auth.label(user.role)}</strong></div>`;
    select.value = "";
    denied.hidden = false;
    syncURL(id);
  }

  function syncURL(id) {
    try {
      history.replaceState(null, "", "?page=" + id);
    } catch (err) {
      /* 本地 file:// 打开时可能不允许改写地址，忽略即可 */
    }
  }

  function studentCard(account) {
    return {
      name: account.name,
      sid: account.username,
      grade: account.grade || "—",
      major: account.major || "—",
      klass: account.klass || "—",
    };
  }

  const SUBMISSIONS = "submissions";

  function allSubmissions() {
    return Store.get(SUBMISSIONS, []);
  }

  function saveSubmission(record) {
    const list = allSubmissions();
    const index = list.findIndex((item) => item.owner === record.owner);
    if (index >= 0) list[index] = record;
    else list.push(record);
    Store.set(SUBMISSIONS, list);
  }

  function stamp() {
    const now = new Date();
    const pad = (n) => String(n).padStart(2, "0");
    return now.getMonth() + 1 + "月" + now.getDate() + "日 " + pad(now.getHours()) + ":" + pad(now.getMinutes());
  }

  function resumeBlobUrl(resume) {
    const raw = resume.dataUrl.slice(resume.dataUrl.indexOf(",") + 1);
    const bin = atob(raw);
    const bytes = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i += 1) bytes[i] = bin.charCodeAt(i);
    return URL.createObjectURL(new Blob([bytes], { type: "application/pdf" }));
  }

  function viewResume(resume) {
    const url = resumeBlobUrl(resume);
    window.open(url, "_blank");
    setTimeout(() => URL.revokeObjectURL(url), 60000);
  }

  function downloadResume(resume) {
    const url = resumeBlobUrl(resume);
    const link = document.createElement("a");
    link.href = url;
    link.download = resume.name || "简历.pdf";
    document.body.appendChild(link);
    link.click();
    link.remove();
    setTimeout(() => URL.revokeObjectURL(url), 4000);
  }

  function labNamesOf(ids) {
    return ids.map((id) => (APP.labs.find((lab) => lab.id === id) || {}).name).filter(Boolean);
  }

  /* 学生填报 */
  function initApply(account) {
    const PAGE_SIZE = 4;
    const stu = studentCard(account);
    const key = "apply@" + account.username;
    const selected = new Set(Store.get(key + ".labs", []));
    const saved = allSubmissions().find((item) => item.owner === account.username);
    const draft = Store.get(key + ".info", null);
    let resume = saved ? saved.resume : null;
    let page = 1;
    let query = "";

    document.getElementById("stu-name").textContent = stu.name;
    document.getElementById("stu-meta").textContent =
      stu.sid + " · " + stu.grade + " · " + stu.major + " · " + stu.klass;

    const nameEl = document.getElementById("apply-name");
    const sidEl = document.getElementById("apply-sid");
    const classEl = document.getElementById("apply-class");
    nameEl.value = (draft && draft.name) || (saved && saved.name) || account.name;
    sidEl.value = (draft && draft.sid) || (saved && saved.sid) || account.username;
    classEl.value =
      (draft && draft.majorClass) ||
      (saved && saved.majorClass) ||
      [account.major, account.klass].filter((value) => value && value !== "—").join(" ");

    const fileInput = document.getElementById("apply-resume");
    fileInput.addEventListener("change", () => {
      const file = fileInput.files && fileInput.files[0];
      if (!file) return;
      if (file.type !== "application/pdf" && !/\.pdf$/i.test(file.name)) {
        toast("简历只支持 PDF 文件");
        fileInput.value = "";
        return;
      }
      if (file.size > 2 * 1024 * 1024) {
        toast("简历文件不能超过 2 MB");
        fileInput.value = "";
        return;
      }
      const reader = new FileReader();
      reader.onload = () => {
        resume = { name: file.name, size: file.size, dataUrl: reader.result };
        renderResume();
        toast("简历已选择，提交前可更换或移除");
      };
      reader.readAsDataURL(file);
      fileInput.value = "";
    });

    document.getElementById("resume-view").addEventListener("click", () => {
      if (resume) viewResume(resume);
    });
    document.getElementById("resume-remove").addEventListener("click", () => {
      resume = null;
      renderResume();
      toast("已移除简历，提交前请重新上传");
    });

    const inner = document.getElementById("inner");
    const college = document.getElementById("college");
    inner.checked = Store.get(key + ".inner", true);
    college.checked = Store.get(key + ".college", false);
    inner.addEventListener("change", () => Store.set(key + ".inner", inner.checked));
    college.addEventListener("change", () => Store.set(key + ".college", college.checked));

    document.getElementById("q").addEventListener("input", (event) => {
      query = event.target.value.trim();
      page = 1;
      draw();
    });
    document.getElementById("submit").addEventListener("click", () => {
      const info = {
        name: nameEl.value.trim(),
        sid: sidEl.value.trim(),
        majorClass: classEl.value.trim(),
      };
      if (!info.name || !info.sid || !info.majorClass) {
        toast("请填写姓名、学号和专业班级");
        return;
      }
      if (!resume) {
        toast("请先上传 PDF 简历");
        return;
      }
      if (selected.size < 1) {
        toast("请至少选择 1 个实训室");
        return;
      }
      try {
        saveSubmission({
          owner: account.username,
          name: info.name,
          sid: info.sid,
          majorClass: info.majorClass,
          labs: [...selected],
          resume,
          time: stamp(),
        });
      } catch (err) {
        toast("简历保存失败，请压缩到 2 MB 以内后重试");
        return;
      }
      Store.set(key + ".info", info);
      Store.set(key + ".labs", [...selected]);
      Store.set(key + ".submitted", true);
      toast("志愿已提交，仅所选实训室导师可查看你的信息与简历");
      draw();
    });

    function renderResume() {
      const box = document.getElementById("resume-file");
      box.hidden = !resume;
      if (resume) {
        document.getElementById("resume-name").textContent =
          resume.name + " · " + Math.max(1, Math.round(resume.size / 1024)) + " KB";
      }
    }

    function filtered() {
      return APP.labs.filter((lab) => {
        const blob = lab.name + lab.mentor + lab.track + lab.brief;
        if (query && !blob.includes(query)) return false;
        return true;
      });
    }

    function draw() {
      const rows = filtered();
      const list = document.getElementById("list");
      page = renderPager(document.getElementById("pager"), page, PAGE_SIZE, rows.length, (next) => {
        page = next;
        draw();
      });
      const slice = rows.slice((page - 1) * PAGE_SIZE, page * PAGE_SIZE);
      if (!slice.length) {
        list.innerHTML = '<div class="empty">没有符合条件的实训室。</div>';
      } else {
        list.innerHTML = slice
          .map((lab) => {
            const on = selected.has(lab.id);
            return `
        <article class="lab-card${on ? " is-on" : ""}">
          <div class="card-top">
            <span class="tag">${lab.track}</span>
          </div>
          <h3>${lab.name}</h3>
          <p class="meta">导师 ${lab.mentor} · ${lab.title}</p>
          <p class="meta">${lab.brief}</p>
          <div class="card-foot">
            <span class="meta">${on ? "已加入平行意向" : "可填报"}</span>
            <button class="btn tiny${on ? " is-pick" : ""}" type="button" data-id="${lab.id}">
              ${on ? "移出" : "加入意向"}
            </button>
          </div>
        </article>`;
          })
          .join("");
        list.querySelectorAll("button[data-id]").forEach((btn) => {
          btn.addEventListener("click", () => toggle(btn.dataset.id));
        });
      }

      const chips = document.getElementById("chips");
      const picked = APP.labs.filter((lab) => selected.has(lab.id));
      chips.innerHTML = picked.length
        ? picked.map((lab) => `<span class="chip">${lab.name} · ${lab.mentor}</span>`).join("")
        : '<span class="hint">还没有选择。平行意向最多 3 个。</span>';
      document.getElementById("count-hint").textContent = "已选 " + selected.size + " / 3";
      const submitted = Store.get(key + ".submitted", false);
      document.getElementById("submit-state").textContent = submitted ? "已提交，可继续修改后再交" : "未提交";
      document.getElementById("submit-state").className = submitted ? "badge" : "badge warn";
    }

    function toggle(id) {
      if (selected.has(id)) {
        selected.delete(id);
      } else if (selected.size >= 3) {
        toast("最多填报 3 个平行意向");
        return;
      } else {
        selected.add(id);
      }
      Store.set(key + ".labs", [...selected]);
      Store.set(key + ".submitted", false);
      draw();
    }

    renderResume();
    draw();
  }

  /* 收到 Offer */
  function initOffers(account) {
    const PAGE_SIZE = 3;
    const stu = studentCard(account);
    const key = "offer@" + account.username;
    let page = 1;
    let filter = "all";
    let choice = Store.get(key + ".choice", null);

    document.getElementById("stu-name").textContent = stu.name;
    document.getElementById("stu-meta").textContent = stu.sid + " · " + stu.grade + " · " + stu.major;

    document.querySelectorAll("[data-filter]").forEach((btn) => {
      btn.addEventListener("click", () => {
        filter = btn.dataset.filter;
        page = 1;
        document.querySelectorAll("[data-filter]").forEach((item) => item.classList.remove("is-pick"));
        btn.classList.add("is-pick");
        draw();
      });
    });

    function offerCount() {
      return APP.feed.filter((item) => item.kind === "offer").length;
    }

    function visibleStatus(item) {
      if (item.kind !== "offer") return item.kind === "wait" ? "递补" : "通知";
      if (!choice) return "待确认";
      return choice === item.id ? "已确认为唯一去向" : "未选择，视为放弃";
    }

    function filtered() {
      return APP.feed.filter((item) => {
        if (filter === "offer") return item.kind === "offer";
        if (filter === "wait") return item.kind === "wait";
        if (filter === "else") return item.kind !== "offer" && item.kind !== "wait";
        return true;
      });
    }

    function draw() {
      const count = offerCount();
      const rule = document.getElementById("rule");
      if (count <= 1) {
        rule.innerHTML = "<strong>自动确认。</strong> 你目前少于 2 份拟录取，按规定由系统自动确认，无需再选。";
      } else if (!choice) {
        rule.innerHTML =
          "<strong>请选择唯一去向。</strong> 你收到 " + count + " 份拟录取。请在 11月4日 12:00 前确认其中 1 个，其余视为放弃。";
      } else {
        const picked = APP.feed.find((item) => item.id === choice);
        rule.innerHTML = "<strong>已确认。</strong> 唯一去向是" + (picked ? picked.lab : "已选实训室") + "。窗口关闭前可以改选。";
      }

      const state = document.getElementById("choice-state");
      if (choice) {
        state.textContent = "已确认";
        state.className = "badge";
      } else {
        state.textContent = count > 1 ? "待选择" : "自动确认";
        state.className = count > 1 ? "badge warn" : "badge";
      }

      const rows = filtered();
      const list = document.getElementById("list");
      page = renderPager(document.getElementById("pager"), page, PAGE_SIZE, rows.length, (next) => {
        page = next;
        draw();
      });
      const slice = rows.slice((page - 1) * PAGE_SIZE, page * PAGE_SIZE);
      list.innerHTML = slice
        .map((item) => {
          const status = visibleStatus(item);
          const badgeClass = status.includes("放弃") ? "bad" : status === "待确认" || status === "递补" ? "warn" : "";
          const canAct = item.kind === "offer";
          return `
      <article class="feed-card">
        <div class="card-top">
          <span class="tag">${item.round}</span>
          <span class="badge ${badgeClass}">${status}</span>
        </div>
        <h3>${item.lab}</h3>
        <p class="meta">${item.mentor} · ${item.time}</p>
        <p class="meta">${item.text}</p>
        <div class="card-foot">
          <span class="meta">${item.kind === "offer" ? "拟录取 Offer" : item.kind === "wait" ? "递补通知" : "流程通知"}</span>
          ${
            canAct
              ? `<button class="btn tiny${choice === item.id ? " is-pick" : " primary"}" type="button" data-id="${item.id}">${
                  choice === item.id ? "取消确认" : "确认此去向"
                }</button>`
              : ""
          }
        </div>
      </article>`;
        })
        .join("");
      list.querySelectorAll("button[data-id]").forEach((btn) => {
        btn.addEventListener("click", () => {
          choice = choice === btn.dataset.id ? null : btn.dataset.id;
          Store.set(key + ".choice", choice);
          toast(choice ? "已确认唯一去向，其他拟录取视为放弃" : "已取消确认，请重新选择");
          draw();
        });
      });
    }

    draw();
  }

  /* 导师录取 */
  function initMentor(account) {
    const PAGE_SIZE = 5;
    const lab = APP.labs.find((item) => item.name === account.lab);
    const mentor = {
      name: account.name,
      title: account.title || "导师",
      lab: account.lab || "实训室",
      labId: lab ? lab.id : "",
      admitLimit: lab ? lab.left : 3,
    };
    const key = "mentor@" + account.username;
    let decisions = Store.get(key + ".decisions", {});
    let page = 1;
    let filter = "all";

    document.getElementById("lab-title").textContent = mentor.lab + " · " + mentor.name + " " + mentor.title;

    document.querySelectorAll("[data-filter]").forEach((btn) => {
      btn.addEventListener("click", () => {
        filter = btn.dataset.filter;
        page = 1;
        document.querySelectorAll("[data-filter]").forEach((item) => item.classList.remove("is-pick"));
        btn.classList.add("is-pick");
        draw();
      });
    });

    function applications() {
      if (!mentor.labId) return [];
      return allSubmissions().filter((item) => item.labs.includes(mentor.labId));
    }

    function statusOf(owner) {
      return decisions[owner] || "todo";
    }

    function admitCount() {
      return Object.values(decisions).filter((value) => value === "admit").length;
    }

    function filtered() {
      return applications().filter((person) => filter === "all" || statusOf(person.owner) === filter);
    }

    function label(status) {
      if (status === "admit") return "拟录取";
      if (status === "wait") return "递补";
      if (status === "reject") return "未通过";
      return "待评审";
    }

    function draw() {
      const all = applications();
      const admitted = admitCount();
      const left = mentor.admitLimit - admitted;
      document.getElementById("stats").innerHTML = [
        ["收到意向", all.length],
        ["待评审", all.filter((person) => statusOf(person.owner) === "todo").length],
        ["已标记拟录取", admitted],
        ["还可拟录取", Math.max(left, 0)],
      ]
        .map((item) => `<article class="stat"><span>${item[0]}</span><b>${item[1]}</b></article>`)
        .join("");

      const rows = filtered();
      const list = document.getElementById("list");
      page = renderPager(document.getElementById("pager"), page, PAGE_SIZE, rows.length, (next) => {
        page = next;
        draw();
      });
      const slice = rows.slice((page - 1) * PAGE_SIZE, page * PAGE_SIZE);
      if (!slice.length) {
        list.innerHTML = all.length
          ? '<div class="empty">这一类里还没有学生。</div>'
          : '<div class="empty">暂无学生提交意向。学生在学生填报页提交志愿后会出现在这里。</div>';
        return;
      }
      list.innerHTML = slice
        .map((person) => {
          const status = statusOf(person.owner);
          const lockAdmit = status !== "admit" && admitted >= mentor.admitLimit;
          const intents = labNamesOf(person.labs).join("、");
          return `
      <article class="person-card">
        <div class="card-top">
          <span class="tag">${person.majorClass}</span>
          <span class="badge ${status === "reject" ? "bad" : status === "todo" ? "muted" : "warn"}">${label(status)}</span>
        </div>
        <h3>${person.name}</h3>
        <p class="meta">学号 ${person.sid} · 提交于 ${person.time}</p>
        <p class="meta">填报意向：${intents}</p>
        <div class="resume-line">
          <span class="meta">简历 ${person.resume ? person.resume.name : "未上传"}</span>
          <button class="btn tiny" type="button" data-resume="${person.owner}" data-act="view" ${
            person.resume ? "" : "disabled"
          }>在线查看</button>
          <button class="btn tiny" type="button" data-resume="${person.owner}" data-act="download" ${
            person.resume ? "" : "disabled"
          }>下载</button>
        </div>
        <div class="ops">
          <button class="btn tiny${status === "admit" ? " is-pick" : ""}" type="button" data-owner="${person.owner}" data-set="admit" ${
            lockAdmit ? "disabled" : ""
          }>拟录取</button>
          <button class="btn tiny${status === "wait" ? " is-pick" : ""}" type="button" data-owner="${person.owner}" data-set="wait">递补</button>
          <button class="btn tiny${status === "reject" ? " is-pick" : ""}" type="button" data-owner="${person.owner}" data-set="reject">未通过</button>
        </div>
      </article>`;
        })
        .join("");
      list.querySelectorAll("button[data-resume]").forEach((btn) => {
        btn.addEventListener("click", () => {
          const person = applications().find((item) => item.owner === btn.dataset.resume);
          if (!person || !person.resume) {
            toast("该学生没有上传简历");
            return;
          }
          if (btn.dataset.act === "view") viewResume(person.resume);
          else downloadResume(person.resume);
        });
      });
      list.querySelectorAll("button[data-set]").forEach((btn) => {
        btn.addEventListener("click", () => {
          const owner = btn.dataset.owner;
          const next = btn.dataset.set;
          if (statusOf(owner) === next) {
            delete decisions[owner];
          } else if (next === "admit" && statusOf(owner) !== "admit" && admitCount() >= mentor.admitLimit) {
            toast("拟录取已达本轮剩余名额");
            return;
          } else {
            decisions[owner] = next;
          }
          Store.set(key + ".decisions", decisions);
          draw();
        });
      });
    }

    draw();
  }

  /* 管理员 */
  function initAdmin(account) {
    const phases = ["意向填报", "导师初选与面试", "拟录取与学生确认", "第二轮补录", "第三轮补录", "统筹调剂", "结果公示"];
    const key = "admin@" + account.username;
    let phase = Store.get(key + ".phase", 2);
    let log = Store.get(key + ".log", [
      { time: "11月2日 09:40", text: "意向填报窗口已关闭，共受理 164 份有效填报。" },
    ]);

    const statsBase = [
      ["报名学生", "186"],
      ["有效填报", "164"],
      ["待确认 Offer", "37"],
      ["当前空余名额", "23"],
    ];

    function paint() {
      const phaseLabel = document.getElementById("phase-label");
      if (phaseLabel) phaseLabel.textContent = phases[phase] || phases[phases.length - 1];
      document.getElementById("stats").innerHTML = statsBase
        .map((item) => `<article class="stat"><span>${item[0]}</span><b>${item[1]}</b></article>`)
        .join("");
      document.getElementById("board").innerHTML = APP.labBoard
        .map(
          (lab) => `
    <tr>
      <td>${lab.name}</td>
      <td>${lab.mentor}</td>
      <td>${lab.quota}</td>
      <td>${lab.filled}</td>
      <td>${lab.left}</td>
    </tr>
  `
        )
        .join("");
      document.getElementById("log").innerHTML = log
        .map((item) => `<li><b>${item.time}</b>　${item.text}</li>`)
        .join("");
    }

    function pushLog(text) {
      log = [{ time: "刚刚", text }, ...log].slice(0, 8);
      Store.set(key + ".log", log);
      Store.set(key + ".phase", phase);
      paint();
    }

    document.getElementById("act-left").addEventListener("click", () => {
      pushLog("已向未录取学生公布各实训室剩余名额，开放重新填报。");
      toast("剩余名额已公布");
    });
    document.getElementById("act-round").addEventListener("click", () => {
      phase = Math.min(phase + 1, phases.length - 1);
      pushLog("进程已推进到「" + phases[phase] + "」。补录仍需面试、双向确认和顺位递补。");
      toast("已进入" + phases[phase]);
    });
    document.getElementById("act-pool").addEventListener("click", () => {
      phase = Math.max(phase, 5);
      pushLog("三轮后的剩余名额已纳入全院调剂池。优先级：内部调剂、跨实训室调剂、约谈统筹安置。");
      toast("调剂池已生成");
    });
    document.getElementById("act-notice").addEventListener("click", () => {
      phase = phases.length - 1;
      Store.set("notice.published", true);
      pushLog("最终名单已发布，公示 1 天。无异议后学生正式入组，开展 AI+PBL 项目实训。");
      toast("公示已发布");
    });

    paint();
  }

  /* 公示 */
  function initNotice(account) {
    const PAGE_SIZE = 6;
    let page = 1;
    let query = "";
    const sid = account.role === "student" ? account.username : "";
    const choice = sid ? Store.get("offer@" + account.username + ".choice", null) : null;

    document.getElementById("q").addEventListener("input", (event) => {
      query = event.target.value.trim();
      page = 1;
      draw();
    });

    function rows() {
      const picked = choice ? APP.feed.find((item) => item.id === choice && item.kind === "offer") : null;
      const list = APP.results.map((item) => {
        if (!sid || item.sid !== sid) return item;
        if (!picked) return { ...item, state: "待学生确认" };
        return { ...item, lab: picked.lab, mentor: picked.mentor, state: "学生已确认" };
      });
      if (sid && picked && !list.some((item) => item.sid === sid)) {
        list.unshift({
          name: account.name,
          sid,
          lab: picked.lab,
          mentor: picked.mentor,
          state: "学生已确认",
        });
      }
      return list.filter((item) => {
        const blob = item.name + item.sid + item.lab + item.mentor;
        return !query || blob.includes(query);
      });
    }

    function draw() {
      const data = rows();
      const body = document.getElementById("rows");
      const empty = document.getElementById("empty");
      page = renderPager(document.getElementById("pager"), page, PAGE_SIZE, data.length, (next) => {
        page = next;
        draw();
      });
      const slice = data.slice((page - 1) * PAGE_SIZE, page * PAGE_SIZE);
      empty.hidden = slice.length > 0;
      body.innerHTML = slice
        .map(
          (item, index) => `
    <tr>
      <td>${(page - 1) * PAGE_SIZE + index + 1}</td>
      <td>${item.name}</td>
      <td>${item.sid}</td>
      <td>${item.lab}</td>
      <td>${item.mentor}</td>
      <td>${item.state}</td>
    </tr>
  `
        )
        .join("");
    }

    draw();
  }

  const initial = new URLSearchParams(location.search).get("page");
  show(initial && PAGES[initial] ? initial : home);
})();
