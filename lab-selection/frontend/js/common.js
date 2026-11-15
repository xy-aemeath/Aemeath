window.Store = {
  get(key, fallback) {
    try {
      const raw = localStorage.getItem("lab-selection:" + key);
      return raw == null ? fallback : JSON.parse(raw);
    } catch (err) {
      return fallback;
    }
  },
  set(key, value) {
    localStorage.setItem("lab-selection:" + key, JSON.stringify(value));
  },
  remove(key) {
    localStorage.removeItem("lab-selection:" + key);
  },
};

window.toast = function toast(message) {
  let el = document.querySelector(".toast");
  if (!el) {
    el = document.createElement("div");
    el.className = "toast";
    document.body.appendChild(el);
  }
  el.textContent = message;
  el.classList.add("is-on");
  clearTimeout(toast._t);
  toast._t = setTimeout(() => el.classList.remove("is-on"), 2400);
};

window.renderPager = function renderPager(el, page, pageSize, total, onChange) {
  const pages = Math.max(1, Math.ceil(total / pageSize));
  const safe = Math.min(Math.max(page, 1), pages);
  el.innerHTML = "";
  const prev = document.createElement("button");
  prev.type = "button";
  prev.className = "pager-btn";
  prev.textContent = "上一页";
  prev.disabled = safe <= 1;
  prev.addEventListener("click", () => onChange(safe - 1));

  const nums = document.createElement("div");
  nums.className = "pager-nums";
  for (let i = 1; i <= pages; i += 1) {
    const btn = document.createElement("button");
    btn.type = "button";
    btn.className = "pager-num" + (i === safe ? " is-on" : "");
    btn.textContent = String(i);
    btn.setAttribute("aria-label", "第 " + i + " 页");
    if (i === safe) btn.setAttribute("aria-current", "page");
    btn.addEventListener("click", () => onChange(i));
    nums.appendChild(btn);
  }

  const next = document.createElement("button");
  next.type = "button";
  next.className = "pager-btn";
  next.textContent = "下一页";
  next.disabled = safe >= pages;
  next.addEventListener("click", () => onChange(safe + 1));

  const info = document.createElement("span");
  info.className = "pager-info";
  info.textContent = "共 " + total + " 条 · 每页 " + pageSize + " 条 · 第 " + safe + " / " + pages + " 页";

  el.append(prev, nums, next, info);
  return safe;
};
