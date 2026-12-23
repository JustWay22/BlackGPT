import os
import re
import time
import hmac
import uuid
import hashlib
import secrets
import sqlite3
import smtplib
import ssl

from datetime import timedelta
from email.message import EmailMessage
from pathlib import Path

import requests

from dotenv import load_dotenv
from flask import (
    Flask,
    request,
    session,
    jsonify,
    render_template,
    g
)
from flask_limiter import Limiter
from flask_limiter.util import get_remote_address
from werkzeug.middleware.proxy_fix import ProxyFix

load_dotenv()

app = Flask(__name__)

PRODUCTION = os.getenv("APP_ENV") == "production"

SECRET = os.getenv("SECRET_KEY", "")

if PRODUCTION and (
    len(SECRET) < 40 or "CHANGE_THIS" in SECRET
):
    raise RuntimeError("Установите безопасный SECRET_KEY")

if not SECRET or "CHANGE_THIS" in SECRET:
    SECRET = secrets.token_hex(32)

app.secret_key = SECRET

app.config.update(
    SESSION_COOKIE_HTTPONLY=True,
    SESSION_COOKIE_SECURE=PRODUCTION,
    SESSION_COOKIE_SAMESITE="Lax",
    PERMANENT_SESSION_LIFETIME=timedelta(days=14),
    MAX_CONTENT_LENGTH=32000
)

if PRODUCTION:
    app.wsgi_app = ProxyFix(
        app.wsgi_app,
        x_for=1,
        x_proto=1
    )

DB_PATH = os.getenv(
    "DATABASE_PATH",
    "data/blackgpt.db"
)

Path(DB_PATH).parent.mkdir(
    parents=True,
    exist_ok=True
)

PUBLIC_URL = os.getenv(
    "PUBLIC_URL",
    "http://127.0.0.1:8000"
).rstrip("/")

API_KEY = os.getenv("MOZG_API_KEY", "")
MODEL = os.getenv("MOZG_MODEL", "")

API_BASE = os.getenv(
    "MOZG_BASE_URL",
    "https://api.mozg.world/v1"
).rstrip("/")

FREE = int(os.getenv("FREE_REQUESTS", "2"))
PRICE = int(os.getenv("PRO_PRICE_RUB", "990"))
DAYS = int(os.getenv("PRO_DAYS", "30"))
PRO_LIMIT = int(os.getenv("PRO_REQUESTS", "300"))

MAX_INPUT = int(os.getenv(
    "MAX_INPUT_CHARS", "6000"
))

NORMAL_TOKENS = int(os.getenv(
    "MAX_OUTPUT_TOKENS", "1200"
))

DEEP_TOKENS = int(os.getenv(
    "MAX_DEEP_TOKENS", "2200"
))

DAILY_LIMIT = int(os.getenv(
    "GLOBAL_DAILY_REQUESTS", "200"
))

SHOP_ID = os.getenv("YOOKASSA_SHOP_ID", "")
SHOP_KEY = os.getenv("YOOKASSA_SECRET_KEY", "")

SUPPORT = os.getenv("SUPPORT_EMAIL", "")

limiter = Limiter(
    key_func=get_remote_address,
    app=app,
    default_limits=["300 per hour"],
    storage_uri="memory://"
)


def now():
    return int(time.time())


def db():
    if "db" not in g:
        connection = sqlite3.connect(
            DB_PATH,
            timeout=15,
            isolation_level=None
        )

        connection.row_factory = sqlite3.Row

        connection.execute(
            "PRAGMA foreign_keys = ON"
        )

        connection.execute(
            "PRAGMA busy_timeout = 15000"
        )

        g.db = connection

    return g.db


@app.teardown_appcontext
def close_db(error=None):
    connection = g.pop("db", None)

    if connection:
        connection.close()


