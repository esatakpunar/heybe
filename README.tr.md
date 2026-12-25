# Heybe

**Kopyaladığın her şey için sakin, klavye öncelikli bir yer.**

Yolda topladığını heybeye atarsın, lazım olunca çıkarırsın. Bu da kopyaladıkların için öyle.

Kısayola bas, birkaç harf yaz, Return'e bas. Kopyaladığın metinler, linkler ve görseller ekranın ortasında tek bir aranabilir listede durur; önemli olanları yerel Kütüphane saklar.

[English README](README.md)

> Bu, [ClipBoardLine](https://github.com/orkunisitmak/clipboardline) projesinin bağımsız bir fork'udur. Yalnız Mac içindir ve asılı rafların yerine ortada açılan tek bir liste paneli koyar. Yakalama, saklama, Kütüphane, önizleme ve işaretleme özellikleri orijinalden gelir.

Swift, AppKit, SwiftUI, Vision ve Core ML kullanır; Apple silicon veya Intel üzerinde macOS 14 ya da üstünü ister. [İndir](#kurulum) veya [kaynaktan derle](#kaynak-kodundan-derleme-ve-test).

## Kurulum

1. [Web sitesinden](https://esatakpunar.github.io/heybe/tr/) veya [Releases](https://github.com/esatakpunar/heybe/releases) sayfasından `Heybe-<sürüm>.dmg` dosyasını indir, aç ve Heybe'yi Uygulamalar'ın üstüne sürükle. Heybe'yi doğrudan indirdiğin yerden açarsan kendini taşımayı önerir.
2. Heybe'yi aç ve internetten indirilen bir uygulamayı açmak istediğini onayla. 0.10.0'dan itibaren sürümler Apple Developer ID ile imzalı ve Apple tarafından denetlenmiştir.

Veya [Homebrew](https://brew.sh) ile kur:

```
brew install --cask esatakpunar/heybe/heybe
```

Heybe sonra kullanabildiği iki macOS iznini gösterir: yapıştırma için Erişilebilirlik, ekran görüntüsü ve GIF için Ekran Kaydı. İkisi de isteğe bağlıdır; Ayarlar → Genel → İzinler'den yeniden açılır.

**Güncelleme.** 0.2.0'dan itibaren Heybe yeni sürümü haber verir ve Güncelle'yi seçince kurar. Geçmişin ve ayarların kalır. 0.10.0'a geçerken imza değiştiği için macOS izinleri bir kez daha ister; Heybe yerini gösterir. 0.1.0 ve 0.1.1 kendini güncelleyemez: bir kez elle değiştirip Erişilebilirlik iznini yeniden ver. Denetim, projenin GitHub'da barındırılan sitesine bağlanır; Ayarlar → Güncellemeler'den kapatabilirsin.

## İlk beş dakikan

1. **Aç.** Heybe menü çubuğunda yaşar, Dock simgesi yoktur.
2. **Ne toplanacağını seç.** Görsel ve metin yakalama kapalı gelir; ilk başta yalnız kopyalanan linkler toplanır. Diğerlerini boş panelden veya Ayarlar → Kaynaklar'dan aç.
3. **⌃⌥V'ye bas.** Panel her uygulamanın üstünde, tam ekranda da açılır; imleç arama alanında, en yeni öğe seçilidir.
4. **Return'e bas.** Seçili öğe kopyalanır, panel kapanır, klavye önceki uygulamana döner.
5. **İşe yarayanı sakla.** ⌘P sabitler. Sabitlenen, etiketlenen ve klasöre konan öğeler normal geçmiş süresi dolunca da kalır.

## Panel

- Metin, link ve görseller tek listede, en yeni üstte. Başka yerde yeniden kopyaladığın öğe başa gelir; panelden kopyalamak sırayı değiştirmez.
- Arama metinlere, linklere, başlıklara, notlara, etiketlere ve görsellerin içinde tanınan yazılara bakar.
- Tab; Tümü, Görseller, Metinler ve Linkler arasında geçer.
- Tıklamak seçer, çift tıklamak kopyalayıp kapatır, ⌘ ile tıklamak seçime ekler; satırlar başka uygulamalara sürüklenebilir.
- Dışarı tıklamak veya kısayola yeniden basmak kapatır. Yeni kopyalar paneli açmaz.

| Tuş | İş |
| --- | --- |
| `⌃⌥V` | Her uygulamadan paneli aç veya kapat (Ayarlar'dan değişir) |
| `⌃⌥A` | Pencere veya alan görüntüsü al (Ayarlar'dan değişir veya kapanır) |
| `⌃⌥S` / `⌃⌥W` | Pencere veya alanı GIF / video olarak kaydet; yeniden basınca durur ve kopyalanır (Ayarlar'dan değişir veya kapanır) |
| Yazmak | Ara |
| `↑ / ↓` | Önceki / sonraki satır |
| `⇧↑ / ⇧↓` | Seçimi genişlet |
| `Tab / ⇧Tab` | Sonraki / önceki filtre |
| `Return` | Kopyala ve kapat |
| `⌘C` | Kopyala, panel açık kalsın |
| `⌘Return` | Önceki uygulamaya yapıştır (Erişilebilirlik izni ister) |
| `⇧⌘Return` | Seçili görselin içindeki metni yapıştır |
| `⌘1`–`⌘9` | Görünen o satırı kopyala ve kapat |
| `Space` | Arama boşken önizle |
| `⌘E` | Seçili görseli veya metni düzenle |
| `⌘Y` | Her durumda önizle |
| `⌘P` | Sabitle veya kaldır |
| `⇧⌘F` | Yalnız sabitlenenleri göster |
| `⌘⌫` | Listeden kaldır |
| `⌘Z` | Arama boşken son kaldırmayı geri al |
| `⌘L / ⌘, / ⌘K` | Kütüphane / Ayarlar / diğer tüm işlemler |
| `Esc` | Önce aramayı temizle, sonra kapat |

Heybe bu tuşları sen çalışırken öğretir. Bir işi fareyle veya Eylemler listesinden yapınca panelin altında tuşu yazar; o tuşu üç kez kullanınca hatırlatmayı bırakır. `⌘` tuşunu basılı tutarsan tuşları ve satır numaralarını görürsün; tam liste `⌘K` → Panel kısayolları'nda. Ayarlar → Klavye kısayolları → Kısayolları öğret'ten kapatabilirsin.

Panel tuşları sabittir. Kütüphane ve önizleme tuşları Ayarlar → Klavye kısayolları'ndan değiştirilebilir veya kapatılabilir.

## Kütüphane, önizleme ve düzenleme

- **Kütüphane.** Izgara ve liste görünümü, klasörler, etiketler, notlar ve yazdıkça kaydeden bir denetçisi olan normal bir pencere. İsteğe bağlı modeller pakete eklenirse görselleri içeriğine göre de cihaz üzerinde arar.
- **Önizleme.** Görseller %100'den %400'e yakınlaşır, metinler yerinde düzenlenir, linkler başlık ve resmini gösterir. Ok tuşları geldiğin filtreli listeyi izler.
- **İşaretleme ve kırpma.** Görsel seçiliyken ⌘E: kalem, fosforlu kalem, şekiller, oklar, metin ve pikselleştirme. Orijinaller ve düzenlenebilir işaretler saklanır.
- **Görseldeki metin.** Görseli Space ile aç, yazının üstünde fareyi sürükleyerek seç; örneğin yalnız bir linki. ⌘C seçimi kopyalar; metin veya link kaynağı açıksa seçim listeye de eklenir. ⌘Return yapıştırır.
- **Pikselleştirme.** Görselin bir bölümünü iri karelere çevirir. Kopyalanan, yapıştırılan veya dışa aktarılan görselde orada ne yazdığı artık bulunmaz; orijinal, Mac'inde Heybe'de kalır. Parolalar için içi dolu dikdörtgen daha da güvenlidir, çünkü kareler ortalama renkleri korur.
- **Ekran görüntüleri.** "Ekran görüntülerini yönet" açıkken yeni görüntü hemen kopyalanır ve köşede küçük bir kartta görünür: düzenle, metnini al veya bir uygulamaya sürükle. Kart ve otomatik kopyalama Ayarlar → Kaynaklar'dan ayrı ayrı kapatılabilir.
- **Pencere veya alan görüntüsü.** ⌃⌥A'ya bas; bir pencereye tıkla, alan sürükle veya tüm ekran için boş masaüstüne tıkla. Pencere tek başına çekilir: önündeki pencereler, gölgesi ve fare imleci görüntüye girmez. Görüntü kopyalanır ve aynı kartta çıkar.
- **Pencere veya alan kaydı.** GIF için ⌃⌥S'ye, video için ⌃⌥W'ye bas; bir pencereye tıkla, alan sürükle veya tüm ekran için boş masaüstüne tıkla. Seçtiğin pencerenin önündeki diğer pencereler kayda girmez. Durdurmak için kısayola yeniden bas veya menü çubuğundaki süreye tıkla; sınır on dakikadır. GIF veya video kopyalanır, ⌘V ile yapıştırırsın; uzun GIF biraz sürer, hazır olunca kart söyler. Kayıt sessizdir, listeye eklenir; kart öteki biçimi ve kırpmayı da sunar. Kopyalamayı Ayarlar → Kaynaklar'daki "Otomatik kopyala" kapatır. macOS ilk seferde Ekran Kaydı izni ister.
- **Ekran kayıtları.** MP4 ve MOV dosyaları önizlenir, kırpılır ve GIF olarak kopyalanır: ⌘K → GIF olarak kopyala.
- **Geçmiş.** Metin, görsel ve linklerin her birinin kendi süresi vardır: 1, 3, 7, 15 veya 30 gün. Aynı metni yeniden kopyalamak yeni kayıt eklemez, var olanı tazeler.
- **Kurtarma.** Listeden kaldırılan öğeler ⌘Z ile döner. Kütüphane'nin çöp kutusundakiler, sen kalıcı olarak silene kadar geri alınabilir.

### Kütüphane ve önizlemede varsayılan tuşlar

| Tuş | İş |
| --- | --- |
| `P` / `⇧P` / `⌥P` | Sabitle / klasöre sabitle / adlandırıp sabitle |
| `⇧⌘T` | Etiket ekle |
| `F` | Yalnız sabitlenenler |
| `⌘F` | Kütüphanede ara |
| `⌘0`–`⌘3` | Kütüphanede tümü / görseller / metinler / linkler |
| `Space` / `Esc` | Önizlemeyi aç veya kapat / kapat |
| `E` | Metni düzenle |
| `M` / `C` | Görseli işaretle / kırp |
| `⇧⌘C` | Görselde tanınan yazıyı kopyala |
| `⌘O` | Linki tarayıcıda aç |
| `⇧⌘E` | Kopyaları dışa aktar |

İşaretlerken: `V` seç, `B` kalem, `H` fosforlu kalem, `R` dikdörtgen, `O` elips, `A` ok, `D` çizgi, `T` metin, `X` pikselleştir, `⌘Z / ⇧⌘Z` geri al ve yinele, `⌘S` kaydet.

## Yerel arşiv. Açıkça seçilen bağlantılar.

- **Cihazında saklanır.** Geçmiş, klasörler, etiketler, notlar, küçük resimler ve arama dizinleri yerelde kalır. Bulut eşitlemesi yoktur. Gizli öğeler dışında Heybe bunları şifrelemez ve bir parola yöneticisi değildir; neyi kopyalayıp sakladığını sen seç.
- **Görsel ve metin yakalama isteğe bağlıdır.** Açtığında panoda o an duranı atlar. Gizli veya geçici işaretli kopyalar atlanır; yalnız ödeme kartı numarası veya IBAN olan bir kopya hiç kaydedilmez.
- **Nereye bakacağına sen karar verirsin.** Ayarlar → Kaynaklar'da banka veya parola yöneticisi gibi uygulamaları hariç tut ya da menü çubuğundan panoyu bir saat duraklat. O sırada kopyaladıkların sonradan da eklenmez.
- **Gizli öğeler.** Bir API anahtarı veya sunucu parolası için Eylemler'den **İçeriği gizle…** seç. Heybe onu bu Mac'in güvenlik çipiyle şifreler ve yalnız adını gösterir; göstermek, kopyalamak veya yapıştırmak Touch ID ya da Mac parolanı ister. Kurtarma kodunu sakla: Mac'ini değiştirir veya sıfırlarsan tek giriş yolu odur. Yalnız metin ve linkler için, Secure Enclave bulunan Mac'lerde.
- **Yazı tanıma ve görsel arama cihaz üzerinde çalışır.**
- **Link ayrıntıları isteğe bağlı ağ erişimidir.** Açıksa uygulama başlık ve resim için linkin sitesine veya YouTube'a bağlanır. Yerel adresler ve bilinen gizli parametre taşıyan linkler hariçtir.
- **Yapıştırmanın ayrı izni vardır.** ⌘Return asıl metin alanını denetler, güvenli veya değişmiş hedefleri reddeder. Kopyalamak izin istemez.
- **Kendi dosyaların kalır.** Öğe kaldırmak, uygulamanın klasörü dışındaki orijinal görseli silmez.

## Kaynak kodundan derleme ve test

macOS SDK'lı Xcode ve Python 3 gerekir.

```sh
swift package resolve
swift test
# Veya aynı testler, sınıflar paralel:
bash scripts/test-fast.sh
bash scripts/build-community.sh
# İsteğe bağlı çevrimdışı görsel arama modelleri:
CLIPBOARDLINE_BUNDLE_MODELS=1 bash scripts/build-community.sh
# Arayüz denemesi için, sahte verili ayrı uygulama:
bash scripts/build-ui-tests.sh
```

`build-community.sh`, `build/Heybe.app` üretir. Kendi kimliği (`io.github.esatakpunar.heybe`) ve kendi deposu vardır, uygulama içi güncellemesi yoktur; ClipBoardLine geçmişine dokunmaz. İkisi de aynı macOS ekran görüntüsü ayarını yönetebilir; Heybe'yi denemeden önce ClipBoardLine'dan çık.

## Emeği geçenler

Heybe, [ClipBoardLine](https://github.com/orkunisitmak/clipboardline) üzerine kuruludur; o da Alejandro Buján'ın [Tendedero](https://github.com/alejandrobujan/tendedero) projesinin değiştirilmiş bir fork'udur. Telif hakkı ve katkı bildirimleri korunur; iki proje de bu fork'u onaylamış sayılmaz.

- [MIT Lisansı](LICENSE)
- [Üçüncü taraf bildirimleri](THIRD_PARTY_NOTICES.md)
- [Sparkle](https://sparkle-project.org/)
- [Apple MobileCLIP](https://github.com/apple-aiml-research/ml-mobileclip)
