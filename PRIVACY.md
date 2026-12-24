# Privacy / Gizlilik

## English

Heybe keeps the clipboard items it captures and the library you organize on your computer. There is no Heybe cloud account or cross-device history synchronization. Text, image OCR and semantic image queries are processed locally. The source does not include analytics or a service that uploads your history.

### What is stored

History and library records can include copied text, image files, URLs, custom names, pins, folders, tags, link titles/thumbnails, OCR text and derived search vectors. Images may refer to original files you selected or to private copies made by the app. Search indexes are derived data but can still reveal the content of your history. Trash and recovery copies may remain after an item leaves the list; deleting a history row is not a secure erase of every original, export or backup.

The macOS library uses a local SQLite database and files restricted to the current user. These files are not encrypted by Heybe. Your operating system's account permissions, disk encryption and backup settings remain relevant. Avoid treating the app as a secret manager. A saved API key is still a key, even when you give its card a friendly name.

Heybe uses `~/Library/Application Support/Heybe/Screenshots/` and preferences under `io.github.esatakpunar.heybe`. It does not import or change the history of ClipBoardLine, the app it is based on. Keep the apps' global shortcuts distinct if both are running.

### Capture and network choices

- Image and text clipboard capture are separate controls and are opt-in. Recognized private clipboard markers are skipped; not every application marks confidential data. A copy consisting only of a checksum-valid payment card number or IBAN is skipped; the same value inside longer text is kept. Beyond that, the watcher cannot infer that an arbitrary value is a password or token.
- You can exclude apps from clipboard capture and pause capture for an hour. macOS does not tell which app wrote to the clipboard, so Heybe goes by the app in front at the time of the copy; a small helper window that opens over another app can be missed. Neither setting affects screenshots saved as files.
- While Heybe handles screenshots, each new screenshot is also put on the clipboard, where other apps can read it and macOS may share it with your other devices. Turn off "Copy automatically" in Settings → Sources to avoid this.
- Protected items are the exception to the unencrypted files above. Their content is encrypted with a key held by the Mac's Secure Enclave, which needs Touch ID or the Mac password, and with your recovery code. Their names, notes, folders and tags are not encrypted. Hiding an item removes its readable content from Heybe's files, but earlier copies can remain in backups, other clipboard apps and unused disk space. An opened item is readable by the app you paste into and, for up to 30 seconds, by programs that read the clipboard.
- To teach the panel's keys, Heybe stores how often you used each key, up to three, and how often its tip was shown. It stores no times and no content, and sends nothing. Turn it off with "Teach shortcuts" in Settings → Keyboard shortcuts.
- Standalone URL capture and link enrichment are separate settings. Link enrichment is off by default. If you enable it, enrichment can request the saved URL from its website. YouTube previews use YouTube's public oEmbed/thumbnail services. Those services can see the request and your network address. Disable link previews to avoid these requests.
- macOS automatic metadata requests require HTTPS and reject credentials, known secret query parameters and private/reserved network destinations. Each DNS result and redirect is checked; connections use the checked IP with the original hostname for TLS validation. Preview HTML is not executed. A blocked or unsupported preview leaves the saved link available to open yourself.
- Model-free macOS source builds retain local Vision OCR. Adding semantic image search models is optional: `CLIPBOARDLINE_BUNDLE_MODELS=1 bash scripts/build-community.sh`. This downloads pinned assets from Apple/GitHub/Hugging Face at **build time**. A normal source build does not download these models. Once bundled, model inference is local.
- Downloaded releases check for updates at launch and every hour by reading a signed file from `esatakpunar.github.io`, hosted by GitHub. If you choose to update, the new version is downloaded from GitHub. GitHub can see your network address and the app's name and version; no clipboard content, history or system profile is sent. Turn checks off in Settings → Updates. Copies you build yourself make no update checks.
- Installing the application or building its source does not itself send clipboard contents to the project maintainers. Opening a URL or pasting/exporting content explicitly gives that content to the chosen application or service.

## Türkçe

Heybe yakaladığı pano öğelerini ve düzenlediğiniz kütüphaneyi bilgisayarınızda saklar. Heybe bulut hesabı veya cihazlar arasında geçmiş senkronizasyonu yoktur. Metin, görsellerde OCR ve anlamsal görsel arama sorguları yerelde işlenir. Kaynakta geçmişinizi yükleyen bir analiz veya telemetri servisi bulunmaz.

