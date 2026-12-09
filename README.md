# Omnime

Aplikasi Android buat nonton anime, donghua, dan film. Dibangun pakai Flutter, datanya
ambil dari API Omnify Anime, dan login-nya pakai akun Google lewat Firebase.

![Layar utama Omnime](docs/screenshots/01-home.png)

## Apa ini

Omnime itu cuma sisi tampilan. Semua katalog, pencarian, jadwal rilis, dan link streaming
diambil dari backend API. Jadi app ini ringan, dan kontennya selalu ikut apa yang ada di
server. Kamu bisa pakai API yang sudah ada, atau arahkan ke backend sendiri kalau kamu punya.

Repo ini isinya kode Flutter dan konfigurasi Android. Tidak ada video yang di-host di sini.
App ini pemutar dan penjelajah, bukan tempat menyimpan file.

## Fitur

- Beranda dengan sorotan mingguan, daftar lanjut tonton, dan jadwal rilis hari ini.
- Katalog anime, donghua, dan film. Di tab film ada filter Semua, Anime, dan Film, jadi
  kamu bisa pisahkan film anime dari film biasa.
- Pencarian dengan saran judul, plus filter genre.
- Pemutar video dengan pilihan server dan kualitas, kontrol gestur, dan mode Picture in Picture.
- Unduhan episode ke penyimpanan aplikasi buat ditonton offline.
- Jadwal tayang mingguan per hari.
- Profil dengan daftar simpanan dan riwayat tonton, tersimpan di Firestore per akun.
- Notifikasi episode baru.
- Deteksi VPN dan proxy. Backend hanya mau melayani koneksi langsung, jadi app menolak jalan
  lewat VPN atau alat sadap seperti Reqable.

## Tampilan

| Beranda | Film | Detail |
|---|---|---|
| ![](docs/screenshots/01-home.png) | ![](docs/screenshots/02-movies.png) | ![](docs/screenshots/03-detail.png) |

| Pemutar | Jadwal | Profil |
|---|---|---|
| ![](docs/screenshots/04-player.png) | ![](docs/screenshots/05-jadwal.png) | ![](docs/screenshots/06-profile.png) |

## Cara kerjanya

1. Kamu login pakai Google. Firebase mengembalikan ID token.
2. Tiap permintaan ke API membawa dua hal: header `X-App-Id` (identitas app) dan
   `Authorization: Bearer <ID token>` (identitas kamu).
3. Backend memverifikasi token itu, lalu mengembalikan data. Link video dibungkus token
   bertanda tangan yang cuma berlaku sebentar, jadi URL mentah tidak pernah terbuka.

Ringkasnya, app tidak menyimpan rahasia apa pun. Akses diatur di server.

## Yang kamu butuhkan

- Flutter SDK 3.12 atau lebih baru, plus Android SDK.
- Satu akun Google buat login saat testing.
- API key Omnime. Ambil lewat bot Telegram, lihat langkah di bawah.
- Firebase project sendiri (gratis) kalau kamu mau build versi kamu.

## Mulai cepat

### 1. Siapkan tools

Pasang Flutter, lalu cek semuanya beres:

```bash
flutter doctor
```

Kalau ada tanda silang merah di bagian Android toolchain, beresin dulu sebelum lanjut.

### 2. Ambil API key

Buka Telegram, cari **@omnifylabs1_bot**, lalu mulai percakapan. Ikuti instruksinya buat
dapat API key. Simpan key itu, nanti dipakai backend buat mengenali app kamu.

### 3. Setup Firebase dari nol

Bagian ini yang paling sering bikin orang nyerah, jadi ikuti pelan-pelan.

