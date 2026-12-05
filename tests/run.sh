#!/bin/bash
# bulur testleri: statik kontroller + birim testler (fonksiyonlar scriptten yuklenir) +
# uctan uca (sahte katana/gau/httpx + 127.0.0.1 uzerinde yerel python sunucusu).
# Internet GEREKMEZ ve hicbir dis hosta istek atilmaz.
#
# kullanim: tests/run.sh            (BULUR=<yol> ile baska bir bulur kopyasi test edilebilir)
# cikti sonu: "GECTI: n  KALDI: m  ATLANDI: k"   (cikis kodu: KALDI > 0 ise 1)
# Calistirilamayan test (arac yok vb.) ATLANDI sayilir, asla GECTI degil.
set -u
export LC_ALL=C
T_DIR=$(cd "$(dirname "$0")" && pwd)
BULUR=${BULUR:-$T_DIR/../bulur}
FIX=$T_DIR/fixtures
TMPROOT=$(mktemp -d "${TMPDIR:-/tmp}/bulur-test.XXXXXX")
SRV_PID=""
cleanup() {
  if [ -n "$SRV_PID" ]; then kill "$SRV_PID" 2>/dev/null; wait "$SRV_PID" 2>/dev/null; fi
  rm -rf "$TMPROOT"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

NP=0 NF=0 NS=0
pass() { NP=$((NP + 1)); printf 'GECTI    %s\n' "$1"; }
fail() {
  NF=$((NF + 1)); printf 'KALDI    %s\n' "$1"
  if [ $# -ge 2 ] && [ -n "$2" ]; then printf '%s\n' "$2" | head -n 25 | sed 's/^/           | /'; fi
}
skip() { NS=$((NS + 1)); printf 'ATLANDI  %s  (%s)\n' "$1" "$2"; }
# ok <ad> <kosul_sonucu 0/1> [ayrinti]
ok() { if [ "$2" = 0 ]; then pass "$1"; else fail "$1" "${3:-}"; fi }
section() { printf '\n== %s ==\n' "$1"; }

# --- bulur'dan tanimlar + test edilen fonksiyonlar (script calistirilmadan) ---
# ayarlar blogu: DEPTH= .. SECRET_ASSIGN_RE= ; fonksiyonlar ADLA (tek satirlik fonksiyonlarin
# arasindaki trap/rm satirlari yuklenmesin diye genel desen KULLANILMAZ)
load_bulur() {
  local f
  eval "$(sed -n '/^DEPTH=/,/^SECRET_ASSIGN_RE=/p' "$BULUR")"
  local pat
  for f in detail scope_list scope_filter ep_filter secret_check sens_check urljoin map_valid map_unpack \
           sig_check hdr_len json_report; do
    # desen degiskende: bash 3.2 ic ice tirnak icindeki {..,..} ifadesini bozuyor
    pat="/^$f() {/,/^}/p"
    eval "$(sed -n "$pat" "$BULUR")"
    command -v "$f" >/dev/null 2>&1 || { echo "load_bulur: $f yuklenemedi" >&2; return 1; }
  done
  export SECRET_RE NOISE_RE MODULE_NS_RE CLOUD_RE SECRET_ROOTS SECRET_NAME_DENY SENS_RE SENS_GROUPS SENS_DOCS
}

# ======================================================================
section "statik"
if /bin/bash -n "$BULUR" 2>"$TMPROOT/bn.err"; then pass "bash -n bulur"; else fail "bash -n bulur" "$(cat "$TMPROOT/bn.err")"; fi
if /bin/bash -n "$T_DIR/run.sh" 2>/dev/null; then pass "bash -n tests/run.sh"; else fail "bash -n tests/run.sh"; fi
SC=$(command -v shellcheck 2>/dev/null || true)
[ -n "$SC" ] || { [ -x "$HOME/Library/Python/3.11/bin/shellcheck" ] && SC=$HOME/Library/Python/3.11/bin/shellcheck; }
if [ -n "$SC" ]; then
  out=$("$SC" -S warning "$BULUR" 2>&1); ok "shellcheck -S warning bulur" $? "$out"
  out=$("$SC" -S warning "$T_DIR/run.sh" "$T_DIR/fakebin/katana" "$T_DIR/fakebin/gau" "$T_DIR/fakebin/httpx" 2>&1)
  ok "shellcheck -S warning tests/" $? "$out"
else
  skip "shellcheck" "shellcheck yok"
fi
if command -v python3 >/dev/null 2>&1; then
  out=$(python3 -I -m py_compile "$T_DIR/server.py" 2>&1); ok "python3 server.py derleniyor" $? "$out"
  rm -rf "$T_DIR/__pycache__"
else
  skip "python3 server.py derleniyor" "python3 yok"
fi
# scriptin okudugu her env degiskeni (${AD:-..} / ${AD-..}) -h yardiminda "AD=" olarak gecmeli
out=$("$BULUR" -h 2>&1); miss=""
for v in $(grep -oE '\$\{[A-Z][A-Z0-9_]*:?-' "$BULUR" | sed -E 's/^\$\{//; s/:?-$//' | sort -u); do
  case $v in JSB|OUT|PPID_PASSIVE|TMPDIR|VERBOSE|X|MAPTOOL|J_*|V_*|F_*) continue ;; esac   # ic degiskenler
  case $out in *"$v="*) ;; *) miss="$miss $v" ;; esac
done
ok "-h yardimi tum env degiskenlerini listeliyor" "$([ -z "$miss" ] && echo 0 || echo 1)" "eksik:$miss"

