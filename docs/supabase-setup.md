# Setup penyimpanan tontonan

Firebase Auth dan FCM tetap dipakai. Firestore menyimpan profil dan statistik. Supabase hanya mengambil alih bookmark, progres, dan riwayat akun yang sudah selesai migrasi.

## Siapkan staging

1. Daftarkan **project Firebase yang benar** di Supabase Third-Party Auth. Untuk self-host, pastikan hanya issuer/audience proyek tersebut yang diterima sebelum mengaktifkan Data API.
2. Untuk database baru, jalankan [skema dasar](../supabase/schema.sql). Untuk database existing yang sudah memakai skema itu, **jangan jalankan ulang skema dasar**. Jalankan [migrasi ordering](../supabase/migrations/20261222000100_watch_ordering.sql), lalu [migrasi cutover](../supabase/migrations/20261222000200_watch_cutover.sql) dengan akun pengelola database. Terapkan kedua migrasi bersama perubahan Firestore Rules dalam rencana rollout yang diuji di staging terlebih dahulu.
3. Build klien dengan `SUPABASE_URL` HTTPS dan `SUPABASE_ANON_KEY` berisi publishable/anon key. Jangan masukkan service-role key ke APK. Tanpa kedua define itu, hanya akun non-cutover yang memakai Firestore.

Migrasi cutover mematikan write tabel langsung pada klien Supabase lama. Pastikan akun beta punya jalur upgrade ke build kompatibel sebelum mengaktifkannya. Firestore Rules membiarkan klien lama membaca arsip watch data setelah cutover, tetapi menolak penulisannya. Jangan menjanjikan sinkronisasi di klien lama untuk akun tersebut.

## Pindahkan akun secara bertahap

1. Cadangkan ketiga koleksi. Pilih sumber data resmi akun sebelum mengubah routing. Untuk akun yang sudah pernah menulis di beta Supabase, periksa salinan mana yang terbaru, termasuk penghapusan. Data lama saja tidak bisa membuktikan bookmark mana yang sengaja dihapus.
2. Pastikan tidak ada penghapusan riwayat Firestore yang masih berjalan. Di Firestore, dengan akses admin, buat dokumen `watch_store_cutovers/<uid>`. Keberadaan dokumen membekukan semua write klien pada tiga koleksi Firestore untuk UID itu. Pastikan klien lama memang ditolak sebelum mulai menyalin. Migrasi tidak menyalin cache lokal atau write Firestore yang belum diakui server.
3. Untuk akun **Firestore-only**, buat row `public.watch_migrations` dengan `user_id` itu dan `status = 'importing'`. Klien kompatibel membaca halaman Firestore REST dengan token akun dan urutan ID dokumen. REST tidak membawa overlay write lokal dari SDK. Verifikasi dari staging bahwa konfigurasi Firebase mengizinkan panggilan REST ini. RPC menyimpan halaman dan cursor dalam satu transaksi, lalu mengubah status menjadi `ready` hanya setelah tiga koleksi selesai. Selama proses ini klien menunggu; kegagalan tidak mengaktifkan writer lain. Batas 100/10/60 hanya berlaku pada daftar yang ditampilkan, bukan data yang dipindahkan.
4. Untuk akun **beta yang memakai Supabase**, pertahankan salinan Supabase yang sudah direkonsiliasi dan catat row `status = 'ready'` lewat admin. Jangan impor Firestore tanpa rekonsiliasi penghapusan, meskipun tabel Supabase terlihat kosong.
5. Bandingkan jumlah dan contoh isi tiap koleksi, lalu uji dua perangkat, instal ulang, dan klien lama. Jangan memperluas kelompok akun jika `status` belum `ready` atau jumlah tidak sesuai. Cursor dan status berada di server; instalasi baru tidak mengulang impor akun siap. Daftar yang masih terbuka ikut berpindah setelah perangkat menerima marker dari server dan impor siap.

Completion memakai ID playback yang sama dengan checkpoint. Hapus Riwayat menaikkan generasi akun; replay dari generasi sebelumnya diakui tanpa memulihkan riwayat. Jika playback dimulai tanpa generasi yang terkonfirmasi, aplikasi tidak bisa membuktikan bahwa kejadian sebelum sinkronisasi lebih baru dari clear yang sudah dilakukan perangkat lain.

## Anggaran Firestore sebelum menambah akun

Fixture lokal `QTA-01` menjalankan satu bootstrap, 30 checkpoint, dan satu completion per mode. Kedua mode menghasilkan nol query koleksi dari checkpoint. Di akun legacy, fixture mencatat 7 pembacaan dokumen, 31 tulis baris tontonan, dan 31 pembaruan statistik. Di mode hybrid, tercatat 3 pembacaan dokumen, nol tulis baris tontonan di Firestore, dan 31 pembaruan statistik. Angka ini menghitung panggilan SDK fixture, tidak termasuk biaya listener, Rules, receipt, retry jaringan, atau pembacaan impor.

Ukur pemakaian proyek di [Firestore Usage](https://firebase.google.com/docs/firestore/monitor-usage) sebelum dan selama pilot. Simpan jumlah read, write, dan delete per hari, jumlah akun yang diimpor, serta jumlah halaman yang dicoba ulang. Rekam jendela hari dan beban yang sebanding. Pisahkan lonjakan impor satu kali dari penggunaan harian profil dan statistik; angka dashboard bukan tagihan. Jangan tambah akun sebelum baseline dan pilot tersedia serta proyeksi puncak batch berikutnya masih di bawah anggaran proyek.

## Rollback

Rollback APK memakai build yang mendukung routing yang sama. Biarkan Supabase tetap jadi sumber resmi. Menghapus define atau memasang build lama tidak memindahkan data kembali. Kalau perlu memindahkan data balik, hentikan dulu writer Supabase dengan `status = 'paused'` dan biarkan marker Firestore terpasang. Ekspor dan rekonsiliasi Supabase ke Firestore lewat pekerjaan admin yang terpisah, termasuk penghapusan. Selesaikan antrean completion Supabase yang relevan sebelum memindahkan sumber data; klien tidak mengirim ulang antrean Supabase ke Firestore. Verifikasi salinan sebelum melepas marker. Jangan melepas dua pengaman sekaligus atau menghapus state migrasi untuk mencoba ulang.

Regresi database: [ordering dan completion](../supabase/tests/watch_ordering.sql), [cutover dan retry](../supabase/tests/watch_cutover.sql), [revisi playback](../supabase/tests/watch_playback.sql), dan [hapus riwayat](../supabase/tests/watch_history_clear.sql). Jalankan pada database disposable dengan akun uji, bukan production.