def initialize():

    con = sqlite3.connect(DB_PATH)

    con.executescript("""

    PRAGMA journal_mode=WAL;

    CREATE TABLE IF NOT EXISTS users (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        email TEXT UNIQUE NOT NULL,
        free_left INTEGER NOT NULL,
        pro_until INTEGER DEFAULT 0,
        pro_left INTEGER DEFAULT 0,
        created_at INTEGER NOT NULL
    );

    CREATE TABLE IF NOT EXISTS auth_codes (
        email TEXT PRIMARY KEY,
        digest TEXT NOT NULL,
        expires INTEGER NOT NULL,
        attempts INTEGER DEFAULT 0,
        created_at INTEGER NOT NULL
    );

    CREATE TABLE IF NOT EXISTS messages (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id INTEGER NOT NULL,
        role TEXT NOT NULL,
        content TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        FOREIGN KEY(user_id) REFERENCES users(id)
    );

    CREATE INDEX IF NOT EXISTS messages_user
    ON messages(user_id, id);

    CREATE TABLE IF NOT EXISTS calls (
        id TEXT PRIMARY KEY,
        user_id INTEGER NOT NULL,
        bucket TEXT NOT NULL,
        status TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        FOREIGN KEY(user_id) REFERENCES users(id)
    );

    CREATE INDEX IF NOT EXISTS calls_date
    ON calls(created_at);

    CREATE TABLE IF NOT EXISTS payments (
        id TEXT PRIMARY KEY,
        provider_id TEXT UNIQUE,
        user_id INTEGER NOT NULL,
        amount INTEGER NOT NULL,
        days INTEGER NOT NULL,
        quota INTEGER NOT NULL,
        status TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        FOREIGN KEY(user_id) REFERENCES users(id)
    );

    """)

    con.commit()
    con.close()


initialize()


def error(message, code=400):
    return jsonify(error=message), code


def current_user():

    uid = session.get("uid")

    if not uid:
        return None

    return db().execute(
        "SELECT * FROM users WHERE id = ?",
        (uid,)
    ).fetchone()


def user_data(user):

    if not user:
        return None

    active = user["pro_until"] > now()

    return {
        "email": user["email"],
        "free": user["free_left"],
        "pro": active,
        "pro_left": (
            user["pro_left"] if active else 0
        ),
        "pro_until": user["pro_until"]
    }


def csrf_token():

    if "csrf" not in session:
        session["csrf"] = secrets.token_urlsafe(32)

    return session["csrf"]


@app.before_request
def protect():

    if request.method == "POST":

        if request.path == "/api/payment/webhook":
            return None

        token = request.headers.get(
            "X-CSRF-Token", ""
        )

        expected = session.get("csrf", "")

        if not expected or not hmac.compare_digest(
            token,
            expected
        ):
            return error(
                "Обновите страницу и повторите действие.",
                403
            )


@app.after_request
def security_headers(response):

    response.headers["X-Content-Type-Options"] = "nosniff"

    response.headers["X-Frame-Options"] = "DENY"

    response.headers["Referrer-Policy"] = (
        "strict-origin-when-cross-origin"
    )

    response.headers["Content-Security-Policy"] = (
        "default-src 'self'; "
        "script-src 'self'; "
        "style-src 'self'; "
        "img-src 'self' data:; "
        "connect-src 'self'; "
        "frame-ancestors 'none'; "
        "object-src 'none'; "
        "base-uri 'self'"
    )

    if request.path.startswith("/api/"):
        response.headers["Cache-Control"] = "no-store"

    return response


@app.errorhandler(429)
def too_many_requests(e):
    return error(
        "Слишком много запросов. Попробуйте немного позже.",
        429
    )


@app.get("/")
def index():
    return render_template("index.html")


@app.get("/api/me")
def me():

    return jsonify(
        user=user_data(current_user()),
        csrf=csrf_token(),
        price=PRICE,
        days=DAYS,
        quota=PRO_LIMIT,
        free=FREE,
        payments=bool(SHOP_ID and SHOP_KEY),
        configured=bool(API_KEY and MODEL)
    )


EMAIL_RE = re.compile(
    r"^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,63}$"
)


def code_digest(email, code):

    return hmac.new(
        SECRET.encode(),
        f"{email}:{code}".encode(),
        hashlib.sha256
    ).hexdigest()


def send_code(email, code):

    host = os.getenv("SMTP_HOST", "")

    if not host:

        if PRODUCTION:
            raise RuntimeError(
                "SMTP не настроен"
            )

        print(
            f"[LOCAL TEST] {email}: {code}",
            flush=True
        )

        return

    msg = EmailMessage()

    msg["Subject"] = "Код входа BLACKGPT"

    msg["From"] = (
        os.getenv("SMTP_FROM")
        or os.getenv("SMTP_USER")
    )

    msg["To"] = email

    msg.set_content(
        f"Ваш код входа в BLACKGPT: {code}\n\n"
        "Код действует 10 минут.\n"
        "Никому его не сообщайте."
    )

    port = int(os.getenv(
        "SMTP_PORT", "587"
    ))

    context = ssl.create_default_context()

    if port == 465:

        client = smtplib.SMTP_SSL(
            host,
            port,
            timeout=15,
            context=context
        )

    else:

        client = smtplib.SMTP(
            host,
            port,
            timeout=15
        )

        client.starttls(context=context)

    with client:

        client.login(
            os.getenv("SMTP_USER"),
            os.getenv("SMTP_PASSWORD")
        )

        client.send_message(msg)


