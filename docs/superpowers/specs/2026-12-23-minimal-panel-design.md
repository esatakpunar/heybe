# Minimal panel: tasarım

Durum: onay bekliyor. "Karar" = kullanıcı seçti. "Öneri" = Claude'un seçimi, düzeltilebilir.

## Amaç

ClipBoardLine'ın işlevi beğenildi; ipe asılı raf görünümü beğenilmedi. Fork,
aynı pano geçmişini çok daha minimal ve kullanıcı dostu bir arayüzle sunar.
Başarı ölçüsü: kısayol, ok tuşu, Enter ile son kopyalananlardan birine ulaşmak.

## Kapsam

Hedefler
- Karar: kısayolla açılan, ekranın ortasında tek liste paneli.
- İp, mandal, sallanma, düşme ve uçma animasyonları ile üç raf kalkar.
- Yakalama, depolama, saklama süreleri, Library, önizleme, işaretleme ve doğrudan
  yapıştırma aynı kalır.

Kapsam dışı
- Windows (öneri: önce Mac). Bu işte `windows/` değişmez, ayrı tasarlanır.
- Library ve Ayarlar'ın yeniden tasarımı. Ayarlar'da yalnız geçersiz kalan
  seçenekler kaldırılır.
- Yayın, imzalama, otomatik güncelleme.

Kaçınılacaklar
- Eski görünümü seçenek olarak tutmak; iki arayüz birden bakım ister.
- Panelde sürekli görünen araç düğmeleri biriktirmek.

## Yaklaşımlar

- **A. Ortada liste paneli (seçildi).** En hızlı ve tanıdık; metin ve linkte güçlü.
  Görseller küçük kalır, raf ve klavye katmanı değişir.
- **B. Altta tek kart şeridi.** Görseller büyük; ekran genişliğini kaplar, az öğe görünür.
- **C. Raflar kalsın, ip ve mandal gitsin.** En az iş; üç raflı kalabalık sürer.

## Görünüm (öneri)

```
┌──────────────────────────────────────────────┐
│ 🔍 Ara…             Tümü  Görsel  Metin  Link│
├──────────────────────────────────────────────┤
│ ▌¶  Toplantı notları: yarın 10:00…      2 dk │
│  ▣  Ekran görüntüsü 1440×900            5 dk │
│  🔗 github.com/…                       12 dk │
├──────────────────────────────────────────────┤
│ ↵ Kopyala   ⌘↵ Yapıştır   Space Önizle   ⌘K  │
└──────────────────────────────────────────────┘
```

- 640 × 440 pt, imlecin bulunduğu ekranda yatayda ortalı, dikeyde ortanın biraz üstünde.
- Sistem malzemesi, tek ince kenar, 14 pt köşe. Raf renkleri yok; seçim sistem vurgu
  renginde. Açık ve koyu tema sistemden gelir.
- Satır 44 pt: solda 32 pt küçük resim veya tür simgesi, tek satır metin, sağda göreli
  zaman. Sabitlenmiş öğede küçük iğne. Verilen ad varsa metnin yerine ad görünür.
- 120 ms solarak açılır ve kapanır; Hareketi Azalt açıksa anında.
- Boş liste: kısa açıklama ve kapalıysa "Metinleri topla" / "Görselleri topla"
  düğmeleri. Yakalama varsayılanları orijinaldeki gibi kapalı kalır (gizlilik).
- Sonuç yoksa "Eşleşen öğe yok". Hatalar ve bildirimler alt satırda görünür.

## Davranış (öneri)

- Liste, silinmemiş ve raftaki tüm öğelerdir; en yeni üstte. Başka bir
  uygulamada tekrar kopyalanan öğe her türde başa gelir. Panelden kopyalamak sırayı
  değiştirmez; ⌘C sonrası satırlar yer değiştirmez.
- Her açılışta arama boş, filtre Tümü, ilk satır seçili, imleç arama alanında.
- Arama başlık, metin, link, not, etiket ve görsel OCR metninde yapılır; anlamsal
  görsel arama yalnız Library'de kalır.
- Panel yalnız kısayol veya menü çubuğu simgesinin menüsüyle açılır. İmleci menü
  çubuğunda bekletince açılma ve yeni yakalamada kendini gösterme kalkar; yakalama sessizdir.
- Kısayolla tam ekran uygulamanın üstünde de açılır.
- Kısayola tekrar basmak veya dışarı tıklamak kapatır. Önizleme, ⌘K veya seçici
  açıkken odak değişimi paneli kapatmaz. Kapanınca odak önceki uygulamaya döner.
- Tek tık seçer, çift tık kopyalayıp kapatır, ⌘ tık seçime ekler, satır sürüklenebilir.