1. Buka [console.firebase.google.com](https://console.firebase.google.com), buat project baru.
2. Di dalam project, klik ikon Android buat menambah app. Isi package name dengan
   `com.omnifylabs.anime.app`. Kalau kamu ganti package name, sesuaikan juga di
   `android/app/build.gradle`.
3. Unduh `google-services.json`, taruh di `android/app/google-services.json`.
4. Nyalakan **Authentication**, buka tab Sign-in method, aktifkan **Google**.
5. Daftarkan sidik jari sertifikat (SHA-1) biar Google Sign-In jalan. Ambil SHA-1 dengan:

   ```bash
   cd android && ./gradlew signingReport
   ```

   Salin nilai SHA-1, tempel di Firebase Console pada pengaturan app Android, lalu tambahkan.
6. Nyalakan **Cloud Firestore**, buat database mode production.
7. Pasang aturan keamanan dari repo ini:

   ```bash
   firebase deploy --only firestore:rules
   ```

   File `firestore.rules` di repo ini sudah mengunci tiap user ke dokumennya sendiri. Jangan
   diganti dengan aturan longgar.

Kalau kamu pakai FlutterFire CLI, satu perintah ini juga bisa sekaligus mengisi
`lib/firebase_options.dart` dengan project kamu:

```bash
dart pub global activate flutterfire_cli
flutterfire configure
```

### 4. Pasang konfigurasi di app

App membaca beberapa nilai dari `--dart-define`. Default-nya sudah menunjuk ke API dan app
Omnime, jadi kalau kamu cuma coba-coba, kamu bisa langsung jalan. Kalau pakai backend atau
app id sendiri, timpa seperti ini:

```bash
flutter run \
  --dart-define=OMNIFY_BASE_URL=https://api-kamu.example.com \
  --dart-define=OMNIFY_APP_ID=app_xxxxxxxxxxxx \
  --dart-define=GOOGLE_SERVER_CLIENT_ID=xxxx.apps.googleusercontent.com
```

Nilai default ada di `lib/core/config/app_config.dart`. `GOOGLE_SERVER_CLIENT_ID` diambil dari
Firebase Console, bagian Google Sign-In, kolom Web client ID. Isi ini biar token Google
diterima backend.

### 5. Jalanin di HP

Colok HP dengan USB debugging aktif, lalu:

```bash
flutter devices
flutter run
```

### 6. Build APK rilis

```bash
flutter build apk --release
```

Hasilnya ada di `build/app/outputs/flutter-apk/app-release.apk`. Buat naik ke Play Store atau
dibagikan, tanda tangani dengan keystore kamu sendiri. Jangan pernah commit file keystore atau
`key.properties`, keduanya sudah masuk `.gitignore`.

## Setup pakai AI agent, tanpa ngoding

Kalau kamu tidak nyaman dengan terminal, kamu bisa menyuruh AI agent (misalnya Claude Code,
Cursor, atau Hermes) mengerjakan langkahnya. Kamu tetap butuh Flutter terpasang, tapi sisanya
bisa diarahkan lewat obrolan.

Tempel prompt ini ke agent, ganti bagian dalam kurung dengan punyamu:

> Saya mau build aplikasi Flutter di folder ini menjadi APK Android. Tolong bantu saya
> langkah demi langkah. Pertama, cek apakah Flutter dan Android SDK sudah siap dengan
> `flutter doctor`, dan jelaskan apa yang perlu saya pasang kalau ada yang kurang. Kedua,
> saya sudah punya `google-services.json` dari Firebase dan saya taruh di
> `android/app/google-services.json`. Tolong pastikan konfigurasinya terbaca. Ketiga, saya
> punya API key Omnime dari bot Telegram @omnifylabs1_bot. Tolong jalankan aplikasinya dengan
> `flutter run`, lalu bantu saya kalau ada error. Terakhir, tolong build APK rilis dengan
> `flutter build apk --release` dan beri tahu lokasi file APK-nya. Jangan ubah logika
> aplikasi, cukup bantu setup dan build. Jangan pernah menulis password atau kunci rahasia
> apa pun ke dalam kode.

Agent akan menjalankan perintah, membaca pesan error, dan memberi tahu apa yang harus kamu
tekan atau isi. Kamu tidak perlu mengetik perintah sendiri, cukup jawab pertanyaannya.

Dua hal yang tetap harus kamu lakukan sendiri, karena menyangkut akun: membuat project
Firebase dan mengambil API key dari bot Telegram. Sisanya bisa diurus agent.

## Kredensial dan keamanan

Semua yang tampak seperti kunci di dalam kode adalah pengenal publik, bukan rahasia. Kunci API
Firebase untuk Android memang ditanam di app, tugasnya cuma menandai project, bukan memberi
akses admin. `X-App-Id` juga cuma identitas app, tidak berguna tanpa token login yang valid.

Yang tidak pernah ada di repo ini: service account Firebase, private key, `API_KEY_SECRET`,
`STREAM_TOKEN_SECRET`, keystore, dan data pengguna. Detail lengkapnya ada di
[SECURITY.md](SECURITY.md), termasuk cara melaporkan celah.

Kalau kamu fork proyek ini, jangan pakai project Firebase milik orang lain. Jalankan
`flutterfire configure` supaya dapat konfigurasi untuk project kamu sendiri.

## FAQ

**Kenapa harus login Google?**
Backend memakai token Firebase buat tahu siapa yang minta data, dan buat membatasi pemakaian
per akun. Tanpa login, server tidak bisa membedakan kamu dari pengguna lain.

**Kenapa app menolak jalan waktu VPN aktif?**
Server hanya melayani koneksi langsung ke API-nya. Ini batasan dari sisi backend, bukan bug
app. Matikan VPN atau alat intersepsi lalu coba lagi.

**Data saya disimpan di mana?**
Daftar simpanan, riwayat, dan progres tonton disimpan di Firestore, di bawah dokumen akun
kamu sendiri. Pengguna lain tidak bisa membacanya karena aturan keamanan mengunci per uid.

**Kenapa katalog kadang kosong atau lambat?**
Data diambil dari beberapa sumber upstream. Saat sumbernya lambat, app menampilkan cache
terakhir supaya tetap ada yang bisa dibuka. Coba tarik untuk muat ulang.

**Bisa dipakai tanpa internet?**
Hanya episode yang sudah kamu unduh. Sisanya butuh koneksi ke API.

## Lisensi dan penggunaan

Lisensi final akan dipilih di halaman repo GitHub (misalnya MIT). Sampai itu ditetapkan,
anggap proyek ini untuk pemakaian pribadi dan untuk diubah sesuai kebutuhan.

Proyek ini tidak untuk dijual ulang sebagai produk. Kamu boleh pakai sendiri, belajar
darinya, dan memodifikasinya. Kamu tidak boleh menjualnya kembali apa adanya, atau
mengklaimnya sebagai buatanmu.

App ini tidak berafiliasi dengan penyedia konten mana pun, dan tidak menyimpan atau
mendistribusikan file video. Semua hak konten tetap milik pemiliknya masing-masing. Kamu
bertanggung jawab atas cara kamu memakainya.
