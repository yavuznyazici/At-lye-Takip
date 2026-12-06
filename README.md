# Atölye Takip

Flutter tabanlı, çevrimdışı çalışan günlük atölye kayıt uygulaması.

## Özellikler
- Açık arızalar: ekipman bilgisi, açıklama, konum ve oluşturulma tarihi
- Açıklama zorunluluğu; açık arızalarda konum da zorunludur
- Ekipman bilgisi 3 karakter veya daha kısaysa kayıt engellenir
- Bekleyen işler ve tamamlanan işler yalnızca açıklama ile girilir
- Tamamlanan işler ertesi gün otomatik arşive taşınır; günlük JPG raporunda yalnızca o gün tamamlanan işler görünür
- Arşiv ekranında eski tamamlanan işler incelenebilir
- Kişisel notlar JPG raporuna dahil edilmez
- Kayıt düzenleme, silme ve işi tamamlandı olarak işaretleme
- Günlük JPG raporu paylaşımı
- SQLite ile cihazda yerel veri saklama

## Kurulum ve APK
1. ZIP dosyasını açın.
2. Proje dosyalarını GitHub deposuna yükleyin.
3. GitHub Actions sekmesinden iş akışını çalıştırın.
4. Başarılı çalıştırmanın Artifacts bölümünden APK dosyasını indirin.
