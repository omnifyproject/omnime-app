# Unreleased (Omnime App)

### Security & Hygiene
- Menambahkan guard penolakan Firebase Anonymous Auth (`sign_in_provider <> 'anonymous'`) ke 10 RLS policy tabel langsung (`saved_anime`, `watch_progress`, `watch_history`, `public_profiles`, `user_stats`, `user_daily_activity`, `user_mission_claims`, `user_nobar_sessions`) di `supabase/schema_all.sql` dan database produksi agar konsisten dengan 3 RPC yang sudah terlindungi.
- Menghapus parameter tak terpakai `hasUnreadDot` di `_DockNavItem` (`home_shell.dart`) sehingga `flutter analyze` bebas warning (`0` error, `0` warning).
- Mengompres `assets/images/collage/c_1.png` (`550 KB`, 100% opaque) menjadi `assets/images/collage/c_1.jpg` (`81 KB`, `-85.2%`) dan memperbarui seluruh referensinya.