Geçmiş; metin, görsel, URL, verdiğiniz isim, sabitleme, klasör, etiket, link başlığı/thumbnail'i, OCR metni ve arama vektörlerini içerebilir. Arama indeksleri de içerik hakkında bilgi taşır. Listeden kaldırılan bir öğenin orijinali, dışa aktarılmış kopyası, çöpü veya yedeği kalabilir; geçmişten silmek güvenli veri imhası değildir.

macOS'taki veritabanı ve dosyalar kullanıcıya özel izinlerle saklanır, ancak uygulama tarafından şifrelenmez. İşletim sistemi hesap izinleri, disk şifrelemesi ve yedekleme tercihleri önemini korur. Uygulamayı parola kasası olarak kullanmayın; bir API anahtarına isim vermek onu hassas olmaktan çıkarmaz.

Heybe `~/Library/Application Support/Heybe/Screenshots/` klasörünü ve `io.github.esatakpunar.heybe` ayar alanını kullanır. Temel aldığı ClipBoardLine uygulamasının geçmişini içe aktarmaz veya değiştirmez.

- macOS'ta görsel ve metin yakalama ayrı, isteğe bağlı ayarlardır. Bilinen özel pano işaretleri atlanır; her uygulama hassas içeriği işaretlemez.
- Uygulamaları pano yakalamasından hariç tutabilir ve yakalamayı bir saat duraklatabilirsiniz. macOS panoya hangi uygulamanın yazdığını bildirmediği için Heybe kopyalama anında öndeki uygulamaya bakar; başka bir uygulamanın üstünde açılan küçük yardımcı pencereler gözden kaçabilir. İki ayar da dosya olarak kaydedilen ekran görüntülerini etkilemez.
- Heybe ekran görüntülerini yönetirken her yeni görüntü panoya da konur; diğer uygulamalar okuyabilir ve macOS diğer cihazlarınızla paylaşabilir. İstemiyorsanız Ayarlar → Kaynaklar'da "Otomatik kopyala"yı kapatın.
- Gizli öğeler yukarıdaki şifrelenmemiş dosyaların istisnasıdır. İçerikleri, Mac'in Secure Enclave çipindeki, Touch ID veya Mac parolası isteyen bir anahtarla ve kurtarma kodunuzla şifrelenir. Adları, notları, klasörleri ve etiketleri şifrelenmez. Gizleme, okunabilir içeriği Heybe'nin dosyalarından kaldırır; önceki kopyalar yedeklerde, başka pano uygulamalarında ve diskin kullanılmayan alanlarında kalabilir. Açılan bir öğeyi yapıştırdığınız uygulama ve en çok 30 saniye boyunca panoyu okuyan programlar görebilir.
- Panelin tuşlarını öğretmek için Heybe her tuşu kaç kez kullandığınızı (en fazla üçe kadar) ve ipucunun kaç kez gösterildiğini saklar. Zaman veya içerik saklamaz, hiçbir yere göndermez. Ayarlar → Klavye kısayolları'ndaki "Kısayolları öğret" ile kapatabilirsiniz.
- Link yakalama ve link önizlemesi ayrı ayarlardır. Önizleme varsayılan olarak kapalıdır. Açarsanız ilgili siteye veya YouTube'a ağ isteği gönderebilir; istemiyorsanız kapalı bırakın.
- macOS'taki otomatik metadata HTTPS gerektirir; kimlik bilgilerini, bilinen hassas sorgu alanlarını ve özel/rezerve ağ adreslerini reddeder. DNS cevapları ve yönlendirmeler denetlenir; bağlantı denetlenmiş IP'ye, TLS doğrulaması özgün alan adına göre yapılır. Önizleme HTML'i çalıştırılmaz. Önizleme engellenirse kaydettiğiniz link kendiniz açabilmeniz için korunur.
- Standart kaynak derlemesinde model indirilmez; yerel Vision OCR çalışır. `CLIPBOARDLINE_BUNDLE_MODELS=1` ile anlamsal arama modellerini seçerseniz derleme sırasında sabitlenmiş Apple/GitHub/Hugging Face dosyaları indirilir. Paketlenmiş modeller çalışma sırasında yerelde kullanılır.
- İndirilen sürümler açılışta ve saatte bir `esatakpunar.github.io` adresindeki (GitHub barındırır) imzalı dosyayı okuyarak güncelleme denetler. Güncellemeyi seçerseniz yeni sürüm GitHub'dan indirilir. GitHub ağ adresinizi, uygulamanın adını ve sürümünü görebilir; pano içeriği, geçmiş veya sistem profili gönderilmez. Denetimi Ayarlar → Güncellemeler'den kapatabilirsiniz. Kendi derlediğiniz kopyalar güncelleme denetlemez.
