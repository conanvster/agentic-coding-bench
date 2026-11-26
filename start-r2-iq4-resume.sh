#!/bin/bash
# 18.11 (слово користувача): ПК випадково вимкнено о ~14:56 під час r2 — qwen3.8 UD-IQ4_XS, частина 5c, спроба 3 (з 13:28).
# Продовження того самого прогону r2:
#  1) журнали перерваної частини + знімок сайту → archive/full-shop-r2chastyna1-2026-11-18-1456 (meta.tsv іде далі з рядком про вимкнення);
#  2) сайт full-r2-q38 лишається як є (між спробами стенд теж нічого не відкочує): коміт ec8dce9 + незакомічена робота спроб 1–3;
#  3) контейнери сайту, що піднялись самі після ввімкнення (unless-stopped), зупиняються; том БД не чіпаємо;
#  4) run-v4.sh з 5c: stages-shop-r2-from5c.txt, RESUME_STAGE=5c RESUME_ATTEMPT=3 — це та сама спроба 3, зайвих спроб модель не отримує;
#     далі етапи 6–9; рівні умови ті самі (model-rules-r2), STAGE_CAP=18000, LAST_SUB=c;
#  5) як і в start-full-shop-r2.sh: архів archive/full-shop-r2-<час> з обома сайтами → qa/analyze-shop.sh.
# Запуск: ./start-r2-iq4-resume.sh        (--dry — лише перевірки, нічого не змінює)
V=/home/alex/v4_stand; SLUG=full-r2-q38; SITE=/home/alex/v4_test/shop/$SLUG; HEAD5C=ec8dce9
RUNS="$V/runs-full-shop-r2-resume.txt"; RULES="$V/model-rules-r2"; STAGES="$V/stages-shop-r2-from5c.txt"
A="$V/archive/full-shop-r2chastyna1-2026-11-18-1456"
DRY=0; [ "${1:-}" = "--dry" ] && DRY=1

for p in /proc/[0-9]*; do case "$(tr '\0' ' ' < $p/cmdline 2>/dev/null)" in *"run-""v4.sh"*|*"analyze-""shop.sh"*|*"fit-""equal.sh"*) echo "== СТОП: іде прогін/аналіз (PID ${p#/proc/})"; exit 1;; esac; done 2>/dev/null
[ -d "$SITE/.git" ] || { echo "== СТОП: нема сайту $SITE"; exit 1; }
[ "$(git -C "$SITE" rev-parse --short=7 HEAD)" = "$HEAD5C" ] || { echo "== СТОП: HEAD сайту не $HEAD5C — перевір вручну"; exit 1; }
[ -d "$V/stash/shop/full-r2-q38q3/.git" ] || { echo "== СТОП: нема сайту Q3_K_XL у stash/shop — він потрібен для аналізу пари"; exit 1; }
[ -d "$RULES" ] && [ -s "$STAGES" ] && [ -s "$RUNS" ] || { echo "== СТОП: нема $RULES, $STAGES або $RUNS"; exit 1; }
if [ -s "$V/logs/run.out" ] && [ -e "$A" ]; then echo "== СТОП: $A уже є, а logs/ не порожній — перевір вручну"; exit 1; fi
f=$(nvidia-smi --query-compute-apps=pid,process_name,used_memory --format=csv,noheader 2>/dev/null | grep -v -e llama -e lmstudio)
[ -n "$f" ] && { echo "== СТОП: на відеокарті чужий процес: $(echo $f)"; exit 1; }
free=$(df -BG --output=avail / | tail -1 | tr -dc 0-9)