@app.post("/api/auth/send")
@limiter.limit("5 per 15 minutes")
def auth_send():

    body = request.get_json(silent=True) or {}

    email = str(
        body.get("email", "")
    ).strip().lower()

    if (
        len(email) > 200
        or not EMAIL_RE.fullmatch(email)
    ):
        return error(
            "Введите корректный email."
        )

    con = db()

    old = con.execute(
        "SELECT created_at FROM auth_codes WHERE email=?",
        (email,)
    ).fetchone()

    if old and now() - old["created_at"] < 60:
        return error(
            "Повторный код можно запросить через минуту.",
            429
        )

    code = f"{secrets.randbelow(1000000):06d}"

    digest = code_digest(email, code)

    con.execute(
        """
        INSERT INTO auth_codes
        (email, digest, expires, attempts, created_at)
        VALUES (?, ?, ?, 0, ?)
        ON CONFLICT(email) DO UPDATE SET
            digest=excluded.digest,
            expires=excluded.expires,
            attempts=0,
            created_at=excluded.created_at
        """,
        (email, digest, now() + 600, now())
    )

    try:

        send_code(email, code)

    except Exception:

        con.execute(
            """
            DELETE FROM auth_codes
            WHERE email=? AND digest=?
            """,
            (email, digest)
        )

        return error(
            "Не удалось отправить письмо.",
            503
        )

    return jsonify(ok=True)


@app.post("/api/auth/verify")
@limiter.limit("15 per 15 minutes")
def auth_verify():

    body = request.get_json(silent=True) or {}

    email = str(
        body.get("email", "")
    ).strip().lower()

    code = str(
        body.get("code", "")
    ).strip()

    if not re.fullmatch(r"\d{6}", code):
        return error(
            "Введите шестизначный код."
        )

    con = db()

    con.execute("BEGIN IMMEDIATE")

    try:

        record = con.execute(
            "SELECT * FROM auth_codes WHERE email=?",
            (email,)
        ).fetchone()

        if (
            not record
            or record["expires"] < now()
            or record["attempts"] >= 5
        ):

            con.rollback()

            return error(
                "Код недействителен или устарел."
            )

        if not hmac.compare_digest(
            record["digest"],
            code_digest(email, code)
        ):

            con.execute(
                """
                UPDATE auth_codes
                SET attempts=attempts+1
                WHERE email=?
                """,
                (email,)
            )

            con.commit()

            return error("Неверный код.")

        con.execute(
            "DELETE FROM auth_codes WHERE email=?",
            (email,)
        )

        con.execute(
            """
            INSERT OR IGNORE INTO users
            (email, free_left, created_at)
            VALUES (?, ?, ?)
            """,
            (email, FREE, now())
        )

        user = con.execute(
            "SELECT * FROM users WHERE email=?",
            (email,)
        ).fetchone()

        con.commit()

    except Exception:

        con.rollback()
        raise

    session.clear()
    session["uid"] = user["id"]
    session.permanent = True

    return jsonify(
        user=user_data(user),
        csrf=csrf_token()
    )


@app.post("/api/logout")
def logout():

    session.clear()

    return jsonify(
        ok=True,
        csrf=csrf_token()
    )


@app.get("/api/history")
def history():

    user = current_user()

    if not user:
        return error("Войдите в аккаунт.", 401)

    rows = db().execute(
        """
        SELECT role, content
        FROM messages
        WHERE user_id=?
        ORDER BY id DESC
        LIMIT 100
        """,
        (user["id"],)
    ).fetchall()

    return jsonify(
        messages=[
            dict(row)
            for row in reversed(rows)
        ]
    )


@app.post("/api/history/clear")
def clear_history():

    user = current_user()

    if not user:
        return error("Войдите в аккаунт.", 401)

    db().execute(
        "DELETE FROM messages WHERE user_id=?",
        (user["id"],)
    )

    return jsonify(ok=True)


