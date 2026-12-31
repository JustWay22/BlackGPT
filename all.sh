set -e
# 1. Platega
(
set -e
cd ~/BlackGPT
[ -f .env ] || { echo "Нет файла .env в ~/BlackGPT"; exit 1; }
get() { sed -n "s/^$1=//p" .env | tail -1 | tr -d '\r'; }
MID=${PLATEGA_MERCHANT_ID:-$(get PLATEGA_MERCHANT_ID)}
SEC=${PLATEGA_SECRET:-$(get PLATEGA_SECRET)}
[ -n "$MID" ] || read -rp "Merchant ID из кабинета Platega: " MID
[ -n "$SEC" ] || read -rsp "Секретный ключ Platega: " SEC
[ -n "$MID" ] && [ -n "$SEC" ] || { echo "Нужны и Merchant ID, и ключ"; exit 1; }

T=$(date +%s); B=backup/pay-$T; mkdir -p $B; cp -r app.py templates static .env $B/
trap 'cp -r $B/app.py $B/templates $B/static .; cp $B/.env .env; echo "ОШИБКА: всё возвращено как было"' ERR

# ключи в .env (до сборки)
sed -i -E '/^(PLATEGA_MERCHANT_ID|PLATEGA_SECRET|PUBLIC_URL)=/d' .env
sed -i -e '$a\' .env
printf 'PLATEGA_MERCHANT_ID=%s\nPLATEGA_SECRET=%s\nPUBLIC_URL=https://blackgpt.ru\n' "$MID" "$SEC" >> .env

if grep -qE "# (PLATEGA|PAY_PLATEGA)" app.py; then
  echo "Код Platega уже стоит, обновляю только ключи"
elif grep -q "# LOGIN" app.py; then
  [ -f platega.sh ] || { echo "Положите platega.sh в ~/BlackGPT"; false; }
  bash platega.sh
else
cat > /tmp/pay.py <<'PY'
s = open('app.py', encoding='utf-8').read()
def sub(a, b):
    global s
    assert a in s, a
    s = s.replace(a, b, 1)
def cut(start, end, new):
    global s
    i = s.index(start); j = s.index(end, i)
    s = s[:i] + new + s[j:]

sub('"YOOKASSA_SHOP_ID"', '"PLATEGA_MERCHANT_ID"')
sub('"YOOKASSA_SECRET_KEY"', '"PLATEGA_SECRET"')
sub('PAYMENT_API = "https://api.yookassa.ru/v3/payments"', '''# PAY_PLATEGA
PAYMENT_API = "https://app.platega.io/transaction"


def platega_headers():
    return {"X-MerchantId": SHOP_ID, "X-Secret": SHOP_KEY}''')

cut('    payload = {\n        "amount"', '    return jsonify(\n        url=url,', '''    payload = {
        "paymentMethod": 2,
        "paymentDetails": {"amount": PRICE, "currency": "RUB"},
        "description": f"BLACKGPT PRO на {DAYS} дней",
        "return": f"{PUBLIC_URL}/?order={order_id}",
        "failedUrl": f"{PUBLIC_URL}/?order={order_id}",
        "payload": order_id
    }

    try:
        response = requests.post(PAYMENT_API + "/process",
                                 headers=platega_headers(), json=payload, timeout=25)
        response.raise_for_status()
        payment = response.json()
        provider_id = payment["transactionId"]
        url = payment.get("redirect") or payment["url"]
        if not url.startswith("https://"):
            raise ValueError()
        con.execute("UPDATE payments SET provider_id=?, status='pending' WHERE id=?",
                    (provider_id, order_id))
    except (requests.RequestException, ValueError, KeyError, TypeError) as e:
        app.logger.warning("platega create failed: %s", e)
        return error("Не удалось создать платёж.", 502)

''')

cut('    if order["status"] == "paid":', '    con.execute("BEGIN IMMEDIATE")', '''    response = requests.get(PAYMENT_API + "/" + order["provider_id"],
                            headers=platega_headers(), timeout=20)
    response.raise_for_status()
    payment = response.json()
    status = payment.get("status")

    if status == "CHARGEBACKED":
        changed = con.execute("UPDATE payments SET status='chargeback' WHERE id=? AND status='paid'",
                              (order_id,)).rowcount
        if changed:
            con.execute("UPDATE users SET pro_until=0, pro_left=0 WHERE id=?", (order["user_id"],))
        return "chargeback"

    if order["status"] in ("paid", "chargeback"):
        return order["status"]

    if status == "CANCELED":
        return "canceled"

    details = payment.get("paymentDetails")
    if status != "CONFIRMED" or (
        isinstance(details, dict) and float(details.get("amount", 0)) != order["amount"]
    ):
        return "pending"

''')
sub("WHERE id=? AND status!='paid'", "WHERE id=? AND status NOT IN ('paid','chargeback')")

i = s.index('def webhook():')
a = s.index('    body = request.get_json', i)
b = s.index('    order = db().execute(', a)
s = s[:a] + '''    if not SHOP_KEY or not (
        hmac.compare_digest(request.headers.get("X-MerchantId", "").encode(), SHOP_ID.encode())
        and hmac.compare_digest(request.headers.get("X-Secret", "").encode(), SHOP_KEY.encode())
    ):
        return "", 401

    body = request.get_json(silent=True)
    pid = body.get("id") if isinstance(body, dict) else None

    if not isinstance(pid, str):
        return "", 400

''' + s[b:]
s = s.replace('# Платежи ЮKassa', '# Платежи Platega')
compile(s, 'app.py', 'exec')
open('app.py', 'w', encoding='utf-8').write(s)
PY
  python3 /tmp/pay.py; rm /tmp/pay.py
fi

docker compose up -d --build
trap - ERR
CODE=$(curl -s -o /dev/null -w '%{http_code}' -H "X-MerchantId: $MID" -H "X-Secret: $SEC" https://app.platega.io/transaction/00000000-0000-0000-0000-000000000000 || true)
case $CODE in 401|403) echo "ВНИМАНИЕ: Platega не принял Merchant ID или ключ (код $CODE)";; esac
echo "ГОТОВО. В кабинете Platega: Настройки → Callback URLs → https://blackgpt.ru/api/payment/webhook"
)
# 2. /tariff только после входа
(
set -e
cd ~/BlackGPT
F=static/ui.js; [ -f $F ] || F=static/app.js
grep -q "// TARIFF_GUARD" $F && { echo "Уже установлено"; exit 0; }
T=$(date +%s); B=backup/tariff-$T; mkdir -p $B; cp -r app.py templates static $B/
trap 'cp -r $B/app.py $B/templates $B/static .; echo "ОШИБКА: всё возвращено как было"' ERR

# адрес /tariff, если его ещё нет (его добавляет pages.sh)
grep -q '"/tariff"' app.py || python3 - <<'PY'
s = open('app.py', encoding='utf-8').read()
a = '@app.get("/")\ndef index():'
assert a in s
s = s.replace(a, '@app.get("/tariff")\n' + a, 1)
open('app.py', 'w', encoding='utf-8').write(s)
PY

cat >> $F <<'JS'

(() => { // TARIFF_GUARD
  const pay = document.getElementById("payModal"), auth = document.getElementById("authModal");
  const show = HTMLDialogElement.prototype.showModal;
  const logged = async () => {
    try { return !!(await (await fetch("/api/me", { cache: "no-store" })).json()).user; }
    catch { return false; }
  };
  let wanted = false;
  pay.showModal = async () => {
    const ok = await logged();
    if (ok) { if (!pay.open) show.call(pay); return; }
    wanted = true;
    if (!auth.open) auth.showModal();
  };
  auth.addEventListener("close", async () => {
    if (!wanted) return;
    wanted = false;
    if (await logged()) pay.showModal();
  });
  if (location.pathname === "/tariff" || pay.open) {
    if (pay.open) pay.close();
    pay.showModal();
  }
})();
JS
sed -i -E "s/(ui\.js|app\.js)(\?v=[0-9]+)?\"/\1?v=$T\"/g" templates/index.html
docker compose up -d --build
trap - ERR
echo "ГОТОВО"
)
echo "ВСЁ ГОТОВО"
