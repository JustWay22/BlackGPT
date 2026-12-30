set -e
cd ~/BlackGPT
grep -q "# PLATEGA" app.py || { echo "Сначала нужен platega.sh"; exit 1; }
grep -q "# PAGES" app.py && { echo "Уже установлено"; exit 0; }
T=$(date +%s); B=backup/$T; mkdir -p $B; cp -r app.py templates static $B/
trap 'cp -r $B/app.py $B/templates $B/static .; echo "ОШИБКА: всё возвращено как было"' ERR
cat > p.py <<'PY'
s = open('app.py', encoding='utf-8').read()
def sub(a, b):
    global s
    assert a in s, a
    s = s.replace(a, b, 1)
sub('top = (DEEP_TOKENS if deep else NORMAL_TOKENS) if paid else 600',
    'top = (DEEP_TOKENS if deep else NORMAL_TOKENS) if paid else 600\n        if paid and any(w in text.lower() for w in ("сайт", "лендинг", "html")):\n            top = 6000')
code = r'''# PAGES
import re as _re2
from flask import abort
RESERVED = {"chat", "tariff", "api", "static", "auth", "privacy", "terms", "admin", "login", "support", "pay"}
BADGE = ('<div style="all:initial;position:fixed;left:0;right:0;bottom:0;z-index:2147483647;display:block;'
         'text-align:center;padding:8px;background:#0b0b0d;color:#ddd;font:13px sans-serif">Сделано с ИИ '
         '<a style="color:#e3c598" href="https://blackgpt.ru">blackgpt.ru</a> · <a style="color:#888" '
         'href="mailto:mamurinila@gmail.com">пожаловаться</a></div>')
_c = sqlite3.connect(DB_PATH)
_c.execute("CREATE TABLE IF NOT EXISTS sites (name TEXT PRIMARY KEY, user_id INTEGER, html TEXT, created_at INTEGER)")
_c.commit(); _c.close()

@app.get("/chat")
@app.get("/tariff")
def app_pages():
    return render_template("index.html")

@app.post("/api/sites")
@limiter.limit("10 per hour")
def site_publish():
    user = current_user()
    if not user:
        return error("Войдите в аккаунт.", 401)
    body = request.get_json(silent=True) or {}
    name, html = str(body.get("name", "")).strip().lower(), str(body.get("html", ""))
    if not _re2.fullmatch(r"[a-z0-9][a-z0-9-]{2,29}", name) or name in RESERVED:
        return error("Название: 3–30 латинских букв, цифр или дефисов. Служебные слова заняты.")
    if not 20 <= len(html) <= 200000 or "</html>" not in html.lower():
        return error("Код сайта неполный. Попросите ИИ прислать весь HTML целиком.")
    if _re2.search(r"type\s*=\s*[\"']?password|http-equiv\s*=\s*[\"']?refresh", html, _re2.I):
        return error("Нельзя публиковать поля паролей и переадресацию.")
    con = db()
    old = con.execute("SELECT user_id FROM sites WHERE name=?", (name,)).fetchone()
    if old and old["user_id"] != user["id"]:
        return error("Это название уже занято.", 409)
    if not old and con.execute("SELECT COUNT(*) FROM sites WHERE user_id=?", (user["id"],)).fetchone()[0] >= 3:
        return error("Можно опубликовать не больше 3 сайтов.")
    con.execute("INSERT OR REPLACE INTO sites VALUES (?,?,?,?)", (name, user["id"], html, now()))
    con.commit()
    return jsonify(url=f"{request.host_url.rstrip('/').replace('http://', 'https://')}/{name}")

@app.get("/api/sites")
def site_list():
    user = current_user()
    if not user:
        return error("Войдите в аккаунт.", 401)
    return jsonify(sites=[r[0] for r in db().execute("SELECT name FROM sites WHERE user_id=?", (user["id"],))])

@app.post("/api/sites/delete")
def site_delete():
    user = current_user()
    if not user:
        return error("Войдите в аккаунт.", 401)
    con = db()
    n = con.execute("DELETE FROM sites WHERE name=? AND user_id=?",
                    (str((request.get_json(silent=True) or {}).get("name", "")), user["id"])).rowcount
    con.commit()
    return jsonify(ok=bool(n))

@app.get("/<name>")
def site_view(name):
    row = db().execute("SELECT html FROM sites WHERE name=?", (name,)).fetchone()
    if not row:
        abort(404)
    g.user_site = True
    page, n = _re2.subn(r"(?i)</body>", lambda m: BADGE + m.group(0), row["html"], count=1)
    return app.response_class(page if n else page + BADGE, mimetype="text/html")

def _sandbox(response):
    # чужой код изолирован: без доступа к cookie и API сайта
    if g.get("user_site"):
        response.headers["Content-Security-Policy"] = ("sandbox allow-scripts; default-src 'none'; "
            "script-src 'unsafe-inline'; style-src 'unsafe-inline' https://fonts.googleapis.com; "
            "font-src https://fonts.gstatic.com data:; img-src https: data:; base-uri 'none'; form-action 'none'")
    return response
app.after_request_funcs.setdefault(None, []).insert(0, _sandbox)

'''
sub('if __name__ == "__main__":', code + 'if __name__ == "__main__":')
compile(s, 'app.py', 'exec')
open('app.py', 'w', encoding='utf-8').write(s)
h = open('templates/index.html', encoding='utf-8').read()
h = h.replace('Твой вопрос уже здесь.', 'Вход в BlackGPT')
open('templates/index.html', 'w', encoding='utf-8').write(h)
open('static/ui.js', 'a', encoding='utf-8').write(r'''
(() => { // PAGES
  const q = id => document.getElementById(id), pay = q("payModal"), body = document.body;
  const go = path => {
    if (location.pathname === path) return;
    history.pushState(null, "", path + location.search);
    window.ym?.(115755086, "hit", location.href);
  };
  const base = () => body.classList.contains("in") ? "/chat" : "/";
  let inside = body.classList.contains("in");
  new MutationObserver(() => {
    const now = body.classList.contains("in");
    if (now !== inside) { inside = now; if (!pay.open) go(base()); }
  }).observe(body, { attributes: true, attributeFilter: ["class"] });
  new MutationObserver(() => go(pay.open ? "/tariff" : base())).observe(pay, { attributes: true, attributeFilter: ["open"] });
  addEventListener("popstate", () => {
    if (location.pathname === "/tariff") { if (!pay.open) pay.showModal(); } else if (pay.open) pay.close();
  });
  if (location.pathname === "/tariff" && !pay.open) pay.showModal();

  const post = async (url, data) => {
    const me = await (await fetch("/api/me")).json();
    const r = await fetch(url, { method: "POST", headers: { "Content-Type": "application/json", "X-CSRF-Token": me.csrf }, body: JSON.stringify(data) });
    const d = await r.json().catch(() => ({}));
    if (!r.ok) throw new Error(d.error || "Не получилось.");
    return d;
  };
  const addButtons = () => {
    for (const code of document.querySelectorAll("#messages pre code")) {
      const pre = code.parentElement;
      if (pre.dataset.pub || !/<!doctype html|<html/i.test(code.textContent)) continue;
      pre.dataset.pub = "1";
      const b = Object.assign(document.createElement("button"), { type: "button", className: "publish", textContent: "Опубликовать сайт" });
      b.onclick = async () => {
        const name = prompt("Адрес сайта: blackgpt.ru/… (латиница, цифры, дефис)");
        if (!name) return;
        try {
          const d = await post("/api/sites", { name, html: code.textContent });
          const a = Object.assign(document.createElement("a"), { href: d.url, target: "_blank", className: "publish", textContent: "Открыть " + d.url });
          b.replaceWith(a);
        } catch (e) { alert(e.message); }
      };
      pre.after(b);
    }
  };
  new MutationObserver(addButtons).observe(q("messages"), { childList: true, subtree: true });
  addButtons();

  const mine = Object.assign(document.createElement("button"), { type: "button", className: "row", textContent: "🌐 Мои сайты" });
  mine.onclick = async () => {
    const d = await (await fetch("/api/sites")).json();
    if (!d.sites?.length) return alert("Опубликованных сайтов пока нет.");
    const name = prompt("Ваши сайты: " + d.sites.join(", ") + "\nЧтобы удалить сайт, введите его название:");
    if (name) { try { await post("/api/sites/delete", { name: name.trim() }); alert("Готово."); } catch (e) { alert(e.message); } }
  };
  document.querySelector(".side .foot")?.prepend(mine);
})();
''')
open('static/ui.css', 'a', encoding='utf-8').write('''
/* окно входа: без тяжёлого размытия, чтобы не лагало */
body dialog,body dialog::backdrop{backdrop-filter:none;-webkit-backdrop-filter:none}
body dialog::backdrop{background:#000c}
body:has(dialog[open]) .brain-container{visibility:hidden}
body dialog[open]{animation:dlg .22s ease-out}
@keyframes dlg{from{opacity:0;transform:translateY(12px)}}
body #authModal{width:min(380px,calc(100% - 24px));margin:auto;box-sizing:border-box;padding:32px 24px 24px;border-radius:24px;background:#111114;border:1px solid #ffffff14;box-shadow:0 24px 60px #000a;text-align:center}
#authModal h2{font-size:22px;margin:8px 0 6px}
#authModal p{font-size:14px;color:#8e8e96}
#authModal label{display:none}
body #authModal input{width:100%;box-sizing:border-box;height:48px;margin:0 0 10px;padding:0 14px;border-radius:12px;border:1px solid #ffffff1f;background:#19191d;color:#fff;font-size:16px}
body #authModal input:focus{border-color:#ffffff66;outline:0}
body #authModal .primary,#authModal .ya{width:100%;box-sizing:border-box;min-height:48px;border-radius:12px;font-size:15px}
.publish{display:inline-block;margin:6px 0;padding:9px 16px;border:0;border-radius:14px;background:#e3c598;color:#14100a;font-weight:600;text-decoration:none;cursor:pointer}
''')
PY
python3 p.py; rm p.py
sed -i -E "s/(ui\.(js|css))(\?v=[0-9]+)?\"/\1?v=$T\"/g" templates/index.html
trap - ERR
docker compose up -d --build
echo "САЙТЫ ГОТОВО"
