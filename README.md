# bulur

Hedef domainlerdeki JavaScript dosyalarını toplayıp içlerinden **API endpoint'lerini, gizli anahtarları (secret/token) ve bulut servis adreslerini** çıkaran, sonucu **hangi domain / hangi JS dosyasından geldiğiyle birlikte** tek bir rapora yazan bash aracı.

Bug bounty ve pentest'in keşif (recon) aşaması için yazıldı: modern siteler (Angular, React, Vue…) API yollarının ve anahtarların büyük kısmını JS bundle'larının içinde taşır. bulur bunları elle tek tek açıp aramak yerine tek komutla çıkarır.

> ⚠️ **Yasal uyarı:** Sadece test etme iznin olan hedeflerde kullan (bug bounty programının scope'u, kendi sistemlerin veya yazılı izin aldığın sistemler). İzinsiz tarama birçok ülkede suçtur. Sorumluluk kullanıcıya aittir.

---

## Ne yapar?

```
domains.txt
    │
    ├─► katana  (siteyi gezer, JS dosyalarını bulur)  ─┐
    │                                                  ├─► birleştir + tekrarları at
    └─► gau / waybackurls  (arşivdeki eski JS'ler, -w) ┘        │
                                    httpx ile canlı olanlar ◄───┘
                                              │
                                   paralel indirme (curl)
                                              │
                         js-beautify ile minified kodu aç
                                              │
              endpoint / secret / bulut URL çıkar + gürültüyü ele
                                              │
                                   sonuc.txt (+ sonuc.log, -l ile)
```

1. **Crawl:** [katana](https://github.com/projectdiscovery/katana) ile hedefleri gezer, bulduğu `.js` dosyalarını toplar. jQuery, Bootstrap, Google Analytics gibi bilinen kütüphane ve 3rd-party dosyaları baştan eler.
2. **Pasif kaynaklar (opsiyonel, `-w`):** Wayback Machine / gau arşivinden sitenin geçmişte kullandığı JS dosyalarını da bulur. Bunlar bazen artık linklenmeyen ama hâlâ erişilebilen eski API'leri içerir. Katana ile **paralel** çalışır, sadece hâlâ canlı olan (HTTP 200) dosyalar indirilir.
3. **İndirme:** Tüm JS'leri paralel indirir. HTML dönen, çok küçük veya hata veren cevapları atlar; aynı içerikli dosyaları (hash ile) bir kez işler. Raporda da aynı JS bir kez görünür: `detail.js` ile `detail.js?v=...`, `host:443/x.js` ile `host/x.js` ya da aynı içeriği farklı adreslerden dönen dosyalar (ör. `www` ve yalın domain, Moodle `requirejs.php/.../Chart.js` ile `.../utils.js`) tek blokta birleşir.
4. **Analiz:** Minified (tek satır) kodu `js-beautify` ile açar, sonra:
   - **Endpoint'ler** — LinkFinder tarzı: tırnak içindeki tüm yol benzeri string'leri geniş yakalar (`/api/v1/users`, `admin/settings/save`, `get_data.php?id=1`, `` `/user/${id}/profile` ``, tam URL'ler…), sonra MIME tipleri, tarih formatları, statik dosyalar, webpack modül yolları gibi gürültüyü agresif şekilde eler. Ayrıca URL olmayan JS modül kimliklerini ve şablon adlarını (Moodle `core/templates`, `tool_lp/...`, `theme_remui/...`; dojo `dijit/...`; `templates/Button.html`), statik görsel klasörlerini (`/img/icons/`), birleştirilmiş yolların anlamsız parçalarını (`/folderId/`, `/isExternal/1`) atar. `?param=` içeren ya da `.php`, `.json`, `.aspx`… ile biten değerler **hiçbir zaman** atılmaz.
   - **Secret'lar** — AWS (`AKIA…`), Google/Firebase (`AIza…`), GitHub, Slack, Stripe anahtarları, JWT'ler, private key'ler (bilinen formatlar, her zaman raporlanır) ve `isim: "değer"` / `isim = "değer"` şeklindeki atamalar. Atamalarda **isim listesi yoktur**: tırnaklı değere sahip her atama adaydır, böylece `x-client-credential`, `subscriptionKey`, `sasToken`, `signingSecret` gibi önceden tahmin edilemeyen adlar da yakalanır. Her bulguya bir **seviye** verilir (`yuksek` / `orta` / `supheli`, ayrıntı aşağıda: *Secret seviyeleri*). `password = function`, `apiKey: GOOGLE_MAPS_API_KEY` gibi kodlar (tırnaksız değer) hiç aday olmaz; `"********"`, `YOUR_API_KEY`, `key: "ArrowDown"`, `className: "btn-primary-large"` gibi yer tutucu / kod tanımlayıcısı değerler gösterilmez.
   - **Bulut servisleri** — Firebase, S3, CloudFront, Azure Blob, Google Cloud Storage, Heroku, Vercel, Supabase vb. adresleri (açık bucket / veritabanı avı için).
5. **Scope filtresi:** Rapordaki tam URL'ler sadece hedef domainine (veya alt domainlerine) aitse tutulur; `x.com`, `adobe.com`, harita servisleri gibi alakasız linkler elenir. Bulut adresleri scope dışında olsa bile ayrı bölümde gösterilir.

---

## Kurulum

### 1) Gereksinimler

| Araç | Zorunlu mu? | Ne için |
|------|-------------|---------|
| `bash`, `curl`, `awk`, `sed`, `grep` | **Evet** | macOS / Linux'ta zaten var |
| [katana](https://github.com/projectdiscovery/katana) | **Evet** | Siteyi gezip JS bulmak |
| [js-beautify](https://github.com/beautifier/js-beautify) | Önerilir | Minified JS'i açmak (yoksa ham dosya taranır, daha az sonuç) |
| [gau](https://github.com/lc/gau) **veya** [waybackurls](https://github.com/tomnomnom/waybackurls) | Sadece `-w` için | Arşivden eski JS URL'leri |
| [httpx](https://github.com/projectdiscovery/httpx) (projectdiscovery) | Sadece `-w` için önerilir | Arşiv URL'lerinden canlı olanları seçmek |

Opsiyonel araçlar yoksa script **kırılmaz**; uyarı verip o adımı atlar.

Go araçları için [Go](https://go.dev/dl/) kurulu olmalı:

```bash
go install github.com/projectdiscovery/katana/cmd/katana@latest
go install github.com/projectdiscovery/httpx/cmd/httpx@latest
go install github.com/tomnomnom/waybackurls@latest
go install github.com/lc/gau/v2/cmd/gau@latest

# js-beautify (ikisinden biri yeterli)
npm install -g js-beautify
# ya da
pip install jsbeautifier
```

Go araçlarının bulunabilmesi için `~/go/bin` PATH'te olmalı:

```bash
echo 'export PATH="$PATH:$HOME/go/bin"' >> ~/.zshrc   # bash kullanıyorsan ~/.bashrc
source ~/.zshrc
```

### 2) bulur'u indir

```bash
git clone https://github.com/umutguvenxyz/bulur.git
cd bulur
chmod +x bulur
```

Her yerden `bulur` diye çalıştırmak için PATH'e koy:

```bash
sudo cp bulur /usr/local/bin/
# veya sudo'suz:
mkdir -p ~/.local/bin && cp bulur ~/.local/bin/   # ~/.local/bin PATH'te olmalı
```

Kontrol:

```bash
bulur -h
```

---

## Kullanım

```bash
bulur domains.txt [-o sonuc.txt] [-l] [-v] [-q] [-w] [-h]
```

| Bayrak | Açıklama |
|--------|----------|
| `-o dosya` | Rapor dosyası (varsayılan: `bulur_<tarih>.txt`) |
| `-l` | Log dosyası da yaz: raporun yanına `<ad>.log` (varsayılan: kapalı) |
| `-v` | Ayrıntılı: katana'nın gezdiği her URL'yi ve her dosyanın durumunu terminalde göster |
| `-q` | Sessiz: terminalde sadece adım başlıkları ve özet |
| `-w` | Pasif kaynaklar: gau/waybackurls ile arşivden de JS topla |
| `-h` | Yardım |

### Girdi dosyası

Her satıra bir hedef. Domain, tam URL ya da wildcard olabilir; `#` ile başlayan satırlar yorum sayılır:

```text
example.com
https://app.example.com
*.api.example.com
# bu satır atlanır
```

### Örnekler

```bash
# normal tarama
bulur domains.txt

# arşiv (Wayback) JS'leri de dahil, raporu hedef.txt'ye, logu hedef.log'a yaz
bulur domains.txt -w -l -o hedef.txt

# daha derin crawl, hedef başına en fazla 5 dakika, ayrıntılı çıktı
DEPTH=5 KTIME=5m bulur domains.txt -v

# sessiz mod, indirilen JS dosyalarını da sakla (sonradan elle incelemek için)
KEEP_JS=1 bulur domains.txt -q

# scope filtresini kapat (JS içindeki tüm tam URL'leri gör)
SCOPE_ONLY=0 bulur domains.txt
```

### Terminal çıktısı

```text
# bulur basladi: ... | hedef: domains.txt | sonuc: hedef.txt | log: hedef.log | pasif: waybackurls
[00:00] [*] pasif: waybackurls arka planda calisiyor (2 domain)
[00:00] [*] 1/3 Katana crawl: 2 hedef, derinlik=3
    crawl: 234 URL gezildi | 87 JS | ~2/2 host
[00:18]     -> 234 URL gezildi, 87 JS URL alindi, 8 elendi (18s)
[00:18]     -> pasif: 40 arsiv JS URL, 12 yeni (dedup/filtre sonrasi), 7 indirilecek (httpx canli)
[00:18] [*] 2/3 JS dosyalari indiriliyor (32 paralel)...
    indiriliyor: 94/94 (%100)
[00:22]     -> 64 indirildi (55 benzersiz icerik), 2 hata, 28 atlandi (4s)
[00:22] [*] 3/3 API yolu / secret cikariliyor...
    araniyor:    55/55 (%100)
[00:32] [+] Bitti (toplam 32s). 36 JS dosyasinda: 20 olasi secret (yuksek:2 orta:5 supheli:13), 432 api yolu, 3 bulut URL -> hedef.txt | log: hedef.log
```

---

## Rapor formatı

Rapor üç bölümden oluşur. Her bulgunun yanında **hangi JS dosyasından geldiği** yazar, böylece doğrudan o dosyaya gidip bağlamına bakabilirsin.

```text
# bulur — Sat Dec  5 00:06:42 +03 2026
# hedef listesi: domains.txt | komut: bulur domains.txt -w -l -o hedef.txt

## 1) OLASI SECRET / TOKEN  (once bunlara bak; false-positive olabilir, dogrula)
#    [yuksek] bilinen format (AKIA, AIza, ghp_, JWT, PEM..) | [orta] secret adi + guclu deger
#    [supheli] secret adi + zayif deger YA DA siradan ad + guclu deger
  [yuksek][google-api] AIzaSyXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX  <= https://app.example.com/js/main.js
  [orta][atama] clientSecret: "Qw7Er9Ty2Ui4Op6As8Df"       <= https://example.com/chunk-AB12CD.js
  [supheli][atama] password: "Sakarya54"                   <= https://example.com/chunk-AB12CD.js

## 2) API YOLLARI / ENDPOINTLER  (domain bazli)

===== app.example.com =====

[https://app.example.com/js/main.js]  (+1 URL: ayni icerik / varyant, bkz. log)
  /api/v2/users
  /api/v2/users/${id}/roles
  /graphql
  admin/settings/save
  https://api.example.com/internal/export

## 3) BULUT SERVISLERI  (scope disi ama ilginc: firebase, s3, azure blob, api gateway...)
  https://example-prod.firebaseio.com                      <= https://app.example.com/js/main.js
  https://example-assets.s3.eu-west-1.amazonaws.com/x.js   <= https://example.com/chunk-AB12CD.js
```

**Nasıl okunur?**

- **Bölüm 1 (Secret):** Önce buraya bak. Satırlar seviyeye göre sıralıdır (`[yuksek]`, `[orta]`, `[supheli]`). İkinci etiket bulgunun türünü söyler: `[aws-key]`, `[google-api]`, `[github]`, `[slack]`, `[stripe]`, `[jwt]`, `[private-key]` bilinen formatlardır (her zaman `[yuksek]`); `[atama]` ise `isim: "değer"` şeklinde bir atamadan gelir, isim de yanında yazar ve elle doğrulanmalıdır. Aynı değer hem bilinen formatta hem atamada geçiyorsa sadece `[yuksek]` satırı çıkar; aynı dosyada aynı değer birden çok isimle geçiyorsa tek satır (en yüksek seviye) kalır. Regex tabanlı olduğu için yine de false-positive çıkabilir. Gerçek görünen bir anahtar bulursan **ne işe yaradığını ve yetkisini doğrula**. Google Maps / Mapbox gibi public anahtarlar çoğu zaman tek başına bir açık değildir.
- **Bölüm 2 (Endpoint):** Domain → JS dosyası → o dosyadaki yollar. Göreli yollar (`/api/...`) her zaman listelenir; tam URL'ler sadece hedef domaine aitse listelenir. Aynı JS'in başka adresleri varsa blok başlığında `(+N URL: ...)` yazar; o adreslerin listesi `-l` log dosyasında `[rapor] ayni icerik/varyant` satırlarındadır.
- **Bölüm 3 (Bulut):** Açık S3 bucket, okunabilir Firebase veritabanı (`https://<proje>.firebaseio.com/.json`), yanlış yapılandırılmış Azure Blob vb. için başlangıç noktası. Bu adresler hedefin **kendi** kaynağı olmayabilir (3rd-party CDN olabilir); test etmeden önce scope'a dahil olduğundan emin ol.

`-l` verilirse yazılan ayrıntılı log (`<ad>.log`) her JS dosyasının neden alındığını / atlandığını (`[dl] HATA HTTP 404`, `[js] ELENDI (vendor)` vb.) ve dosya başına bulgu sayısını (`[ara] api:12 secret:3 (yuksek:0 orta:1 supheli:2)`) içerir.

### Secret seviyeleri

İsim listeleri hep eksik kalır, bu yüzden atamalarda karar **isim + değer** birlikte verilir:

1. **Aday:** tırnaklı değere sahip her atama (isim `[A-Za-z0-9_$.-]`, en fazla 80 karakter; ayraçlar `:` `=` `==` `===` `=>` `,`; JSON içindeki kaçışlı tırnak dahil; değer 6–200 karakter, boşluksuz). İlk eleme `grep` ile yapılır, gerisi dosya başına **tek bir awk** çağrısındadır.
2. **İsim:** camelCase, `-`, `_`, `.` sınırlarından parçalanır ve küçültülür (`subscriptionKey` → `subscription`+`key`, `x-client-credential` → `x`+`client`+`credential`). Bir parça (ya da yan yana iki parçanın birleşimi, `api`+`key` → `apikey`) `SECRET_ROOTS` içindeyse isim **secret adıdır**. Parçalarda `SECRET_NAME_DENY` kelimelerinden biri varsa (`keyCode`, `tokenType`, `authUrl`, `sessionId`, `passwordLabel`) secret adı **sayılmaz** — bulgu silinmez, sadece seviyesi düşer.
3. **Değer:**
   - **Hiç gösterilmez:** yer tutucu (`********`, `xxxx`, `YOUR_API_KEY`, `changeme`, `example` — değerin *kendisi* yer tutucu olmalı, `...EXAMPLEKEY9` gibi içinde geçmesi yetmez), URL / yol (`https://`, `/x`, `mailto:`), şablon (`${t}`, `{{x}}`, `%X%`, `<X>`), ASCII dışı karakter (`Şifre`), hiç harf içermeyen değer (`12345678`, tarih, sürüm) ve kod tanımlayıcısına benzeyen değerler (aşağıdaki tabloya bakın).
   - **Güçlü:** en az 16 karakter + entropi ≥ 3.5 + en az 2 karakter sınıfı; ya da 32/40/64 karakter hex; ya da en az 32 karakter base64 / base64url. UUID (`8-4-4-4-12`) güçlü sayılmaz (çoğu zaman id'dir).
   - **Zayıf:** geri kalan her şey.
4. **Seviye:**

| İsim | Değer | Seviye |
|---|---|---|
| bilinen format (AKIA, AIza, ghp_, xox, sk_live, JWT, PEM) | — | `yuksek` |
| secret adı | güçlü | `orta` |
| secret adı | zayıf | `supheli` |
| sıradan ad | güçlü | `supheli` |
| sıradan ad | zayıf | gösterilmez |

Kod tanımlayıcısı sayılıp gösterilmeyen değerler (`STRICT=1`; gerçek bundle'larda bölüm 1'i dolduran gürültü):

| Kural | Örnek |
|---|---|
| Rakamsız kelime dizisi (camelCase, SABİT, kebab/snake, MIME, nesne yolu, e-posta) | `ArrowDown`, `componentDidMount`, `UNSAFE_componentWillMount`, `btn-primary-large`, `new-password`, `application/json`, `$__.saveOptions.timestamps` |
| Numaralı tanımlayıcı (kelime ve sayı parçaları ayraçla) | `item-12`, `row_3`, `auth_token_3`, `col-md-6` (ayraçsız `Sakarya54` bu kurala girmez) |
| Sabit adı / CSS Modules sınıfı | `MAX_3D_TEXTURE_SIZE`, `DOM_VK_F1`, `Header_wrapper__3xYz9` |
| Kod parçası, liste, veri | `+this.x+`, `[CDATA[`, `Int8Array,Uint8Array`, `Europe/Paris\|Poland` |
| Küçük harfli noktalı yol / host, dosya adı | `auth.login.password`, `city.kawasaki.jp`, `runtime/styleDomAPI.js` |
| Alfabe sabiti | `ABCDEFGHIJKLMNOPQRSTUVWXYZabcdef…`, `0123456789abcdef` |

Ayrıca isim secret adı **değilse** ve değer güçlü olsa bile şu durumlarda gösterilmez (`STRICT=1`): isim rakamla başlıyorsa ya da 16+ karakterlik hex ise (tablo anahtarı: webpack chunk hash haritası `{17:"3f2a…"}`, `{<sha256>:"<sha256>"}`), değer az rakamlı camelCase bir tanımlayıcıysa (`Uint8ClampedArray`, `OffscreenCanvasRenderingContext2D`) ya da isimle ilk 4 karakteri aynıysa (sıralı ad listesi komşuları: `["uniformMatrix4x2fv","uniformMatrix4x3fv"]`).

`STRICT=0` ile bu "gösterme" kurallarının hiçbiri uygulanmaz, sadece seviye tablosu çalışır (sıradan ad + zayıf değer yine gösterilmez; yoksa her `x:"abcdef"` raporlanırdı).

---

## Ayarlar (ortam değişkenleri)

Komutun önüne yazılır: `DEPTH=5 DL_JOBS=16 bulur domains.txt`

| Değişken | Varsayılan | Açıklama |
|----------|-----------|----------|
| `DEPTH` | `3` | katana crawl derinliği |
| `CONC` | `20` | katana: hedef başına eşzamanlı istek |
| `KPAR` | `10` | katana: aynı anda taranan hedef sayısı |
| `KTIME` | *(sınırsız)* | katana: hedef başına maksimum süre (örn. `5m`) |
| `DL_JOBS` | `32` | Paralel indirme sayısı |
| `KEEP_JS` | `0` | `1` = indirilen JS'leri `<ad>_js/` klasörüne kaydet (hash → URL eşlemesi `map.tsv`'de) |
| `PASSIVE` | `0` | `1` = `-w` ile aynı |
| `P_MAXTIME` | `10` | Arşivden gelen URL'ler için indirme zaman aşımı (sn) |
| `BEAUTIFY` | `1` | `0` = js-beautify adımını kapat |
| `BEAUTIFY_MAX` | `3000000` | Bu boyuttan (byte) büyük JS'ler beautify edilmeden taranır (büyük bundle'larda yavaşlamayı önler) |
| `SCOPE_ONLY` | `1` | `0` = scope filtresini kapat, JS içindeki tüm tam URL'leri raporla |
| `CLOUD_RE` | *(hazır liste)* | Scope dışı olsa da tutulan bulut host'ları (regex). Boş bırakılırsa (`CLOUD_RE=`) bölüm 3 kapanır |
| `VENDOR_RE` | *(hazır liste)* | Dosya adında bu regex geçen JS'ler (jquery, bootstrap, ext-all, pdf.worker, `*.pkgd.js`…) atlanır. Moodle birleştirici yükleyicileri (`/lib/requirejs.php/`, `/lib/javascript.php/`) dosya adı ne olursa olsun atlanmaz, çünkü uygulama kodunu da döndürürler |
| `STRICT` | `1` | Ek gürültü ayıklama. `0` = kapat (endpoint'te sadece `NOISE_RE`; secret'ta sadece seviye tablosu). Endpoint'te URL olmayan modül / paket / şablon / çeviri / ikon kimlikleri atılır (ayrıntı aşağıda: *Endpoint gürültü ayıklama*). Ayrıca statik görsel klasörü (`/img/`, `/Content/images/…/`), parametre parçası (`/folderId/`), tarih formatı (`n/j/Y`), base64 blob atılır. Secret'ta: yer tutucu / URL / şablon / ASCII dışı / harfsiz değerler ve kod tanımlayıcısı gibi görünenler (`ArrowDown`, `SABIT_ADI`, `item-12`, `********`, `YOUR_API_KEY`) gösterilmez; `STRICT=0`'da sadece seviye tablosu uygulanır (ayrıntı: *Secret seviyeleri*) |
| `MODULE_NS_RE` | *(hazır liste)* | `STRICT=1` iken "bu kökle başlayan göreli değer bir kütüphane modülüdür" sayılan ad alanları (regex; değerin ilk parça(lar)ı ile eşleşir, büyük/küçük harf duyarlı). Sadece kütüphane adları içerir (`dojo`, `sap/m`, `mage`, `next/router`, `moment`, `@`'siz paket adları…); `api`, `user`, `admin`, `app`, `service` gibi genel kelimeler bilerek yoktur. Boş bırakılırsa (`MODULE_NS_RE=`) bu kural kapanır, diğer şekil kuralları çalışmaya devam eder. Değer `+` ile başlarsa hazır listeye **eklenir**: `MODULE_NS_RE='+benim_kutuphanem|sirket-ui' bulur domains.txt`; `+` olmadan verilirse hazır listenin **yerine** geçer |
| `SECRET_ROOTS` | *(hazır liste)* | Secret adı sayılan isim kökleri: `\|` ile ayrılmış küçük harf kelimeler (regex değil, isim parçasıyla birebir karşılaştırılır). Varsayılan: `key secret token cred creds credential credentials pass passwd password pwd auth bearer sig signature salt hmac private session sas jwt cert apikey authorization`. `+` ile başlarsa hazır listeye **eklenir** (`SECRET_ROOTS='+nonce\|otp'`), `+` olmadan verilirse listenin **yerine** geçer. Boş bırakılırsa (`SECRET_ROOTS=`) hiçbir isim secret adı sayılmaz: sadece güçlü değerler `supheli` olarak raporlanır, `orta` hiç çıkmaz |
| `SECRET_NAME_DENY` | *(hazır liste)* | İsim parçalarında bunlardan biri varsa isim secret adı sayılmaz (seviye düşer, bulgu silinmez). Varsayılan: `keycode keyboard keyname storage mode type label placeholder url uri endpoint path field input header name id`. `+` ile eklenir, `+` olmadan yerine geçer, boş (`SECRET_NAME_DENY=`) = ret listesi kapalı |
| `API_RE`, `NOISE_RE`, `SECRET_RE`, `SECRET_ASSIGN_RE` | *(hazır)* | İleri seviye: endpoint / gürültü / secret regex'lerini tamamen değiştirmek için. `SECRET_RE` eşleşmeleri her zaman `[yuksek]` olur. Kendi `SECRET_ASSIGN_RE`'n eşleşmeyi tırnakla bitiriyorsa isim (eşleşmenin başındaki `[A-Za-z0-9_$.-]` dizisi) ve değer (son tırnak çiftinin içi) yukarıdaki gibi değerlendirilir; tırnakla bitirmiyorsa değerlendirilemez ve eşleşme olduğu gibi `[supheli][atama]` olarak raporlanır |
| `UA` | Chrome UA | İsteklerde kullanılan User-Agent |

---

## Endpoint gürültü ayıklama (`STRICT=1`)

JS içindeki tırnaklı yol benzeri her string önce geniş yakalanır, sonra elenir. Bulgu listesinde gerçek HTTP uçları kalsın, framework'lerin "boş" modül kimlikleri görünmesin diye değerin **şekline** bakan genel kurallar uygulanır. Kurallar siteye özel değildir; yaygın yığınlar için geçerlidir:

| Tür | Örnek (atılır) |
|-----|----------------|
| npm scoped / sürümlü paket, paket içi derleme klasörü | `@angular/core`, `@babel/runtime/helpers/x`, `@mui/material/Button`, `react-dom@18.2.0/umd/x`, `pkg/dist/index`, `x/esm/y` |
| Bilinen kütüphane ad alanı (`MODULE_NS_RE`) | `dojo/_base/lang`, `dijit/form/Button`, `sap/m/Button`, `sap/ui/core/mvc/Controller`, `mage/url`, `Magento_Ui/js/modal/modal`, `next/router`, `react-dom/client`, `vue-router/dist/x`, `lodash/fp`, `moment/locale/tr`, `dayjs/plugin/utc`, `mdi/account`, `fa/solid/user`, `firebase/firestore` |
| RequireJS eklentisi | `text!./templates/x.html`, `css!styles/main`, `domReady!` |
| Takma adlar (Vue/Nuxt/Vite/SvelteKit) | `@/components/X`, `~/plugins/axios`, `$app/navigation`, `$lib/x` |
| Magento `Vendor_Module/js…` | `Magento_Checkout/js/model/quote`, `Amasty_Base/js/http` |
| Noktalı sınıf adı (Ext JS, UI5, Liferay) | `Ext.data.Store`, `sap.m.Button`, `MyApp.view.Main` |
| Drupal kütüphanesi | `core/drupal`, `system/drupal.system`, `views/views.ajax` |
| Moodle AMD modülü / mustache şablonu / pix | `tool_lp/x`, `mod_assign/x`, `theme_boost/x`; `core/x`, `message_popup/x` ve `i/edit` sadece dosyada Moodle/Drupal izi varsa |
| Dil paketi, Ember resolver, istemci şablonu | `./locale/tr`, `locales/en-US`, `my-app/initializers/x`, `templates/Button.html`, `x.hbs`, `x.mustache` |
| Paketlenmiş modül ağacı | Aynı dosyada en az 3 farklı `./x/y` varsa küçük harfle başlayan `./compile/util`, `../common/helpers` |
| Bundler / dev sunucusu iç yolu | `/@vite/client`, `/@react-refresh`, `/__webpack_hmr`, `/sockjs-node`, `virtual:x`, `node:fs` |
| Diğer | Tailwind sınıfı (`bg-black/50`, `w-1/2`), saat dilimi (`Europe/Istanbul`), SVG data URI parçası |

**Asla atılmayanlar** (yukarıdaki kurallar uygulanmaz):

- `?`, `=`, `&` içeren ya da `.php .asp(x) .ashx .asmx .axd .svc .jsp .do .action .json .xml .cgi .pl .py .rb .cfm …` ile biten değerler (`WebResource.axd?d=…` dahil),
- `api`, `rest`, `rpc`, `ajax`, `graphql`, `v1`/`v2`…, `oauth`, `auth`, `login`, `admin`, `upload`, `download`, `export`, `import`, `internal`, `debug`, `swagger`, `actuator` parçası içerenler (`/`, `_`, `-` ile ayrılmış parça; örn. `Magento_Checkout/js/action/login`, `sap/ui/model/odata/v2/ODataModel` de bu yüzden kalır),
- mutlak URL'ler (`https://…`, `//host/…`): bunlara scope / bulut kuralları karar verir,
- başında `/` olan yollar: modül kuralları sadece göreli değerlere uygulanır (`/sap/m/Button`, `/core/templates` kalır). İstisna: yukarıdaki bundler iç yolları ve önceki sürümden gelen statik klasör / parametre parçası kuralları.
- `/@fs/…` bilerek atılmaz: üretim JS'inde görünmesi açık bir Vite geliştirme sunucusuna (dosya okuma açıkları) işaret edebilir.

Örnek: `Home/Index`, `Laboratory/Detail`, `../Home/GetList` (ASP.NET MVC), `user/profile/edit`, `orders/${id}/items`, `sap/opu/odata/…`, `next/page/2`, `p/urun-adi` kalır.

---

## Sık karşılaşılan sorunlar

**`-w` verdim ama "gau / waybackurls yok" diyor / gau bulunamıyor**
oh-my-zsh'nin git eklentisi `gau` adında bir alias tanımlar (`git add --update`). Bu alias sadece etkileşimli kabukta geçerlidir, script onu görmez ve waybackurls'e geçer. Gerçek gau'yu kullanmak istiyorsan `~/go/bin` PATH'te olmalı.

**"projectdiscovery httpx yok" uyarısı**
Python'un `httpx` paketi de `httpx` adında bir komut kurar ve farklı bir araçtır. bulur doğru olanı (`-mc` bayrağı olan) arar; `~/go/bin/httpx` varsa onu da kontrol eder. Bulamazsa arşiv URL'lerinin hepsi canlılık kontrolü olmadan denenir.

**Pasif kaynak 0 sonuç döndü**
Hedefin arşivde kaydı olmayabilir ya da `web.archive.org` o an yavaş/erişilemez olabilir. Sonra tekrar dene.

**Raporda hedefimde olmayan alt domainler var**
katana varsayılan olarak kök domainin tüm alt domainlerini kapsam içi sayar (`example.com` → `app.example.com`). Bunlar JS'lerin bulunduğu gerçek adreslerdir. Program scope'unun bu alt domainleri kapsayıp kapsamadığını kontrol et.

**Çok yavaş**
`KTIME=5m` ile hedef başına süreyi sınırla, `DEPTH`'i düşür, büyük bundle'lar için `BEAUTIFY_MAX`'i küçült veya `BEAUTIFY=0` ile beautify'ı kapat.

---

## Notlar

- macOS (bash 3.2, BSD araçları) üzerinde geliştirildi ve test edildi; GNU/Linux'ta da çalışacak şekilde yazıldı.
- Geçici dosyalar `$TMPDIR` altında tutulur ve script bitince (Ctrl+C dahil) silinir; arka plandaki araçlar da durdurulur.
- Bulgular otomatik çıkarımdır — **her bulguyu elle doğrula**, rapora doğrudan koyma.
