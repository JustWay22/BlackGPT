set -e
cd ~/BlackGPT
grep -q "# PLATEGA" app.py || { echo "Сначала нужен platega.sh"; exit 1; }
grep -q "# STUDIO" app.py && { echo "Уже установлено"; exit 0; }
KEY=$(grep -oh 'mori_sk_[A-Za-z0-9_-]*' /root/mcp.py 2>/dev/null | head -1 || true)
[ -n "$KEY" ] || read -rsp "Ключ MCP студии: " KEY
[ -n "$KEY" ] || { echo "Нет ключа"; exit 1; }
T=$(date +%s); B=backup/$T; mkdir -p $B; cp -r app.py templates static .env $B/
trap 'cp -r $B/app.py $B/templates $B/static .; cp $B/.env .env; echo "ОШИБКА: всё возвращено как было"' ERR
cat > p.py <<'PY'
s = open('app.py', encoding='utf-8').read()
code = r'''# STUDIO
import base64, json as _json, re as _re
from flask import send_from_directory
STUDIO_URL = "https://ru.api.mozg.world/mcp"
STUDIO_KEY = os.getenv("MOZG_STUDIO_KEY", "")
PHOTO_PRICE, PHOTO_DAILY = 5, 60
PHOTO_DIR = os.path.abspath(os.path.join(os.path.dirname(DB_PATH) or ".", "photos"))
os.makedirs(PHOTO_DIR, exist_ok=True)
_c = sqlite3.connect(DB_PATH)
_c.execute("CREATE TABLE IF NOT EXISTS photos (id TEXT PRIMARY KEY, user_id INTEGER, job TEXT, file TEXT, created_at INTEGER)")
_c.commit(); _c.close()

def studio(tool, args):
    head = {"Authorization": "Bearer " + STUDIO_KEY, "Accept": "application/json, text/event-stream",
            "User-Agent": "BlackGPT/1.0"}
    def send(method, params, n=None):
        body = {"jsonrpc": "2.0", "method": method, "params": params}
        if n:
            body["id"] = n
        r = requests.post(STUDIO_URL, json=body, headers=head, timeout=40)
        r.raise_for_status()
        if r.headers.get("Mcp-Session-Id"):
            head["Mcp-Session-Id"] = r.headers["Mcp-Session-Id"]
        if not n:
            return None
        r.encoding = "utf-8"
        for line in r.text.splitlines():
            line = line[5:].strip() if line.startswith("data:") else line.strip()
            if line.startswith("{"):
                msg = _json.loads(line)
                if msg.get("id") == n:
                    return msg["result"]
        return r.json()["result"]
    send("initialize", {"protocolVersion": "2025-03-26", "capabilities": {},
                        "clientInfo": {"name": "blackgpt", "version": "1"}}, 1)
    send("notifications/initialized", {})
    return send("tools/call", {"name": tool, "arguments": args}, 2)

def _refund(con, pid):
    c = con.execute("SELECT * FROM calls WHERE id=?", (pid,)).fetchone()
    if c and con.execute("UPDATE calls SET status='failed' WHERE id=? AND status='photo'", (pid,)).rowcount:
        _give(con, c["user_id"], c["bucket"], c["amount"])

@app.post("/api/photo")
@limiter.limit("6 per minute")
def photo_create():
    user = current_user()
    if not user:
        return error("Войдите в аккаунт.", 401)
    if not STUDIO_KEY:
        return error("Создание фото пока недоступно.", 503)
    prompt = str((request.get_json(silent=True) or {}).get("prompt", "")).strip()
    if not 3 <= len(prompt) <= 1000:
        return error("Опишите картинку: от 3 до 1000 символов.")
    con = db(); pid = uuid.uuid4().hex
    con.execute("BEGIN IMMEDIATE")
    if con.execute("SELECT COUNT(*) FROM photos WHERE created_at>=?", (now() - 86400,)).fetchone()[0] >= PHOTO_DAILY:
        con.rollback(); return error("Дневной лимит фото исчерпан. Попробуйте завтра.", 429)
    u = con.execute("SELECT * FROM users WHERE id=?", (user["id"],)).fetchone()
    if u["pro_until"] > now() and u["pro_left"] >= PHOTO_PRICE:
        bucket = "pro"
    elif u["free_left"] >= PHOTO_PRICE:
        bucket = "free"
    else:
        con.rollback(); return error("Не хватает кредитов.", 402)
    _give(con, u["id"], bucket, -PHOTO_PRICE)
    con.execute("INSERT INTO calls (id,user_id,bucket,status,created_at,amount) VALUES (?,?,?,'photo',?,?)",
                (pid, u["id"], bucket, now(), PHOTO_PRICE))
    con.execute("INSERT INTO photos (id,user_id,created_at) VALUES (?,?,?)", (pid, u["id"], now()))
    con.commit()
    try:
        res = studio("generate_image", {"prompt": prompt, "model": "z_image_turbo", "power": "lite"})
        found = _re.search(r"\b[0-9a-f]{32}\b", _json.dumps(res))
        if res.get("isError") or not found:
            raise ValueError(_json.dumps(res)[:400])
    except Exception as e:
        app.logger.warning("photo create failed: %s", str(e)[:500])
        _refund(con, pid); con.commit()
        return error("Не удалось создать фото. Кредиты возвращены.", 502)
    con.execute("UPDATE photos SET job=? WHERE id=?", (found.group(), pid)); con.commit()
    for old in os.scandir(PHOTO_DIR):
        if old.stat().st_mtime < now() - 7 * 86400:
            os.remove(old.path)
    return jsonify(id=pid)

def _walk(x):
    if isinstance(x, dict):
        yield x
        for v in x.values():
            yield from _walk(v)
    elif isinstance(x, list):
        for v in x:
            yield from _walk(v)
    elif isinstance(x, str):
        yield x
        if x.lstrip()[:1] in ("{", "["):
            try:
                yield from _walk(_json.loads(x))
            except ValueError:
                pass

def _image_bytes(res):
    for x in _walk(res):
        if isinstance(x, dict) and x.get("type") == "image" and x.get("data"):
            return base64.b64decode(x["data"])
    for x in _walk(res):
        if not isinstance(x, str):
            continue
        for url in _re.findall(r"(?:https://[A-Za-z0-9.-]*mozg\.world)?/(?:[\w./-]*/)?media/[\w.-]+\w(?:\?[\w=&%.-]+)?|https://[^\s\"'<>)\\]+\.(?:png|jpe?g|webp)(?:\?[^\s\"'<>)\\]*)?", x):
            if url.startswith("/"):
                url = "https://ru.api.mozg.world" + url
            own = _re.match(r"https://[A-Za-z0-9.-]*mozg\.world/", url)
            r = requests.get(url, headers={"Authorization": "Bearer " + STUDIO_KEY} if own else {}, timeout=40)
            if r.ok and len(r.content) < 15_000_000:
                return r.content
    return None

def _ext(data):
    if data[:8] == b"\x89PNG\r\n\x1a\n":
        return "png"
    if data[:3] == b"\xff\xd8\xff":
        return "jpg"
    if data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return "webp"

@app.get("/api/photo/<pid>")
@limiter.limit("60 per minute")
def photo_status(pid):
    user = current_user()
    if not user:
        return error("Войдите в аккаунт.", 401)
    con = db()
    p = con.execute("SELECT * FROM photos WHERE id=? AND user_id=?", (pid, user["id"])).fetchone()
    if not p or not p["job"]:
        return error("Фото не найдено.", 404)
    if p["file"]:
        return jsonify(status="done", url="/api/photo/file/" + p["file"])
    try:
        res = studio("get_job", {"job_id": p["job"], "inline": True})
        flat = _json.dumps(res).replace("\\", "")
        state = _re.search(r'"status"\s*:\s*"(\w+)"', flat) or _re.search(r"\b(queued|running|done|failed|lost|cancelled)\b", flat)
        state = state.group(1) if state else ""
        if state in ("failed", "lost", "cancelled"):
            app.logger.warning("photo job failed: %s", flat[:600])
            _refund(con, pid); con.commit()
            return jsonify(status="failed")
        if state != "done":
            return jsonify(status="wait")
        data = _image_bytes(res)
        if not data or not _ext(data):
            app.logger.warning("photo result not recognised: %s", flat[:1500])
            return jsonify(status="wait")
    except Exception as e:
        app.logger.warning("photo status failed: %s", str(e)[:500])
        return jsonify(status="wait")
    name = pid + "." + _ext(data)
    with open(os.path.join(PHOTO_DIR, name), "wb") as f:
        f.write(data)
    con.execute("UPDATE photos SET file=? WHERE id=?", (name, pid))
    con.execute("UPDATE calls SET status='success' WHERE id=? AND status='photo'", (pid,))
    con.commit()
    return jsonify(status="done", url="/api/photo/file/" + name)

@app.get("/api/photo/file/<name>")
def photo_file(name):
    user = current_user()
    if not user or not db().execute("SELECT 1 FROM photos WHERE file=? AND user_id=?", (name, user["id"])).fetchone():
        return error("Фото не найдено.", 404)
    return send_from_directory(PHOTO_DIR, name)

'''
a = 'if __name__ == "__main__":'
assert a in s
s = s.replace(a, code + a, 1)
compile(s, 'app.py', 'exec')
open('app.py', 'w', encoding='utf-8').write(s)
j = r'''
(() => { // PHOTOGEN
  const q = id => document.getElementById(id), make = (t, p) => Object.assign(document.createElement(t), p);
  const btn = make("button", { type: "button", className: "gen", textContent: "✨ Фото · 5" });
  btn.title = "Создать фото по описанию за 5 кредитов";
  const row = document.querySelector(".composer-actions"), right = row.querySelector(".right");
  row.insertBefore(btn, right);
  const add = (role, text) => {
    document.body.classList.add("chat-mode");
    q("welcome").classList.add("hidden"); q("suggestions").classList.add("hidden"); q("conversation").classList.remove("hidden");
    const m = make("div", { className: "message " + role }); m.dataset.done = "1";
    const c = make("div", { className: "message-content", textContent: text });
    m.append(c); q("messages").append(m); m.scrollIntoView({ block: "end" });
    return c;
  };
  btn.onclick = async () => {
    const prompt = q("prompt").value.trim();
    if (prompt.length < 3) { q("prompt").focus(); return alert("Напишите в поле, что нарисовать, и нажмите «Фото»."); }
    const me = await (await fetch("/api/me")).json();
    if (!me.user) return q("authModal").showModal();
    btn.disabled = true; q("prompt").value = "";
    add("user", prompt);
    const out = add("assistant", "Рисую… обычно меньше минуты.");
    try {
      const r = await fetch("/api/photo", { method: "POST", headers: { "Content-Type": "application/json", "X-CSRF-Token": me.csrf },
        body: JSON.stringify({ prompt }) });
      const d = await r.json().catch(() => ({}));
      if (r.status === 402) q("payModal").showModal();
      if (!r.ok) throw new Error(d.error || "Не удалось создать фото.");
      for (let i = 0; i < 60; i++) {
        await new Promise(done => setTimeout(done, 3000));
        const s = await (await fetch("/api/photo/" + d.id)).json();
        if (s.status === "failed") throw new Error("Не получилось. Кредиты возвращены.");
        if (s.status === "done") {
          out.textContent = "";
          out.append(make("img", { src: s.url, className: "made", alt: prompt }),
                     make("a", { href: s.url, download: "blackgpt", className: "save", textContent: "Скачать" }));
          return;
        }
      }
      throw new Error("Слишком долго. Напишите в поддержку, если фото не появилось.");
    } catch (e) { out.textContent = e.message; }
    finally { btn.disabled = false; }
  };
})();
'''
open('static/ui.js', 'a', encoding='utf-8').write(j)
open('static/ui.css', 'a', encoding='utf-8').write(
    ".gen{flex:none;height:38px;padding:0 14px;border:0;border-radius:19px;background:#ffffff10;color:#f5f5f7;font-size:13px;cursor:pointer}"
    ".gen:disabled{opacity:.5}.made{display:block;max-width:min(420px,100%);border-radius:22px}.save{display:inline-block;margin-top:8px;color:#e3c598;font-size:13px}\n")
t = open('static/terms.html', encoding='utf-8').read()
t = t.replace('для запросов к ИИ-ассистенту', 'для запросов к ИИ-ассистенту и создания изображений (5 кредитов за изображение)', 1)
open('static/terms.html', 'w', encoding='utf-8').write(t)
PY
python3 p.py; rm p.py
sed -i '/^MOZG_STUDIO_KEY=/d' .env; sed -i -e '$a\' .env; echo "MOZG_STUDIO_KEY=$KEY" >> .env
sed -i -E "s/(ui\.(js|css))(\?v=[0-9]+)?\"/\1?v=$T\"/g" templates/index.html
trap - ERR
docker compose up -d --build
rm -f /root/mcp.py
echo "ФОТО ГОТОВО"