def faq(text, user):

    q = re.sub(
        r"[?!.,:;]",
        "",
        text.lower().strip()
    )

    q = " ".join(q.split())

    if q in {
        "тарифы",
        "сколько стоит подписка",
        "сколько стоит blackgpt",
        "какая цена",
        "цена подписки",
        "какие есть тарифы",
        "стоимость подписки"
    }:

        return (
            f"BLACKGPT PRO — {PRICE} ₽ "
            f"за {DAYS} дней. "
            f"Включено {PRO_LIMIT} запросов. "
            "Автоматического продления нет."
        )

    if q in {
        "что ты умеешь",
        "что умеет blackgpt",
        "как работает blackgpt"
    }:

        return (
            "Я помогаю анализировать ситуации, "
            "работать с текстами, бизнес-идеями "
            "и программным кодом. "
            "Для подробного разбора включи "
            "режим глубокого анализа."
        )

    if q in {
        "как оплатить",
        "как купить подписку",
        "как оформить подписку"
    }:

        return (
            "Открой раздел «Тарифы», "
            "выбери BLACKGPT PRO и перейди "
            "к оплате."
        )

    if q in {
        "как отменить подписку",
        "как отключить подписку"
    }:

        return (
            "Автоматическое продление отключено. "
            "После окончания оплаченного периода "
            "повторного списания не будет."
        )

    if q in {
        "поддержка",
        "как связаться с поддержкой"
    }:

        return (
            f"Поддержка: {SUPPORT}"
            if SUPPORT
            else "Контакт поддержки пока не настроен."
        )

    if q in {
        "мой лимит",
        "сколько осталось запросов"
    }:

        if not user:
            return (
                f"После регистрации доступно "
                f"{FREE} бесплатных запроса."
            )

        info = user_data(user)

        return (
            f"Бесплатных запросов: {info['free']}. "
            f"Запросов PRO: {info['pro_left']}."
        )

    return None


SYSTEM_PROMPT = """
Ты — BLACKGPT, русскоязычный интеллектуальный
ассистент.

Отвечай прямо, конкретно и профессионально.
Первой строкой давай главный вывод.
Не добавляй лишних вступлений и нравоучений.
Не соглашайся с пользователем автоматически.
Отделяй факты от предположений.
Не выдумывай источники, события, цифры и ссылки.
Если информации недостаточно, скажи об этом.
Используй понятные абзацы и практические примеры.
"""

DEEP_PROMPT = """
Режим глубокого анализа.
Разбери причины, интересы участников,
экономику, риски, аргументы против,
альтернативные сценарии и практические действия.
Объясни, какие факты способны изменить вывод.
"""


def reserve_call(uid):

    con = db()

    con.execute("BEGIN IMMEDIATE")

    try:

        cutoff = now() - 180

        stale = con.execute(
            """
            SELECT * FROM calls
            WHERE user_id=?
            AND status='pending'
            AND created_at < ?
            """,
            (uid, cutoff)
        ).fetchall()

        for item in stale:

            field = (
                "pro_left"
                if item["bucket"] == "pro"
                else "free_left"
            )

            con.execute(
                f"""
                UPDATE users
                SET {field}={field}+1
                WHERE id=?
                """,
                (uid,)
            )

            con.execute(
                """
                UPDATE calls SET status='failed'
                WHERE id=?
                """,
                (item["id"],)
            )

        pending = con.execute(
            """
            SELECT id FROM calls
            WHERE user_id=? AND status='pending'
            """,
            (uid,)
        ).fetchone()

        if pending:

            con.rollback()

            return None, "busy"

        today = now() - now() % 86400

        count = con.execute(
            """
            SELECT COUNT(*) AS n
            FROM calls WHERE created_at >= ?
            """,
            (today,)
        ).fetchone()["n"]

        if count >= DAILY_LIMIT:

            con.rollback()

            return None, "daily"

        user = con.execute(
            "SELECT * FROM users WHERE id=?",
            (uid,)
        ).fetchone()

        if (
            user["pro_until"] > now()
            and user["pro_left"] > 0
        ):

            bucket = "pro"
            column = "pro_left"

        elif user["free_left"] > 0:

            bucket = "free"
            column = "free_left"

        else:

            con.rollback()

            return None, "limit"

        call_id = uuid.uuid4().hex

        con.execute(
            f"""
            UPDATE users SET {column}={column}-1
            WHERE id=?
            """,
            (uid,)
        )

        con.execute(
            """
            INSERT INTO calls
            (id,user_id,bucket,status,created_at)
            VALUES (?,?,?,'pending',?)
            """,
            (call_id, uid, bucket, now())
        )

        con.commit()

        return call_id, None

    except Exception:

        con.rollback()
        raise