echo "== модель: qwen3.8 UD-IQ4_XS, сайт $SLUG, HEAD $(git -C "$SITE" log -1 --format='%h %s' | cut -c1-60)"
echo "== незакомічено в сайті: $(git -C "$SITE" status --short | wc -l) шляхів — лишаються"
echo "== етапи: $(cut -d'|' -f1 "$STAGES" | awk '$1>="5"' | tr '\n' ' ')(5c — спроба 3 з 3); STAGE_CAP=18000, LAST_SUB=c, правила model-rules-r2"
echo "== диск: $free ГБ$( [ "$free" -lt 30 ] && echo ' — буде почищено кеш збирання Docker (docker builder prune -af)')"
echo "== контейнери сайту, що будуть зупинені: $(docker ps -q --filter "name=^$SLUG-" | wc -l)"
echo "== після прогону: архів archive/full-shop-r2-<час> і qa/analyze-shop.sh"
[ $DRY = 1 ] && { echo "== --dry: нічого не змінено"; exit 0; }

if [ "$free" -lt 30 ]; then
  docker builder prune -af >/dev/null 2>&1
  free=$(df -BG --output=avail / | tail -1 | tr -dc 0-9)
  [ "$free" -lt 30 ] && { echo "== СТОП: на диску $free ГБ навіть після чистки — потрібно ≥ 30"; exit 1; }
fi
docker ps -q --filter "name=^$SLUG-" | xargs -r docker stop >/dev/null

if [ -s "$V/logs/run.out" ]; then
  mkdir -p "$A/sites" && rsync -a --exclude node_modules --exclude coverage "$SITE/" "$A/sites/$SLUG/" || exit 1
  mv "$V/logs" "$A/logs" && mkdir -p "$V/logs" || exit 1
  cp -a "$V/archive/full-shop-launch.out" "$V/archive/read-guard.out" "$A/" 2>/dev/null
  cp -a "$A/logs/meta.tsv" "$V/logs/meta.tsv" || exit 1
  printf 'shop\tqwen3.8-27b@iq4_xs\t5c\t3\t2026-11-18 13:28:58\t-\t-\t-\t-\tПК вимкнено ~14:56, спробу перезапущено\n' >> "$V/logs/meta.tsv"
  echo "== перервану частину заархівовано: $A"
fi

setsid nohup "$V/tools/read-guard.py" > "$V/archive/read-guard.out" 2>&1 &
guard=$!
nohup bash -c '
V=/home/alex/v4_stand; RUNS="'"$RUNS"'"; RULES="'"$RULES"'"; STAGES="'"$STAGES"'"; A="'"$A"'"
hj1=(); command -v hubjob >/dev/null && hj1=(hubjob --назва "стенд shop r2 (IQ4_XS з 5c)" --тиша 30 --журнал "$V/logs/proxy.tsv" --)
MODEL_RULES="$RULES" TASKS=shop SHOP_BUDGET=604800 STAGE_CAP=18000 LAST_SUB=c STAGES_FILE="$STAGES" \
  RESUME_STAGE=5c RESUME_ATTEMPT=3 RUNS_FILE="$RUNS" "${hj1[@]}" "$V/run-v4.sh" > "$V/logs/run.out" 2>&1
kill '"$guard"' 2>/dev/null
a="$V/archive/full-shop-r2-$(date +%F-%H%M)"; mkdir -p "$a/sites" && mv "$V/logs" "$a/logs" && mkdir -p "$V/logs"
mv "$V/stash/shop/"full-r2-* "$a/sites/" 2>/dev/null; mv "$A" "$a/chastyna1"
cp -a "$V/archive/read-guard.out" "$RUNS" "$V/runs-full-shop-r2.txt" "$a/" 2>/dev/null; cp -a "$RULES" "$a/model-rules-r2" 2>/dev/null
echo "== $(date "+%F %T") архів: $a"
hj=(); command -v hubjob >/dev/null && hj=(hubjob --тиша 40 --назва "r2: аналіз сайтів (accept, Stryker, сліпа рецензія)" --)
"${hj[@]}" "$V/qa/analyze-shop.sh" "$a/analysis" "$a/sites/full-r2-q38q3" "$a/sites/full-r2-q38"
echo "== $(date "+%F %T") готово: $a/analysis/summary.json"
' > "$V/archive/full-shop-r2-resume-launch.out" 2>&1 &
echo "запущено (PID $!): журнал ланцюжка — archive/full-shop-r2-resume-launch.out, прогону — logs/run.out; сторож — PID $guard"
