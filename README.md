# Atölye Takip

Flutter tabanlı, çevrimdışı çalışan günlük atölye kayıt uygulaması.

## İlk kurulum
1. ZIP dosyasını açın.
2. Proje klasörünü GitHub deposuna yükleyin.
3. GitHub Actions sekmesinden **Build Atolye Takip APK** iş akışını çalıştırın.
4. Başarılı çalıştırmanın Artifacts bölümünden `atolye-takip-release-apk` dosyasını indirin.
5. ZIP içinden `app-release.apk` dosyasını Android cihaza kurun.

## Özellikler
- Açık arıza kayıtları (ekipman/başlık, açıklama, konum, oluşturulma tarihi)
- Bekleyen işler
- Tamamlanan işler
- Kişisel notlar
- SQLite ile cihazda yerel veri saklama
- Kayıt düzenleme, silme ve işi tamamlandı olarak işaretleme
- Günlük JPG raporu paylaşma
- Tamamlanan eski işleri arşivleme

## JPG raporu
Açık arıza satırında ekipman adı solda kalın; konum ve oluşturulma tarihi sağda küçük gri yazıyla aynı satırda gösterilir. Kişisel notlar günlük rapora dahil edilmez.