def finish_call(call_id, question, answer=None):

    con = db()

    con.execute("BEGIN IMMEDIATE")

    try:

        item = con.execute(
            """
            SELECT * FROM calls
            WHERE id=? AND status='pending'
            """,
            (call_id,)
        ).fetchone()

        if not item:
            con.rollback()
            return False

        uid = item["user_id"]

        if answer is None:

            column = (
                "pro_left"
                if item["bucket"] == "pro"
                else "free_left"
            )

            con.execute(
                f"""
                UPDATE users
                SET {column}={column}+1
                WHERE id=?
                """,
                (uid,)
            )

            status = "failed"

        else:

            con.executemany(
                """
                INSERT INTO messages
                (user_id,role,content,created_at)
                VALUES (?,?,?,?)
                """,
                [
                    (uid, "user", question, now()),
                    (uid, "assistant", answer, now())
                ]
            )

            status = "success"

        con.execute(
            "UPDATE calls SET status=? WHERE id=?",
            (status, call_id)
        )

        con.commit()

        return True

    except Exception:

        con.rollback()
        raise


@app.post("/api/chat")
@limiter.limit("12 per minute")
def chat():

    body = request.get_json(silent=True) or {}

    text = str(
        body.get("message", "")
    ).strip()

    deep = body.get("deep") is True

    if not text or len(text) > MAX_INPUT:
        return error(
            f"Введите от 1 до {MAX_INPUT} символов."
        )

    user = current_user()

    support_reply = faq(text, user)

    if support_reply:

        return jsonify(
            answer=support_reply,
            free_help=True,
            user=user_data(user)
        )

    if not user:
        return error(
            "Для продолжения войдите в аккаунт.",
            401
        )

    if not API_KEY or not MODEL:
        return error(
            "API ещё не настроен администратором.",
            503
        )

    call_id, reason = reserve_call(user["id"])

    if reason == "limit":
        return error(
            "Доступные запросы закончились.",
            402
        )

    if reason == "busy":
        return error(
            "Дождитесь предыдущего ответа.",
            409
        )

    if reason == "daily":
        return error(
            "Дневной лимит сервиса исчерпан.",
            503
        )

    rows = db().execute(
        """
        SELECT role, content
        FROM messages
        WHERE user_id=?
        ORDER BY id DESC
        LIMIT 8
        """,
        (user["id"],)
    ).fetchall()

    messages = [{
        "role": "system",
        "content": (
            SYSTEM_PROMPT +
            (DEEP_PROMPT if deep else "")
        )
    }]

    for row in reversed(rows):

        messages.append({
            "role": row["role"],
            "content": row["content"][:2500]
        })

    messages.append({
        "role": "user",
        "content": text
    })

    try:

        response = requests.post(
            API_BASE + "/chat/completions",
            headers={
                "Authorization": f"Bearer {API_KEY}",
                "Content-Type": "application/json"
            },
            json={
                "model": MODEL,
                "messages": messages,
                "max_tokens": (
                    DEEP_TOKENS
                    if deep
                    else NORMAL_TOKENS
                ),
                "stream": False
            },
            timeout=(10, 100)
        )

        response.raise_for_status()

        result = response.json()

        answer = result[
            "choices"
        ][0]["message"]["content"]

        if not isinstance(answer, str) or not answer.strip():
            raise ValueError("Empty response")

        answer = answer.strip()

    except (
        requests.RequestException,
        ValueError,
        KeyError,
        TypeError,
        IndexError
    ):

        finish_call(call_id, text)

        return error(
            "Не удалось получить ответ. "
            "Запрос возвращён на баланс.",
            502
        )

    if not finish_call(call_id, text, answer):

        return error(
            "Не удалось завершить запрос. "
            "Обновите страницу.",
            409
        )

    return jsonify(
        answer=answer,
        user=user_data(current_user()),
        free_help=False
    )


# ------------------------------------
# Платежи ЮKassa
# Разовая оплата без автопродления.
# ------------------------------------

PAYMENT_API = "https://api.yookassa.ru/v3/payments"


