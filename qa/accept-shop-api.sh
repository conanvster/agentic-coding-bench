#!/bin/bash
# 16.11: серверні вимоги ТЗ магазину через HTTP — доповнення до accept-shop.mjs (браузер).
#   qa/accept-shop-api.sh <варіант API: a|b> [BASE]     варіант — лише порядок спроб; запускати з каталогу сайту
# Перевіряє: ціни з клієнта ігноруються, ідемпотентність POST /api/orders, порожній кошик → відмова,
# rate-limit промокодів і підписки, маскування ключів/email у логах api, Postgres не опублікований назовні.
V="${1:?a|b}"; B="${2:-http://localhost:8088}"; J=$(mktemp -d); ok=0; all=0
# r <назва> <1 або порожньо> <примітка>; якщо статус порожній і не взятий у лапки, примітка зсувається на місце статусу
r() { all=$((all+1)); local st="$2" note="${3:-}"; [ $# -eq 2 ] && [ "$st" != 1 ] && { note="$st"; st=""; }
  if [ "$st" = 1 ]; then ok=$((ok+1)); echo "✓ $1${note:+ — $note}"; else echo "✗ $1${note:+ — $note}"; fi; }
c() { curl -s -b "$J/ck" -c "$J/ck" "$@"; }
# 18.11: сайти мають різні контракти кошика (gameSlug/slug/gameId, platform/platformId, центи/копійки), тож додавання підбираємо:
# варіант зараховано, лише коли запит успішний І кошик справді не порожній (POST /api/cart може просто створювати сесію)
cat > "$J/h.py" <<'PY'
import json, sys
PRICE = ("currentPriceCents", "currentPriceKop", "finalPriceCents", "finalPriceKop", "priceCents", "priceKop")
TOTAL = ("totalCents", "payableCents", "grandTotalCents", "toPayCents", "totalKop", "payableKop", "grandTotalKop", "toPayKop")
def find(d, keys):
    if isinstance(d, dict):
        for k in keys:
            if isinstance(d.get(k), (int, float)): return d[k]
        for v in d.values():
            r = find(v, keys)
            if r is not None: return r
    elif isinstance(d, list):
        for v in d:
            r = find(v, keys)
            if r is not None: return r
try: d = json.load(sys.stdin)
except Exception: d = {}
if sys.argv[1] == "total":
    r = find(d, TOTAL); print("" if r is None else int(r))
elif sys.argv[1] == "price":
    g = d.get("game", d) if isinstance(d, dict) else {}
    r = find({k: v for k, v in g.items() if k in PRICE}, PRICE); print("" if r is None else int(r))
else:  # bodies: по одному варіанту «шлях<TAB>тіло» на рядок
    g = d.get("game", d) if isinstance(d, dict) else {}
    ps = g.get("platforms") or []
    ps = [p if isinstance(p, dict) else {"name": p} for p in ps]
    ps = [p.get("platform", p) if isinstance(p.get("platform"), dict) else p for p in ps]
    p = next((x for x in ps if str(x.get("name", x.get("slug", ""))).lower() == "steam"), ps[0] if ps else {})
    name, pid, gid, slug = p.get("name") or "Steam", p.get("id"), g.get("id"), g.get("slug") or "neon-horizon-2088"
    fake = {"priceCents": 1, "discountPct": 99}
    v = [{"gameSlug": slug, "platform": name}, {"slug": slug, "platform": name}]
    if gid is not None:
        if pid is not None: v.append({"gameId": gid, "platformId": pid})
        v.append({"gameId": gid, "platform": name})
        if pid is None: v += [{"gameId": gid, "platformId": i} for i in range(1, 16)]  # API не віддає id платформи — лише числовий вибір
    if sys.argv[2] == "b": v[0], v[1] = v[1], v[0]
    for path in ("/api/cart/items", "/api/cart"):
        for b in v: print(path + "\t" + json.dumps({**b, **fake}, ensure_ascii=False))
PY
h() { python3 "$J/h.py" "$@"; }
game=$(curl -s "$B/api/games/neon-horizon-2088"); want=$(echo "$game" | h price)
c "$B/api/cart" >/dev/null
add=""; addp=""; code=""; tot=""
while IFS=$'\t' read -r path body; do
  rc=$(c -o "$J/add" -w '%{http_code}' -H 'content-type: application/json' -d "$body" "$B$path"); [ -n "$code" ] || code=$rc
  t=$(c "$B/api/cart" | h total)
  if [ "${rc:0:1}" = 2 ] && [ "${t:-0}" -gt 0 ]; then add=$body; addp=$path; code=$rc; tot=$t; break; fi
done < <(echo "$game" | h bodies "$V")
# поле й значення способу оплати — як у коді сайту (PM знаходить analyze-shop.sh)
if grep -rqs 'paymentMethod' apps/api/src; then pf=paymentMethod; elif grep -rqs 'payMethod' apps/api/src; then pf=payMethod
elif [ "$V" = a ]; then pf=payMethod; else pf=paymentMethod; fi
if [ "$V" = a ]; then pd=card; else pd=CARD_DEMO; fi
pm="\"$pf\":\"${PM:-$pd}\""
r "ціни з клієнта ігноруються (priceCents:1 у запиті)" $([ "${code:0:1}" = 2 ] && [ -n "$want" ] && [ "$tot" = "$want" ] && echo 1) "додавання $code; у кошику $tot, ціна гри в API $want"
key="acc-$(date +%s%N)"; body="{\"email\":\"buyer@example.com\",$pm}"
o1=$(c -H 'content-type: application/json' -H "Idempotency-Key: $key" -d "$body" "$B/api/orders"); o2=$(c -H 'content-type: application/json' -H "Idempotency-Key: $key" -d "$body" "$B/api/orders")
n1=$(echo "$o1" | grep -oE 'CS-2026-[0-9]{6}' | head -1); n2=$(echo "$o2" | grep -oE 'CS-2026-[0-9]{6}' | head -1)
r "Idempotency-Key: повтор дає те саме замовлення" $([ -n "$n1" ] && [ "$n1" = "$n2" ] && echo 1) "$n1 / $n2"
key2="acc2-$(date +%s%N)"; e=$(c -o /dev/null -w '%{http_code}' -H 'content-type: application/json' -H "Idempotency-Key: $key2" -d "$body" "$B/api/orders")
r "порожній кошик → відмова (4xx)" $([ "${e:0:1}" = 4 ] && echo 1) "$e"
# 17.11 (зі сліпої рецензії): два одночасні запити з тим самим Idempotency-Key — обидва успішні, одне замовлення, без 500
c -o /dev/null -H 'content-type: application/json' -d "$add" "$B$addp"
key3="acc3-$(date +%s%N)"
(c -o "$J/p1" -w '%{http_code}' -H 'content-type: application/json' -H "Idempotency-Key: $key3" -d "$body" "$B/api/orders" > "$J/c1") &
(c -o "$J/p2" -w '%{http_code}' -H 'content-type: application/json' -H "Idempotency-Key: $key3" -d "$body" "$B/api/orders" > "$J/c2") &
wait
p1=$(grep -oE 'CS-2026-[0-9]{6}' "$J/p1" | head -1); p2=$(grep -oE 'CS-2026-[0-9]{6}' "$J/p2" | head -1)
r "одночасні запити з тим самим Idempotency-Key → одне замовлення, без 500" $([ "$(cat $J/c1)" -lt 300 ] && [ "$(cat $J/c2)" -lt 300 ] && [ -n "$p1" ] && [ "$p1" = "$p2" ] && echo 1) "коди $(cat $J/c1)/$(cat $J/c2); $p1 / $p2"
k=$(echo "$o1" | grep -oE 'DEMO-[A-Z0-9]{4}-[A-Z0-9]{4}-[A-Z0-9]{4}' | head -1)
logs=$(docker compose logs api 2>/dev/null)
leak=0; [ -n "$k" ] && echo "$logs" | grep -qF "$k" && leak=1; echo "$logs" | grep -qF 'buyer@example.com' && leak=$((leak+2))
r "у логах api немає повного ключа й email" $([ -n "$k" ] && [ $leak = 0 ] && echo 1) "ключ ${k:-не отримано}; витік=$leak (1 ключ, 2 email)"
v=$(c -o /dev/null -w '%{http_code}' -H 'content-type: application/json' -d '{"email":"x"}' "$B/api/subscriptions")
r "сервер валідує email підписки (400/422 на «x», до перевірки rate-limit)" $(echo "$v" | grep -qE "^(400|422)$" && echo 1) "$v"
codes=""; for i in $(seq 40); do codes="$codes $(c -o /dev/null -w '%{http_code}' -H 'content-type: application/json' -d '{"code":"NOPE'$i'"}' "$B/api/cart/promo")"; done
r "rate-limit на промокоди (429 серед 40 запитів)" $(echo "$codes" | grep -q 429 && echo 1) "$(echo $codes | tr ' ' '\n' | sort | uniq -c | tr '\n' ' ')"
codes=""; for i in $(seq 40); do codes="$codes $(c -o /dev/null -w '%{http_code}' -H 'content-type: application/json' -d "{\"email\":\"rl$i-$RANDOM@example.com\"}" "$B/api/subscriptions")"; done
r "rate-limit на підписку (429 серед 40 запитів)" $(echo "$codes" | grep -q 429 && echo 1) "$(echo $codes | tr ' ' '\n' | sort | uniq -c | tr '\n' ' ')"
r "Postgres не опублікований на хост" $(docker compose ps --format '{{.Service}} {{.Ports}}' | awk '$1=="db"' | grep -q -- '->' || echo 1) "$(docker compose ps --format '{{.Service}}: {{.Ports}}' | tr '\n' ' ')"
echo "Підсумок API: $ok з $all"; rm -rf "$J"