| Tuş | İş |
| --- | --- |
| ⌃⌥T | Aç / kapat (mevcut ayar korunur) |
| Yazmak | Arar |
| ↑ / ↓ | Satır değiştirir |
| ⇧↑ / ⇧↓ | Seçimi genişletir |
| Tab / ⇧Tab | Filtre değiştirir |
| ↵ | Kopyalar, kapatır |
| ⌘C | Arama alanında seçili metin yoksa öğeyi kopyalar, panel açık kalır |
| ⌘↵ | Önceki uygulamaya yapıştırır |
| ⌘1–⌘9 | Görünen n. satırı kopyalar, kapatır |
| Space | Arama boşken önizler; doluyken boşluk yazar |
| ⌘Y | Her durumda önizler |
| ⌘P | Sabitler / kaldırır |
| ⌘⌫ | Listeden kaldırır, sonraki satırı seçer |
| ⌘Z | Arama boşken son kaldırmayı geri alır |
| ⌘L / ⌘, / ⌘K | Library / Ayarlar / tüm diğer işlemler |
| Esc | Önce aramayı temizler, sonra kapatır |

- Panel tuşları sabittir. Yalnız ⌃⌥T Ayarlar'dan değişir. Library ve önizleme tuşları
  değiştirilebilir kalır; yalnız rafa ait olanlar Ayarlar'dan kalkar. Tek harfli
  kısayollar panelde çalışmaz.
- "Yalnız sabitliler" görünür bir filtre değildir: ⇧⌘F veya ⌘K ile açılıp kapanır,
  açıkken arama satırında küçük iğne görünür. Önizlemedeki F aynı durumu değiştirir.
- Önizlemede ↑ / ↓ ve ← / → paneldeki sıralı ve filtreli listeyi izler.
- Ayrı genel arama kısayolu (⌃⌥S) kalkar; panel zaten aramayla açılır.
- Ayarlardan raf görünürlüğü, raf rengi, kart boyutu, menü çubuğundan açılma ve
  yakalamada gösterme seçenekleri kalkar.
- Arayüzdeki "askı", "raf" ve "line" sözleri "panel" veya "geçmiş" olarak değişir.
  Uygulamanın dokuz dilinin hepsi güncellenir; kullanılmayan metinler hepsinden silinir.

## Teknik çerçeve (öneri)

- `LibraryStore` tek veri kaynağıdır. `LibraryQuery(scope: .shelf, kind: nil)` ve
  `cardSummariesAsync` tür karışık listeyi, `.text` arama modu aramayı zaten verir.
  Eksik: tekrar kopyalanan link `createdAt` güncellemediği için başa gelmez. Metin ve
  görselde olan davranış linke de eklenir; Library'nin "en yeni" sırası da buna uyar.
- Yeni üç parça: liste, arama ve seçimi tutan model; SwiftUI görünümü; odak alan,
  uygulamayı öne geçirmeyen `NSPanel`. `AppDelegate` bunları mevcut kopyalama,
  yapıştırma, önizleme ve ⌘K akışlarına bağlar.
- Hedef alan, pencere açılmadan önce yakalanmalı (`withPasteTargetForFocusHandoff`);
  yoksa ⌘↵ bozulur.
- `Line`, `TextHistory`, `LinkHistory` yakalama ve depolama adaptörü olarak kalır.
  Yalnız raf çizimine hizmet eden kod silinir (`LineView`, `PeggedView`,
  `CaptureFlight`, raf görünümleri, ip yerleşimi).
- Silinen arayüzün testleri kalkar; depolama, yakalama, yapıştırma, Library testleri
  geçmeye devam eder. Yeni model ve klavye davranışı testle yazılır.

## Kısıtlar

- MIT lisans metni ve `THIRD_PARTY_NOTICES.md` kalır. "Tendedero" adı ve ikonu kullanılmaz.
- Geliştirme `scripts/build-community.sh` ile yapılır: `org.clipboardline.community`
  kimliği, ayrı depolama, kapalı resmi güncelleme. Orijinalle iki şey yine ortaktır:
  ⌃⌥T kısayolu ve macOS ekran görüntüsü ayarı. Denerken orijinal kapatılır ve
  "ekran görüntülerini yönet" açılmaz.
- Fork'un adı ve ikonu sonra seçilebilir; geliştirmeyi engellemez, dağıtımdan önce gerekir.
- `AGENTS.md` içindeki Mac/Windows eşitliği ve `main`'e doğrudan push kuralları orijinal
  ürün içindir. Fork'ta Mac öncelikli istisna yazılır; `windows/` ve
  testleri değişmez. `contracts/shelf-behavior.json` Mac'te de çalıştığı için Mac yarısı
  emekli edilir ve eşitlik denetimi buna göre güncellenir.
- Orijinal repoya push yapılmaz. Çalışma yerel `minimal-panel` dalında kalır.

## Uygulayıcıya bırakılan

Dosya ve tür adları, sayfalama, küçük resim önbelleği, kesin boşluklar, iş sırası.
