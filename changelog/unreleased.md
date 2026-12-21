# Unreleased (Calon v1.0.3) — Omnime App

Kandidat Android `1.0.3+4` untuk upgrade dari `1.0.2+3`. Belum dipublikasikan.

## Persiapan rilis
- **Versi dan pembaruan**: Nomor versi Android naik ke `1.0.3` (kode `4`). Pemeriksa pembaruan membedakan kandidat ini dari `1.0.2` dan tidak menawarkan rilis dengan versi yang sama. Tag yang rusak tidak dianggap sebagai versi terbaru. Tautan APK harus berasal dari repositori resmi dan cocok dengan tag rilis.
- **Unduhan dan pemutar**: Menutup layar ketika sesi aplikasi sudah berakhir tidak lagi mencoba memperbarui status banner offline yang sudah dilepas.
- **Kelengkapan source**: Kandidat mencakup implementasi Nobar, pengecekan pembaruan, statistik profil, estimasi HLS, aturan Firestore, dan tes regresi. Konfigurasi signing lokal dan output build tidak masuk source kontrol. Aturan Firestore perlu diverifikasi terpisah sebelum dirilis.

## Perbaikan Player & Streaming
- **Tahan layar `2x Speed` (Hold 2x)**: Tahan jari pada area video di mode Portrait maupun Landscape untuk mempercepat pemutaran sementara ke `2x` disertai pill kaca `Kecepatan: 2x >>` beranimasi halus, lalu otomatis kembali ke kecepatan semula saat dilepas.
- **Timer Tidur (Sleep Timer) di Player**: Menambahkan pilihan *Timer Tidur* (`15 / 30 / 60 menit` atau *Akhir episode ini*) pada menu Pengaturan Pemutar dengan indikator hitung mundur di bar atas, yang otomatis menjeda video dan menonaktifkan Auto-Next saat selesai.
- **Video Android**: Player reguler memakai `SurfaceView` untuk stream dan file lokal agar crop `MediaCodec` diterapkan tanpa pemotongan manual di bawah frame ultrawide. Pembaruan posisi tetap memakai `ValueNotifier`.
- **Pemulihan decoder**: Saat decoder 1080p gagal di awal atau di tengah episode, player mencoba 720p sekali per episode dari posisi terakhir. Error koneksi tidak dianggap sebagai error decoder.
- **Posisi dan kecepatan**: Pindah kualitas di dua detik terakhir tidak mengulang episode dari awal. Setelah kembali dari PiP, melepas tahan 2x mengembalikan kecepatan sebelumnya.
- **Timer tidur**: Memilih *Akhir episode ini* membatalkan hitung mundur episode berikutnya. Timer mengikuti pemutar ke PiP mengambang dan kembali, tanpa mengulang durasi. Jika waktu habis saat video dimuat atau kualitas diganti, video tetap dijeda. Timer tidak tersedia di pemutar web.
- **Tampilan Portrait ultrawide lebih utuh**: Video dengan rasio ultrawide (`> 1.85`) otomatis memakai `BoxFit.contain` di mode Portrait agar sisi kiri/kanan frame dan subtitle tidak terpotong.
- **Cooldown tombol Muat Ulang**: Menambahkan jeda 3 detik pada tombol *Muat Ulang* agar tap berulang tidak memicu rate limit server.
- **Perbaikan error `s40: Source error` di ujung episode HLS**: Membatasi seek agar tidak menyentuh segmen kosong `EOF` pada Media3 HLS serta menangani error di 2 detik terakhir tanpa mengulang video otomatis. Tombol *Muat Ulang* tetap tersedia.

## Notifikasi & Deep-Link
- Jika belum masuk, tujuan notifikasi yang valid menunggu login, lalu dibuka sekali. Notifikasi episode lama yang menyertakan tautan detail untuk judul yang sama juga membuka episode yang dimaksud.
- **Perbaikan tap notifikasi tidak merespons**: Menambahkan intent-filter `FLUTTER_NOTIFICATION_CLICK` pada `MainActivity` dan deduplikasi rute cold/warm start.
- **Langsung buka Player saat tap notifikasi episode**: Mengetuk notifikasi *"Episode N sudah tayang"* (dari bar atas HP maupun tab Notif) kini langsung membuka halaman Player pada episode tersebut (`/watch/:id?ep=N`), sedangkan notifikasi digest menuju `/latest`.

