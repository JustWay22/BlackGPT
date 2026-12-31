set -e
cd ~/BlackGPT
grep -q "// CREDITS_TAB" static/ui.js && { echo "Уже установлено"; exit 0; }
T=$(date +%s); B=backup/credits-$T; mkdir -p $B; cp -r templates static $B/
trap 'cp -r $B/templates $B/static .; echo "ОШИБКА: всё возвращено как было"' ERR

cat >> static/ui.js <<'JS'

(() => { // CREDITS_TAB
  const modal = document.getElementById("payModal"), buy = document.getElementById("buy");
  const cards = modal.querySelector(".cards"), nav = modal.querySelector(".nav"), top = modal.querySelector(".topup");
  if (!cards || !nav || !top) return;
  const input = top.querySelector("input");
  top.firstChild.textContent = "Сколько кредитов";
  const tabs = document.createElement("div"); tabs.className = "tabs";
  const make = text => { const b = document.createElement("button"); b.type = "button"; b.textContent = text; tabs.append(b); return b; };
  const plans = make("Тарифы"), credits = make("Купить кредиты");
  const hint = document.createElement("p"); hint.className = "hint"; hint.textContent = "1 кредит = 3 ₽. Минимум 10 кредитов.";
  cards.before(tabs); top.after(hint);
  let mode = "plans";
  const total = () => {
    const n = parseInt(input.value, 10) || 0;
    buy.textContent = mode === "plans" ? "Оплатить по СБП" : n >= 10 && n <= 3333 ? "Оплатить " + n * 3 + " ₽ по СБП" : "Введите от 10 до 3333";
  };
  const set = next => {
    mode = next;
    const isPlans = mode === "plans";
    cards.hidden = nav.hidden = !isPlans;
    top.hidden = hint.hidden = isPlans;
    plans.classList.toggle("on", isPlans); credits.classList.toggle("on", !isPlans);
    total();
  };
  plans.onclick = () => { set("plans"); (cards.querySelector(".card.sel") || cards.children[2]).click(); };
  credits.onclick = () => { set("credits"); top.click(); };
  input.addEventListener("input", total);
  new MutationObserver(() => { if (modal.open) set("plans"); }).observe(modal, { attributes: true, attributeFilter: ["open"] });
  set("plans");
})();
JS

cat >> static/ui.css <<'CSS'
/* CREDITS_TAB */
.tabs{display:flex;gap:4px;padding:4px;margin-bottom:12px;border-radius:16px;background:#ffffff0c}
.tabs button{flex:1;padding:10px;border:0;border-radius:12px;background:none;color:#98989f;font-size:14px;font-weight:600;cursor:pointer}
.tabs button.on{background:#fff;color:#000}
#payModal :is(.cards,.nav,.topup,.hint)[hidden]{display:none}
#payModal .hint{font-size:13px;color:#98989f;text-align:center;margin:0 0 14px}
CSS

sed -i -E "s/(ui\.(js|css))(\?v=[0-9]+)?\"/\1?v=$T\"/g" templates/index.html
docker compose up -d --build
trap - ERR
echo "ГОТОВО"
