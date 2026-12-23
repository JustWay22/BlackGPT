(() => {
"use strict";

const $ = id => document.getElementById(id);
let me = { user: null };
let csrf = "";
let busy = false;
let deep = false;
let toastTimer;

async function api(url, body) {
  const options = { credentials: "same-origin" };
  if (body !== undefined) {
    options.method = "POST";
    options.headers = { "Content-Type": "application/json", "X-CSRF-Token": csrf };
    options.body = JSON.stringify(body);
  }
  let response;
  try {
    response = await fetch(url, options);
  } catch {
    throw new Error("Нет связи с сервером.");
  }
  const data = await response.json().catch(() => ({}));
  if (data.csrf) csrf = data.csrf;
  if (!response.ok) {
    const e = new Error(data.error || data.message || "Ошибка сервера: " + response.status);
    e.status = response.status;
    throw e;
  }
  return data;
}

function toast(text) {
  $("toast").textContent = text;
  $("toast").classList.remove("hidden");
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => $("toast").classList.add("hidden"), 5000);
}

function open(id) {
  if (!$(id).open) $(id).showModal();
}

function render() {
  const u = me.user;
  $("account").textContent = u ? "Аккаунт" : "Войти";
  $("trial").classList.toggle("hidden", !!u);
  $("balance").classList.toggle("hidden", !u);
  if (u) {
    const left = u.pro ? u.pro_left : u.free;
    $("remaining").textContent = "Осталось запросов: " + left;
    $("profileEmail").textContent = u.email;
    $("profilePlan").textContent = u.pro ? "PRO" : "Бесплатный";
    $("profileBalance").textContent = "Осталось запросов: " + left;
  }
  $("price").textContent = me.price + " ₽";
  $("period").textContent = " / " + me.days + " дней";
  $("quota").textContent = me.quota + " запросов";
}

function addMessage(role, text) {
  document.body.classList.add("chat-mode");
  $("welcome").classList.add("hidden");
  $("suggestions").classList.add("hidden");
  $("conversation").classList.remove("hidden");

  const box = document.createElement("div");
  box.className = "message " + role;
  if (role === "assistant") {
    const name = document.createElement("div");
    name.className = "message-name";
    name.textContent = "BLACKGPT";
    box.append(name);
  }
  const content = document.createElement("div");
  content.className = "message-content";
  content.textContent = text;
  box.append(content);
  $("messages").append(box);
  box.scrollIntoView({ block: "end" });
  return box;
}

function home() {
  $("messages").replaceChildren();
  document.body.classList.remove("chat-mode");
  $("welcome").classList.remove("hidden");
  $("suggestions").classList.remove("hidden");
  $("conversation").classList.add("hidden");
}

async function loadHistory() {
  const data = await api("/api/history");
  $("messages").replaceChildren();
  data.messages.forEach(m => addMessage(m.role, m.content));
}

$("composer").addEventListener("submit", async e => {
  e.preventDefault();
  const text = $("prompt").value.trim();
  if (!text || busy) return;
  busy = true;
  $("send").disabled = true;
  const question = addMessage("user", text);
  const waiting = addMessage("assistant", "Думаю…");
  $("prompt").value = "";
  try {
    const data = await api("/api/chat", { message: text, deep });
    waiting.querySelector(".message-content").textContent = data.answer;
    if (data.user) me.user = data.user;
    render();
  } catch (err) {
    question.remove();
    waiting.remove();
    $("prompt").value = text;
    if (!$("messages").children.length) home();
    if (err.status === 401) open("authModal");
    else if (err.status === 402) open("payModal");
    else toast(err.message);
  } finally {
    busy = false;
    $("send").disabled = false;
  }
});

$("prompt").addEventListener("keydown", e => {
  if (e.key === "Enter" && !e.shiftKey && !e.isComposing) {
    e.preventDefault();
    $("composer").requestSubmit();
  }
});

$("emailForm").addEventListener("submit", async e => {
  e.preventDefault();
  $("authError").textContent = "";
  $("emailButton").disabled = true;
  try {
    await api("/api/auth/send", { email: $("email").value.trim() });
    $("emailForm").classList.add("hidden");
    $("codeForm").classList.remove("hidden");
    $("code").focus();
  } catch (err) {
    $("authError").textContent = err.message;
  } finally {
    $("emailButton").disabled = false;
  }
});

$("codeForm").addEventListener("submit", async e => {
  e.preventDefault();
  $("authError").textContent = "";
  $("codeButton").disabled = true;
  try {
    const data = await api("/api/auth/verify", {
      email: $("email").value.trim(),
      code: $("code").value.trim()
    });
    me.user = data.user;
    render();
    $("authModal").close();
    $("code").value = "";
    $("codeForm").classList.add("hidden");
    $("emailForm").classList.remove("hidden");
    await loadHistory();
    toast("Вы вошли в аккаунт.");
  } catch (err) {
    $("authError").textContent = err.message;
  } finally {
    $("codeButton").disabled = false;
  }
});

$("changeEmail").onclick = () => {
  $("codeForm").classList.add("hidden");
  $("emailForm").classList.remove("hidden");
  $("authError").textContent = "";
};

$("account").onclick = () => open(me.user ? "profileModal" : "authModal");
$("try").onclick = () => open("authModal");
$("home").onclick = home;
["pricing", "upgrade", "profilePro"].forEach(id => {
  $(id).onclick = () => { $("profileModal").close(); open("payModal"); };
});

document.querySelectorAll("[data-close]").forEach(button => {
  button.addEventListener("click", () => $(button.dataset.close).close());
});

document.querySelectorAll("[data-prompt]").forEach(button => {
  button.addEventListener("click", () => {
    $("prompt").value = button.dataset.prompt;
    $("prompt").focus();
  });
});

$("deep").onclick = () => {
  deep = !deep;
  $("deep").setAttribute("aria-pressed", String(deep));
  $("deep").classList.toggle("active", deep);
};

$("logout").onclick = async () => {
  try {
    await api("/api/logout", {});
    me.user = null;
    $("profileModal").close();
    home();
    render();
  } catch (err) { toast(err.message); }
};

$("clear").onclick = async () => {
  try {
    await api("/api/history/clear", {});
    $("profileModal").close();
    home();
    toast("История удалена.");
  } catch (err) { toast(err.message); }
};

$("buy").onclick = async () => {
  if (!me.user) {
    $("payModal").close();
    open("authModal");
    return;
  }
  $("payError").textContent = "";
  try {
    const data = await api("/api/payment/create", {});
    location.href = data.url;
  } catch (err) {
    $("payError").textContent = err.message;
  }
};

(async () => {
  try {
    me = await api("/api/me");
    render();
    if (me.user) await loadHistory();
    const order = new URLSearchParams(location.search).get("order");
    if (order && me.user) {
      const data = await api("/api/payment/status/" + encodeURIComponent(order));
      me.user = data.user;
      render();
      toast(data.status === "paid" ? "Оплата прошла." : "Оплата пока не подтверждена.");
      history.replaceState(null, "", "/");
    }
  } catch (err) {
    toast(err.message);
  }
})();

})();
