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
3. **İndirme:** Tüm JS'leri paralel indirir. HTML dönen, çok küçük veya hata veren cevapları atlar; aynı içerikli dosyaları (hash ile) bir kez işler.
4. **Analiz:** Minified (tek satır) kodu `js-beautify` ile açar, sonra:
   - **Endpoint'ler** — LinkFinder tarzı: tırnak içindeki tüm yol benzeri string'leri geniş yakalar (`/api/v1/users`, `admin/settings/save`, `get_data.php?id=1`, `` `/user/${id}/profile` ``, tam URL'ler…), sonra MIME tipleri, tarih formatları, statik dosyalar, webpack modül yolları gibi gürültüyü agresif şekilde eler.
   - **Secret'lar** — AWS (`AKIA…`), Google/Firebase (`AIza…`), GitHub, Slack, Stripe anahtarları, JWT'ler, private key'ler ve `apiKey = "..."` / `password: "..."` gibi atamalar.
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
[00:32] [+] Bitti (toplam 32s). 36 dosyada: 20 olasi secret, 432 api yolu, 3 bulut URL -> hedef.txt | log: hedef.log
```

---

## Rapor formatı

Rapor üç bölümden oluşur. Her bulgunun yanında **hangi JS dosyasından geldiği** yazar, böylece doğrudan o dosyaya gidip bağlamına bakabilirsin.

```text
# bulur — Sat Dec  5 00:06:42 +03 2026
# hedef listesi: domains.txt | komut: bulur domains.txt -w -l -o hedef.txt

## 1) OLASI SECRET / TOKEN  (once bunlara bak; false-positive olabilir, dogrula)
  AIzaSyXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX                  <= https://app.example.com/js/main.js
  apiKey: "a1b2c3d4e5f6g7h8"                               <= https://example.com/chunk-AB12CD.js

## 2) API YOLLARI / ENDPOINTLER  (domain bazli)

===== app.example.com =====

[https://app.example.com/js/main.js]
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

- **Bölüm 1 (Secret):** Önce buraya bak. Regex tabanlı olduğu için false-positive çıkabilir (örn. `password",disabled` gibi form alanı isimleri). Gerçek görünen bir anahtar bulursan **ne işe yaradığını ve yetkisini doğrula**. Google Maps / Mapbox gibi public anahtarlar çoğu zaman tek başına bir açık değildir.
- **Bölüm 2 (Endpoint):** Domain → JS dosyası → o dosyadaki yollar. Göreli yollar (`/api/...`) her zaman listelenir; tam URL'ler sadece hedef domaine aitse listelenir.
- **Bölüm 3 (Bulut):** Açık S3 bucket, okunabilir Firebase veritabanı (`https://<proje>.firebaseio.com/.json`), yanlış yapılandırılmış Azure Blob vb. için başlangıç noktası. Bu adresler hedefin **kendi** kaynağı olmayabilir (3rd-party CDN olabilir); test etmeden önce scope'a dahil olduğundan emin ol.

`-l` verilirse yazılan ayrıntılı log (`<ad>.log`) her JS dosyasının neden alındığını / atlandığını (`[dl] HATA HTTP 404`, `[js] ELENDI (vendor)` vb.) ve dosya başına bulgu sayısını içerir.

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
| `VENDOR_RE` | *(hazır liste)* | Dosya adında bu regex geçen JS'ler (jquery, bootstrap…) atlanır |
| `API_RE`, `NOISE_RE`, `SECRET_RE`, `SECRET_ASSIGN_RE` | *(hazır)* | İleri seviye: endpoint / gürültü / secret regex'lerini tamamen değiştirmek için |
| `UA` | Chrome UA | İsteklerde kullanılan User-Agent |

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