@app.post("/api/payment/create")
@limiter.limit("5 per 10 minutes")
def create_payment():

    user = current_user()

    if not user:
        return error("Войдите в аккаунт.", 401)

    if not SHOP_ID or not SHOP_KEY:
        return error(
            "Приём платежей не настроен.",
            503
        )

    order_id = uuid.uuid4().hex

    con = db()

    con.execute(
        """
        INSERT INTO payments
        (id,user_id,amount,days,quota,status,created_at)
        VALUES (?,?,?,?,?,'created',?)
        """,
        (
            order_id,
            user["id"],
            PRICE,
            DAYS,
            PRO_LIMIT,
            now()
        )
    )

    payload = {
        "amount": {
            "value": f"{PRICE}.00",
            "currency": "RUB"
        },
        "capture": True,
        "confirmation": {
            "type": "redirect",
            "return_url": (
                f"{PUBLIC_URL}/?order={order_id}"
            )
        },
        "description": (
            f"BLACKGPT PRO на {DAYS} дней"
        ),
        "metadata": {
            "order_id": order_id
        }
    }

    try:

        response = requests.post(
            PAYMENT_API,
            auth=(SHOP_ID, SHOP_KEY),
            headers={
                "Idempotence-Key": order_id
            },
            json=payload,
            timeout=25
        )

        response.raise_for_status()

        payment = response.json()

        provider_id = payment["id"]

        url = payment[
            "confirmation"
        ]["confirmation_url"]

        if not url.startswith("https://"):
            raise ValueError()

        con.execute(
            """
            UPDATE payments
            SET provider_id=?, status='pending'
            WHERE id=?
            """,
            (provider_id, order_id)
        )

    except (
        requests.RequestException,
        ValueError,
        KeyError,
        TypeError
    ):

        return error(
            "Не удалось создать платёж.",
            502
        )

    return jsonify(
        url=url,
        order=order_id
    )


def verify_payment(order_id):

    con = db()

    order = con.execute(
        "SELECT * FROM payments WHERE id=?",
        (order_id,)
    ).fetchone()

    if not order or not order["provider_id"]:
        return "unknown"

    if order["status"] == "paid":
        return "paid"

    response = requests.get(
        PAYMENT_API + "/" + order["provider_id"],
        auth=(SHOP_ID, SHOP_KEY),
        timeout=20
    )

    response.raise_for_status()

    payment = response.json()

    if payment.get("status") == "canceled":
        return "canceled"

    if not (
        payment.get("status") == "succeeded"
        and payment.get("paid") is True
        and payment.get("id") == order["provider_id"]
        and payment.get("amount", {}).get(
            "currency"
        ) == "RUB"
        and payment.get("amount", {}).get(
            "value"
        ) == f"{order['amount']}.00"
        and payment.get("metadata", {}).get(
            "order_id"
        ) == order_id
    ):
        return "pending"

    con.execute("BEGIN IMMEDIATE")

    try:

        result = con.execute(
            """
            UPDATE payments
            SET status='paid'
            WHERE id=? AND status!='paid'
            """,
            (order_id,)
        )

        if result.rowcount == 1:

            con.execute(
                """
                UPDATE users
                SET
                    pro_left = (
                        CASE
                            WHEN pro_until > ?
                            THEN pro_left
                            ELSE 0
                        END
                    ) + ?,
                    pro_until = MAX(pro_until, ?) + ?
                WHERE id=?
                """,
                (
                    now(),
                    order["quota"],
                    now(),
                    order["days"] * 86400,
                    order["user_id"]
                )
            )

        con.commit()

    except Exception:

        con.rollback()
        raise

    return "paid"


@app.get("/api/payment/status/<order_id>")
@limiter.limit("20 per minute")
def payment_status(order_id):

    user = current_user()

    if not user:
        return error("Войдите в аккаунт.", 401)

    order = db().execute(
        """
        SELECT id FROM payments
        WHERE id=? AND user_id=?
        """,
        (order_id, user["id"])
    ).fetchone()

    if not order:
        return error("Платёж не найден.", 404)

    try:

        status = verify_payment(order_id)

    except (
        requests.RequestException,
        ValueError,
        KeyError
    ):

        return error(
            "Не удалось проверить платёж.",
            502
        )

    return jsonify(
        status=status,
        user=user_data(current_user())
    )


@app.post("/api/payment/webhook")
@limiter.limit("120 per minute")
def webhook():

    body = request.get_json(silent=True) or {}

    obj = body.get("object", {})

    if not isinstance(obj, dict):
        return "", 400

    pid = obj.get("id")

    if not isinstance(pid, str):
        return "", 400

    order = db().execute(
        """
        SELECT id FROM payments
        WHERE provider_id=?
        """,
        (pid,)
    ).fetchone()

    if not order:
        return "", 200

    try:

        verify_payment(order["id"])

    except (
        requests.RequestException,
        ValueError,
        KeyError
    ):

        return "", 503

    return "", 200


if __name__ == "__main__":

    app.run(
        host="127.0.0.1",
        port=8000,
        debug=False
    )
