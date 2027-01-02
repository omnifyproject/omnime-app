# Setup Supabase (Supabase-Only)

Mulai `v1.1.x`, **Firebase hanya dipakai untuk Auth (Google Sign-In / JWT) dan FCM**. Seluruh data baca/tulis aplikasi (bookmark, progres tonton, riwayat episode, profil publik, streak, level, misi, dan sesi Nobar) disimpan di **Supabase Postgres**. SDK `cloud_firestore` sudah dihapus dari aplikasi.

## Setup 1-Langkah untuk Developer Baru

1. Di **Supabase Dashboard -> Authentication -> Sign In / Providers -> Third-Party Auth -> Add Firebase**, masukkan **Firebase Project ID** kamu.
2. Buka [supabase/schema_all.sql](../supabase/schema_all.sql), ganti `'your-firebase-project-id'` dengan Firebase Project ID milikmu, lalu jalankan sekali di **SQL Editor** (aman dijalankan ulang / idempotent).
3. *(Opsional)* Jika kamu men-deploy template Cloudflare R2 Media Worker (`workers/media-worker/`) untuk avatar/banner kustom, daftarkan hostname Worker (`*.workers.dev` untuk mode zero-domain, atau custom domain R2 milikmu bila dipakai):
   ```sql
   update public.app_media_config
   set allowed_media_hosts = array['nama-worker.akun.workers.dev']
   where id = 1;
   ```
4. Build APK dengan `SUPABASE_URL` HTTPS dan `SUPABASE_ANON_KEY` (publishable/anon key saja, **jangan pernah memasukkan `service_role` key**):
   ```bash
   flutter build apk --release \
     --dart-define=SUPABASE_URL=https://xxxx.supabase.co \
     --dart-define=SUPABASE_ANON_KEY=sb_publishable_xxxx \
     --dart-define=MEDIA_UPLOAD_URL=https://nama-worker.akun.workers.dev
   ```

Tanpa `--dart-define=ENABLE_LEGACY_FIRESTORE_MIGRATION=true` (default **`false`**), akun baru langsung memanggil `claim_watch_migration(uid, false)` dan berstatus `ready` tanpa satu pun panggilan ke Firestore.

## Upgrade Database Existing

Jika kamu sudah menjalankan migrasi lama (`20261222000100` sampai `20270101001100`), cukup jalankan [supabase/migrations/20270101001200_supabase_only_cutover.sql](../supabase/migrations/20270101001200_supabase_only_cutover.sql). Migrasi ini:
- Menambahkan `public.app_auth_config` dan `public._firebase_issuer()` (mengganti hardcode project ID di seluruh policy RLS dan RPC).
- Menghapus policy `watch_ready_*` sehingga 3 peringatan `auth_rls_initplan` hilang.
- Menambahkan kolom `total_watch_minutes`, `watched_count`, `genre_counts`, dan `favorite_genre` di `public.user_stats` beserta RPC `get_my_profile_stats` dan `record_watched_genres`.
- Menambahkan `claim_watch_migration(uid, wants_import)` (sekali seumur akun, otomatis `ready` bila sudah ada baris di Supabase) dan memperketat `import_watch_page`.
- Menambahkan opsi `p_slim: true` pada `save_watch_checkpoint`, `record_watch_minutes`, dan `record_nobar_activity` agar klien lama tetap kompatibel.

## Build Transisi Migrasi Firestore Lama

Hanya untuk proyek lama yang sebelumnya pernah memakai Cloud Firestore, build rilis transisi `v1.1.x` dengan tambahan flag:

```bash
--dart-define=ENABLE_LEGACY_FIRESTORE_MIGRATION=true
```

Saat akun lama login pertama kali, aplikasi membaca `users/{uid}` dan tiga subkoleksi (`saved`, `watch_progress`, `watch_history`) melalui **HTTPS REST murni** (`FirestoreWatchArchive` tanpa SDK `cloud_firestore`). Error `404` diperlakukan sebagai data kosong. Setelah 3 koleksi selesai diimpor, `watch_migrations.status` berubah menjadi `ready`, `total_watch_minutes` dan `watched_count` di-backfill otomatis, dan `genreCounts` ikut di-seed.

## Diet Egress & Backup Lokal

- Auto-checkpoint ke Supabase berjalan tiap **120 detik** (`p_slim: true`, `~74 B` compact JSON) dan langsung `force: true` pada pause, seek (debounce `1,2 dtk`), PiP, ganti kualitas, ganti episode, selesai episode, dan dispose.
- Backup posisi tonton lokal (`LocalWatchBackup` di `SharedPreferences` per UID) disimpan tiap **15 detik** tanpa trafik jaringan, otomatis dipakai saat resume jika lebih baru dari posisi server (`< 85%`), dan dihapus saat episode selesai.
- Tick menit `record_watch_minutes` dan `record_nobar_activity` mengirim `p_slim: true` (`~272 B`) dan digabung lewat `StreakState.mergeSlimTick`.
- Leaderboard disimpan dalam cache in-memory selama **5 menit** per akun (pull-to-refresh melewati cache).

## Penguncian `firestore.rules` (Tahap 4B)

Untuk proyek lama yang masih memiliki database Firestore, biarkan aturan sekarang selama rollout awal `v1.1.x`. Setelah mayoritas user aktif sudah upgrade, perketat `firestore.rules` menjadi read-only (`write: if false`), lalu deny-all (`read, write: if false`) di `v1.2.0` bersamaan dengan penghapusan `firestore_watch_archive.dart` dan `import_watch_page`.