# ======================================================================
# birim testler: $1 = etiket (awk adi). PATH'te o awk "awk" adiyla en onde olmali.
unit_tests() {
  local tag=$1 W r out exp got v
  W=$TMPROOT/unit.$tag; mkdir -p "$W"
  ( # alt kabuk: yuklenen tanimlar disari sizmasin
  WORK=$W; export WORK
  if ! load_bulur; then fail "[$tag] bulur fonksiyonlari yuklenemedi -> birim testler"; printf '%s %s %s\n' "$NP" "$NF" "$NS" > "$W/counts"; exit 0; fi

  # --- Bolum 1: NOISE_RE /TR/ kurali ---
  for v in /tr/api/haberler /tr/hizmetler/basvuru /en/api/news; do
    printf '%s\n' "$v" | grep -Eiq "$NOISE_RE"; r=$?
    ok "[$tag] NOISE_RE: $v kalir" "$([ "$r" = 1 ] && echo 0 || echo 1)"
  done
  printf '%s\n' 'https://www.w3.org/TR/html5/' | grep -Eiq "$NOISE_RE"
  ok "[$tag] NOISE_RE: https://www.w3.org/TR/html5/ hala elenir" $?

  # --- scope_list: girdi satiri -> sade host ---
  printf '\357\273\277Hedef.Example.\n# yorum\n  http://127.0.0.1:8080/x\n*.alt.example\nhttps://u:p@[::1]:8443/p\n\r\nftp://b.example:21/\n127.0.0.1\n' > "$W/in.txt"
  got=$(scope_list "$W/in.txt" | tr '\n' ' ')
  exp='127.0.0.1 [::1] alt.example b.example hedef.example '
  ok "[$tag] scope_list: BOM/yorum/sema/port/kullanici@/*./IPv6" "$([ "$got" = "$exp" ] && echo 0 || echo 1)" "beklenen: $exp
alinan:   $got"

  # --- scope_filter: IP + port, alt domain, IPv6, bulut, template host ---
  printf '127.0.0.1\nhedef.example\n[::1]\n' > "$W/scope.txt"
  cat > "$W/sf.in" <<'EOF'
http://127.0.0.1:8080/api/a|api
//127.0.0.1/b|api
http://127.0.0.1/c|api
http://1.127.0.0.1/d|out
http://127.0.0.10/e|out
http://localhost:8080/f|out
https://api.hedef.example/g|api
https://HEDEF.example.:443/h|api
https://user@hedef.example/i|api
https://kotuhedef.example/j|out
https://hedef.example.evil.invalid/k|out
http://[::1]:8080/l|api
https://demo.s3.eu-west-1.amazonaws.com/m|cloud
https://${host}/n|api
https://${sub}.hedef.example/o|api
https://${sub}.baska.invalid/p|out
/goreli/q|api
r/s|api
wss://hedef.example/socket|api
ws://api.hedef.example:8080/live|api
WSS://127.0.0.1:9443/ws|api
wss://baska-site.invalid/x|out
wss://${location.host}/ws|api
ws://demo.firebaseio.com/.ws|cloud
EOF
  out=""
  while IFS='|' read -r v exp; do
    got=$(printf '%s\n' "$v" | scope_filter | cut -f1); [ -n "$got" ] || got=-
    [ "$got" = "$exp" ] || out="$out$v: beklenen $exp alinan $got
"
  done < "$W/sf.in"
  ok "[$tag] scope_filter: IP birebir / port yok sayilir / alt domain / IPv6 / bulut / template / ws(s)" "$([ -z "$out" ] && echo 0 || echo 1)" "$out"
  got=$(printf 'https://baska.invalid/x\n' | SCOPE_ONLY=0 scope_filter | cut -f1)
  ok "[$tag] scope_filter: SCOPE_ONLY=0 scope disini tutar" "$([ "$got" = api ] && echo 0 || echo 1)"
  got=$(printf 'https://demo.s3.amazonaws.com/x\n' | CLOUD_RE='' scope_filter | cut -f1)
  ok "[$tag] scope_filter: CLOUD_RE= bulut bolumunu kapatir" "$([ "$got" = out ] && echo 0 || echo 1)" "$got"

  # --- Bolum 2: API_RE ws:// wss:// yakalar; ep_filter mutlak URL kurali ws'yi de birakir ---
  printf '%s\n' 'a="wss://hedef.example/socket";b='"'"'ws://api.hedef.example:8080/live'"'"';c=`wss://${location.host}/ws`;d="wss://baska-site.invalid/x"' > "$W/ws.js"
  got=$(grep -aoiE "$API_RE" "$W/ws.js" | sed -E 's/^["'"'"'`]//; s/["'"'"'`]$//' | tr '\n' ' ')
  exp='wss://hedef.example/socket ws://api.hedef.example:8080/live wss://${location.host}/ws wss://baska-site.invalid/x '
  ok "[$tag] API_RE: ws:// ve wss:// (template host dahil) yakalanir" "$([ "$got" = "$exp" ] && echo 0 || echo 1)" "alinan: $got"
  got=$(printf '%s\n' 'wss://hedef.example/socket' 'ws://api.hedef.example:8080/live' 'wss://${location.host}/ws' | grep -Eiv "$NOISE_RE" | ep_filter | wc -l | tr -d ' ')
  ok "[$tag] NOISE_RE + ep_filter ws degerlerini birakir" "$([ "$got" = 3 ] && echo 0 || echo 1)" "kalan: $got"

  # --- endpoint negatifleri (NOISE_RE + ep_filter) ---
  got=$(printf '%s\n' /static/logo.png Europe/Istanbul ./locale/tr hh/mm/ss '${t}/${e}' /css/app.css \
        | grep -Eiv "$NOISE_RE" | ep_filter)
  ok "[$tag] endpoint negatifleri atilir (logo.png, Europe/Istanbul, ./locale/tr, hh/mm/ss, \${t})" "$([ -z "$got" ] && echo 0 || echo 1)" "$got"
  got=$(printf '%s\n' /api/v1/users 'get_data.php?id=1' admin/settings/save | grep -Eiv "$NOISE_RE" | ep_filter | wc -l | tr -d ' ')
  ok "[$tag] endpoint pozitifleri kalir" "$([ "$got" = 3 ] && echo 0 || echo 1)"

  # --- genel korpus (her dosya ayri "JS dosyasi": ep_filter dosya basi baglam kullanir) ---
  local leak="" miss="" kf
  for kf in "$T_DIR"/corpus/drop_*.txt; do leak="$leak$(grep -Eiv "$NOISE_RE" "$kf" | ep_filter)"; done
  ok "[$tag] korpus: drop_*.txt hepsi atilir ($(cat "$T_DIR"/corpus/drop_*.txt | wc -l | tr -d ' ') deger)" "$([ -z "$leak" ] && echo 0 || echo 1)" "$leak"
  miss=$(comm -23 <(cat "$T_DIR"/corpus/keep_*.txt | grep -Eiv "$NOISE_RE" | sort -u) \
                  <(for kf in "$T_DIR"/corpus/keep_*.txt; do grep -Eiv "$NOISE_RE" "$kf" | ep_filter; done | sort -u))
  ok "[$tag] korpus: keep_*.txt ep_filter kaybi yok ($(cat "$T_DIR"/corpus/keep_*.txt | wc -l | tr -d ' ') deger)" "$([ -z "$miss" ] && echo 0 || echo 1)" "$miss"
  got=$(cat "$T_DIR"/corpus/drop_*.txt | STRICT=0 ep_filter | wc -l | tr -d ' ')
  exp=$(cat "$T_DIR"/corpus/drop_*.txt | wc -l | tr -d ' ')
  ok "[$tag] STRICT=0: ep_filter hicbir seyi atmaz" "$([ "$got" = "$exp" ] && echo 0 || echo 1)" "$got / $exp"
  got=$(printf 'dojo/_base/lang\nsap/m/Button\n' | MODULE_NS_RE='' ep_filter | wc -l | tr -d ' ')
  ok "[$tag] MODULE_NS_RE=\"\" ad alani kuralini kapatir" "$([ "$got" = 2 ] && echo 0 || echo 1)"
  got=$( MODULE_NS_RE='+benim_ns'; eval "$(sed -n '/^DEPTH=/,/^SECRET_ASSIGN_RE=/p' "$BULUR")"; export MODULE_NS_RE
         printf 'dojo/_base/lang\nbenim_ns/x\n' | ep_filter | wc -l | tr -d ' ')
  # ikisi de atilmali: dojo (hazir liste korundu) + benim_ns (eklendi)
  ok "[$tag] MODULE_NS_RE='+x' hazir listeye ekler" "$([ "$got" = 0 ] && echo 0 || echo 1)" "kalan: $got"
  got="$(printf 'core/list\n' | ep_filter | wc -l | tr -d ' ')$(printf 'core/templates\ncore/list\n' | ep_filter | wc -l | tr -d ' ')"
  ok "[$tag] ep_filter baglam: core/list tek basina kalir, Moodle dosyasinda atilir" "$([ "$got" = 10 ] && echo 0 || echo 1)" "$got"

  # --- secret_check: her vaka ayri "dosya" ---
  sc_case() { # $1 beklenen seviye(ler) | $2 js parcasi
    printf '%s\n' "$2" > "$W/f.js"
    grep -aoE "$SECRET_RE" "$W/f.js" > "$W/k" || true
    got=$(grep -aoiE "$SECRET_ASSIGN_RE" "$W/f.js" | secret_check "$W/k" | sed -n 's/^\[\([a-z]*\)\].*/\1/p' | sort -u | tr '\n' ' ' | sed 's/ $//')
    [ -n "$got" ] || got=yok
    ok "[$tag] secret_check: $2 -> $1" "$([ "$got" = "$1" ] && echo 0 || echo 1)" "alinan: $got"
  }
  sc_case orta    'x={clientSecret:"Qw7Er9Ty2Ui4Op6As8Df"}'
  sc_case orta    'x={subscriptionKey:"a8f5f167f44f4964e6c998dee827110c"}'
  sc_case orta    'x={"x-client-credential":"Zk3k9Lm2Pq8Rt5Vw1Xy4"}'
  sc_case orta    'x={aws_secret_access_key:"wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY9"}'
  sc_case orta    'x={sasToken:"sv2022Xk9sigQw7Er9Ty2Ui4"}'
  sc_case orta    'x={"Authorization","Basic YWRtaW46cGFzc3dvcmQxMjM="}'
  sc_case supheli 'x={password:"Deneme54"}'
  sc_case supheli 'x={foo:"Zk3k9Lm2Pq8Rt5Vw1Xy4aaQ"}'
  sc_case supheli 'x={keyCode:"Zk3k9Lm2Pq8Rt5Vw1Xy4aaQ"}'
  sc_case supheli 'x={sessionToken:"550e8400-e29b-41d4-a716-446655440000"}'
  sc_case yok     'x={tokenType:"Bearer"}'
  sc_case yok     'x={password:"********"}'
  sc_case yok     'x={apiKey:"YOUR_API_KEY"}'
  sc_case yok     'x={token:"${t}"}'
  sc_case yok     'x={key:"Enter"}'
  sc_case yok     'x={key:"ArrowDown"}'
  sc_case yok     'x={authUrl:"https://x.example/a"}'
  sc_case yok     'x={id:"550e8400-e29b-41d4-a716-446655440000"}'
  sc_case yok     'x={className:"btn-primary-large"}'
  sc_case yok     'x={password:"12345678"}'
  sc_case yok     'x={chars:"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"}'
  sc_case yuksek  'var aws="AKIAIOSFODNN7EXAMPLE";'
  sc_case yuksek  'x={accessKeyId:"AKIAIOSFODNN7EXAMPLE",awsKey:"AKIAIOSFODNN7EXAMPLE"}'
  sc_case yuksek  'h={Authorization:"Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c"}'
  sc_case orta    'x={foo:"Qw7Er9Ty2Ui4Op6As8Df",clientSecret:"Qw7Er9Ty2Ui4Op6As8Df"}'
  # --- Bolum 5a: hassas dosya referanslari (SENS_CAND_RE grep + sens_check) ---
  sens_run() { printf '%s\n' "$1" > "$W/s.js"; grep -aoE "$SENS_CAND_RE" "$W/s.js" | sens_check; }
  cat > "$W/sens.in" <<'EOF'
backup.zip|arsiv
.env|env
.env.local|env
app/.env.production|env
.env.bak|env
dump.tar.gz|arsiv
settings.ini|config
/backup/db_2024.sql|db
config/prod.yml|config
/keys/server.pem|anahtar
/old/index.php.bak|yedek
config.php~|yedek
web.config|config
appsettings.Production.json|config
/wp-config.php|config
id_rsa|anahtar
/.htpasswd|anahtar
/.git/config|repo
.git/HEAD|repo
/deploy/docker-compose.yml|repo
Dockerfile|repo
.gitlab-ci.yml|repo
/logs/error.log|log
access.log.1|log
error.log|log
server.key|anahtar
/data/site.sqlite3|db
dump.sql.gz|db
/package.json|meta
/static/composer.lock|meta
/uploads/rapor.pdf|dokuman
/files/liste.xlsx|dokuman
https://hedef.example/yedek/site.tar?x=1|arsiv
/backup/${date}.sql|db
EOF
  out=""
  while IFS='|' read -r v exp; do
    got=$(sens_run "x=\"$v\";" | cut -f1); [ -n "$got" ] || got=-
    [ "$got" = "$exp" ] || out="$out$v: beklenen $exp alinan $got
"
  done < "$W/sens.in"
  ok "[$tag] Bolum 5a: hassas degerler dogru grupta ($(wc -l < "$W/sens.in" | tr -d ' ') deger)" "$([ -z "$out" ] && echo 0 || echo 1)" "$out"
  out=""
  for v in /static/logo.png /css/app.css ./package.json ../../package.json package.json node_modules/x/package.json \
           .zip .pdf '*.zip' console.log menu.save event.key e.key auth.login.key ./app.config ./logger.old \
           https://hedef.zip https://github.com/x/y.git application/zip env.js /api/v1/users data:application/zip \
           this.db Europe/Istanbul; do
    got=$(sens_run "x=\"$v\";"); [ -z "$got" ] || out="$out$v -> $got
"
  done
  ok "[$tag] Bolum 5a: negatifler hassas sayilmaz (logo.png, app.css, ./package.json, .zip, console.log, event.key ...)" "$([ -z "$out" ] && echo 0 || echo 1)" "$out"
  got=$(sens_run 'a=".zip,.rar,.7z";b="x y.zip"' | wc -l | tr -d ' ')
  ok "[$tag] Bolum 5a: accept listesi / bosluklu deger alinmaz" "$([ "$got" = 0 ] && echo 0 || echo 1)" "$got"
  got=$(sens_run 'x={\"cfg\":\"/conf/app.toml\"};y='"'"'/a/b.bak'"'"';z=`/k/x.pem`' | cut -f2 | tr '\n' ' ')
  ok "[$tag] Bolum 5a: JSON kacisli tirnak, tek tirnak ve backtick" "$([ "$got" = '/conf/app.toml /a/b.bak /k/x.pem ' ] && echo 0 || echo 1)" "$got"
  got=$(sens_run "x=\"/$(printf 'a%.0s' $(seq 1 260)).zip\"" | wc -l | tr -d ' ')
  ok "[$tag] Bolum 5a: 250 karakterden uzun deger alinmaz" "$([ "$got" = 0 ] && echo 0 || echo 1)"
  got=$( unset SENS_RE; SENS_DOCS=0; eval "$(sed -n '/^DEPTH=/,/^SECRET_ASSIGN_RE=/p' "$BULUR")"; export SENS_RE SENS_GROUPS
         sens_run 'a="/uploads/rapor.pdf";b="backup.zip"' | cut -f1 | tr '\n' ' ')
  ok "[$tag] Bolum 5a: SENS_DOCS=0 dokuman grubunu kapatir" "$([ "$got" = 'arsiv ' ] && echo 0 || echo 1)" "$got"
  got=$( SENS_RE=''; eval "$(sed -n '/^DEPTH=/,/^SECRET_ASSIGN_RE=/p' "$BULUR")"; export SENS_RE SENS_GROUPS
         sens_run 'a="backup.zip"' | wc -l | tr -d ' ')
  ok "[$tag] Bolum 5a: SENS_RE=\"\" hassas analizi kapatir" "$([ "$got" = 0 ] && echo 0 || echo 1)" "$got"
  got=$( SENS_RE='+\.secret$'; eval "$(sed -n '/^DEPTH=/,/^SECRET_ASSIGN_RE=/p' "$BULUR")"; export SENS_RE SENS_GROUPS
         sens_run 'a="/x/app.secret";b="backup.zip"' | tr '\t\n' ': ')
  ok "[$tag] Bolum 5a: SENS_RE='+...' ekler (-> diger), hazir gruplar korunur" "$([ "$got" = 'diger:/x/app.secret arsiv:backup.zip ' ] && echo 0 || echo 1)" "$got"
  got=$( SENS_RE='\.secret$'; eval "$(sed -n '/^DEPTH=/,/^SECRET_ASSIGN_RE=/p' "$BULUR")"; export SENS_RE SENS_GROUPS
         sens_run 'a="/x/app.secret";b="backup.zip"' | tr '\t\n' ': ')
  ok "[$tag] Bolum 5a: SENS_RE='...' (+ olmadan) hazir listenin yerine gecer" "$([ "$got" = 'diger:/x/app.secret ' ] && echo 0 || echo 1)" "$got"

  # --- Bolum 6a: urljoin (map URL'sini JS URL'sine gore coz) ---
  cat > "$W/uj.in" <<'EOF'
http://h.example/js/app.js|app.js.map|http://h.example/js/app.js.map
http://h.example/js/app.js?v=1|app.js.map?v=2|http://h.example/js/app.js.map?v=2
http://h.example/js/app.js|/maps/a.map|http://h.example/maps/a.map
http://h.example/js/app.js|../maps/a.map|http://h.example/maps/a.map
http://h.example/a/b/c.js|./../../x.map|http://h.example/x.map
http://h.example/js/app.js|//cdn.example/a.map|http://cdn.example/a.map
https://h.example:8443/app.js|a.map|https://h.example:8443/a.map
http://h.example/js/app.js|https://o.example/a.map|https://o.example/a.map
http://h.example/js/app.js|data:application/json;base64,e30=|
http://h.example/js/app.js|javascript:alert(1)|
EOF
  out=""
  while IFS='|' read -r b r exp; do
    got=$(urljoin "$b" "$r"); [ "$got" = "$exp" ] || out="$out$b + $r: beklenen '$exp' alinan '$got'
"
  done < "$W/uj.in"
  ok "[$tag] Bolum 6a: urljoin (goreli / mutlak / // / .. / query / data:)" "$([ -z "$out" ] && echo 0 || echo 1)" "$out"

  # --- Bolum 6b/6c: map_valid + map_unpack (jq ve python3 ayri ayri) ---
  local tool
  for tool in jq python3; do
    if ! command -v "$tool" >/dev/null 2>&1; then skip "[$tag] Bolum 6: map_valid/map_unpack ($tool)" "$tool yok"; continue; fi
    MAPTOOL=$tool; export MAPTOOL
    r=0; map_valid "$FIX/site/js/app-map.js.map" || r=1
    printf '<!DOCTYPE html><html></html>\n' > "$W/bad.map"; ! map_valid "$W/bad.map" || r=1
    printf '{"version":3,"sources":[]}\n' > "$W/nomap.map"; ! map_valid "$W/nomap.map" || r=1
    printf '{"version":3,"mappings":"AA"\n' > "$W/broken.map"; ! map_valid "$W/broken.map" || r=1
    ok "[$tag] Bolum 6b: map_valid ($tool): gecerli / HTML / mappings yok / bozuk JSON" "$r"
    rm -rf "$W/mu.$tool"; mkdir -p "$W/mu.$tool"; map_unpack "$FIX/site/js/app-map.js.map" "$W/mu.$tool"
    got=$(cut -f3,4 "$W/mu.$tool/list.tsv" | tr '\t\n' ':;')
    ok "[$tag] Bolum 6c: map_unpack ($tool) kaynak listesi + gosterim yolu" "$([ "$got" = 'src/api/client.ts:1;node_modules/lib/index.js:1;webpack/bootstrap:1;src/no-content.ts:0;' ] && echo 0 || echo 1)" "$got"
    cmp -s "$W/mu.$tool/0.src" "$FIX/client.expected"
    ok "[$tag] Bolum 6c: map_unpack ($tool) sourcesContent birebir (Turkce, tab, tirnak, ters bolu, \\u0001)" $? "$(od -c "$W/mu.$tool/0.src" 2>/dev/null | tail -n 4)"
  done

  # --- Bolum 5c: sig_check (icerik imzasi) + hdr_len ---
  mkdir -p "$W/sig"; out=""
  sigc() { # $1 beklenen (0 tuttu / 1 tutmadi)  $2 yol  $3 icerik dosyasi
    if sig_check "$3" "$2"; then r=0; else r=1; fi; [ "$r" = "$1" ] || out="$out$2 ($3): beklenen $1 alinan $r
"; }
  sigc 0 /files/real.zip "$FIX/site/files/real.zip";      sigc 1 /files/x.zip "$FIX/site/files/notzip.zip"
  sigc 0 /a/x.tar.gz "$FIX/site/files/nohead.tar.gz";      sigc 1 /a/x.tar.gz "$FIX/site/files/data.csv"
  sigc 0 /.env "$FIX/site/files/env.txt";                  sigc 1 /.env "$FIX/site/files/data.csv"
  sigc 0 /.env.bak "$FIX/site/files/env.txt";              sigc 0 /.git/config "$FIX/site/files/git-config.txt"
  sigc 0 /x/dump.sql "$FIX/site/files/dump.sql";           sigc 1 /x/dump.sql "$FIX/site/files/env.txt"
  sigc 0 /k/server.pem "$FIX/site/files/server.pem";       sigc 0 /k/id_rsa "$FIX/site/files/server.pem"
  printf '7z\274\257\047\034\000\004' > "$W/sig/a.7z";      sigc 0 /a.7z "$W/sig/a.7z"
  printf 'Rar!\032\007\000' > "$W/sig/a.rar";               sigc 0 /a.rar "$W/sig/a.rar"
  printf 'SQLite format 3\000xx' > "$W/sig/a.db";           sigc 0 /data/app.sqlite3 "$W/sig/a.db"
  sigc 1 /x/readme.txt "$FIX/site/files/env.txt"
  ok "[$tag] Bolum 5c: icerik imzalari (zip gzip 7z rar SQLite PEM .env .git/config SQL)" "$([ -z "$out" ] && echo 0 || echo 1)" "$out"
  printf 'HTTP/1.1 405 X\r\nContent-Length: 0\r\n\r\nHTTP/1.1 206 Partial\r\nContent-Length: 2048\r\nContent-Range: bytes 0-2047/20116\r\n\r\n' > "$W/h1"
  printf 'HTTP/1.1 200 OK\r\nContent-Length: 182\r\n\r\n' > "$W/h2"
  got="$(hdr_len "$W/h1")/$(hdr_len "$W/h2")"
  ok "[$tag] Bolum 5c: hdr_len (Content-Range toplami / Content-Length)" "$([ "$got" = 20116/182 ] && echo 0 || echo 1)" "$got"

  # --- Bolum 7: json_report (kacis, tek finding + cok kaynak, ozet) ---
  local J=$W/json; rm -rf "$J"; mkdir -p "$J/res" "$J/mapinfo"
  # tirnak + ters bolu + tab + Turkce + 0x01 iceren degerler (girdi ve beklenen AYNI degiskenden)
  SECV=$(printf 'sifre: "a"b\\c\td \303\266\001e"'); MSRC=$(printf 'src/\303\247ift "q"\\x.ts')
  # shellcheck disable=SC2034   # ARGS json_report icinde okunur
  ( WORK=$J; ARGS='in.txt -o "x".txt'; J_STARTED=2026-01-01T00:00:00+03:00; J_FINISHED=2026-01-01T00:00:05+03:00
    J_SUMMARY="crawled=3 js_found=2 js_downloaded=2 js_unique=2 errors=0 skipped=0 endpoints=3 websockets=1 high=0 medium=1 suspicious=0 cloud=1 sensitive_files=1 source_maps=1 duration_s=5"
    printf '127.0.0.1\nhedef.example\n' > "$J/scope.txt"
    printf 'h1\thttps://hedef.example/a.js\tkatana\nh1\thttps://hedef.example/a.js?v=2\tkatana\nh2\thttps://hedef.example/b.js\tpassive\nh3\thttps://hedef.example/a.js.map::%s\tmap\n' "$MSRC" > "$J/map.tsv"
    printf 'hedef.example\thttps://hedef.example/a.js\th1\t1\thttps://hedef.example/a.js\nhedef.example\thttps://hedef.example/b.js\th2\t0\thttps://hedef.example/b.js\nhedef.example\tx\th3\t0\tx\n' > "$J/groups.tsv"
    printf 'api\t/api/ortak\napi\twss://hedef.example/ws\nsecret\t[orta][atama] %s\ncloud\t[hassas:db] https://b.s3.amazonaws.com/d.sql\nsens\tarsiv\tbackup.zip\n' "$SECV" > "$J/res/h1.tsv"
    printf 'api\t/api/ortak\n' > "$J/res/h2.tsv"
    printf 'api\t/api/haritadan\n' > "$J/res/h3.tsv"
    printf 'map\thttps://hedef.example/a.js.map\thttps://hedef.example/a.js\tyorum\t1\t1\t0\th1\nsrc\tsrc/x.ts\tc\n' > "$J/mapinfo/m.1"
    json_report "$J/out.json" ) 
  if command -v jq >/dev/null 2>&1; then
    jq empty "$J/out.json" 2>"$J/jq.err"; ok "[$tag] Bolum 7: json_report ciktisi gecerli JSON (jq empty)" $? "$(cat "$J/jq.err"; head -c 600 "$J/out.json")"
    printf '%s' "$SECV" > "$J/exp.secret"
    jq -j '.findings[] | select(.type == "secret") | .value' "$J/out.json" > "$J/got.secret" 2>/dev/null
    cmp -s "$J/exp.secret" "$J/got.secret"; ok "[$tag] Bolum 7: kacis: \" \\ tab Turkce ve 0x01 birebir geri gelir" $? "$(od -c "$J/got.secret" | head -n 3)"
    printf '%s' "$MSRC" > "$J/exp.ms"
    jq -j '.findings[] | select(.value == "/api/haritadan") | .sources[0].map_source' "$J/out.json" > "$J/got.ms" 2>/dev/null
    cmp -s "$J/exp.ms" "$J/got.ms"; ok "[$tag] Bolum 7: map_source (Turkce, tirnak, ters bolu) + via map" "$([ $? = 0 ] && [ "$(jq -r '.findings[] | select(.value == "/api/haritadan") | .sources[0] | .via + " " + .url' "$J/out.json")" = 'map https://hedef.example/a.js.map' ] && echo 0 || echo 1)" "$(cat "$J/got.ms")"
    got=$(jq -r '[.findings[] | select(.value == "/api/ortak")] | length, (.[0].sources | map(.url + "|" + .via) | join(" "))' "$J/out.json" | tr '\n' ' ')
    ok "[$tag] Bolum 7: ayni bulgu 2 JS'ten -> tek finding, 3 kaynak (url varyanti dahil)" "$([ "$got" = '1 https://hedef.example/a.js|katana https://hedef.example/a.js?v=2|katana https://hedef.example/b.js|passive ' ] && echo 0 || echo 1)" "$got"
    got=$(jq -r '[.findings[] | .type + ":" + .category + ":" + .level] | sort | join(" ")' "$J/out.json")
    ok "[$tag] Bolum 7: type / category / level eslemesi" "$([ "$got" = 'cloud:db:info endpoint:relative:info endpoint:relative:info secret:atama:medium sensitive_file:arsiv:info source_map:yorum:medium websocket:ws:info' ] && echo 0 || echo 1)" "$got"
    got=$(jq -r '[.tool, .started, .args, (.targets | join(",")), (.summary | [.crawled, .endpoints, .websockets, .secrets.medium, .cloud, .sensitive_files, .source_maps, .duration_s] | map(tostring) | join(","))] | join(" ")' "$J/out.json")
    ok "[$tag] Bolum 7: ust alanlar + ozet" "$([ "$got" = 'bulur 2026-01-01T00:00:00+03:00 in.txt -o "x".txt 127.0.0.1,hedef.example 3,3,1,1,1,1,1,5' ] && echo 0 || echo 1)" "$got"
    got=$(jq -c '.findings[] | select(.type == "sensitive_file") | .verify' "$J/out.json")
    ok "[$tag] Bolum 7: VERIFY=0 -> sensitive_file verify.status referans" "$([ "$got" = '{"status":"referans"}' ] && echo 0 || echo 1)" "$got"
  else
    skip "[$tag] Bolum 7: json_report jq testleri" "jq yok"
  fi
  if command -v python3 >/dev/null 2>&1; then
    python3 -I -c 'import json,sys; json.load(open(sys.argv[1],"rb"))' "$J/out.json" 2>"$J/py.err"
    ok "[$tag] Bolum 7: json_report ciktisi python3 json.load ile de gecerli" $? "$(cat "$J/py.err")"
  else
    skip "[$tag] Bolum 7: python3 json.load" "python3 yok"
  fi

  printf '%s %s %s\n' "$NP" "$NF" "$NS" > "$W/counts"
  )
  # alt kabugun sayaclarini ana kabuga aktar
  if [ -s "$W/counts" ]; then read -r NP NF NS < "$W/counts"; else fail "[$tag] birim test alt kabugu sayac yazamadi"; fi
}

section "birim (awk: sistem $(command -v awk))"
unit_tests awk
for alt in mawk gawk; do
  section "birim (awk: $alt)"
  if command -v "$alt" >/dev/null 2>&1; then
    mkdir -p "$TMPROOT/awk.$alt"; ln -sf "$(command -v "$alt")" "$TMPROOT/awk.$alt/awk"
    PATH="$TMPROOT/awk.$alt:$PATH" unit_tests "$alt"
  else
    skip "birim testler ($alt)" "$alt kurulu degil"
  fi
done

# ======================================================================
section "uctan uca (127.0.0.1 + sahte katana/gau/httpx)"
E2E_OK=1
command -v python3 >/dev/null 2>&1 || { E2E_OK=0; skip "uctan uca testler" "python3 yok"; }
command -v curl    >/dev/null 2>&1 || { E2E_OK=0; skip "uctan uca testler" "curl yok"; }
command -v perl    >/dev/null 2>&1 || { E2E_OK=0; skip "uctan uca testler" "perl yok (zaman asimi icin)"; }

# start_server <rotalar> [--fallback] -> PORT, REQLOG
start_server() {
  local pf=$TMPROOT/port.$$.$RANDOM
  REQLOG=$TMPROOT/requests.log; : > "$REQLOG"
  python3 -I "$T_DIR/server.py" "$1" "$FIX/site" "$pf" "$REQLOG" ${2:+"$2"} 2>"$TMPROOT/server.err" &
  SRV_PID=$!
  for _ in $(seq 1 50); do [ -s "$pf" ] && break; sleep 0.1; done
  PORT=$(cat "$pf" 2>/dev/null || true)
  [ -n "$PORT" ]
}
stop_server() { if [ -n "$SRV_PID" ]; then kill "$SRV_PID" 2>/dev/null; wait "$SRV_PID" 2>/dev/null; SRV_PID=""; fi; }

# run_bulur <ad> <katana_listesi> <gau_listesi|""> [AD=deger ...] [-- bulur argumanlari]
# sonuc: $E/<ad>.txt, $E/<ad>.log, $E/<ad>.term ; girdi dosyasi: "127.0.0.1"
# zaman asimi 120 sn (perl alarm); stdin /dev/null; BEAUTIFY=0 DL_JOBS=4 varsayilan
run_bulur() {
  local name=$1 kl=$2 gl=$3 envs=()
  shift 3
  while [ $# -gt 0 ] && [ "$1" != -- ]; do envs+=("$1"); shift; done
  [ $# -eq 0 ] || shift
  E=$TMPROOT/e2e; mkdir -p "$E"
  printf '127.0.0.1\n' > "$E/in.txt"
  ( cd "$E" && env PATH="$T_DIR/fakebin:${RUN_PATH:-$PATH}" BULUR_TEST_PORT="$PORT" BULUR_TEST_KATANA_URLS="$kl" \
      BULUR_TEST_GAU_URLS="$gl" BEAUTIFY=0 DL_JOBS=4 ${envs[@]+"${envs[@]}"} \
      perl -e 'alarm shift @ARGV; exec @ARGV or die "exec: $!"' 120 \
      /bin/bash "$BULUR" in.txt -o "$E/$name.txt" -l -q ${1+"$@"} < /dev/null > "$E/$name.term" 2>&1 )
}
# path_farm <klasor> <dislanan_ad_regex>: PATH'teki tum calistirilabilirlerin symlink'leri, dislananlar haric
# (jq / python3 yokken davranisi test etmek icin; /usr/bin'i PATH'ten cikarmak mumkun degil)
path_farm() {
  local d f n
  mkdir -p "$1"
  local IFS=:
  for d in $PATH; do
    [ -d "$d" ] || continue
    case $d in "$T_DIR"/*) continue ;; esac
    for f in "$d"/*; do
      n=${f##*/}
      [ -x "$f" ] && [ ! -d "$f" ] || continue
      if printf '%s\n' "$n" | grep -Eq "$2"; then continue; fi
      [ -e "$1/$n" ] || ln -s "$f" "$1/$n"
    done
  done
}
has()   { grep -qF -- "$2" "$1"; }                    # dosya sabit metin iceriyor mu
lacks() { if grep -qF -- "$2" "$1"; then return 1; fi; return 0; }
# json_vs_text <ad>: metin (rapor dosyasi + log ozet/adim satirlari) ve JSON summary sayilarini TEK TEK karsilastir
json_vs_text() {
  local n=$1 R=$E/$1.txt L=$E/$1.log J=$E/$1.json sl k tv jv i
  if ! command -v jq >/dev/null 2>&1; then skip "Bolum 7 [$n]: metin == JSON ozet sayilari" "jq yok"; return 0; fi
  sl=$(grep '\[+\] Bitti' "$L" | tail -n 1)
  # metin: log satirlari
  set -- \
    crawled       "$(sed -n 's/.*-> \([0-9]*\) URL gezildi.*/\1/p' "$L" | head -n 1)" \
    js_found      "$(( $(sed -n 's/.*URL gezildi, \([0-9]*\) JS URL alindi.*/\1/p' "$L" | head -n 1) + $(sed -n 's/.*-> pasif: .*, \([0-9]*\) indirilecek.*/\1/p' "$L" | head -n 1 | grep . || echo 0) ))" \
    js_downloaded "$(sed -n 's/.*-> \([0-9]*\) indirildi (.*/\1/p' "$L" | head -n 1)" \
    js_unique     "$(sed -n 's/.*indirildi (\([0-9]*\) benzersiz icerik).*/\1/p' "$L" | head -n 1)" \
    errors        "$(sed -n 's/.*benzersiz icerik), \([0-9]*\) hata.*/\1/p' "$L" | head -n 1)" \
    skipped       "$(sed -n 's/.* hata, \([0-9]*\) atlandi (.*/\1/p' "$L" | head -n 1)" \
    endpoints     "$(printf '%s' "$sl" | sed -n 's/.* \([0-9]*\) api yolu.*/\1/p')" \
    websockets    "$(printf '%s' "$sl" | sed -n 's/.*api yolu (\([0-9]*\) websocket).*/\1/p' | grep . || echo 0)" \
    high          "$(printf '%s' "$sl" | sed -n 's/.*(yuksek:\([0-9]*\) .*/\1/p')" \
    medium        "$(printf '%s' "$sl" | sed -n 's/.* orta:\([0-9]*\) .*/\1/p')" \
    suspicious    "$(printf '%s' "$sl" | sed -n 's/.* supheli:\([0-9]*\)).*/\1/p')" \
    cloud         "$(printf '%s' "$sl" | sed -n 's/.* \([0-9]*\) bulut URL.*/\1/p')" \
    sensitive_files "$(printf '%s' "$sl" | sed -n 's/.* \([0-9]*\) hassas dosya referansi.*/\1/p')" \
    source_maps   "$(printf '%s' "$sl" | sed -n 's/.* \([0-9]*\) source map (.*/\1/p')" \
    duration_s    "$(printf '%s' "$sl" | sed -n 's/.*(toplam \([0-9]*\)s).*/\1/p')"
  while [ $# -ge 2 ]; do
    k=$1; tv=$2; shift 2
    case $k in high|medium|suspicious) jv=$(jq -r ".summary.secrets.$k" "$J") ;; *) jv=$(jq -r ".summary.$k" "$J") ;; esac
    ok "Bolum 7 [$n]: ozet $k: metin $tv == JSON $jv" "$([ -n "$tv" ] && [ "$tv" = "$jv" ] && echo 0 || echo 1)"
  done
  # rapor dosyasindaki satir sayilari == JSON ozet
  i=$(awk '/^## 1\)/{s=1;next} /^## 2\)/{s=0} s && /^  \[/' "$R" | wc -l | tr -d ' ')
  ok "Bolum 7 [$n]: rapor bolum 1 satiri ($i) == secrets toplami" "$([ "$i" = "$(jq '.summary.secrets | .high + .medium + .suspicious' "$J")" ] && echo 0 || echo 1)"
  i=$(awk '/^## 2\)/{s=1;next} /^## 3\)/{s=0} s && /^  /' "$R" | wc -l | tr -d ' ')
  ok "Bolum 7 [$n]: rapor bolum 2 satiri ($i) == endpoints" "$([ "$i" = "$(jq '.summary.endpoints' "$J")" ] && echo 0 || echo 1)"
  i=$(awk '/^## 2\)/{s=1;next} /^## 3\)/{s=0} s && /^  \[ws\] /' "$R" | wc -l | tr -d ' ')
  ok "Bolum 7 [$n]: rapor [ws] satiri ($i) == websockets" "$([ "$i" = "$(jq '.summary.websockets' "$J")" ] && echo 0 || echo 1)"
  i=$(awk '/^## 3\)/{s=1;next} /^## 4\)/{s=0} s && /^  / && !/^  \(bulunamadi\)/' "$R" | wc -l | tr -d ' ')
  ok "Bolum 7 [$n]: rapor bolum 3 satiri ($i) == cloud" "$([ "$i" = "$(jq '.summary.cloud' "$J")" ] && echo 0 || echo 1)"
  i=$(awk '/^## 4\)/{s=1;next} /^## 5\)/{s=0} s && /^  / && !/^  \(bulunamadi\)/' "$R" | wc -l | tr -d ' ')
  ok "Bolum 7 [$n]: rapor bolum 4 satiri ($i) == sensitive_files == sensitive_file finding" "$([ "$i" = "$(jq '.summary.sensitive_files' "$J")" ] && [ "$i" = "$(jq '[.findings[] | select(.type == "sensitive_file")] | length' "$J")" ] && echo 0 || echo 1)"
  i=$(awk '/^## 5\)/{s=1;next} s && /^  \[map\] /' "$R" | wc -l | tr -d ' ')
  ok "Bolum 7 [$n]: rapor [map] satiri ($i) == source_maps == source_map finding" "$([ "$i" = "$(jq '.summary.source_maps' "$J")" ] && [ "$i" = "$(jq '[.findings[] | select(.type == "source_map")] | length' "$J")" ] && echo 0 || echo 1)"
}
# rapordaki endpoint bolumu (## 2 .. ## 3)
eps() { awk '/^## 2\)/{s=1;next} /^## 3\)/{s=0} s' "$1"; }

if [ "$E2E_OK" = 1 ]; then
  if [ "$(PATH="$T_DIR/fakebin:$PATH" command -v katana)" != "$T_DIR/fakebin/katana" ]; then
    fail "sahte katana PATH'te once gelmiyor -> uctan uca testler calistirilmadi"; E2E_OK=0
  fi
fi
if [ "$E2E_OK" = 1 ] && start_server "$FIX/routes.tsv" --fallback; then
  pass "yerel sunucu 127.0.0.1:$PORT (SPA fallback acik)"
  R=$TMPROOT/e2e/base.txt
  run_bulur base "$FIX/katana_base.txt" "$FIX/gau_base.txt" KEEP_JS=1 -- -w; rc=$?
  ok "bulur calisti (cikis 0, 120 sn icinde)" "$rc" "$(tail -n 5 "$TMPROOT/e2e/base.term" 2>/dev/null)"
  if [ -s "$R" ]; then
    EP=$TMPROOT/e2e/base.eps; eps "$R" > "$EP"
    ok "Bolum 1: /tr/api/haberler raporda"      "$(has "$EP" '  /tr/api/haberler'; echo $?)"
    ok "Bolum 1: /tr/hizmetler/basvuru raporda" "$(has "$EP" '  /tr/hizmetler/basvuru'; echo $?)"
    ok "Bolum 1: /tr/kurumsal/iletisim raporda" "$(has "$EP" '  /tr/kurumsal/iletisim'; echo $?)"
    ok "Bolum 1: w3.org/TR/html5 raporda YOK"   "$(lacks "$R" 'w3.org/TR'; echo $?)"
    ok "scope: http://127.0.0.1:9999/api/abs/list (IP, farkli port) kalir" "$(has "$EP" 'http://127.0.0.1:9999/api/abs/list'; echo $?)"
    ok "scope: baska-site.invalid raporda YOK"  "$(lacks "$R" 'baska-site.invalid'; echo $?)"
    ok "bulut: s3 bucket bolum 3'te" "$(awk '/^## 3\)/{s=1} s' "$R" | grep -qF 'demo-bucket.s3.eu-west-1.amazonaws.com'; echo $?)"
    ok "secret: [orta] clientSecret"   "$(grep -q '^  \[orta\]\[atama\] clientSecret' "$R"; echo $?)"
    ok "secret: [supheli] password"    "$(grep -q '^  \[supheli\]\[atama\] password: "Deneme54"' "$R"; echo $?)"
    ok "secret: [yuksek][aws-key]"     "$(grep -q '^  \[yuksek\]\[aws-key\] AKIAIOSFODNN7EXAMPLE' "$R"; echo $?)"
    r=0; for v in logo.png Europe/Istanbul ./locale/tr hh/mm/ss YOUR_API_KEY '${t}' 'key: "Enter"' 550e8400; do
      grep -qF -- "$v" "$R" && { r=1; echo "  sizan: $v"; }
    done > "$TMPROOT/neg.out"
    ok "negatifler raporda yok (logo.png, Europe/Istanbul, ./locale/tr, hh/mm/ss, YOUR_API_KEY, \${t}, Enter, UUID)" "$r" "$(cat "$TMPROOT/neg.out")"
    n=$(grep -cE '^\[http://127.0.0.1:'"$PORT"'/js/app(-copy)?\.js(\?v=2)?\]' "$R")
    ok "tekillestirme: app.js / app.js?v=2 / app-copy.js tek blok" "$([ "$n" = 1 ] && echo 0 || echo 1)" "blok sayisi: $n"
    ok "tekillestirme: (+2 URL ...) notu" "$(has "$R" '(+2 URL: ayni icerik / varyant'; echo $?)"
    ok "other.js ayri blok" "$(has "$R" "[http://127.0.0.1:$PORT/js/other.js]"; echo $?)"
    ok "vendor (jquery.min.js) hic istenmedi" "$(lacks "$REQLOG" '/js/jquery.min.js'; echo $?)"
    ok "Bolum 2: [ws] wss://127.0.0.1/socket"   "$(has "$EP" '  [ws] wss://127.0.0.1/socket'; echo $?)"
    ok "Bolum 2: [ws] ws://127.0.0.1:8080/live" "$(has "$EP" '  [ws] ws://127.0.0.1:8080/live'; echo $?)"
    ok "Bolum 2: [ws] wss://\${location.host}/ws (template host)" "$(has "$EP" '  [ws] wss://${location.host}/ws'; echo $?)"
    ok "Bolum 2: wss://baska-site.invalid/x raporda YOK" "$(lacks "$R" 'wss://baska-site.invalid'; echo $?)"
    ok "Bolum 2: scope disi ws log'da ([scope] disarida)" "$(has "$TMPROOT/e2e/base.log" '[scope] disarida  wss://baska-site.invalid/x  <= '; echo $?)"
    ok "Bolum 2: ozet satirinda websocket sayisi" "$(grep -q 'api yolu (4 websocket)' "$TMPROOT/e2e/base.log"; echo $?)" "$(tail -n 1 "$TMPROOT/e2e/base.log")"
    ok "log dosyasi yazildi (-l)" "$([ -s "$TMPROOT/e2e/base.log" ] && echo 0 || echo 1)"
    L=$TMPROOT/e2e/base.log; U="http://127.0.0.1:$PORT"
    # --- Bolum 4: kucuk JS ---
    ok "Bolum 4: 59B env.js indirildi"                 "$(grep -q "\[dl\] OK    59B  application/javascript  $U/js/env.js\$" "$L"; echo $?)" "$(grep 'env.js' "$L")"
    ok "Bolum 4: env.js apiKey secret olarak raporda"  "$(grep -q "^  \[orta\]\[atama\] apiKey: \"Zk3k9Lm2Pq8Rt5Vw1Xy4aaQ\" *<= $U/js/env.js\$" "$R"; echo $?)"
    ok "Bolum 4: 0B dosya atlandi (cok kucuk)"         "$(has "$L" "ATLA  cok kucuk (0B)          $U/js/empty.js"; echo $?)"
    ok "Bolum 4: \\n\\n dosyasi atlandi (cok kucuk)" "$(has "$L" "ATLA  cok kucuk (2B)          $U/js/nl.js"; echo $?)"
    ok "Bolum 4: sadece yorum/;/{} dosyasi atlandi (bos icerik)" "$(has "$L" "ATLA  bos icerik (59B)         $U/js/comment.js"; echo $?)"
    ok "Bolum 4: yorumdaki deger raporda yok"          "$(lacks "$R" '/api/yok'; echo $?)"
    # --- Bolum 3a: .mjs / .cjs ---
    ok "Bolum 3a: katana .mjs alindi + tarandi"        "$(has "$EP" '  /api/mjs/endpoint'; echo $?)"
    ok "Bolum 3a: katana .cjs?v= alindi + tarandi"     "$(has "$EP" '  /api/cjs/endpoint'; echo $?)"
    ok "Bolum 3a: pasif .mjs alindi + tarandi"         "$(has "$EP" '  /api/passive/mjs'; echo $?)"
    ok "Bolum 3a: pasif .cjs?v= alindi + tarandi"      "$(has "$EP" '  /api/passive/cjs'; echo $?)"
    ok "Bolum 3a: pasif .js#frag alindi"               "$(has "$EP" '  /api/passive/eski'; echo $?)"
    ok "Bolum 3a: .mjsx / .css URL'leri JS sayilmadi"  "$(if grep -q 'mjs.mjsx\|site.css' "$REQLOG"; then echo 1; else echo 0; fi)"
    ok "Bolum 3a: pasif app.js?v=eski katana ile tekillesti (istenmedi)" "$(lacks "$REQLOG" 'app.js?v=eski'; echo $?)"
    # --- Bolum 3b: Content-Type siniflandirma ---
    ok "Bolum 3b: 200 + SPA HTML fallback atlandi"     "$(grep -q "ATLA  HTML dondu (soft-404 / SPA fallback)  text/html  $U/js/spa-yok.js" "$L"; echo $?)"
    ok "Bolum 3b: text/plain + <!DOCTYPE atlandi"      "$(grep -q "ATLA  HTML dondu (soft-404 / SPA fallback)  text/plain  $U/js/plainhtml.js" "$L"; echo $?)"
    ok "Bolum 3b: application/javascript + '<' ile baslayan dosya kabul" "$(has "$EP" '  /api/jsx/kept'; echo $?)"
    ok "Bolum 3b: application/javascript + <!DOCTYPE metni kabul (icerige bakilmaz)" "$(has "$EP" '  /api/doctype/js-kabul'; echo $?)"
    ok "Bolum 3b: text/plain JS kabul"                 "$(has "$EP" '  /api/plain/kept'; echo $?)"
    ok "Bolum 3b: Content-Type yok + JS icerik kabul"  "$(has "$EP" '  /api/nocontenttype/kabul'; echo $?)"
    ok "Bolum 3b: application/json kabul + log'da json notu" "$(grep -q "\[dl\] OK    [0-9]*B  application/json  $U/js/config.js  (json)" "$L"; echo $?)"
    ok "Bolum 3b: json icindeki endpoint + secret analiz edildi" "$(has "$EP" '  /api/json/conf' && grep -q "apiKey: \"Qw7Er9Ty2Ui4Op6As8Df\" *<= $U/js/config.js" "$R"; echo $?)"
    ok "Bolum 3b: text/css -> JS degil"                "$(has "$L" "ATLA  JS degil (text/css)   $U/js/style.js"; echo $?)"
    ok "Bolum 3b: image/png -> JS degil"               "$(has "$L" "ATLA  JS degil (image/png)   $U/js/pic.js"; echo $?)"
    ok "Bolum 3b: application/xml + '<' -> JS degil"   "$(has "$L" "ATLA  JS degil (application/xml)   $U/js/xml.js"; echo $?)"
    ok "Bolum 3b: log satirinda Content-Type"          "$(grep -qE "\[dl\] OK    855B  application/javascript  (\(ayni icerik zaten var\) )?$U/js/app\.js\$" "$L"; echo $?)"
    ok "Bolum 3b: 404 -> HATA"                         "$(has "$L" "HATA  HTTP 404                    $U/js/missing.js"; echo $?)"
    # --- Bolum 3b: yonlendirme ---
    ok "Bolum 3b: scope ici yonlendirme izlendi"       "$(has "$L" "$U/js/redir-in.js  (yonlendi -> $U/js/redir-target.js)"; echo $?)"
    ok "Bolum 3b: yonlendirme hedefinin icerigi raporda (kaynak: ilk URL)" "$(grep -A3 "^\[$U/js/redir-in.js\]" "$R" | grep -q '/api/redirect/followed'; echo $?)"
    ok "Bolum 3b: localhost'a (scope disi) yonlendirme atlandi + nedeni log'da" "$(has "$L" "ATLA  scope disina yonlendi -> http://localhost:$PORT/js/lh.js   $U/js/redir-out.js"; echo $?)"
    ok "Bolum 3b: scope disi yonlendirme hedefine istek ATILMADI" "$(lacks "$REQLOG" '/js/lh.js'; echo $?)"
    ok "Bolum 3b: .invalid hosta yonlendirme atlandi"  "$(has "$L" "ATLA  scope disina yonlendi -> http://baska-site.invalid/x.js"; echo $?)"
    ok "Bolum 3b: yonlendirme dongusu -> HATA (>5)"     "$(has "$L" "HATA  cok fazla yonlendirme (>5)     $U/js/redir-loop.js"; echo $?)"
    n=$(grep -c '^GET /js/redir-loop.js' "$REQLOG")
    ok "Bolum 3b: dongude en fazla 6 istek"            "$([ "$n" -le 6 ] && echo 0 || echo 1)" "istek: $n"
    # --- Bolum 5a/5b: hassas dosya referanslari ---
    SN=$TMPROOT/e2e/base.sens; awk '/^## 4\)/{s=1;next} /^## 5\)/{s=0} s' "$R" > "$SN"
    sens_in() { awk -v g="[$1]" -v v="$2" '/^\[/{c=$0; next} c==g && $1==v {f=1} END{exit !f}' "$SN"; }
    r=0; out=""
    for gv in arsiv:backup.zip env:.env arsiv:dump.tar.gz config:settings.ini db:/backup/db_2024.sql \
              config:config/prod.yml anahtar:/keys/server.pem yedek:/old/index.php.bak log:/logs/error.log \
              meta:/composer.lock dokuman:/uploads/rapor-2024.pdf repo:/.git/config repo:/deploy/docker-compose.yml \
              config:/conf/app.toml; do
      sens_in "${gv%%:*}" "${gv#*:}" || { r=1; out="$out$gv yok; "; }
    done
    ok "Bolum 5: kabul listesi dogru grupta hassas bolumunde (backup.zip .env dump.tar.gz settings.ini db_2024.sql prod.yml server.pem index.php.bak ...)" "$r" "$out"
    r=0; out=""
    for v in backup.zip .env dump.tar.gz settings.ini /backup/db_2024.sql config/prod.yml /keys/server.pem /old/index.php.bak /logs/error.log; do
      if grep -qxF "  $v" "$EP"; then r=1; out="$out$v; "; fi
    done
    ok "Bolum 5: hassas degerler endpoint listesinde YOK" "$r" "$out"
    r=0; out=""
    for v in /static/logo.png /css/app.css ./package.json .zip console.log menu.save event.key; do
      if grep -qF -- "  $v " "$SN"; then r=1; out="$out$v; "; fi
    done
    ok "Bolum 5: logo.png / app.css / ./package.json / .zip / console.log ... hassas bolumunde YOK" "$r" "$out"
    ok "Bolum 5b: bolum basligi" "$(has "$R" '## 4) HASSAS DOSYA REFERANSLARI  (JS icinde gecen; dosyanin varligi DOGRULANMADI)'; echo $?)"
    ok "Bolum 5b: grup basliklari sirali (env db arsiv yedek anahtar log repo config meta dokuman)" "$(grep '^\[' "$SN" | tr -d '[]\n' | grep -qx 'envdbarsivyedekanahtarlogrepoconfigmetadokuman'; echo $?)" "$(grep '^\[' "$SN" | tr '\n' ' ')"
    ok "Bolum 5b: ayni deger 2 JS'te -> tek satir [2 dosya]" "$([ "$(grep -c '^  backup.zip ' "$SN")" = 1 ] && grep -q "^  backup.zip  *<= $U/js/sens.js  \[2 dosya\]\$" "$SN"; echo $?)" "$(grep 'backup.zip' "$SN")"
    ok "Bolum 5b: satir formati '  <deger>  <= <js_url>'" "$(grep -q "^  /keys/server.pem  *<= $U/js/sens.js\$" "$SN"; echo $?)"
    ok "Bolum 5a: bulut hostundaki hassas dosya -> bolum 3 [hassas:db]" "$(awk '/^## 3\)/{s=1} /^## 4\)/{s=0} s' "$R" | grep -q '^  \[hassas:db\] https://demo-bucket.s3.eu-west-1.amazonaws.com/yedek/dump.sql '; echo $?)"
    ok "Bolum 5a: bulut hassas degeri bolum 3'te iki kez yok" "$([ "$(grep -c 'yedek/dump.sql' "$R")" = 1 ] && echo 0 || echo 1)"
    ok "Bolum 5a: scope disi hassas deger raporda YOK, log'da" "$(lacks "$R" 'baska-site.invalid/gizli' && has "$L" '[scope] disarida  https://baska-site.invalid/gizli/backup.zip'; echo $?)"
    ok "Bolum 5b: ozet satirinda hassas sayisi" "$(grep -q ", $(grep -c '^  ' "$SN") hassas dosya referansi," "$L"; echo $?)" "$(tail -n 1 "$L")"
    ok "Bolum 5: hassas referanslara istek ATILMADI" "$(if grep -qE 'backup\.zip|db_2024|server\.pem|index\.php\.bak|prod\.yml|settings\.ini|/\.env|composer\.lock' "$REQLOG"; then echo 1; else echo 0; fi)"
    ok "Bolum 5: [ara] log satirinda hassas sayisi" "$(grep -q "\[ara\] api:[0-9]* secret:.* hassas:[1-9][0-9]*   $U/js/sens.js" "$L"; echo $?)"
    # --- Bolum 6: source map ---
    SM=$TMPROOT/e2e/base.smap; awk '/^## 5\)/{s=1;next} s' "$R" > "$SM"
    ok "Bolum 6a: //# sourceMappingURL yorumu -> map bulundu" "$(has "$L" "[map] bulundu (yorum)  $U/js/app-map.js.map   $U/js/app-map.js"; echo $?)"
    ok "Bolum 6a: SourceMap yanit basligi -> map bulundu" "$(has "$L" "[map] bulundu (baslik)  $U/maps/hdr.map   $U/js/hdr.js"; echo $?)"
    ok "Bolum 6a: gomulu base64 data: map cozuldu (istek yok)" "$(has "$L" "[map] bulundu (gomulu)" && lacks "$REQLOG" 'sourcemap'; echo $?)"
    ok "Bolum 6a: string icindeki \"//# sourceMappingURL=\" referans sayilmadi" "$(lacks "$L" "$U/js/strmap.js.map"; echo $?)"
    ok "Bolum 6a: MAP_GUESS=0 -> <js>.map tahmini istenmedi" "$(lacks "$REQLOG" 'guess.js.map'; echo $?)"
    ok "Bolum 6b: map indirildi (sourcesContent icindeki endpoint raporda)" "$(has "$EP" '  /api/v2/internal/users'; echo $?)"
    ok "Bolum 6c: map kaynagi bulgusu kaynak olarak 'app-map.js.map -> src/api/client.ts'" "$(has "$R" "[$U/js/app-map.js.map -> src/api/client.ts]"; echo $?)"
    ok "Bolum 6c: map icindeki apiKey secret, kaynak map + yol" "$(grep -q "^  \[orta\]\[atama\] apiKey: \"Pq8Rt5Vw1Xy4aaQZk3k9Lm2\" *<= $U/js/app-map.js.map -> src/api/client.ts\$" "$R"; echo $?)"
    ok "Bolum 6c: map icindeki hassas dosya referansi bolum 4'te" "$(grep -q "^  /backup/map_dump.sql  *<= $U/js/app-map.js.map -> src/api/client.ts" "$SN"; echo $?)"
    ok "Bolum 6c: gomulu map kaynagi analiz edildi" "$(has "$R" "[$U/js/inline.js#sourcemap -> src/inline.ts]" && has "$EP" '  /api/inline/endpoint'; echo $?)"
    ok "Bolum 6c: baslik map kaynagi analiz edildi" "$(has "$EP" '  /api/header/map'; echo $?)"
    ok "Bolum 6c: MAP_SKIP_VENDOR=1 -> node_modules / webpack/bootstrap kaynaklari taranmadi" "$(lacks "$R" '/api/vendor/olmamali' && lacks "$R" '/api/bootstrap/olmamali'; echo $?)"
    ok "Bolum 6b: 200 + HTML donen map -> gecersiz map" "$(has "$L" "[map] ATLA  gecersiz map (JSON degil / version+mappings yok)   $U/js/yok.js.map"; echo $?)"
    ok "Bolum 6b: scope disi map URL'si atlandi (log'da neden)" "$(has "$L" '[map] ATLA  scope disi map URL (istek atilmadi)  http://localhost:9/maps/out.map'; echo $?)"
    ok "Bolum 6d: bolum basligi + [map] satiri" "$(has "$SM" "  [map] $U/js/app-map.js.map  <= $U/js/app-map.js"; echo $?)"
    ok "Bolum 6d: kaynak sayilari (4 dosya, 1 icerikli, 2 vendor)" "$(has "$SM" '    kaynak: 4 dosya (1 tanesi icerikli, 2 vendor atlandi)'; echo $?)"
    ok "Bolum 6d: kaynak yollari listelendi (vendor haric; iceriksiz isaretli)" "$(has "$SM" '    src/api/client.ts' && has "$SM" '    src/no-content.ts  (icerik yok)' && lacks "$SM" 'node_modules'; echo $?)"
    ok "Bolum 6d: vendor kaynak yollari log'da" "$(has "$L" '[map] kaynak  node_modules/lib/index.js  (vendor)'; echo $?)"
    ok "Bolum 6d: gomulu map satiri" "$(has "$SM" "  [map] (gomulu data: URI)  <= $U/js/inline.js"; echo $?)"
    ok "Bolum 6d: ozet satirinda source map sayisi" "$(grep -q ', 4 source map (7 kaynak dosya) ->' "$L"; echo $?)" "$(tail -n 1 "$L")"
    ok "Bolum 6: adim satirlari x/4 (1/4 2/4 2b/4 3/4)" "$(grep -q '\[\*\] 1/4 ' "$L" && grep -q '\[\*\] 2/4 ' "$L" && grep -q '\[\*\] 2b/4 source map: 6 referans, 5 islenecek, 1 scope disi (jq)' "$L" && grep -q '\[\*\] 3/4 ' "$L"; echo $?)" "$(grep '\[\*\]' "$L")"
    ok "Bolum 6c: KEEP_JS=1 -> map dosyalari <ad>_js/maps/" "$([ "$(find "$TMPROOT/e2e/base_js/maps" -name '*.map' 2>/dev/null | wc -l | tr -d ' ')" = 4 ] && echo 0 || echo 1)"
    # --- Bolum 7: JSON rapor ---
    JS=$TMPROOT/e2e/base.json
    ok "Bolum 7: <ad>.json varsayilan olarak yazildi" "$([ -s "$JS" ] && echo 0 || echo 1)"
    if command -v jq >/dev/null 2>&1; then
      jq . "$JS" > /dev/null 2>"$TMPROOT/jq.err"; ok "Bolum 7: jq . <ad>.json hatasiz" $? "$(cat "$TMPROOT/jq.err")"
      ok "Bolum 7: log'da json satiri + jq uyarisi yok" "$(has "$L" "| json: $JS" && lacks "$L" 'JSON rapor jq ile dogrulanamadi'; echo $?)"
      got=$(jq -r '[.tool, (.targets | join(",")), (.started | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}[+-][0-9]{2}:[0-9]{2}$")), (.finished | test("^[0-9]{4}-.*[+-][0-9]{2}:[0-9]{2}$")), .args] | map(tostring) | join(" ")' "$JS")
      ok "Bolum 7: tool / targets / started+finished ISO-8601 ofsetli / args" "$([ "$got" = "bulur 127.0.0.1 true true in.txt -o $TMPROOT/e2e/base.txt -l -q -w" ] && echo 0 || echo 1)" "$got"
      got=$(jq -r '[.findings[] | .type] | unique | join(" ")' "$JS")
      ok "Bolum 7: tum bulgu turleri var" "$([ "$got" = 'cloud endpoint secret sensitive_file source_map websocket' ] && echo 0 || echo 1)" "$got"
      got=$(jq -r '[.findings[] | select(.level | test("^(high|medium|suspicious|info)$") | not)] | length' "$JS")
      ok "Bolum 7: level sadece high|medium|suspicious|info" "$([ "$got" = 0 ] && echo 0 || echo 1)" "$got"
      got=$(jq -r '[.findings[].sources[] | select(.via | test("^(katana|passive|chunk|map)$") | not)] | length' "$JS")
      ok "Bolum 7: sources[].via sadece katana|passive|chunk|map" "$([ "$got" = 0 ] && echo 0 || echo 1)" "$got"
      got=$(jq -r '.findings[] | select(.type == "endpoint" and .value == "/tr/api/haberler") | .sources | map(.url) | sort | join(" ")' "$JS")
      ok "Bolum 7: ayni bulgu 3 URL'den (app.js, ?v=2, app-copy.js) -> tek finding, 3 kaynak" "$([ "$got" = "$U/js/app-copy.js $U/js/app.js $U/js/app.js?v=2" ] && echo 0 || echo 1)" "$got"
      got=$(jq -r '.findings[] | select(.type == "secret" and .category == "atama" and (.value | startswith("apiKey: \"Pq8"))) | .sources[0] | .via + " " + .map_source' "$JS")
      ok "Bolum 7: map kaynakli secret: via map + map_source" "$([ "$got" = 'map src/api/client.ts' ] && echo 0 || echo 1)" "$got"
      jq -j '.findings[] | select(.value == "/api/turkce/yol") | .sources[0].map_source' "$JS" > "$TMPROOT/trms" 2>/dev/null
      cmp -s "$TMPROOT/trms" "$FIX/trmap.source"; ok "Bolum 7: Turkce + tirnak + ters bolu iceren map kaynak yolu bozulmadan" $? "$(cat "$TMPROOT/trms")"
      got=$(jq -r '.findings[] | select(.type == "cloud" and .category == "db") | .value' "$JS")
      ok "Bolum 7: bulut hassas -> type cloud, category db" "$([ "$got" = 'https://demo-bucket.s3.eu-west-1.amazonaws.com/yedek/dump.sql' ] && echo 0 || echo 1)" "$got"
      got=$(jq -r '[.findings[] | select(.type == "sensitive_file") | .verify.status] | unique | join(",")' "$JS")
      ok "Bolum 7: VERIFY=0 -> tum sensitive_file verify.status referans" "$([ "$got" = referans ] && echo 0 || echo 1)" "$got"
      got=$(jq -r '.findings[] | select(.type == "source_map" and .category == "gomulu") | .value + " " + .sources[0].via' "$JS")
      ok "Bolum 7: source_map finding (gomulu) + kaynak JS via" "$([ "$got" = "$U/js/inline.js#sourcemap katana" ] && echo 0 || echo 1)" "$got"
    else
      skip "Bolum 7: JSON icerik testleri (base)" "jq yok"
    fi
    json_vs_text base
    # --- Bolum 5c: VERIFY=0 -> hassas referanslara HIC istek yok ---
    ok "Bolum 5c: VERIFY=0 -> hic HEAD istegi yok" "$(if grep -q '^HEAD ' "$REQLOG"; then echo 1; else echo 0; fi)"
    ok "Bolum 5c: VERIFY=0 -> hic Range istegi yok" "$(if grep -q 'range=bytes' "$REQLOG"; then echo 1; else echo 0; fi)"
    # --- Bolum 7 hazirlik: map.tsv kaynak sutunu ---
    M=$TMPROOT/e2e/base_js/map.tsv
    ok "map.tsv (KEEP_JS) 3 sutunlu"                   "$(awk -F'\t' 'NF!=3{b=1} END{exit b+0}' "$M"; echo $?)" "$(head -n 3 "$M" 2>/dev/null)"
    ok "map.tsv: katana kaynagi"                       "$(grep -q "	$U/js/app.js	katana\$" "$M"; echo $?)"
    ok "map.tsv: passive kaynagi"                      "$(grep -q "	$U/js/passive.mjs	passive\$" "$M"; echo $?)"
    ok "map.tsv: map kaynagi '<map_url>::<kaynak_yolu>'" "$(grep -q "	$U/js/app-map.js.map::src/api/client.ts	map\$" "$M"; echo $?)"
    ok "map.tsv: sadece bilinen kaynak turleri"        "$(awk -F'\t' '$3!~/^(katana|passive|chunk|map)$/{b=1} END{exit b+0}' "$M"; echo $?)"
  else
    fail "rapor dosyasi olusmadi -> base senaryosu testleri" "$(tail -n 10 "$TMPROOT/e2e/base.term" 2>/dev/null)"
  fi

  # --- Bolum 3c: MAX_JS_SIZE (Content-Length ile ve Content-Length olmadan) ---
  R=$TMPROOT/e2e/size.txt; L=$TMPROOT/e2e/size.log
  run_bulur size "$FIX/katana_size.txt" "" MAX_JS_SIZE=1000; rc=$?
  ok "Bolum 3c: bulur calisti (MAX_JS_SIZE=1000)" "$rc" "$(tail -n 5 "$TMPROOT/e2e/size.term" 2>/dev/null)"
  ok "Bolum 3c: Content-Length > MAX -> cok buyuk"   "$(has "$L" "ATLA  cok buyuk (>1000B)          $U/js/big.js"; echo $?)"
  ok "Bolum 3c: Content-Length yok, indirme sonrasi > MAX -> cok buyuk" "$(has "$L" "ATLA  cok buyuk (>1000B)          $U/js/bignolen.js"; echo $?)"
  ok "Bolum 3c: buyuk dosyanin icerigi raporda yok"  "$(lacks "$R" '/api/big/olmamali'; echo $?)"
  ok "Bolum 3c: MAX altindaki dosya (855B) islendi"  "$(has "$R" '/tr/api/haberler'; echo $?)"
  # --- Bolum 4: MIN_JS_SIZE ayarlanabilir ---
  run_bulur min "$FIX/katana_size.txt" "" MIN_JS_SIZE=900; rc=$?
  ok "Bolum 4: MIN_JS_SIZE=900 -> 855B app.js cok kucuk" "$(has "$TMPROOT/e2e/min.log" "ATLA  cok kucuk (855B)          $U/js/app.js"; echo $?)"
  # --- Bolum 6a: MAP_GUESS=1 ---
  printf 'http://127.0.0.1:@PORT@/js/guess.js\nhttp://127.0.0.1:@PORT@/js/app-map.js\n' > "$TMPROOT/katana_guess.txt"
  : > "$REQLOG"
  run_bulur guess "$TMPROOT/katana_guess.txt" "" MAP_GUESS=1 JSON=0; rc=$?
  ok "Bolum 7: JSON=0 -> <ad>.json yazilmadi" "$([ ! -e "$TMPROOT/e2e/guess.json" ] && lacks "$TMPROOT/e2e/guess.log" '| json:' && echo 0 || echo 1)"
  ok "Bolum 6a: MAP_GUESS=1 calisti" "$rc"
  ok "Bolum 6a: MAP_GUESS=1 -> <js>.map tahmini bulundu + analiz edildi" "$(has "$TMPROOT/e2e/guess.log" "[map] bulundu (tahmin)  $U/js/guess.js.map" && has "$TMPROOT/e2e/guess.txt" '  /api/guess/map'; echo $?)"
  ok "Bolum 6a: referansi olan JS icin tahmin yapilmadi" "$(lacks "$REQLOG" 'app-map.js.js.map' && lacks "$TMPROOT/e2e/guess.log" 'bulundu (tahmin)  '"$U"'/js/app-map.js.map'; echo $?)"

  # --- Bolum 5c: VERIFY varsayilan (0) -> ayni fixture'da sadece JS'ler istenir, hassas referanslara HIC istek yok ---
  : > "$REQLOG"
  run_bulur voff "$FIX/katana_verify.txt" ""; rc=$?
  got=$(awk '{ print $1, $2 }' "$REQLOG" | sort -u | tr '\n' ';')
  ok "Bolum 5c: VERIFY verilmezse (0) istek logunda sadece 2 JS GET'i var" "$([ "$rc" = 0 ] && [ "$got" = 'GET /js/sens.js;GET /js/verify.js;' ] && echo 0 || echo 1)" "rc=$rc istekler: $got"
  ok "Bolum 5c: VERIFY=0 -> bolum 4 'DOGRULANMADI' basligi, durum etiketi yok" "$(has "$TMPROOT/e2e/voff.txt" '## 4) HASSAS DOSYA REFERANSLARI  (JS icinde gecen; dosyanin varligi DOGRULANMADI)' && lacks "$TMPROOT/e2e/voff.txt" '[dogrulandi' && lacks "$TMPROOT/e2e/voff.txt" '[referans'; echo $?)"
  # --- Bolum 5c: VERIFY=1 ---
  : > "$REQLOG"
  run_bulur verify "$FIX/katana_verify.txt" "" VERIFY=1 VERIFY_RATE=0; rc=$?
  ok "Bolum 5c: VERIFY=1 calisti (cikis 0)" "$rc" "$(tail -n 5 "$TMPROOT/e2e/verify.term")"
  VR=$TMPROOT/e2e/verify.txt; VL=$TMPROOT/e2e/verify.log
  vst() { awk -v v="$1" '/^## 4\)/{s=1;next} /^## 5\)/{s=0} s && $1 == v' "$VR"; }
  ok "Bolum 5c: gercek zip -> dogrulandi"            "$(vst /files/real.zip | grep -q '\[dogrulandi: 206 application/zip\]'; echo $?)" "$(vst /files/real.zip)"
  ok "Bolum 5c: .zip yoluna 200 + HTML -> referans"  "$(vst old.zip | grep -q '\[referans: HTML (soft-404 / SPA fallback)\]'; echo $?)" "$(vst old.zip)"
  ok "Bolum 5c: 404 -> referans"                     "$(vst /files/gone.sql | grep -q '\[referans: HTTP 404\]'; echo $?)" "$(vst /files/gone.sql)"
  ok "Bolum 5c: imzasiz 2xx (csv) -> erisilebilir"   "$(vst ../files/data.csv | grep -q '\[erisilebilir: 206 text/csv\]'; echo $?)" "$(vst ../files/data.csv)"
  ok "Bolum 5c: .zip uzantili ama zip degil -> erisilebilir (dogrulandi degil)" "$(vst /files/notzip.zip | grep -q '\[erisilebilir: '; echo $?)"
  ok "Bolum 5c: .env (>= 2 AD= satiri) -> dogrulandi" "$(vst /.env | grep -q '\[dogrulandi: '; echo $?)"
  ok "Bolum 5c: .git/config [core] -> dogrulandi"    "$(vst /.git/config | grep -q '\[dogrulandi: '; echo $?)"
  ok "Bolum 5c: SQL CREATE TABLE -> dogrulandi"       "$(vst /files/dump.sql | grep -q '\[dogrulandi: '; echo $?)"
  ok "Bolum 5c: PEM -----BEGIN -> dogrulandi"         "$(vst /files/server.pem | grep -q '\[dogrulandi: '; echo $?)"
  ok "Bolum 5c: goreli ./x -> JS klasoru; HEAD 405 -> Range GET -> gzip dogrulandi" "$(vst ./files/nohead.tar.gz | grep -q '\[dogrulandi: 206 application/gzip\]' && grep -q '^HEAD /js/files/nohead.tar.gz ' "$REQLOG" && grep -q '^GET /js/files/nohead.tar.gz range=bytes=0-2047 ' "$REQLOG"; echo $?)"
  ok "Bolum 5c: goreli ../x ve x -> JS URL'sine gore cozuldu" "$(grep -q '^HEAD /files/data.csv ' "$REQLOG" && grep -q '^HEAD /js/old.zip ' "$REQLOG" && grep -q '^HEAD /js/backup.zip ' "$REQLOG"; echo $?)"
  ok "Bolum 5c: once HEAD, sonra sadece Range 0-2047 GET" "$(awk '$1 == "GET" && $2 ~ /^\/(files|\.env|\.git)/ && $3 != "range=bytes=0-2047" {b=1} END{exit b+0}' "$REQLOG" && grep -q '^HEAD /files/real.zip ' "$REQLOG"; echo $?)"
  ok "Bolum 5c: buyuk dosyadan en fazla 2048 bayt (Range)" "$(grep -q '^GET /files/big.zip range=bytes=0-2047 sent=2048 ' "$REQLOG" && vst /files/big.zip | grep -q '\[dogrulandi: '; echo $?)" "$(grep 'big.zip' "$REQLOG")"
  ok "Bolum 5c: Range'i yok sayan sunucu -> govde alinmaz (--max-filesize), erisilebilir" "$(vst /files/norange.zip | grep -q '\[erisilebilir: 200 '; echo $?)" "$(vst /files/norange.zip)"
  ok "Bolum 5c: scope disina yonlendirme izlenmedi -> referans, hedefe istek yok" "$(vst /redir/out.zip | grep -q 'referans: yonlendirme: disari' && lacks "$REQLOG" 'redir-hedef'; echo $?)"
  ok "Bolum 5c: scope disi referansa (baska-site.invalid) istek/kayit yok" "$(lacks "$VR" 'baska-site.invalid/v/'; echo $?)"
  ok "Bolum 5c: bolum 4 basligi VERIFY=1 surumu" "$(has "$VR" '## 4) HASSAS DOSYA REFERANSLARI  (JS icinde gecen; VERIFY=1 ile kontrol edildi)'; echo $?)"
  ok "Bolum 5c: log'da [verify] satirlari + ozet" "$(grep -q '\[verify\] dogrulandi   206  application/zip' "$VL" && grep -q 'URL kontrol edildi: 7 dogrulandi, 3 erisilebilir' "$VL"; echo $?)" "$(grep 'kontrol edildi' "$VL")"
  if command -v jq >/dev/null 2>&1; then
    VJ=$TMPROOT/e2e/verify.json
    got=$(jq -c '.findings[] | select(.type == "sensitive_file" and .value == "/files/real.zip") | [.level, .verify.status, .verify.http, .verify.content_type, .verify.content_length, .verify.final_url]' "$VJ")
    ok "Bolum 5c/7: JSON verify (dogrulandi, http, content_type, content_length, final_url)" "$([ "$got" = "[\"high\",\"dogrulandi\",206,\"application/zip\",182,\"$U/files/real.zip\"]" ] && echo 0 || echo 1)" "$got"
    got=$(jq -c '[.findings[] | select(.type == "sensitive_file") | .verify.status] | group_by(.) | map({(.[0]): length}) | add' "$VJ")
    ok "Bolum 5c/7: JSON durum sayilari" "$([ "$got" = '{"dogrulandi":7,"erisilebilir":3,"referans":15}' ] && echo 0 || echo 1)" "$got"
    got=$(jq -c '.findings[] | select(.value == "old.zip") | [.level, .verify.status, .verify.http]' "$VJ")
    ok "Bolum 5c/7: JSON 200 HTML -> referans / info" "$([ "$got" = '["info","referans",200]' ] && echo 0 || echo 1)" "$got"
  else
    skip "Bolum 5c/7: JSON verify alanlari" "jq yok"
  fi
  json_vs_text verify
  # VERIFY_MAX
  : > "$REQLOG"
  run_bulur vmax "$FIX/katana_verify.txt" "" VERIFY=1 VERIFY_RATE=0 VERIFY_MAX=2; rc=$?
  n=$(grep -c '\[verify\] \(dogrulandi\|erisilebilir\|referans\) ' "$TMPROOT/e2e/vmax.log"); m=$(grep -c 'VERIFY_MAX (2) asildi' "$TMPROOT/e2e/vmax.log")
  k=$(grep -cE '^(HEAD|GET) .*range=' "$REQLOG" | tr -d ' '); k2=$(grep -c '^HEAD ' "$REQLOG")
  ok "Bolum 5c: VERIFY_MAX=2 -> sadece 2 URL kontrol edildi, gerisi atlandi" "$([ "$rc" = 0 ] && [ "$n" = 2 ] && [ "$m" -ge 1 ] && [ "$k2" = 2 ] && echo 0 || echo 1)" "kontrol: $n, asildi: $m, HEAD: $k2 (istek: $k)"
  # VERIFY_RATE: 2 istek/sn -> ardisik dogrulama istekleri arasi >= ~0.5 sn
  : > "$REQLOG"
  run_bulur vrate "$FIX/katana_verify.txt" "" VERIFY=1 VERIFY_RATE=2 VERIFY_MAX=3; rc=$?
  got=$(awk '$1 == "HEAD" || $3 ~ /^range=bytes/ { sub(/^t=/, "", $5); t[++n] = $5 } END { if (n < 3) { print "az"; exit } min = 99; for (i = 2; i <= n; i++) if (t[i] - t[i-1] < min) min = t[i] - t[i-1]; printf "%d %.3f", n, min }' "$REQLOG")
  ok "Bolum 5c: VERIFY_RATE=2 -> istekler arasi en az ~0.5 sn" "$([ "$rc" = 0 ] && awk -v g="$got" 'BEGIN { split(g, a, " "); exit !(a[1] >= 3 && a[2] >= 0.45) }' && echo 0 || echo 1)" "istek / en kisa aralik: $got"

  # --- Bolum 6b: jq yok, python3 var / ikisi de yok (PATH ciftligi) ---
  if command -v python3 >/dev/null 2>&1; then
    path_farm "$TMPROOT/farm_py" '^jq$'
    if [ ! -e "$TMPROOT/farm_py/jq" ]; then
      RUN_PATH=$TMPROOT/farm_py run_bulur py "$FIX/katana_base.txt" ""; rc=$?; RUN_PATH=""
      ok "Bolum 6b: jq yok -> python3 ile map analizi (cikis 0)" "$rc" "$(tail -n 5 "$TMPROOT/e2e/py.term")"
      ok "Bolum 6b: python3: 2b adimi python3 kullandi" "$(grep -q '2b/4 source map: .*(python3)' "$TMPROOT/e2e/py.log"; echo $?)"
      ok "Bolum 6b: python3: map kaynagi bulgulari jq ile ayni" "$(grep -q "apiKey: \"Pq8Rt5Vw1Xy4aaQZk3k9Lm2\" *<= $U/js/app-map.js.map -> src/api/client.ts" "$TMPROOT/e2e/py.txt" && has "$TMPROOT/e2e/py.txt" '  /api/inline/endpoint' && has "$TMPROOT/e2e/py.txt" '    kaynak: 4 dosya (1 tanesi icerikli, 2 vendor atlandi)'; echo $?)"
    else
      skip "Bolum 6b: jq yok / python3 var" "jq PATH ciftliginden cikarilamadi"
    fi
  else
    skip "Bolum 6b: jq yok / python3 var" "python3 yok"
  fi
  path_farm "$TMPROOT/farm_none" '^(jq|python[0-9.]*|python[0-9.]*-config)$'
  if [ ! -e "$TMPROOT/farm_none/jq" ] && [ ! -e "$TMPROOT/farm_none/python3" ]; then
    RUN_PATH=$TMPROOT/farm_none run_bulur nomap "$FIX/katana_base.txt" ""; rc=$?; RUN_PATH=""
    ok "Bolum 6b: jq ve python3 yok -> script hatasiz biter (cikis 0)" "$rc" "$(tail -n 5 "$TMPROOT/e2e/nomap.term")"
    ok "Bolum 6b: jq ve python3 yok -> uyari" "$(has "$TMPROOT/e2e/nomap.log" '[!] jq/python3 yok -> source map analizi atlaniyor'; echo $?)"
    ok "Bolum 6b: jq ve python3 yok -> SOURCE MAP bolumu bos, JS analizi devam" "$(awk '/^## 5\)/{s=1;next} s' "$TMPROOT/e2e/nomap.txt" | grep -qx '  (bulunamadi)' && has "$TMPROOT/e2e/nomap.txt" '  /api/public/derlenmis' && lacks "$TMPROOT/e2e/nomap.txt" '/api/v2/internal/users'; echo $?)"
  else
    skip "Bolum 6b: jq ve python3 yok" "PATH ciftliginden cikarilamadi"
  fi
  stop_server
elif [ "$E2E_OK" = 1 ]; then
  fail "yerel sunucu baslatilamadi" "$(cat "$TMPROOT/server.err" 2>/dev/null)"
fi

printf '\nGECTI: %d  KALDI: %d  ATLANDI: %d\n' "$NP" "$NF" "$NS"
[ "$NF" = 0 ]
