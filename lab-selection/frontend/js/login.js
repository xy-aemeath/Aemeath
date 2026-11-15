(function () {
  "use strict";

  const state = { tab: "login", role: "student" };
  const USER_LABEL = { student: "学号", mentor: "工号", admin: "管理员账号" };
  const DEMO = { student: "2023210108", mentor: "zhangheng", admin: "admin" };

  const tabs = document.querySelectorAll(".seg-btn");
  const roleButtons = document.querySelectorAll(".role-btn");
  const loginForm = document.getElementById("login-form");
  const registerForm = document.getElementById("register-form");

  document.getElementById("reg-lab").innerHTML = APP.labs.map((lab) => `<option>${lab.name}</option>`).join("");

  tabs.forEach((btn) => {
    btn.addEventListener("click", () => {
      state.tab = btn.dataset.tab;
      tabs.forEach((item) => item.classList.toggle("is-on", item === btn));
      loginForm.hidden = state.tab !== "login";
      registerForm.hidden = state.tab !== "register";
    });
  });

  roleButtons.forEach((btn) => {
    btn.addEventListener("click", () => {
      state.role = btn.dataset.role;
      roleButtons.forEach((item) => item.classList.toggle("is-on", item === btn));
      syncRole();
    });
  });

  function syncRole() {
    const text = USER_LABEL[state.role];
    document.getElementById("login-user-label").textContent = text;
    document.getElementById("reg-user-label").textContent = text;
    document.getElementById("stu-fields").hidden = state.role !== "student";
    document.getElementById("mentor-fields").hidden = state.role !== "mentor";
  }

  loginForm.addEventListener("submit", (event) => {
    event.preventDefault();
    const msg = document.getElementById("login-msg");
    const result = Auth.login(
      state.role,
      document.getElementById("login-user").value,
      document.getElementById("login-pass").value
    );
    if (!result.ok) {
      msg.textContent = result.message;
      return;
    }
    location.href = "index.html";
  });

  registerForm.addEventListener("submit", (event) => {
    event.preventDefault();
    const msg = document.getElementById("reg-msg");
    const result = Auth.register({
      role: state.role,
      name: document.getElementById("reg-name").value,
      username: document.getElementById("reg-user").value,
      password: document.getElementById("reg-pass").value,
      confirm: document.getElementById("reg-pass2").value,
      grade: document.getElementById("reg-grade").value,
      major: document.getElementById("reg-major").value,
      klass: document.getElementById("reg-klass").value,
      lab: document.getElementById("reg-lab").value,
    });
    if (!result.ok) {
      msg.textContent = result.message;
      return;
    }
    location.href = "index.html";
  });

  document.querySelectorAll("[data-demo]").forEach((btn) => {
    btn.addEventListener("click", () => {
      state.role = btn.dataset.demo;
      roleButtons.forEach((item) => item.classList.toggle("is-on", item.dataset.role === state.role));
      syncRole();
      document.getElementById("login-user").value = DEMO[state.role];
      document.getElementById("login-pass").value = "123456";
      document.getElementById("login-msg").textContent = "";
    });
  });

  syncRole();
})();