## Pencarian, Profile & Tampilan
- Jumlah episode selesai dihitung terpisah dari daftar judul. Riwayat tidak lagi terpotong setelah 25 episode, dan tab Semua tetap menampilkan maksimal empat judul.
- Setelah mencapai 85%, jeda, keluar, atau kembali dari PiP tidak membuat ulang progres aktif. Menit menonton dicatat dari waktu pemutaran tanpa menambahkan durasi satu episode saat seek.
- Cache genre dan pencatatan per sesi dipisah per akun. Statistik server dipakai jika tersedia. Pembaruan genre menggunakan transaksi agar dua perangkat tidak saling menimpa.
- Progres episode berikutnya tetap bisa dilanjutkan meski riwayat episode sebelumnya terlambat masuk. Jika penyimpanan menit setelah episode selesai gagal, aplikasi mencoba lagi saat menyimpan progres akun yang sama selama proses aplikasi masih berjalan.
- **Pencarian instan lebih cepat**: Saran ketikan kini langsung memakai `/anime/suggest` tanpa menunggu `/anime/search`, memangkas waktu tunggu autocomplete dan mengurangi beban request.
- **Penyatuan `Riwayat Tontonan` di Profile**: Menggabungkan *Lanjutkan Menonton* dan *Riwayat Terakhir* di halaman Profile menjadi satu daftar `Riwayat Tontonan` (dibatasi 4 item di tab *Semua* dengan tombol *Lihat semua*, tampil lengkap di tab *Riwayat*, terdeduplikasi lintas varian judul seperti `(CN)`), serta menurunkan batas pencatatan selesai episode dari `92%` ke `85%`.
- **Perbaikan efek "mantul" / teks terbalik & penyeragaman Liquid Glass**: Mengalihkan `LiquidGlassSurface` ke `ImageFilter.blur` native (`TileMode.clamp`) agar tampilan kaca buram di dock, tombol *Batal*, tombol `<`, refresh pill, pill kualitas, dan seluruh bottom sheet (`OmnimeGlassSheetFrame`) tampil seragam dan mulus di seluruh GPU Android (OpenGL ES & Vulkan).
- **Penghapusan glow pada pemilih hari Jadwal Tayang**: Menghapus efek `boxShadow` biru pada tab hari aktif di bagian *Jadwal Tayang* (Home dan tab *Jadwal*) agar tampilan konsisten dengan filter kapsul lainnya.
- **Ukuran unduhan**: Menu *Unduh Episode* memakai ukuran API tanpa probe tambahan jika sudah tersedia. Estimasi HLS diberi label, dicocokkan dengan resolusi, dan tidak memakai asumsi durasi 24 menit.
- **Versi Aplikasi & Sumber API dinamis di Pengaturan**: Bagian *Tentang Omnime* kini membaca `Versi Aplikasi` otomatis dari metadata paket Android, menampilkan `Sumber API` sesuai versi live `https://anime.omnifylabs.sbs/`, dan membuka halaman API saat diketuk.
- **Cek Pembaruan Otomatis (GitHub Releases)**: Aplikasi kini memeriksa rilis terbaru `omnifyproject/omnime-app` secara otomatis saat dibuka (dibatasi tiap 6 jam) maupun manual saat mengetuk *Versi Aplikasi* di Pengaturan, lalu menampilkan sheet Liquid Glass berisi catatan rilis dan tombol unduh APK resmi.
- **Statistik `Ep Selesai` & `Genre Favorit` tersinkron ke Firestore**: Menambahkan baris `Ep Selesai` dan `Genre Favorit` yang menyatu rapi di kartu profil utama, dengan penyimpanan `genreCounts` dan `favoriteGenre` langsung ke Cloud Firestore (`users/{uid}`) sehingga sinkron lintas perangkat.

## Fitur Baru: Nobar (Watch Party) Real-Time
- **Stabilitas Nobar**: Pemutar dan PiP memakai satu sesi WebSocket. Peserta mengikuti jeda, perpindahan posisi, pergantian episode, dan transfer host selama PiP. Saat memuat ulang, posisi mengikuti waktu dan kecepatan putar tanpa memajukan video yang dijeda. Autoplay host disiarkan setelah video siap dan server mengonfirmasi perannya. Pergantian kualitas mengikuti perintah host terakhir. Jika host mengubah kecepatan atau menggeser posisi segera setelah menekan putar atau jeda, peserta tetap menerima status putar yang benar.
- Membuka Nobar menghentikan hitung mundur episode berikutnya di pemutar biasa. Tautan tanpa data sesi kembali ke daftar room.
- **Tab Nobar (`Nonton Bareng`) & Daftar Room Publik**: Menambahkan tab *Nobar* dengan header scrollable, input kode room & tombol *Gabung* bergaya Liquid Glass, pull-to-refresh `OmnimeRefreshGlassPill`, pembaruan daftar room tiap 5 detik hanya saat tab terlihat dan aplikasi aktif, serta pembuatan room publik maupun privat (kode 6 karakter `OMN-XXXXXX`).
- **Pemutar Video Live & Sinkronisasi Otomatis**: Terhubung penuh ke WebSocket real-time `omnify-anime` dengan paritas pemutar standar (`PlayerBufferingHud`, `PlayerResolutionSwitchHud`, gesture kecerahan/volume khusus fullscreen landscape, kunci layar landscape, double-tap `-10s/+10s`, Hold `2x Speed`, Mode Popup PiP dengan koneksi room tetap aktif saat PiP, auto-reconnect saat kembali dari background, serta daftar episode dengan sort `Terlama`/`Terbaru` dan range chip).
- **Live Chat, Indikator Mengetik, Reaksi Emoji & Auto-Transfer Host**: Mendukung obrolan real-time beranimasi, indikator pengetikan 3 titik, animasi reaksi emoji melayang, daftar peserta dengan status sinkronisasi & latensi (`ms`), serta perpindahan otomatis peran Host ke peserta paling lama apabila Host keluar.
- **Perbaikan ikon urut episode (`Terlama`/`Terbaru`)**: Mengganti karakter emoji `↕️` pada tombol urut episode di halaman Detail, Player, dan Nobar dengan ikon vektor `LucideIcons.arrow_up_down`.
