# Library keyboard guide / Library klavye rehberi

Keys below are defaults and can be changed or disabled in Settings → Keyboard
shortcuts. Control+Tab uses Control because Command+Tab switches apps on macOS.

## Türkçe

Library açılınca geçerli seçim korunur; seçim yoksa ilk sonuç seçilir ve sonuçlar
klavye odağını alır. Oklar seçili kartı ekrana getirir. Üst/alt satır sınırında
seçim zıplamaz. Metin kutusunda yazarken harf kısayolları ve düzenleme tuşları
metne aittir; P veya S yazmak içeriği sabitlemez ya da silmez.

| İşlem | Tuşlar |
| --- | --- |
| Kartlar arasında gezin | ←/→; gridde ↑/↓ aynı sütundaki satıra, listede önceki/sonraki öğeye |
| Çoklu seçim | Shift+ok; ⌘+A tüm sonuçlar |
| İlk / son sonuç | ⌘+← / → |
| Dokuz öğe önce / sonra | Option+← / → |
| Bölme değiştir | F6 / Shift+F6 veya Control+Tab / Control+Shift+Tab |
| Arama | ⌘+F; ↓, Enter veya Esc ile sorguyu koruyup sonuçlara dön |
| Önizleme | Space; kapatmak için Esc veya Space |
| Kopyala / önceki uygulamaya yapıştır | Enter veya ⌘+C / ⌘+Enter |
| Sabitle / sabitlenenleri göster | P / F |
| İsim verip sabitle | Option+P; çoklu seçimde Enter ile sıradaki, Esc ile çık |
| Klasöre ekleyip sabitle | Shift+P; oklar ve Enter ile klasör seç |
| Etiketler | ⌘+Shift+T |
| Metni düzenle / görsel işaretle / kırp | E / M / C |
| Yeni not / yeni klasör | ⌘+N / ⌘+Shift+N |
| Çöp’e taşı | S, Delete veya ⌘+Backspace |
| Son Çöp’e taşıma işlemini geri al | Backspace veya ⌘+Z |
| Diğer işlemler | ⌘+K Actions; yazarak bul, ↑/↓ ve Enter ile çalıştır |

F6 sırası açık bölmelerde kenar çubuğu → sonuçlar → ayrıntılar → arama.
Gizli ayrıntılar atlanır. Kenar çubuğunda ↑/↓ kapsamı değiştirir; Enter veya →
sonuçlara geçer. Kapalı klasörde ilk → alt klasörleri açar. Tab/Shift+Tab ile
buton, seçim kutusu ve alanlar arasında normal şekilde dolaşılabilir.
Ayrıntılarda Esc taslağı kaydedip sonuçlara döner; kaydetme başarısızsa taslak
ve odak korunur. Actions içinden kapsam/tür, görünüm, sıralama, arama modu,
klasör/etiket oluşturma, yeniden adlandırma, kaldırma, Çöp’ten geri
yükleme, Kalıcı olarak sil ve Çöp Kutusu’nu boşalt işlemlerine ulaşılır.

Library önizlemesinde oklar, ilk/son ve sayfa kısayolları aynı sonuçlar içinde
ilerler; içerik türü değişse de pencere açık kalır. S sonrası sonraki öğe gelir;
son öğe de Çöp’e giderse açık pencerede Geri Al sunulur. Backspace geri getirir.
Görsel işaretlerken ⌘+Z çizimi geri almaya devam eder; metin düzenlerken
normal metin düzenleme ve geri alma tuşları korunur.

Enter ile Library’den kopyalamak Library’yi açık tutar. Askıda/askı
önizlemesinde Enter’ın kopyalayıp kapatma ve önceki uygulamaya odak döndürme
akışı korunur. Kısayolla Çöp’e taşıma kalıcı silme değildir; Çöp görünümünde de S, Delete ve
⌘+Backspace hiçbir şeyi kalıcı silmez. Kalıcı olarak sil ve Çöp Kutusu’nu
boşalt yalnızca menülerden ve Actions’tan çalışır, silinecek
öğe sayısını söyleyen bir onay ister.

## English

Opening Library preserves a valid selection or selects the first result and
focuses the content. Arrows navigate spatially in grid view and by item in list
view; Shift extends a range. Command+arrows jump to either end and
Option+arrows advance nine items. Command+A selects all matching results.

F6/Shift+F6 or Control+Tab/Control+Shift+Tab cycles visible sidebar, content,
details and search. Sidebar arrows change scope; Right expands a collapsed
folder, otherwise Right or Enter enters content. Native Tab navigation remains
available for controls. Command+F focuses search; Down, Return or Escape
commits the pending query and returns to the matching results without clearing
it. Text fields retain native caret, selection, copy and undo behavior.

Space previews; Enter or Command+C copies; Command+Enter invokes
the existing paste-to-previous-app flow. P pins, F filters pinned items, Option+P
names and pins sequentially, Shift+P opens the keyboard folder picker and
Command+Shift+T edits tags. E edits text, M opens image markup and C
opens image crop. Command+N creates a note and Command+Shift+N
creates a folder. Escape leaves details only after drafts save successfully.

S, Delete or Command+Backspace moves selection to recoverable Trash and
selects the next surviving item. Backspace or Command+Z undoes the last
Trash batch in this running app. Image markup undo and native text undo retain
priority while editing. Preview stays open across mixed-content navigation,
deletions, an empty result and undo. Library copy keeps Library open; shelf copy
retains its existing dismissal and returned-focus behavior.

Command+K opens Actions: search, arrows and Enter reach scope/type,
view/sort/search modes, folder/tag management, membership removal, Trash recovery, Delete permanently and Empty Trash. The
app confirms those two with the number of items they erase, and S, Delete or
Command+Backspace never delete permanently, also in Trash. This is also the fallback when a function key
is intercepted by the OS or the keyboard requires Fn.

## Persistence and OS integration

Trash undo is an in-memory bounded journal; Trash itself persists across app
restarts and remains restorable from its Library scope. Undo refuses to overwrite
records changed after the captured batch. macOS revalidates against its durable
store on mutation. No extra
permissions, global keyboard preference changes or agent server are introduced.
