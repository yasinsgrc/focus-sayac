# Play yayın paketi — Odaq

SPEC.md Faz 15 / ROADMAP madde 9. Mağaza **metinleri** burada tekrarlanmaz:
tek kaynak `docs/play/STORE_LISTING.md`. Bu belge, o metinlerin
hangi Console alanına gireceğini, imzalamayı, yayın komutlarını ve yayından
önce elle yapılması gereken işleri tutar.

---

## 1. Sürüm numarası

`pubspec.yaml` → `version: 1.0.0+2`. `versionName` = `1.0.0`,
`versionCode` = `2` (Gradle bunları `flutter.versionName/versionCode`
üzerinden okur, `android/app/build.gradle.kts`). Her Play yüklemesinde
`versionCode` artmalı — aynı numara ikinci kez kabul edilmez.

## 2. İmzalama

Anahtar deposu ve parolalar depoya girmez: `key.properties` ile `*.p12`,
`*.jks`, `*.keystore` hem kökte hem `android/.gitignore`da yoksayılıyor.

```bash
# 1) Anahtar deposu (bir kez üret ve YEDEKLE — kaybolursa uygulama
#    bir daha güncellenemez; Play App Signing kaydı buna bağlanır).
#    PKCS12: JKS için keytool "proprietary format" uyarısı veriyor.
cd android
keytool -genkey -v -keystore focussayac-release.p12 -storetype PKCS12 \
  -keyalg RSA -keysize 2048 -validity 10000 -alias focussayac

# 2) Parolaları gir
cp key.properties.example key.properties   # sonra doldur
```

`android/app/build.gradle.kts` `key.properties` varsa `release` imza
yapılandırmasını ondan kurar, yoksa **debug** anahtarına düşer. Debug imzalı
bir çıktı Play'e yüklenemez — Console reddeder. Yüklemeden önce doğrula:

```bash
# Çıktının debug anahtarıyla imzalanmadığını gör (CN=Android Debug ÇIKMAMALI)
keytool -printcert -jarfile build/app/outputs/bundle/release/app-release.aab
```

## 3. Yayın derlemesi

```bash
flutter build appbundle --release
```

Android release derlemesi gerçek geçiş reklamı birimini kendisi seçer
(`lib/services/ads/ad_unit_ids.dart`); App ID manifest'te. Elle dağıtılan test
APK'sı bunun yerine test birimiyle derlenir (kendi reklamına tıklamamak için):

```bash
flutter build apk --release --dart-define=ADMOB_INTERSTITIAL_ANDROID=ca-app-pub-3940256099942544/8691691433
```

## 4. Console alanları

Ad, kısa ve tam açıklama, sürüm notu: `docs/play/STORE_LISTING.md`.
Gizlilik politikası: `https://yasinsgrc.github.io/odaq/gizlilik.html`
(kaynak `docs/play/gizlilik/gizlilik.html`). Kategori: Eğitim.

## 5. Görseller

| Öğe | Ölçü | Dosya |
| --- | --- | --- |
| Uygulama simgesi | 512×512 | `docs/play/assets/icon_512.png` |
| Tanıtım görseli | 1024×500 | `docs/play/store/feature_graphic_1024x500.png` |
| Telefon ekran görüntüleri | 1080×1920 | `docs/play/store/0{1..7}_*.png`, dosya sırasıyla |

Ham görüntüler gerçek telefondan, `docs/play/assets/ham/` (durum çubuğu ve
operatör adı silinmiş). Yeniden üretme: `python tool/generate_store_mockups.py`.
`07_istatistik` tek günlük veriyle çekildi; geçmiş dolunca yenilenmeli.

## 6. Veri güvenliği formu

Google Mobile Ads SDK'nın kendi beyanına göre
(<https://developers.google.com/admob/android/play-data-disclosure>).
Hepsi toplanıyor **ve** paylaşılıyor; amaç: reklamcılık, analiz, sahtekârlığı önleme.

- Yaklaşık konum (IP adresinden)
- Uygulama etkileşimleri
- Tanılama bilgileri (performans, kilitlenme)
- Cihaz veya diğer kimlikler (reklam kimliği)

Aktarımda şifreli: evet. Hesap yok. Sınavlar, seanslar ve rozetler cihazda
kaldığı için "toplanan veri" değil.

## 7. Yayın öncesi kontrol listesi

- [ ] `flutter analyze` 0 hata / 0 uyarı
- [ ] `flutter test` tamamı geçiyor
- [ ] `versionCode` bir önceki yüklemeden büyük
- [ ] `key.properties` dolu, çıktı debug anahtarıyla imzalanmamış (§2)
- [ ] Gerçek AdMob birim kimlikleri `--dart-define` ile verildi (§3)
- [ ] Manifest'teki AdMob `APPLICATION_ID` gerçek hesabınki
- [ ] Gizlilik sayfası yayında ve `docs/play/gizlilik/gizlilik.html` ile aynı
- [ ] Veri güvenliği formu §6'ya göre dolduruldu
- [ ] Simge + feature graphic + 5 ekran görüntüsü Console'a yüklendi
      *(dosyalar hazır ve depoda — §5; kalan iş yalnızca yükleme)*
- [ ] Sürüm notu girildi (§4)
- [ ] Odak ekranı `--profile` modda sürekli 60 fps (ROADMAP madde 8, cihaz)
- [ ] İç test kanalında bir cihazda kurulup açıldı
