# Unreleased — Omnime App

## Profil publik & banner (Cloudflare R2 BYO + Supabase)

- Migrasi `supabase/migrations/20270101000100_public_profiles.sql` dan `20270101000200_public_profiles_url_hosts.sql` menyimpan metadata teks profil publik (`display_name`, `avatar_url`, `banner_ref`, `banner_blocked`, `bio`, `is_public`, `favorite_picks` maks. 3) dengan RLS berbasis Firebase JWT dan allowlist host media di `public.app_media_config`. Email tetap privat di Firestore `users/{uid}`. Default `is_public = true`.
- Template Worker Cloudflare R2 di `workers/media-worker/` menangani `POST/DELETE /banner` (maks. 500 KB) dan `POST/DELETE /avatar` (maks. 150 KB) dengan verifikasi Firebase ID Token (`RS256`), validasi WebP statis, cooldown 10 detik per user, dan overwrite `banners/{uid}.webp` serta `avatars/{uid}.webp`. Pembacaan gambar langsung lewat R2 Custom Domain (`media.omnifylabs.id`) dengan WAF anti cache-bust query string.
- Tombol Edit Profil (ikon pensil) di bagian atas `ProfileView` membuka halaman penuh `/profile/edit` untuk mengganti banner (galeri atau preset), foto profil kustom (WebP 512x512 atau reset ke foto Google), nama tampilan, bio, status profil publik, serta Top 3 anime favorit dan catatan. Form menunggu data profil selesai dimuat agar perubahan tidak menimpa data lama. Tombol Keluar tetap tersedia di bagian atas dan Akun & Sesi.

## Pencarian dan tampilan akun

- Profil pribadi menampilkan email dengan warna lebih redup dan tombol Keluar berwarna merah.
- Geser atau ketuk panel poster untuk memilih judul mingguan. Ketuk lagi untuk membuka detail. Riwayat hanya menampilkan pencarian tersimpan dan bisa dihapus satu per satu.
- Saran dan tombol Lihat semua hasil kini menyatu dalam satu kartu. Setiap saran menyorot kata yang cocok dan menyediakan tombol putar. Ketuk judul untuk membuka detail.
- Daftar hasil menonjolkan judul pertama dan mengelompokkan judul berikutnya. Tampilan grid menyatukan poster, judul, dan episode dalam satu kartu. Aplikasi menyimpan pilihan tampilan di perangkat. Kedua tampilan mendukung pemutaran langsung.
- Jelajahi Genre menampilkan enam ilustrasi dalam dua kolom dengan potongan diagonal. Skor hanya muncul jika tersedia.
- Perubahan ini tidak memerlukan perubahan API.

## Profil pribadi, profil publik, dan progres menonton

### Perubahan aplikasi
- Profil pribadi menempatkan label Akun Google di atas email. Gelar seperti Otaku Veteran tampil di bagian level bersama progres XP.
- Tarik profil publik untuk memuat ulang peringkat streak dan level tanpa mengganti peserta atau mereset progres. Kedua profil memakai indikator penyegaran yang sama. Selama demo, profil publik membaca ulang data lokal. Saat backend tersedia, muat ulang profil berdasarkan publicId dan kedua peringkat.
- Profil pribadi memakai banner lokal `assets/images/collage/c_3.jpg`, identitas rata kiri, foto Google atau inisial, nama dan email. Judul, Keluar dan Pengaturan ikut bergulir bersama banner. Akses Pengaturan dan Keluar juga tersedia di Akun & Sesi. Sampul belum bisa diubah pengguna.
- Lingkaran di sekitar avatar menunjukkan progres XP demo. Baris streak pribadi membuka detail saat diketuk. Progres XP, gelar, peringkat level dan target harian memakai data demo. Status cloud dan tombol Sinkronkan tetap tersedia.
- Total Nonton menjadi angka utama di samping Ep Selesai, Genre Favorit, Tersimpan dan Ditonton. Nilai dan label tetap terbaca saat teks diperbesar dengan memindahkan durasi ke atas. Genre kosong ditandai Belum ada.
- Saat ditarik, sampul ikut meregang sampai ke baris streak. Profil tetap tampil selama penyegaran. Membatalkan gestur tidak memulai pengambilan data.
- Riwayat dan simpanan memakai grup terpisah dengan poster dan garis pemisah yang sejajar. Progres dan ikon putar menandai episode yang bisa dilanjutkan. Simpanan menampilkan urutan aktif dan rating. Menu Akun & Sesi memakai ikon per tindakan.
- Tab koleksi memakai garis penanda yang berpindah mengikuti pilihan. Riwayat menampilkan poster atau inisial judul bila URL kosong, serta ikon putar untuk melanjutkan episode.
- Filter Semua, Tersimpan, Riwayat, tarik untuk menyegarkan, lanjut menonton, hapus riwayat, urutkan dan hapus simpanan, pratinjau publik, unduhan offline, catatan rilis, pengaturan dan keluar akun tetap tersedia. Semua merangkum empat judul terakhir. Riwayat memuat 25 judul per tahap setelah deduplikasi.
- Profil publik demo (`/profile/public`) memakai sampul dari favorit pertama, avatar, nama, gelar, bio, jumlah anime, episode, jam nonton, streak dan level. Tiga favorit menampilkan catatan dan membuka sinopsis. Pratinjau masih memakai identitas contoh, termasuk saat dibuka dari akun pribadi.
- Api tertidur sampai simulasi dinyalakan. Transisi bangun, kedip, percikan, animasi layar penuh yang bisa dilewati, dan tampilan minim gerakan tetap lokal. Layar Streak (`/streak`) memuat kalender, rekor, jatah jeda, aturan XP, progres dan target. Dua papan peringkat memakai podium bertingkat dengan avatar bulat atau daftar vertikal saat teks besar. Ketuk pengguna untuk membuka profil publik.

