window.Auth = (function () {
  const KEY = "auth.accounts";
  const SESSION = "auth.session";
  const LABELS = { student: "学生", mentor: "导师", admin: "管理员" };

  function digest(text) {
    let h = 5381;
    for (let i = 0; i < text.length; i += 1) {
      h = ((h << 5) + h + text.charCodeAt(i)) >>> 0;
    }
    return "h" + h.toString(16);
  }

  function seed() {
    if (Store.get(KEY, null)) return;
    Store.set(KEY, [
      {
        role: "student",
        username: "2023210108",
        name: "林知夏",
        password: digest("123456"),
        grade: "2023 级",
        major: "人工智能",
        klass: "智能 2301",
      },
      {
        role: "mentor",
        username: "zhangheng",
        name: "张衡",
        password: digest("123456"),
        title: "副教授",
        lab: "智能感知实训室",
      },
      { role: "admin", username: "admin", name: "学院管理员", password: digest("123456") },
    ]);
  }

  function all() {
    seed();
    return Store.get(KEY, []);
  }

  function find(role, username) {
    return all().find((item) => item.role === role && item.username === username) || null;
  }

  function login(role, username, password) {
    const account = find(role, (username || "").trim());
    if (!account) return { ok: false, message: "该身份下没有这个账号，请先注册。" };
    if (account.password !== digest(password || "")) return { ok: false, message: "密码不正确，请重新输入。" };
    Store.set(SESSION, { role: account.role, username: account.username });
    return { ok: true, account };
  }

  function register(info) {
    if (!LABELS[info.role]) return { ok: false, message: "请先选择身份。" };
    const name = (info.name || "").trim();
    const username = (info.username || "").trim();
    if (name.length < 2) return { ok: false, message: "请填写姓名（至少 2 个字）。" };
    if (!/^[A-Za-z0-9_]{4,20}$/.test(username)) return { ok: false, message: "账号需为 4–20 位字母、数字或下划线。" };
    if ((info.password || "").length < 6) return { ok: false, message: "密码至少 6 位。" };
    if (info.password !== info.confirm) return { ok: false, message: "两次输入的密码不一致。" };
    if (find(info.role, username)) return { ok: false, message: "该身份下账号已存在，请直接登录。" };

    const account = { role: info.role, username, name, password: digest(info.password) };
    if (info.role === "student") {
      account.grade = (info.grade || "").trim() || "—";
      account.major = (info.major || "").trim() || "—";
      account.klass = (info.klass || "").trim() || "—";
    }
    if (info.role === "mentor") {
      account.lab = info.lab || "智能感知实训室";
      account.title = "导师";
    }
    const list = all();
    list.push(account);
    Store.set(KEY, list);
    Store.set(SESSION, { role: account.role, username: account.username });
    return { ok: true, account };
  }

  function session() {
    return Store.get(SESSION, null);
  }

  function current() {
    const now = session();
    if (!now) return null;
    return find(now.role, now.username);
  }

  function logout() {
    Store.remove(SESSION);
  }

  function label(role) {
    return LABELS[role] || role;
  }

  return { all, find, login, register, session, current, logout, label };
})();