### Sumber data aktif
- Firebase Auth mengidentifikasi akun. UserProfileRepository membaca metadata profil melalui Firestore. Data tontonan memakai Firestore atau Supabase untuk akun yang sudah melewati checkpoint migrasi. Pertahankan antrean offline, pemisahan UID, dan perhitungan genre lokal saat data server belum lengkap.
- Tersimpan dihitung dari daftar simpanan. Ditonton memakai nilai terbesar antara statistik tersimpan, jumlah episode selesai unik, dan jumlah judul unik termasuk progres minimal 5 detik. Total Nonton mengambil nilai terbesar antara total tersimpan dan akumulasi riwayat plus progres. Jangan samakan Ditonton dengan jumlah judul publik.
- Streak, XP, gelar, peringkat, serta sembilan profil publik memakai mock lokal. Simulasi mengubah 6 hari menjadi 7 dan 1420 XP menjadi 1520 XP satu kali. Putar ulang tidak menambah XP. Belum ada panggilan API baru.

### Usulan kontrak backend untuk mengganti mock
Rute berikut belum diimplementasikan. Sesuaikan dengan router dan autentikasi aplikasi. Ambil identitas pemilik dari sesi terverifikasi. Gunakan ID publik stabil untuk navigasi leaderboard.

| Rute usulan | Data dan perilaku |
| --- | --- |
| GET /me/profile | displayName, avatarUrl, bannerUrl opsional, bio, favoriteAnime dan visibilitas. Pakai sampul lokal bila banner kosong atau gagal. Email tetap dari sesi pribadi. |
| PATCH /me/profile | Untuk editor profil mendatang. Validasi kepemilikan, panjang bio, referensi gambar, serta maksimal tiga anime unik berurutan dengan animeId dan note. |
| GET /profiles/{publicId} | publicId, displayName, avatarUrl, bannerUrl, bio, levelTitle, level, currentXp, currentStreak, isLitToday, streakRank, levelRank, animeCount, episodeCount, watchMinutes, favoriteAnime berisi animeId, title, posterUrl, genres, synopsis, note. Tangani profil tersembunyi atau hilang. |
| GET /me/streak | dateWib, currentStreak, longestStreak, isLitToday, minutesToday, dailyTargetMinutes, freezesLeft, freezesMax, level, levelTitle, currentXp, nextLevelXp, streakRank, levelRank, days berisi date, status, minutesWatched, episodesCompleted. Tiap milestone di milestones memuat days, title, xpReward, unlocked. |
| GET /leaderboard?metric=streak atau level | entries, me, total, nextCursor. Tiap entri memuat publicId, displayName, avatarUrl, rank, rankChange, currentStreak, level, levelTitle, currentXp. Urutkan metrik menurun, lalu XP menurun dan ID stabil. Sertakan posisi sendiri walau di luar halaman pertama. |
| POST /me/watch-events | Integrasikan dengan penyimpanan progres yang ada. Kirim eventId, sessionId, animeId, episodeId, watchedSeconds, positionSeconds, durationSeconds dan waktu kejadian. Server memvalidasi durasi aktual dan menyimpan hasil secara atomik. Kembalikan progres terbaru dan bonus yang baru diberikan. |

### Pemetaan ke Flutter
- Ganti `mockStreakProvider` dan `mockLeaderboardProvider` di `lib/features/streak/models/streak_models.dart`. Kalender memakai status `active`, `freeze`, `missed`, `upcoming`, `todayPending`, `todayActive`. Gunakan tanggal lokal WIB dan satuan menit untuk kalender.
- Ganti `_profiles` di `lib/features/profile/public_profile_screen.dart` dengan profil berdasarkan publicId. Jangan memakai indeks katalog atau posisi leaderboard sebagai ID. Siapkan tampilan untuk kurang dari tiga favorit dan leaderboard di bawah tiga peserta sebelum beralih ke API.
- Profil pribadi memakai `profile_view.dart` dan `widgets/profile_cards.dart`. `widgets/profile_header.dart` untuk profil publik. Kedua tampilan masih membaca aset lokal. Saat mengaktifkan banner jarak jauh, sediakan fallback lokal dan gunakan URL gambar Omnime.
- Nonaktifkan kontrol simulasi pada mode produksi. Picu animasi dari transisi status harian yang dikonfirmasi server. Jangan menambah XP ketika animasi diputar ulang.

### Aturan dan pengujian backend
- Hari berganti pukul 00.00 Asia/Jakarta. Target harian tercapai setelah 5 menit menonton atau satu episode selesai. Aplikasi menandai selesai pada progres minimal 85%. Satu jatah jeda otomatis menutup satu hari terlewat dan tersedia kembali tiap Senin.
- Aturan UI memberi 2 XP per menit, 50 XP per episode selesai dan bonus 7/14/30/60 hari sebesar 100/250/600/1200 XP. Angka demo hanya menyimulasikan bonus 7 hari. Putuskan kurva level, pemberian bonus saat streak baru, aturan nonton ulang, dan periode pembanding rankChange sebelum integrasi.
- Deduplikasi eventId per akun, tangani pengiriman ulang offline dan dua perangkat bersamaan. Jangan menerima nilai XP, level atau peringkat dari klien. Uji pergantian hari, reset Senin, seek, duplikasi penyelesaian episode dan bonus ganda.
- Batasi respons publik ke field yang diizinkan. Jangan sertakan email, UID autentikasi, token, riwayat, simpanan privat atau status cloud. Uji akun berganti, profil privat, favorit kosong, gambar gagal dan dua pengguna dengan skor sama.
